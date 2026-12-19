"""Hermetic unit tests for Arch Linux transactional staging, holds, DKMS, Build-ID and apply."""
from __future__ import annotations

from datetime import UTC, datetime, timedelta
import hashlib
import json
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'lifecycle'))

from cybexos import trust
from cybexos.backends.arch import boot as arch_boot
from cybexos.backends.arch import staging
from cybexos.common import CommandFailure, Failure

FIXED_NOW = datetime(2026, 12, 19, 12, 0, 0, tzinfo=UTC)


def build_minimal_elf64_with_build_id(build_id_hex: str) -> bytes:
    """Synthesize a valid minimal 64-bit little-endian ELF containing NT_GNU_BUILD_ID."""
    desc = bytes.fromhex(build_id_hex)
    name = b'GNU\x00'
    note_hdr = struct.pack('<III', len(name), len(desc), 3)  # NT_GNU_BUILD_ID = 3
    pad_desc = desc + b'\x00' * ((4 - len(desc) % 4) % 4)
    note_blob = note_hdr + name + pad_desc

    # ELF64 header (64 bytes) + 1 PT_NOTE program header (56 bytes) + note blob.
    e_phoff = 64
    note_off = 64 + 56
    ehdr = bytearray(64)
    ehdr[0:4] = b'\x7fELF'
    ehdr[4] = 2  # ELFCLASS64
    ehdr[5] = 1  # ELFDATA2LSB
    ehdr[6] = 1  # EV_CURRENT
    struct.pack_into('<HHIQQQIHHHHHH', ehdr, 16,
                     3, 62, 1, 0, e_phoff, 0, 0, 64, 56, 1, 64, 0, 0)
    phdr = struct.pack('<IIQQQQQQ', 4, 4, note_off, 0, 0, len(note_blob), len(note_blob), 4)
    return bytes(ehdr) + phdr + note_blob


def write_pacman_pkg(
    root: Path, name: str, version: str, desc: str = 'pkg', explicit: bool = True,
) -> None:
    pkg_dir = root / 'usr/lib/sysimage/pacman/local' / f'{name}-{version}'
    pkg_dir.mkdir(parents=True, exist_ok=True)
    lines = [
        '%NAME%', name, '',
        '%VERSION%', version, '',
        '%DESC%', desc, '',
    ]
    if not explicit:
        lines.extend(['%REASON%', '1', ''])
    (pkg_dir / 'desc').write_text('\n'.join(lines) + '\n', encoding='utf-8')


def make_ed25519_keypair(directory: Path) -> tuple[Path, str]:
    priv = directory / 'priv.pem'
    pub = directory / 'pub.pem'
    subprocess.run(
        ['openssl', 'genpkey', '-algorithm', 'ED25519', '-out', str(priv)],
        check=True, capture_output=True,
    )
    subprocess.run(
        ['openssl', 'pkey', '-in', str(priv), '-pubout', '-out', str(pub)],
        check=True, capture_output=True,
    )
    return priv, pub.read_text(encoding='utf-8')


class FakeFetcher:
    def __init__(self, payload_bytes: bytes):
        self.payload_bytes = payload_bytes
        self.urls: list[str] = []

    def get(self, url, limit=0, max_age=0):
        self.urls.append(url)
        return self.payload_bytes


class ArchStagingTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='cybexos-arch-stage-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.state = self.root / 'state'
        self.roots_dir = self.root / 'btrfs/@roots'
        self.efi = self.root / 'efi'
        self.efi.mkdir()
        self.active_id = 'root001'
        self.live_root = self.roots_dir / self.active_id
        self._populate_root(self.live_root, build_id='a1b2c3d4e5f60718293a4b5c6d7e8f90')

        self.priv_key, self.pub_pem = make_ed25519_keypair(self.root)
        self.keys = {'test-arch-1': self.pub_pem}

    def _populate_root(
        self, root: Path, *, build_id: str, plugin_build_id: str | None = None, dkms: bool = False,
    ) -> None:
        (root / 'etc/cybexos').mkdir(parents=True, exist_ok=True)
        (root / 'etc/pacman.d').mkdir(parents=True, exist_ok=True)
        (root / 'boot').mkdir(parents=True, exist_ok=True)
        (root / 'usr/bin').mkdir(parents=True, exist_ok=True)
        (root / 'usr/lib/modules/6.13.5-arch1-1').mkdir(parents=True, exist_ok=True)
        (root / 'usr/lib/sysimage/pacman/sync').mkdir(parents=True, exist_ok=True)

        (root / 'etc/cybexos/release.json').write_text(json.dumps({
            'schema': 1, 'base': 'arch', 'version': '2.0.0', 'updaterApi': 1,
        }))
        (root / 'etc/cybexos/update.json').write_text(
            json.dumps({'schema': 1, 'channel': 'stable'})
        )
        (root / 'etc/cybexos/machine.json').write_text(json.dumps({
            'schema': 1,
            'hostname': 'archbox',
            'primaryUser': 'alice',
            'encrypted': True,
            'autoLogin': True,
            'channel': 'stable',
            'updateCadence': 'weekly',
            'timezone': 'UTC',
            'locale': 'en_US.UTF-8',
            'keyboard': 'us',
            'desktopKeyboard': 'us',
            'features': {'assistant': True},
            'hardware': {
                'profile': None, 'nvidia': dkms, 'nvidiaOpen': True, 'gpuVendors': ['amd'],
            },
            'version': '2.0.0',
        }))
        (root / 'etc/pacman.d/mirrorlist').write_text(
            '# Mirrorlist\nServer = https://mirror.example.org/archlinux/$repo/os/$arch\n'
            'Server = https://mirror2.example.org/archlinux/$repo/os/$arch\n'
        )
        (root / 'etc/passwd').write_text(
            'root:x:0:0:root:/root:/bin/bash\nalice:x:1000:1000::/home/alice:/usr/bin/fish\n'
        )
        (root / 'etc/shadow').write_text(
            'root:!::0:99999:7:::\nalice:$6$HASH1:20000:0:99999:7:::\n'
        )
        (root / 'etc/group').write_text('root:x:0:root\nwheel:x:998:alice\nalice:x:1000:\n')
        (root / 'etc/gshadow').write_text('root:::root\nwheel:!::alice\nalice:!::\n')

        (root / 'boot/vmlinuz-linux').write_bytes(b'KERNEL-6.13.5')
        (root / 'boot/initramfs-linux.img').write_bytes(b'INITRD-6.13.5')
        (root / 'usr/bin/Hyprland').write_bytes(build_minimal_elf64_with_build_id(build_id))
        p_id = plugin_build_id if plugin_build_id is not None else build_id
        (root / 'etc/cybexos/titlebars.so').write_bytes(
            b'\x7fELF...CYBEXOS_HYPRLAND_BUILD_ID=' + p_id.encode('ascii') + b'\x00'
        )
        (root / 'usr/lib/sysimage/pacman/sync/cybexos.db').write_bytes(b'CYBEXOS-REPO-DB')

        write_pacman_pkg(root, 'linux', '6.13.5.arch1-1')
        write_pacman_pkg(root, 'mesa', '24.3.4-1')
        write_pacman_pkg(root, 'hyprland', '0.56.2-1')
        write_pacman_pkg(root, 'cybexos-system', '2.0.0-1')
        if dkms:
            write_pacman_pkg(root, 'nvidia-open-dkms', '570.86-1')

    def _signed_manifest(
        self,
        *,
        channel: str = 'stable',
        serial: int = 5,
        hold: bool = False,
        hold_reason: str | None = None,
        db_bytes: bytes = b'CYBEXOS-REPO-DB',
        version: str = '2.0.1',
        published_at: datetime = FIXED_NOW - timedelta(hours=1),
        expires_at: datetime = FIXED_NOW + timedelta(days=6),
    ) -> bytes:
        pkg_filename = f'cybexos-system-{version}-1-any.pkg.tar.zst'
        manifest = {
            'schema': 1,
            'channel': channel,
            'serial': serial,
            'publishedAt': published_at.strftime('%Y-%m-%dT%H:%M:%SZ'),
            'expiresAt': expires_at.strftime('%Y-%m-%dT%H:%M:%SZ'),
            'hold': hold,
            'holdReason': (
                (hold_reason or 'Arch canary hold is active.') if hold else None
            ),
            'repoUrl': f'{trust.ARCH_BASE}/{channel}/gen/{serial}/x86_64/',
            'dbSha256': hashlib.sha256(db_bytes).hexdigest(),
            'dbSigSha256': None,
            'packages': {
                pkg_filename: {
                    'pkgname': 'cybexos-system',
                    'pkgver': f'{version}-1',
                    'sha256': 'a' * 64,
                },
            },
        }
        return trust.sign_manifest(manifest, 'test-arch-1', self.priv_key)

    def test_isolated_namespace_command_mounts_private_run_and_never_live_efi(self):
        cmd_unshare = staging.build_isolated_command(
            '/mnt/btrfs/@roots/txn1', ['pacman', '-Su', '--noconfirm'], mode='unshare',
        )
        self.assertEqual(cmd_unshare[0], 'unshare')
        self.assertIn('--mount', cmd_unshare)
        self.assertIn('--pid', cmd_unshare)
        script = cmd_unshare[-1]
        self.assertIn('mount -t tmpfs -o mode=0755,nosuid,nodev tmpfs "$CAND/run"', script)
        self.assertIn('CYBEXOS_STAGING=1', script)
        self.assertNotIn('/efi', script)
        self.assertNotIn('--bind /run', script)

        cmd_nspawn = staging.build_isolated_command(
            '/mnt/btrfs/@roots/txn1', ['pacman', '-Su', '--noconfirm'], mode='systemd-nspawn',
        )
        self.assertEqual(cmd_nspawn[0], 'systemd-nspawn')
        self.assertIn('--setenv=CYBEXOS_STAGING=1', cmd_nspawn)
        self.assertIn('--tmpfs=/run', cmd_nspawn)
        self.assertFalse(any('/efi' in arg for arg in cmd_nspawn))

    def test_check_updates_uses_private_temp_db_and_honors_manifest_hold(self):
        recorded = []

        def fake_run(*args, **kwargs):
            recorded.append(args)
            if args[0] == 'cybexos-firmware-update':
                return json.dumps({'devices': []})
            if args[0] == 'pacman' and '-Sy' in args:
                # Assert --dbpath is NOT live /usr/lib/sysimage/pacman!
                db_idx = args.index('--dbpath') + 1
                self.assertNotEqual(Path(args[db_idx]), self.live_root / 'usr/lib/sysimage/pacman')
                return ''
            if args[0] == 'pacman' and '-Qu' in args:
                return 'linux 6.13.5.arch1-1 -> 6.13.6.arch1-1\nhyprland 0.56.2-1 -> 0.56.3-1\n'
            return ''

        fetcher = FakeFetcher(self._signed_manifest(serial=5, hold=False))
        engine = staging.ArchStagingEngine(
            state=self.state,
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            fetcher=fetcher,
            run=fake_run,
            active_root_fn=lambda: self.active_id,
            now=lambda: FIXED_NOW.timestamp(),
        )
        res = engine.check_updates()
        self.assertEqual(fetcher.urls, ['https://download.cybex.net/arch/channels/stable.json'])
        self.assertEqual(res['arch']['state'], 'available')
        self.assertEqual(res['arch']['count'], 2)
        self.assertIsNone(res['hold'])
        comp_ids = {row['id'] for row in res['highlights']['components']}
        self.assertIn('kernel', comp_ids)
        self.assertIn('hyprland', comp_ids)
        self.assertIn('cybexos', comp_ids)

        # With hold flag set in signed manifest (serial advanced to 6):
        held_engine = staging.ArchStagingEngine(
            state=self.state,
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            fetcher=FakeFetcher(
                self._signed_manifest(serial=6, hold=True, hold_reason='Canary regression')
            ),
            run=fake_run,
            active_root_fn=lambda: self.active_id,
            now=lambda: FIXED_NOW.timestamp(),
        )
        held_res = held_engine.check_updates()
        self.assertEqual(held_res['arch']['state'], 'held')
        self.assertEqual(held_res['hold']['reason'], 'Canary regression')

        # Anti-rollback: a lower serial (4 < 6) is rejected by trust.verify_arch_manifest!
        rollback_engine = staging.ArchStagingEngine(
            state=self.state,
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            fetcher=FakeFetcher(self._signed_manifest(serial=4, hold=False)),
            run=fake_run,
            active_root_fn=lambda: self.active_id,
            now=lambda: FIXED_NOW.timestamp(),
        )
        with self.assertRaisesRegex(Failure, 'rollback'):
            rollback_engine.stage_update('both')

        # Expiry: an expired manifest is rejected fail-closed!
        expired_engine = staging.ArchStagingEngine(
            state=self.root / 'state-expired',
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            fetcher=FakeFetcher(self._signed_manifest(
                serial=10,
                published_at=FIXED_NOW - timedelta(days=10),
                expires_at=FIXED_NOW - timedelta(days=1),
            )),
            run=fake_run,
            active_root_fn=lambda: self.active_id,
            now=lambda: FIXED_NOW.timestamp(),
        )
        with self.assertRaisesRegex(Failure, 'expired'):
            expired_engine.stage_update('both')

    def test_stage_blocks_on_manifest_hold_before_cloning(self):
        calls = []

        def fake_run(*args, **kwargs):
            calls.append(args)
            if args[0] == 'cybexos-firmware-update':
                return json.dumps({'devices': []})
            return ''

        engine = staging.ArchStagingEngine(
            state=self.state,
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            fetcher=FakeFetcher(
                self._signed_manifest(serial=5, hold=True, hold_reason='Canary failed')
            ),
            run=fake_run,
            active_root_fn=lambda: self.active_id,
            space_check_fn=lambda *a: self.fail('Space check/cloning should not run while held'),
            now=lambda: FIXED_NOW.timestamp(),
        )
        with self.assertRaises(staging.ManifestHold):
            engine.stage_update('both')
        self.assertEqual(engine.update_status()['state'], 'held')
        self.assertFalse(any(c[0] == 'btrfs' for c in calls))

    def test_stage_keyring_first_dkms_failure_and_titlebars_rebuild_hold(self):
        # 1. Full passing stage: keyring-first ordering, pinned mirror, apply/confirm/rollback.
        inner_cmds = []

        def make_runner(*, dkms_status='', break_build_id=False, fail_dkms_check=False):
            seen_repo_url = []

            def fake_run(*args, **kwargs):
                if args[0] == 'cybexos-firmware-update':
                    return json.dumps({'devices': []})
                if args[:3] == ('btrfs', 'subvolume', 'snapshot'):
                    src, dst = Path(args[-2]), Path(args[-1])
                    shutil.copytree(src, dst, symlinks=True)
                    return ''
                if args[:3] == ('btrfs', 'subvolume', 'list'):
                    return ''
                if args[:3] == ('btrfs', 'subvolume', 'delete'):
                    shutil.rmtree(args[-1])
                    return ''
                if args[0] == 'unshare':
                    script = args[-1]
                    inner_cmds.append(script)
                    if 'cybexos-dkms-check' in script and fail_dkms_check:
                        raise CommandFailure('cybexos-dkms-check', 1, 'module missing')
                    if 'dkms status' in script:
                        return dkms_status
                    if 'pacman -Sy' in script:
                        for cand in self.roots_dir.iterdir():
                            if cand.name not in (self.active_id, f'{self.active_id}-base'):
                                conf = cand / 'etc/pacman.conf'
                                if conf.is_file():
                                    seen_repo_url.append(conf.read_text())
                    if 'pacman -Su' in script:
                        # Simulate upgraded linux & cybexos-system in candidate root.
                        for cand in self.roots_dir.iterdir():
                            if cand.name not in (self.active_id, f'{self.active_id}-base'):
                                write_pacman_pkg(cand, 'cybexos-system', '2.0.1-1')
                                if break_build_id:
                                    (cand / 'usr/bin/Hyprland').write_bytes(
                                        build_minimal_elf64_with_build_id(
                                            'ffffffffffffffffffffffffffffffff',
                                        ),
                                    )
                    return ''
                return ''
            fake_run.seen_repo_url = seen_repo_url
            return fake_run

        boot_counter = {'id': 'boot-1'}
        active_holder = {'id': self.active_id}
        has_checker = shutil.which('grub-script-check') is not None
        runner1 = make_runner()

        engine = staging.ArchStagingEngine(
            state=self.state,
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            fetcher=FakeFetcher(self._signed_manifest(serial=5, hold=False)),
            run=runner1,
            active_root_fn=lambda: active_holder['id'],
            boot_id_fn=lambda: boot_counter['id'],
            space_check_fn=lambda *a: {
                'rootFree': 50 * 1024**3, 'metadataFree': 1024**3, 'efiFree': 512 * 1024**2,
            },
            desktop_check_fn=lambda cand, tx: None,
            health_check_fn=lambda mode: {'ok': True},
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            check_grub_script=has_checker,
            now=lambda: FIXED_NOW.timestamp(),
        )

        record = engine.stage_update('both')
        self.assertEqual(engine.update_status()['state'], 'ready')
        self.assertEqual(record['manifestSerial'], 5)
        self.assertEqual(
            record['manifestRepoUrl'],
            'https://download.cybex.net/arch/stable/gen/5/x86_64/',
        )
        self.assertTrue(any(
            'Server = https://download.cybex.net/arch/stable/gen/5/x86_64/' in conf
            for conf in runner1.seen_repo_url
        ))
        # Keyring-first ordering: archlinux-keyring + cybexos-keyring run strictly BEFORE -Su!
        keyring_idx = next(
            i for i, s in enumerate(inner_cmds) if 'archlinux-keyring cybexos-keyring' in s
        )
        upgrade_idx = next(i for i, s in enumerate(inner_cmds) if 'pacman -Su' in s)
        mkinit_idx = next(i for i, s in enumerate(inner_cmds) if 'mkinitcpio -p linux' in s)
        self.assertLess(keyring_idx, upgrade_idx)
        self.assertLess(upgrade_idx, mkinit_idx)

        # Verify single mirror was pinned inside candidate.
        cand_mirror = (
            self.roots_dir / record['snapshotId'] / 'etc/pacman.d/mirrorlist'
        ).read_text()
        self.assertEqual(cand_mirror.count('Server ='), 1)

        # staged-stale.json written by cybexos-pacman-guard refuses apply_update until re-staged!
        (self.state / 'staged-stale.json').write_text(json.dumps({
            'schema': 1,
            'reason': 'pacman',
            'at': int(FIXED_NOW.timestamp()) + 10,
            'transaction': record['id'],
        }))
        self.assertEqual(engine.update_status()['state'], 'stale')
        with self.assertRaisesRegex(Failure, 'staged-stale.json'):
            engine.apply_update(record['id'], record['reviewToken'])
        self.assertEqual(engine.update_status()['state'], 'stale')
        engine.discard_update(record['id'])
        self.assertFalse((self.state / 'staged-stale.json').exists())

        # Manual pacman drift detection: modifying live pacman DB rejects apply_update!
        record_drift = engine.stage_update('both')
        write_pacman_pkg(self.live_root, 'rogue-pkg', '1.0-1')
        with self.assertRaisesRegex(Failure, 'manual pacman'):
            engine.apply_update(record_drift['id'], record_drift['reviewToken'])
        self.assertEqual(engine.update_status()['state'], 'stale')
        # Revert rogue pkg and discard stale preview, then restage cleanly.
        shutil.rmtree(self.live_root / 'usr/lib/sysimage/pacman/local/rogue-pkg-1.0-1')
        engine.discard_update(record_drift['id'])
        self.assertEqual(engine.update_status()['state'], 'idle')
        self.assertFalse((self.roots_dir / record_drift['snapshotId']).exists())

        # Restage -> apply -> reboot -> recover -> confirm!
        record2 = engine.stage_update('both')
        applied = engine.apply_update(record2['id'], record2['reviewToken'])
        self.assertEqual(applied['state'], 'awaiting-boot')
        self.assertEqual(
            arch_boot.read_boot_state(self.efi)['nextEntry'],
            arch_boot.entry_id(record2['snapshotId']),
        )

        # Simulate fresh boot into the candidate snapshot.
        boot_counter['id'] = 'boot-2'
        active_holder['id'] = record2['snapshotId']
        rec = engine.recover()
        self.assertEqual(rec['state'], 'awaiting-login')

        confirmed = engine.confirm_update()
        self.assertEqual(confirmed['state'], 'done')
        self.assertEqual(
            arch_boot.read_boot_state(self.efi)['savedEntry'],
            arch_boot.entry_id(record2['snapshotId']),
        )

        # 2. Titlebars ELF Build-ID mismatch triggers calm RebuildHold and deletes candidate!
        hold_engine = staging.ArchStagingEngine(
            state=self.root / 'state-hold',
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            fetcher=FakeFetcher(self._signed_manifest(serial=5, hold=False)),
            run=make_runner(break_build_id=True),
            active_root_fn=lambda: self.active_id,
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            now=lambda: FIXED_NOW.timestamp(),
        )
        with self.assertRaises(staging.RebuildHold):
            hold_engine.stage_update('both')
        hold_status = hold_engine.update_status()
        self.assertEqual(hold_status['state'], 'held')
        self.assertTrue(hold_status['rebuildHold']['active'])
        self.assertEqual(hold_status['rebuildHold']['hyprlandBuildId'], 'f' * 32)

        # 3. DKMS module failure fails closed (both dkms status and cybexos-dkms-check)!
        dkms_roots = self.root / 'btrfs-dkms/@roots'
        dkms_live = dkms_roots / 'rootdkms'
        self._populate_root(dkms_live, build_id='a1b2c3d4e5f60718293a4b5c6d7e8f90', dkms=True)
        dkms_engine = staging.ArchStagingEngine(
            state=self.root / 'state-dkms',
            roots_dir=dkms_roots,
            live_root=dkms_live,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            fetcher=FakeFetcher(self._signed_manifest(serial=5, hold=False)),
            run=make_runner(dkms_status='nvidia/570.86, 6.13.5-arch1-1, x86_64: broken\n'),
            active_root_fn=lambda: 'rootdkms',
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            now=lambda: FIXED_NOW.timestamp(),
        )
        with self.assertRaisesRegex(Failure, 'DKMS'):
            dkms_engine.stage_update('both')
        self.assertEqual(dkms_engine.update_status()['state'], 'failed')

        # cybexos-dkms-check inside candidate root runs in isolated namespace and fails closed.
        (dkms_live / 'usr/lib/cybexos').mkdir(parents=True, exist_ok=True)
        (dkms_live / 'usr/lib/cybexos/cybexos-dkms-check').write_text('#!/bin/sh\nexit 1\n')
        inner_cmds.clear()
        dkms_check_engine = staging.ArchStagingEngine(
            state=self.root / 'state-dkms-check',
            roots_dir=dkms_roots,
            live_root=dkms_live,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            fetcher=FakeFetcher(self._signed_manifest(serial=5, hold=False)),
            run=make_runner(
                dkms_status='nvidia/570.86, 6.13.5-arch1-1, x86_64: installed\n',
                fail_dkms_check=True,
            ),
            active_root_fn=lambda: 'rootdkms',
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            now=lambda: FIXED_NOW.timestamp(),
        )
        with self.assertRaisesRegex(Failure, 'DKMS'):
            dkms_check_engine.stage_update('both')
        self.assertTrue(any(
            '/usr/lib/cybexos/cybexos-dkms-check --kernel 6.13.5-arch1-1' in cmd
            for cmd in inner_cmds
        ))

        # Verify cybexos.db SHA-256 mismatch against signed manifest fails closed!
        bad_db_engine = staging.ArchStagingEngine(
            state=self.root / 'state-bad-db',
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            fetcher=FakeFetcher(self._signed_manifest(serial=5, db_bytes=b'DIFFERENT-DB')),
            run=make_runner(),
            active_root_fn=lambda: self.active_id,
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            now=lambda: FIXED_NOW.timestamp(),
        )
        with self.assertRaisesRegex(Failure, 'signed manifest hash'):
            bad_db_engine.stage_update('both')

    def test_trial_boot_fallback_and_explicit_rollback_preserve_passwords(self):
        def fake_run(*args, **kwargs):
            if args[0] == 'cybexos-firmware-update':
                return json.dumps({'devices': []})
            if args[:3] == ('btrfs', 'subvolume', 'snapshot'):
                shutil.copytree(args[-2], args[-1], symlinks=True)
                return ''
            if args[:3] == ('btrfs', 'subvolume', 'list'):
                return ''
            if args[:3] == ('btrfs', 'subvolume', 'delete'):
                shutil.rmtree(args[-1])
                return ''
            return ''

        boot_state = {'id': 'boot-a'}
        active_state = {'id': self.active_id}
        has_checker = shutil.which('grub-script-check') is not None

        engine = staging.ArchStagingEngine(
            state=self.root / 'state-fb',
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            fetcher=FakeFetcher(self._signed_manifest(serial=5, hold=False)),
            run=fake_run,
            active_root_fn=lambda: active_state['id'],
            boot_id_fn=lambda: boot_state['id'],
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            health_check_fn=lambda mode: {'ok': True},
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            check_grub_script=has_checker,
            now=lambda: FIXED_NOW.timestamp(),
        )

        # Stage & apply, then simulate failed trial boot (machine booted back into active_id).
        rec = engine.stage_update('both')
        engine.apply_update(rec['id'], rec['reviewToken'])
        boot_state['id'] = 'boot-b'
        # active_state['id'] is STILL self.active_id (GRUB fell back!).
        recovered = engine.recover()
        self.assertEqual(recovered['state'], 'rolled-back')
        self.assertTrue((engine.tx(rec['id']) / 'failed.json').is_file())
        self.assertEqual(arch_boot.read_boot_state(self.efi)['nextEntry'], '')

        # Explicit rollback after confirmation carries updated shadow password to previous root!
        rec2 = engine.stage_update('both')
        engine.apply_update(rec2['id'], rec2['reviewToken'])
        boot_state['id'] = 'boot-c'
        active_state['id'] = rec2['snapshotId']
        engine.recover()
        engine.confirm_update()
        # Simulate user changing password while running new snapshot, then rolling back.
        (self.live_root / 'etc/shadow').write_text(
            'root:!::0:99999:7:::\nalice:$6$NEW_AFTER_CONFIRM:20200:0:99999:7:::\n'
        )
        rolled = engine.rollback_update(rec2['id'])
        self.assertEqual(rolled['state'], 'rolled-back')
        self.assertIn(
            '$6$NEW_AFTER_CONFIRM',
            (self.roots_dir / self.active_id / 'etc/shadow').read_text(),
        )
        self.assertEqual(
            arch_boot.read_boot_state(self.efi)['savedEntry'],
            arch_boot.entry_id(self.active_id),
        )


if __name__ == '__main__':
    unittest.main()
