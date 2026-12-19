"""Hermetic unit tests for Arch Linux transactional staging, holds, DKMS, Build-ID and apply."""
from __future__ import annotations

from datetime import UTC, datetime, timedelta
import hashlib
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'lifecycle'))

from cybexos import cli, trust
from cybexos.backends.arch import ArchBackend
from cybexos.backends.arch import boot as arch_boot
from cybexos.backends.arch import staging
from cybexos.common import CommandFailure, Failure, atomic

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
    root: Path,
    name: str,
    version: str,
    desc: str = 'pkg',
    explicit: bool = True,
    provides: tuple[str, ...] = (),
    conflicts: tuple[str, ...] = (),
) -> None:
    pkg_dir = root / 'usr/lib/sysimage/pacman/local' / f'{name}-{version}'
    pkg_dir.mkdir(parents=True, exist_ok=True)
    lines = [
        '%NAME%', name, '',
        '%VERSION%', version, '',
        '%DESC%', desc, '',
    ]
    if provides:
        lines.extend(['%PROVIDES%', *provides, ''])
    if conflicts:
        lines.extend(['%CONFLICTS%', *conflicts, ''])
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
    def __init__(self, payload: bytes | dict[str, bytes]):
        self.payload = payload
        self.urls: list[str] = []

    def get(self, url, limit=0, max_age=0):
        self.urls.append(url)
        if isinstance(self.payload, dict):
            if url not in self.payload:
                raise trust.EndpointNotFound(f'404: {url}')
            return self.payload[url]
        return self.payload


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

    def _signed_hold(
        self,
        *,
        canary_priv_key: Path,
        channel: str = 'stable',
        serial: int = 1,
        hold: bool = False,
        reason: str | None = None,
        tested_snapshot_url: str | None = (
            'https://archive.archlinux.org/repos/2026/12/19/$repo/os/$arch'
        ),
        issued_at: datetime = FIXED_NOW - timedelta(hours=1),
        expires_at: datetime = FIXED_NOW + timedelta(hours=24),
    ) -> bytes:
        record = {
            'schema': 1,
            'kind': 'arch-hold',
            'channel': channel,
            'serial': serial,
            'issuedAt': issued_at.strftime('%Y-%m-%dT%H:%M:%SZ'),
            'expiresAt': expires_at.strftime('%Y-%m-%dT%H:%M:%SZ'),
            'hold': hold,
            'reason': (reason or 'Canary failed.') if hold else None,
            'testedSnapshotUrl': tested_snapshot_url,
        }
        return trust.sign_manifest(record, trust.ARCH_CANARY_KEY_ID, canary_priv_key)

    def test_isolated_namespace_command_mounts_private_run_dns_and_never_live_efi(self):
        cmd_unshare = staging.build_isolated_command(
            '/mnt/btrfs/@roots/txn1', ['pacman', '-Su', '--noconfirm'], mode='unshare',
        )
        self.assertEqual(cmd_unshare[0], 'unshare')
        self.assertIn('--mount', cmd_unshare)
        self.assertIn('--pid', cmd_unshare)
        script = cmd_unshare[-1]
        self.assertIn('mount -t tmpfs -o mode=0755,nosuid,nodev tmpfs "$CAND/run"', script)
        self.assertIn('cp -L /etc/resolv.conf "$CAND/run/systemd/resolve/stub-resolv.conf"', script)
        self.assertIn(
            'mount --bind "$CAND/run/cybexos-resolv.conf" "$CAND/etc/resolv.conf"', script,
        )
        self.assertIn('CYBEXOS_STAGING=1', script)
        self.assertNotIn('/efi', script)
        self.assertNotIn('--bind /run', script)

        cmd_nspawn = staging.build_isolated_command(
            '/mnt/btrfs/@roots/txn1', ['pacman', '-Su', '--noconfirm'], mode='systemd-nspawn',
        )
        self.assertEqual(cmd_nspawn[0], 'systemd-nspawn')
        self.assertIn('--resolv-conf=bind-host', cmd_nspawn)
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
                    if '-Sy' in script and 'pacman' in script:
                        seen_repo_url.append(script)
                    if '-Su' in script and 'pacman' in script:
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
            and '/tmp/cybexos-pacman.conf' in conf
            and '/tmp/cybexos-mirrorlist' in conf
            for conf in runner1.seen_repo_url
        ))
        # Keyring-first ordering: archlinux-keyring + cybexos-keyring run strictly BEFORE -Su!
        keyring_idx = next(
            i for i, s in enumerate(inner_cmds) if 'archlinux-keyring cybexos-keyring' in s
        )
        upgrade_idx = next(i for i, s in enumerate(inner_cmds) if ' -Su ' in s and 'pacman' in s)
        mkinit_idx = next(i for i, s in enumerate(inner_cmds) if 'mkinitcpio -p linux' in s)
        self.assertLess(keyring_idx, upgrade_idx)
        self.assertLess(upgrade_idx, mkinit_idx)

        # Candidate persistent mirrorlist MUST keep all mirrors (never collapsed to 1!).
        cand_root = self.roots_dir / record['snapshotId']
        cand_mirror = (cand_root / 'etc/pacman.d/mirrorlist').read_text()
        self.assertEqual(cand_mirror.count('Server ='), 2)
        # Verified repoUrl persisted into machine.json and release.json derived from cybexos-system.
        cand_machine = json.loads((cand_root / 'etc/cybexos/machine.json').read_text())
        self.assertEqual(
            cand_machine['cybexosRepoUrl'],
            'https://download.cybex.net/arch/stable/gen/5/x86_64/',
        )
        cand_release = json.loads((cand_root / 'etc/cybexos/release.json').read_text())
        self.assertEqual(cand_release['version'], '2.0.1')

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
        # Rollback keeps pending.json (state=awaiting-boot) in place until rollback target boots!
        self.assertTrue(engine.pending_path.is_file())
        pending_after_rb = json.loads(engine.pending_path.read_text())
        self.assertEqual(pending_after_rb['state'], 'awaiting-boot')
        self.assertEqual(pending_after_rb['phase'], 'rollback')
        # Re-running recover during the same boot keeps pending.json intact.
        engine.recover()
        self.assertTrue(engine.pending_path.is_file())
        # Rebooting into the rollback target clears pending.json cleanly!
        boot_state['id'] = 'boot-d'
        active_state['id'] = self.active_id
        engine.recover()
        self.assertFalse(engine.pending_path.exists())

    def test_manifest_and_local_software_enforce_canary_hold_while_config_skips_pacman(self):
        canary_dir = self.root / 'canary-keys'
        canary_dir.mkdir()
        canary_priv, canary_pub = make_ed25519_keypair(canary_dir)
        hold_keys = {trust.ARCH_CANARY_KEY_ID: canary_pub}

        cmds: list[tuple] = []

        def fake_run(*args, **kwargs):
            cmds.append(args)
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

        # 1. Missing manifest (HTTP 404) fails closed on sync!
        missing_engine = staging.ArchStagingEngine(
            state=self.root / 'state-404',
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            fetcher=FakeFetcher({}),
            run=fake_run,
            active_root_fn=lambda: self.active_id,
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            now=lambda: FIXED_NOW.timestamp(),
        )
        with self.assertRaisesRegex(Failure, 'HTTP 404'):
            missing_engine.stage_update('both')

        # 2. scope='local' with package addition MUST enforce separate canary hold!
        stable_url = 'https://download.cybex.net/arch/channels/stable.json'
        hold_url = 'https://download.cybex.net/arch/channels/stable-hold.json'
        held_fetcher = FakeFetcher({
            stable_url: self._signed_manifest(serial=5, hold=False),
            hold_url: self._signed_hold(
                canary_priv_key=canary_priv, serial=2, hold=True, reason='Upstream mesa regression',
            ),
        })
        held_local_engine = staging.ArchStagingEngine(
            state=self.root / 'state-local-hold',
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            hold_keys=hold_keys,
            fetcher=held_fetcher,
            run=fake_run,
            active_root_fn=lambda: self.active_id,
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            now=lambda: FIXED_NOW.timestamp(),
        )
        with self.assertRaises(staging.ManifestHold):
            held_local_engine.stage_update('local', add_packages=['ripgrep'])

        # 3. Cleared canary hold pins testedSnapshotUrl and wires cybexos-vendor-install!
        (self.live_root / 'usr/lib/cybexos').mkdir(parents=True, exist_ok=True)
        (self.live_root / 'usr/lib/cybexos/cybexos-vendor-install').write_text('#!/bin/sh\n')
        tested_url = 'https://archive.archlinux.org/repos/2026/12/19/$repo/os/$arch'
        clear_fetcher = FakeFetcher({
            stable_url: self._signed_manifest(serial=5, hold=False),
            hold_url: self._signed_hold(
                canary_priv_key=canary_priv, serial=3, hold=False,
                tested_snapshot_url=tested_url,
            ),
        })
        cmds.clear()
        vendor_engine = staging.ArchStagingEngine(
            state=self.root / 'state-vendor',
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            hold_keys=hold_keys,
            fetcher=clear_fetcher,
            run=fake_run,
            active_root_fn=lambda: self.active_id,
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            now=lambda: FIXED_NOW.timestamp(),
        )
        vrec = vendor_engine.stage_update('local', add_packages=['zed'], add_vendor=['chrome'])
        self.assertEqual(vrec['mirror'], tested_url)
        self.assertEqual(vrec['testedSnapshotUrl'], tested_url)
        self.assertEqual(vrec['vendorInstalled'], ['chrome'])
        unshare_scripts = [c[-1] for c in cmds if c[0] == 'unshare']
        self.assertTrue(any(tested_url in s for s in unshare_scripts))
        self.assertTrue(any(
            '/usr/lib/cybexos/cybexos-vendor-install install chrome --root /' in s
            for s in unshare_scripts
        ))

        # 4. Pure local machine_override with NO package adds/removes skips pacman completely!
        cmds.clear()
        cfg_override = json.loads((self.live_root / 'etc/cybexos/machine.json').read_text())
        cfg_override['hostname'] = 'renamed-archbox'
        local_only_engine = staging.ArchStagingEngine(
            state=self.root / 'state-local-config',
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            fetcher=FakeFetcher({}),  # Would fail with 404 if manifest fetch ran!
            run=fake_run,
            active_root_fn=lambda: self.active_id,
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            now=lambda: FIXED_NOW.timestamp(),
        )
        local_rec = local_only_engine.stage_update('local', machine_override=cfg_override)
        self.assertEqual(local_rec['scope'], 'local')
        local_scripts = [c[-1] for c in cmds if c[0] == 'unshare']
        self.assertFalse(any('CYBEXOS_STAGING=1 pacman' in s for s in local_scripts))
        self.assertTrue(any('mkinitcpio -p linux' in s for s in local_scripts))

    def test_kernel_numeric_sort_titlebars_binary_required_dkms_autoinstall_and_provider_pins(self):
        # 1. verify_stock_kernel sorts 6.10 > 6.9 numerically!
        kroot = self.root / 'kroot'
        self._populate_root(kroot, build_id='a1b2c3d4e5f60718293a4b5c6d7e8f90')
        shutil.rmtree(kroot / 'usr/lib/modules/6.13.5-arch1-1')
        (kroot / 'usr/lib/modules/6.9.12-arch1-1').mkdir(parents=True)
        (kroot / 'usr/lib/modules/6.10.1-arch1-1').mkdir(parents=True)
        self.assertEqual(staging.verify_stock_kernel(kroot), '6.10.1-arch1-1')

        # 2. read_titlebars_hyprland_build_id refuses bare sidecar without titlebars.so!
        (kroot / 'etc/cybexos/titlebars.so').unlink()
        (kroot / 'usr/share/cybexos').mkdir(parents=True, exist_ok=True)
        (kroot / 'usr/share/cybexos/titlebars-build-id').write_text('a' * 32 + '\n')
        self.assertIsNone(staging.read_titlebars_hyprland_build_id(kroot))
        (kroot / 'usr/lib/cybexos').mkdir(parents=True, exist_ok=True)
        (kroot / 'usr/lib/cybexos/titlebars.so').write_bytes(b'\x7fELF-plugin')
        self.assertEqual(staging.read_titlebars_hyprland_build_id(kroot), 'a' * 32)

        # 3. Provider pins skip pipewire-jack when jack2 (provides jack) is installed!
        write_pacman_pkg(
            kroot, 'jack2', '1.9.22-1', provides=('jack',), conflicts=('pipewire-jack',),
        )
        pins = staging._needed_provider_pins(kroot, staging.DEFAULT_PROVIDER_PINS)
        self.assertNotIn('pipewire-jack', pins)
        self.assertIn('wireplumber', pins)
        self.assertIn('noto-fonts', pins)

        # 4. dkms autoinstall runs when /usr/src/*/dkms.conf exists, BEFORE mkinitcpio & dkms-check!
        dkms_roots = self.root / 'btrfs-dkms-auto/@roots'
        dkms_live = dkms_roots / 'root1'
        self._populate_root(dkms_live, build_id='a1b2c3d4e5f60718293a4b5c6d7e8f90', dkms=True)
        (dkms_live / 'usr/src/nvidia-570.86').mkdir(parents=True)
        (dkms_live / 'usr/src/nvidia-570.86/dkms.conf').write_text('PACKAGE_NAME="nvidia"\n')
        (dkms_live / 'usr/lib/cybexos').mkdir(parents=True, exist_ok=True)
        (dkms_live / 'usr/lib/cybexos/cybexos-dkms-check').write_text('#!/bin/sh\n')
        scripts: list[str] = []

        def fake_dkms_run(*args, **kwargs):
            if args[0] == 'cybexos-firmware-update':
                return json.dumps({'devices': []})
            if args[:3] == ('btrfs', 'subvolume', 'snapshot'):
                shutil.copytree(args[-2], args[-1], symlinks=True)
                return ''
            if args[0] == 'unshare':
                scripts.append(args[-1])
                if 'dkms status' in args[-1]:
                    return 'nvidia/570.86, 6.13.5-arch1-1, x86_64: installed\n'
            return ''

        eng = staging.ArchStagingEngine(
            state=self.root / 'state-dkms-auto',
            roots_dir=dkms_roots,
            live_root=dkms_live,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            fetcher=FakeFetcher(self._signed_manifest(serial=5, hold=False)),
            run=fake_dkms_run,
            active_root_fn=lambda: 'root1',
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            now=lambda: FIXED_NOW.timestamp(),
        )
        eng.stage_update('both')
        auto_idx = next(
            i for i, s in enumerate(scripts) if 'dkms autoinstall -k 6.13.5-arch1-1' in s
        )
        mkinit_idx = next(i for i, s in enumerate(scripts) if 'mkinitcpio -p linux' in s)
        check_idx = next(i for i, s in enumerate(scripts) if 'cybexos-dkms-check' in s)
        self.assertLess(auto_idx, mkinit_idx)
        self.assertLess(mkinit_idx, check_idx)

    def test_apply_order_conflicts_post_merge_checks_firmware_and_channel_staleness(self):
        events: list[str] = []
        desktop_calls: list[Path] = []
        fw_calls: list[dict] = []

        def fake_run(*args, **kwargs):
            if args[0] == 'cybexos-firmware-update':
                return json.dumps({
                    'devices': [{'id': 'dev1', 'name': 'UEFI dbx', 'to': '2026.1'}],
                })
            if args[:3] == ('btrfs', 'subvolume', 'snapshot'):
                shutil.copytree(args[-2], args[-1], symlinks=True)
                return ''
            if args[:3] == ('btrfs', 'subvolume', 'list'):
                return ''
            if args[:3] == ('btrfs', 'subvolume', 'delete'):
                shutil.rmtree(args[-1])
                return ''
            if args[0] == 'unshare' and 'mkinitcpio -p linux' in args[-1]:
                events.append('mkinitcpio')
            return ''

        # Configure channel=beta initially so we can test beta->stable staleness too!
        (self.live_root / 'etc/cybexos/update.json').write_text(
            json.dumps({'schema': 1, 'channel': 'stable'})
        )
        state = self.root / 'state-apply-checks'
        state.mkdir()
        atomic(state / 'update-channel.json', {'schema': 1, 'channel': 'beta'}, 0o644)

        beta_manifest = self._signed_manifest(channel='beta', serial=5, hold=False)
        engine = staging.ArchStagingEngine(
            state=state,
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            fetcher=FakeFetcher(beta_manifest),
            run=fake_run,
            active_root_fn=lambda: self.active_id,
            boot_id_fn=lambda: 'boot-1',
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: desktop_calls.append(Path(cand)),
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            check_grub_script=False,
            now=lambda: FIXED_NOW.timestamp(),
        )
        beta_rec = engine.stage_update('both')
        self.assertEqual(beta_rec['channel'], 'beta')

        # Switching channel to stable via cli.choose_channel marks beta preview stale!
        arch_rel = self.root / 'arch-rel.json'
        arch_rel.write_text(json.dumps({'schema': 1, 'base': 'arch', 'version': '2.0.0'}))
        with patch.dict(os.environ, {'CYBEXOS_RELEASE_FILE': str(arch_rel)}):
            cli.choose_channel(state, 'stable', policy=self.live_root / 'etc/cybexos/update.json')
        self.assertEqual(engine.update_status()['state'], 'stale')

        # Even if status were still ready, apply_update refuses a beta preview on stable!
        engine.status(state='ready', reviewToken=beta_rec['reviewToken'])
        with self.assertRaisesRegex(Failure, 'channel changed to stable'):
            engine.apply_update(beta_rec['id'], beta_rec['reviewToken'])
        engine.discard_update(beta_rec['id'])

        # Stage on stable, test /etc conflict fails closed BEFORE pending.json or GRUB arm!
        stable_engine = staging.ArchStagingEngine(
            state=state,
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            fetcher=FakeFetcher(self._signed_manifest(channel='stable', serial=6, hold=False)),
            run=fake_run,
            active_root_fn=lambda: self.active_id,
            boot_id_fn=lambda: 'boot-1',
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: desktop_calls.append(Path(cand)),
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            check_grub_script=False,
            now=lambda: FIXED_NOW.timestamp(),
        )
        (self.live_root / 'etc/conflict.conf').write_text('base\n')
        base_snap = self.roots_dir / f'{self.active_id}-base'
        if base_snap.exists():
            shutil.rmtree(base_snap)
        rec = stable_engine.stage_update('both')
        cand_dir = self.roots_dir / rec['snapshotId']
        (self.live_root / 'etc/conflict.conf').write_text('live-edit\n')
        (cand_dir / 'etc/conflict.conf').write_text('cand-edit\n')
        with self.assertRaisesRegex(Failure, 'conflict'):
            stable_engine.apply_update(rec['id'], rec['reviewToken'])
        self.assertFalse(stable_engine.pending_path.exists())
        self.assertEqual(arch_boot.read_boot_state(self.efi)['nextEntry'], '')

        # Resolve conflict, make live boot+desktop /etc edits, verify post-merge mkinitcpio,
        # desktop_check, pending-before-arm ordering, and firmware.install for scope='both'!
        (self.live_root / 'etc/conflict.conf').write_text('base\n')
        (cand_dir / 'etc/conflict.conf').write_text('base\n')
        (self.live_root / 'etc/vconsole.conf').write_text('KEYMAP=de\n')
        (self.live_root / 'etc/environment.d').mkdir(parents=True, exist_ok=True)
        (self.live_root / 'etc/environment.d/99-user.conf').write_text('FOO=bar\n')
        stable_engine.status(state='ready', reviewToken=rec['reviewToken'])

        events.clear()
        desktop_calls.clear()
        orig_arm = arch_boot.arm_trial

        def checked_arm(*a, **kw):
            # pending.json MUST already exist on disk BEFORE arm_trial writes grubenv!
            self.assertTrue(stable_engine.pending_path.is_file())
            self.assertEqual(
                json.loads(stable_engine.pending_path.read_text())['state'], 'awaiting-boot',
            )
            events.append('arm_trial')
            return orig_arm(*a, **kw)

        def fake_fw_install(eng, tx_dir, plan):
            fw_calls.append(plan)
            events.append('firmware')
            return {'state': 'done', 'devices': plan['devices'], 'needsReboot': True, 'error': ''}

        with patch.object(arch_boot, 'arm_trial', side_effect=checked_arm), \
                patch.object(staging.firmware, 'install', side_effect=fake_fw_install):
            stable_engine.apply_update(rec['id'], rec['reviewToken'])

        self.assertEqual(events, ['mkinitcpio', 'arm_trial', 'firmware'])
        self.assertEqual(len(desktop_calls), 1)
        self.assertEqual(len(fw_calls), 1)

    def test_unprivileged_check_status_dead_worker_and_cli_admin_request_id(self):
        # 1. Unprivileged check_updates uses user cache dir when state dir is non-writable!
        ro_state = self.root / 'ro-state'
        ro_state.mkdir()
        (ro_state / 'transactions').mkdir(mode=0o700)
        tx_id = 'a' * 32
        req_id = 'b' * 32
        atomic(
            ro_state / 'status.json',
            {
                'state': 'building',
                'base': 'arch',
                'transaction': tx_id,
                'requestId': req_id,
                'startedAt': 100.0,
                'updatedAt': 100.0,
            },
            0o644,
        )
        atomic(ro_state / 'update-request.json', {'id': req_id}, 0o644)
        atomic(
            ro_state / 'request-status' / f'{req_id}.json',
            {
                'id': req_id,
                'action': 'stage',
                'state': 'running',
                'unit': f'cybexos-update@{req_id}.service',
                'createdAt': 100.0,
            },
            0o644,
        )
        xdg_cache = self.root / 'xdg-cache'
        def fw_only_run(*a, **kw):
            return json.dumps({'devices': []}) if a[0] == 'cybexos-firmware-update' else ''

        engine = staging.ArchStagingEngine(
            state=ro_state,
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            run=fw_only_run,
            active_root_fn=lambda: self.active_id,
            boot_id_fn=lambda: 'boot-1',
            now=lambda: FIXED_NOW.timestamp(),
        )
        # Dead systemd worker transitions building -> interrupted in update_status()!
        dead_proc = subprocess.CompletedProcess([], 0, 'ActiveState=failed\nResult=exit-code\n', '')
        with patch.object(cli.subprocess, 'run', return_value=dead_proc):
            st = engine.update_status()
        self.assertEqual(st['state'], 'interrupted')
        self.assertEqual(st['request']['state'], 'failed')

        # Unprivileged update_status works when transactions/ is unreadable & state=='ready'!
        atomic(
            ro_state / 'status.json',
            {
                'state': 'ready',
                'base': 'arch',
                'transaction': tx_id,
                'stagedAt': 200,
                'startedAt': 200.0,
                'updatedAt': 200.0,
            },
            0o644,
        )
        atomic(
            ro_state / 'staged-stale.json',
            {'schema': 1, 'at': 300, 'transaction': tx_id},
            0o644,
        )
        orig_read = staging.read

        def deny_tx(path, default=None):
            if '/transactions/' in str(path):
                raise PermissionError(13, 'Permission denied', str(path))
            return orig_read(path, default)

        with patch.object(staging, 'read', side_effect=deny_tx):
            st_ready = engine.update_status()
        self.assertEqual(st_ready['state'], 'stale')

        # Unprivileged check_updates writes Fetcher cache to XDG_CACHE_HOME/cybexos/arch-check!
        created_caches: list[Path] = []
        manifest_bytes = self._signed_manifest(serial=5, hold=False)

        class RecordingFetcher:
            def __init__(self, cache, max_age=0):
                created_caches.append(Path(cache))

            def get(self, url, limit=0, max_age=0):
                return manifest_bytes

        with patch.dict(os.environ, {'XDG_CACHE_HOME': str(xdg_cache)}), \
                patch.object(staging.os, 'geteuid', return_value=1000), \
                patch.object(staging.os, 'access', return_value=False), \
                patch.object(staging.trust, 'Fetcher', RecordingFetcher):
            engine.check_updates()
        self.assertEqual(created_caches, [xdg_cache / 'cybexos/arch-check'])

        # 2. Missing top-level snapshot fails closed (never falls back to live_root)!
        empty_roots = self.root / 'empty-roots'
        empty_roots.mkdir()
        no_snap_engine = staging.ArchStagingEngine(
            state=self.root / 'state-nosnap',
            roots_dir=empty_roots,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            fetcher=FakeFetcher(manifest_bytes),
            run=fw_only_run,
            active_root_fn=lambda: self.active_id,
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            now=lambda: FIXED_NOW.timestamp(),
        )
        with self.assertRaisesRegex(Failure, 'Refusing to create a nested snapshot'):
            no_snap_engine.stage_update('both')

        # 3. cli._admin_arch forwards request_id to apply, rollback, confirm, and discard!
        admin_state = self.root / 'admin-state'
        called_ops: list[tuple] = []

        class StubBackend:
            def apply_update(self, tx, tok, *, request_id=None):
                called_ops.append(('apply', tx, tok, request_id))

            def rollback_update(self, tx=None, *, request_id=None):
                called_ops.append(('rollback', tx, request_id))

            def confirm_update(self, *, request_id=None):
                called_ops.append(('confirm', request_id))

            def discard_update(self, tx, *, request_id=None):
                called_ops.append(('discard', tx, request_id))

        stub = StubBackend()
        cases = [
            ('1' * 32, 'apply', ['a' * 32, 'f' * 64]),
            ('2' * 32, 'rollback', ['a' * 32]),
            ('3' * 32, 'confirm', []),
            ('4' * 32, 'discard', ['a' * 32]),
        ]
        with patch('cybexos.backends.get_backend', return_value=stub), \
                patch.object(
                    cli, 'Path',
                    side_effect=lambda p: admin_state if p == '/var/lib/cybexos' else Path(p),
                ):
            for rid, op, op_args in cases:
                atomic(
                    admin_state / 'requests' / f'{rid}.json',
                    {'action': op, 'arguments': op_args},
                )
                atomic(admin_state / 'request-status' / f'{rid}.json', {'state': 'queued'}, 0o644)
                cli._admin_arch('update', [rid])
        self.assertEqual(called_ops, [
            ('apply', 'a' * 32, 'f' * 64, '1' * 32),
            ('rollback', 'a' * 32, '2' * 32),
            ('confirm', '3' * 32),
            ('discard', 'a' * 32, '4' * 32),
        ])
        # Verify ArchBackend exposes channel_changed().
        backend = ArchBackend(state=admin_state, roots_dir=self.roots_dir, live_root=self.live_root)
        self.assertFalse(backend.channel_changed())


if __name__ == '__main__':
    unittest.main()
