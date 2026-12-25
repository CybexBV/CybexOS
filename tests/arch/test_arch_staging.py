"""Hermetic unit tests for Arch Linux transactional staging, holds, DKMS, Build-ID and apply."""
from __future__ import annotations

from datetime import UTC, datetime, timedelta
import hashlib
import json
import os
from pathlib import Path
import shutil
import stat
import struct
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'lifecycle'))

from cybexos import cli, password, trust
from cybexos.backends.arch import ArchBackend
from cybexos.backends.arch import boot as arch_boot
from cybexos.backends.arch import etc_merge as arch_etc_merge
from cybexos.backends.arch import machine as arch_machine
from cybexos.backends.arch import maintenance as arch_maintenance
from cybexos.backends.arch import software as arch_software
from cybexos.backends.arch import staging
from cybexos.common import CommandFailure, Failure, atomic

FIXED_NOW = datetime(2026, 12, 19, 12, 0, 0, tzinfo=UTC)
_UNSET = object()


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
    depends: tuple[str, ...] = (),
) -> None:
    pkg_dir = root / 'usr/lib/sysimage/pacman/local' / f'{name}-{version}'
    pkg_dir.mkdir(parents=True, exist_ok=True)
    lines = [
        '%NAME%', name, '',
        '%VERSION%', version, '',
        '%DESC%', desc, '',
    ]
    if depends:
        lines.extend(['%DEPENDS%', *depends, ''])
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
    def test_only_older_installed_vendor_builds_get_fixed_groups(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        recipes = root / 'usr/share/cybexos/vendor'
        recipes.mkdir(parents=True)
        shutil.copy(ROOT / 'arch/vendor/1password.json', recipes)
        conf = root / 'usr/lib/sysusers.d/cybexos-vendor-1password.conf'
        conf.parent.mkdir(parents=True)
        conf.write_text('g onepassword - -\n')
        self.assertEqual(arch_software.vendor_group_upgrades(root), [])
        for version, packager, expected in (
            ('8.12.50-2', 'Other packager', []),
            ('8.12.50-2', 'Cybex OS vendor installer', ['1password']),
            ('8.12.50-3', 'Cybex OS vendor installer', []),
            ('8.12.50-4', 'Cybex OS vendor installer', []),
            ('8.12.51-1', 'Cybex OS vendor installer', []),
        ):
            with self.subTest(version=version, packager=packager):
                write_pacman_pkg(root, '1password', version)
                desc = root / arch_software.PACMAN_LOCAL_REL / f'1password-{version}/desc'
                with desc.open('a') as f:
                    f.write(f'%PACKAGER%\n{packager}\n\n')
                self.assertEqual(arch_software.vendor_group_upgrades(root), expected)
                shutil.rmtree(desc.parent)

    @classmethod
    def setUpClass(cls):
        # Signers are disposable and read-only. Keep mutable trust maps and
        # all staged files local to each test, including any alternate keys.
        directory = Path(cls.enterClassContext(tempfile.TemporaryDirectory()))
        cls.priv_key, cls.pub_pem = make_ed25519_keypair(directory)
        canary = directory / 'canary'
        canary.mkdir()
        cls.canary_priv, cls.canary_pub = make_ed25519_keypair(canary)
        cls.priv_key.chmod(0o400)
        cls.canary_priv.chmod(0o400)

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

        self.keys = {'test-arch-1': self.pub_pem}
        self.hold_keys = {trust.ARCH_CANARY_KEY_ID: self.canary_pub}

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
        (root / 'etc/locale.gen').write_text('en_US.UTF-8 UTF-8\n')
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
        (root / 'usr/lib/modules/6.13.5-arch1-1/pkgbase').write_text('linux\n')
        (root / 'usr/lib/modules/6.13.5-arch1-1/vmlinuz').write_bytes(b'KERNEL-6.13.5')
        (root / 'usr/bin/Hyprland').write_bytes(build_minimal_elf64_with_build_id(build_id))
        p_id = plugin_build_id if plugin_build_id is not None else build_id
        (root / 'etc/cybexos/titlebars.so').write_bytes(
            b'\x7fELF...CYBEXOS_HYPRLAND_BUILD_ID=' + p_id.encode('ascii') + b'\x00'
        )
        (root / 'usr/lib/sysimage/pacman/sync/cybexos.db').write_bytes(b'CYBEXOS-REPO-DB')
        (root / 'usr/lib/sysimage/pacman/sync/cybexos.db.sig').write_bytes(b'CYBEXOS-REPO-SIG')

        write_pacman_pkg(root, 'linux', '6.13.5.arch1-1')
        write_pacman_pkg(root, 'mesa', '24.3.4-1')
        write_pacman_pkg(root, 'vulkan-radeon', '24.3.4-1')
        write_pacman_pkg(root, 'linux-firmware-amdgpu', '20250211-1')
        write_pacman_pkg(root, 'hyprland', '0.56.2-1')
        write_pacman_pkg(root, 'cybexos-system', '2.0.0-1')
        write_pacman_pkg(root, 'cybexos-assistant', '2.0.0-1')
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
        db_sig_bytes: bytes | None = b'CYBEXOS-REPO-SIG',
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
            'dbSigSha256': (
                hashlib.sha256(db_sig_bytes).hexdigest() if db_sig_bytes is not None else None
            ),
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
        tested_snapshot_url: object = _UNSET,
        issued_at: datetime = FIXED_NOW - timedelta(hours=1),
        expires_at: datetime = FIXED_NOW + timedelta(hours=24),
    ) -> bytes:
        if tested_snapshot_url is _UNSET:
            snapshot_url = (
                None if hold
                else 'https://archive.archlinux.org/repos/2026/12/19/$repo/os/$arch'
            )
        else:
            snapshot_url = tested_snapshot_url
        record = {
            'schema': 1,
            'kind': 'arch-hold',
            'channel': channel,
            'serial': serial,
            'issuedAt': issued_at.strftime('%Y-%m-%dT%H:%M:%SZ'),
            'expiresAt': expires_at.strftime('%Y-%m-%dT%H:%M:%SZ'),
            'hold': hold,
            'reason': (reason or 'Canary failed.') if hold else None,
            'testedSnapshotUrl': snapshot_url,
        }
        return trust.sign_manifest(record, trust.ARCH_CANARY_KEY_ID, canary_priv_key)

    def _channel_fetcher(
        self,
        *,
        channel: str = 'stable',
        serial: int = 5,
        hold: bool = False,
        hold_reason: str | None = None,
        canary_hold: bool = False,
        canary_reason: str | None = None,
        hold_serial: int = 1,
        tested_snapshot_url: object = _UNSET,
        db_bytes: bytes = b'CYBEXOS-REPO-DB',
        db_sig_bytes: bytes | None = b'CYBEXOS-REPO-SIG',
        version: str = '2.0.1',
        published_at: datetime = FIXED_NOW - timedelta(hours=1),
        expires_at: datetime = FIXED_NOW + timedelta(days=6),
        hold_issued_at: datetime = FIXED_NOW - timedelta(hours=1),
        hold_expires_at: datetime = FIXED_NOW + timedelta(hours=24),
        include_hold: bool = True,
    ) -> FakeFetcher:
        manifest_url = f'{trust.ARCH_BASE}/channels/{channel}.json'
        hold_url = f'{trust.ARCH_BASE}/channels/{channel}-hold.json'
        payload: dict[str, bytes] = {
            manifest_url: self._signed_manifest(
                channel=channel,
                serial=serial,
                hold=hold,
                hold_reason=hold_reason,
                db_bytes=db_bytes,
                db_sig_bytes=db_sig_bytes,
                version=version,
                published_at=published_at,
                expires_at=expires_at,
            ),
        }
        if include_hold:
            payload[hold_url] = self._signed_hold(
                canary_priv_key=self.canary_priv,
                channel=channel,
                serial=hold_serial,
                hold=canary_hold,
                reason=canary_reason,
                tested_snapshot_url=tested_snapshot_url,
                issued_at=hold_issued_at,
                expires_at=hold_expires_at,
            )
        return FakeFetcher(payload)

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
            if 'pacman' in args and '-Sy' in args:
                # Assert --dbpath is NOT live /usr/lib/sysimage/pacman!
                db_idx = args.index('--dbpath') + 1
                self.assertNotEqual(Path(args[db_idx]), self.live_root / 'usr/lib/sysimage/pacman')
                return ''
            if args[0] == 'pacman' and '-Qu' in args:
                return 'linux 6.13.5.arch1-1 -> 6.13.6.arch1-1\nhyprland 0.56.2-1 -> 0.56.3-1\n'
            return ''

        fetcher = self._channel_fetcher(serial=5, hold=False)
        engine = staging.ArchStagingEngine(
            state=self.state,
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=fetcher,
            run=fake_run,
            active_root_fn=lambda: self.active_id,
            now=lambda: FIXED_NOW.timestamp(),
        )
        res = engine.check_updates()
        self.assertEqual(
            fetcher.urls,
            [
                'https://download.cybex.net/arch/channels/stable.json',
                'https://download.cybex.net/arch/channels/stable-hold.json',
            ],
        )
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
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(
                serial=6, hold=True, hold_reason='Canary regression', hold_serial=2,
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
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=4, hold=False, hold_serial=2),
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
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(
                serial=10,
                published_at=FIXED_NOW - timedelta(days=10),
                expires_at=FIXED_NOW - timedelta(days=1),
            ),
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
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5, hold=True, hold_reason='Canary failed'),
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
                    if '-Syy' in script and 'pacman' in script:
                        seen_repo_url.append(script)
                    if '-Su' in script and 'pacman' in script:
                        # Simulate upgraded linux & cybexos-system in candidate root.
                        for cand in self.roots_dir.iterdir():
                            if cand.name != self.active_id and not cand.name.endswith('-base'):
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
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5, hold=False),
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
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5, hold=False),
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
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5, hold=False),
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
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5, hold=False),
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
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5, db_bytes=b'DIFFERENT-DB'),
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
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5, hold=False),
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
            hold_keys=self.hold_keys,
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
        # 1. verify_arch_kernel_tree strictly verifies pacman linux version, pkgbase, and vmlinuz!
        kroot = self.root / 'kroot'
        self._populate_root(kroot, build_id='a1b2c3d4e5f60718293a4b5c6d7e8f90')
        shutil.rmtree(kroot / 'usr/lib/modules/6.13.5-arch1-1')
        shutil.rmtree(kroot / 'usr/lib/sysimage/pacman/local/linux-6.13.5.arch1-1')
        write_pacman_pkg(kroot, 'linux', '6.10.1.arch1-1')
        mod_dir = kroot / 'usr/lib/modules/6.10.1-arch1-1'
        mod_dir.mkdir(parents=True)
        (mod_dir / 'pkgbase').write_text('linux\n')
        (mod_dir / 'vmlinuz').write_bytes(b'KERNEL-6.10.1')
        (kroot / 'boot/vmlinuz-linux').write_bytes(b'KERNEL-6.10.1')
        self.assertEqual(staging.verify_arch_kernel_tree(kroot), '6.10.1-arch1-1')
        self.assertEqual(staging.verify_stock_kernel(kroot), '6.10.1-arch1-1')

        # Reject missing vmlinuz, wrong pkgbase, missing pkgbase, mismatched version, and extra tree.
        (mod_dir / 'vmlinuz').unlink()
        with self.assertRaisesRegex(Failure, 'vmlinuz is missing'):
            staging.verify_arch_kernel_tree(kroot)
        (mod_dir / 'vmlinuz').write_bytes(b'KERNEL-6.10.1')

        (mod_dir / 'pkgbase').write_text('linux-zen\n')
        with self.assertRaisesRegex(Failure, 'pkgbase'):
            staging.verify_arch_kernel_tree(kroot)
        (mod_dir / 'pkgbase').unlink()
        with self.assertRaisesRegex(Failure, 'missing pkgbase'):
            staging.verify_arch_kernel_tree(kroot)
        (mod_dir / 'pkgbase').write_text('linux\n')

        extra_mod = kroot / 'usr/lib/modules/6.9.12-arch1-1'
        extra_mod.mkdir(parents=True)
        (extra_mod / 'pkgbase').write_text('linux\n')
        (extra_mod / 'vmlinuz').write_bytes(b'KERNEL-OLD')
        with self.assertRaisesRegex(Failure, 'multiple kernel module trees'):
            staging.verify_arch_kernel_tree(kroot)
        shutil.rmtree(extra_mod)

        write_pacman_pkg(kroot, 'linux-zen', '6.10.1.zen1-1')
        with self.assertRaisesRegex(Failure, 'unsupported custom/alternate kernel'):
            staging.verify_arch_kernel_tree(kroot)
        shutil.rmtree(kroot / 'usr/lib/sysimage/pacman/local/linux-zen-6.10.1.zen1-1')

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
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5, hold=False),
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

        engine = staging.ArchStagingEngine(
            state=state,
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(channel='beta', serial=5, hold=False),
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
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(channel='stable', serial=6, hold=False),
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
            hold_keys=self.hold_keys,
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
        hold_bytes = self._signed_hold(canary_priv_key=self.canary_priv, serial=1, hold=False)

        class RecordingFetcher:
            def __init__(self, cache, max_age=0):
                created_caches.append(Path(cache))

            def get(self, url, limit=0, max_age=0):
                if url.endswith('-hold.json'):
                    return hold_bytes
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
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5),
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

    def test_trust_shared_api_contract_canary_keys_db_sig_hold_rules_and_monotonic_snapshot(self):
        canary_dir = self.root / 'trust-canary'
        canary_dir.mkdir()
        canary_priv, canary_pub = make_ed25519_keypair(canary_dir)
        canary_map = {trust.ARCH_CANARY_KEY_ID: canary_pub}

        # 1. active_arch_canary_keys filtering, env var, runtime keys, and baked-in fallback.
        self.assertEqual(
            trust.active_arch_canary_keys(self.keys | canary_map),
            canary_map,
        )
        self.assertEqual(trust.active_arch_canary_keys(self.keys), {})
        self.assertEqual(trust.active_arch_canary_keys({}), {})

        env_keys_file = self.root / 'env-trust-keys.json'
        env_keys_file.write_text(json.dumps(self.keys | canary_map))
        with patch.dict(os.environ, {'CYBEXOS_TRUST_KEYS': str(env_keys_file)}), \
                patch.object(trust, '_root_owned_safe', return_value=False):
            self.assertEqual(trust.active_arch_canary_keys(), canary_map)
            # _verified_payload resolves CYBEXOS_TRUST_KEYS when keys=None,
            # but explicit empty keys={} MUST fail closed (no ambient fallback)!
            hold_bytes = self._signed_hold(canary_priv_key=canary_priv, serial=1, hold=False)
            verified = trust.verify_arch_hold(
                hold_bytes, channel='stable', now=FIXED_NOW.timestamp(), keys=None,
            )
            self.assertEqual(verified['serial'], 1)
            payload_ambient = trust._verified_payload(hold_bytes, None, canary=True)
            self.assertEqual(payload_ambient['serial'], 1)
            with self.assertRaisesRegex(Failure, 'not been provisioned'):
                trust._verified_payload(hold_bytes, {}, canary=True)

        # Runtime root-owned keys take priority over CYBEXOS_TRUST_KEYS.
        rt_dir = self.root / 'rt-keys'
        rt_dir.mkdir()
        rt_priv, rt_pub = make_ed25519_keypair(rt_dir)
        rt_file = rt_dir / 'trust-keys.json'
        rt_file.write_text(json.dumps({trust.ARCH_CANARY_KEY_ID: rt_pub}))
        with patch.dict(os.environ, {'CYBEXOS_TRUST_KEYS': str(env_keys_file)}), \
                patch.object(trust, 'RUNTIME_KEYS_PATH', rt_file), \
                patch.object(trust, '_root_owned_safe', return_value=True):
            self.assertEqual(
                trust.active_arch_canary_keys(),
                {trust.ARCH_CANARY_KEY_ID: rt_pub},
            )
            rt_hold = self._signed_hold(canary_priv_key=rt_priv, serial=2, hold=False)
            self.assertEqual(
                trust.verify_arch_hold(rt_hold, channel='stable', now=FIXED_NOW.timestamp())['serial'],
                2,
            )

        # 2. verify_arch_manifest require_db_sig=True rejects dbSigSha256=None; False allows it.
        unsigned_db = self._signed_manifest(serial=5, db_sig_bytes=None)
        with self.assertRaisesRegex(Failure, 'database digest'):
            trust.verify_arch_manifest(
                unsigned_db, channel='stable', now=FIXED_NOW.timestamp(), keys=self.keys,
            )
        ok_unsigned = trust.verify_arch_manifest(
            unsigned_db,
            channel='stable',
            now=FIXED_NOW.timestamp(),
            keys=self.keys,
            require_db_sig=False,
        )
        self.assertIsNone(ok_unsigned['dbSigSha256'])

        # 3. _validate_arch_hold enforces testedSnapshotUrl rules for hold=False vs hold=True.
        with self.assertRaisesRegex(Failure, 'snapshot URL'):
            self._signed_hold(
                canary_priv_key=canary_priv, serial=1, hold=False, tested_snapshot_url=None,
            )
        with self.assertRaisesRegex(Failure, 'snapshot URL'):
            self._signed_hold(
                canary_priv_key=canary_priv,
                serial=1,
                hold=True,
                reason='broken',
                tested_snapshot_url='https://archive.archlinux.org/repos/2026/12/19/$repo/os/$arch',
            )

        # 4. arch_snapshot_date & merge_arch_hold include testedSnapshotDate.
        url_19 = 'https://archive.archlinux.org/repos/2026/12/19/$repo/os/$arch'
        url_18 = 'https://archive.archlinux.org/repos/2026/12/18/$repo/os/$arch'
        self.assertEqual(trust.arch_snapshot_date(url_19), '2026-12-19')
        self.assertIsNone(trust.arch_snapshot_date('https://example.org/repos/2026/12/19/$repo/os/$arch'))
        self.assertIsNone(trust.arch_snapshot_date(None))

        # 5. fetch_arch_channel_state: 404 hold -> ArchHoldStaleFailure, expired -> ArchHoldStaleFailure,
        #    backwards snapshot date -> Failure!
        stable_url = 'https://download.cybex.net/arch/channels/stable.json'
        hold_url = 'https://download.cybex.net/arch/channels/stable-hold.json'
        good_manifest = self._signed_manifest(serial=5)
        with self.assertRaises(trust.ArchHoldStaleFailure):
            trust.fetch_arch_channel_state(
                FakeFetcher({stable_url: good_manifest}),
                channel='stable',
                now=FIXED_NOW.timestamp(),
                keys=self.keys,
                hold_keys=canary_map,
            )
        expired_hold = self._signed_hold(
            canary_priv_key=canary_priv,
            serial=2,
            hold=False,
            issued_at=FIXED_NOW - timedelta(days=3),
            expires_at=FIXED_NOW - timedelta(hours=1),
        )
        with self.assertRaises(trust.ArchHoldStaleFailure):
            trust.fetch_arch_channel_state(
                FakeFetcher({stable_url: good_manifest, hold_url: expired_hold}),
                channel='stable',
                now=FIXED_NOW.timestamp(),
                keys=self.keys,
                hold_keys=canary_map,
            )
        older_snap_hold = self._signed_hold(
            canary_priv_key=canary_priv, serial=3, hold=False, tested_snapshot_url=url_18,
        )
        with self.assertRaisesRegex(Failure, 'moved backwards'):
            trust.fetch_arch_channel_state(
                FakeFetcher({stable_url: good_manifest, hold_url: older_snap_hold}),
                channel='stable',
                now=FIXED_NOW.timestamp(),
                min_snapshot_date='2026-12-19',
                keys=self.keys,
                hold_keys=canary_map,
            )
        fresh_hold = self._signed_hold(
            canary_priv_key=canary_priv, serial=3, hold=False, tested_snapshot_url=url_19,
        )
        merged = trust.fetch_arch_channel_state(
            FakeFetcher({stable_url: good_manifest, hold_url: fresh_hold}),
            channel='stable',
            now=FIXED_NOW.timestamp(),
            min_snapshot_date='2026-12-18',
            keys=self.keys,
            hold_keys=canary_map,
        )
        self.assertEqual(merged['testedSnapshotDate'], '2026-12-19')

    def test_unprivileged_and_root_check_updates_cached_db_verification_and_stale_hold(self):
        # Write pacman.conf with DownloadUser = alpm in live_root.
        (self.live_root / 'etc/pacman.conf').write_text(
            '[options]\nDownloadUser = alpm\nDBPath = /usr/lib/sysimage/pacman\n'
            '[core]\nInclude = /etc/pacman.d/mirrorlist\n'
            '[cybexos]\nServer = https://download.cybex.net/arch/stable/x86_64\n'
        )
        manifest_bytes = self._signed_manifest(serial=5)
        seen_cmds: list[tuple] = []
        seen_confs: list[str] = []
        seen_modes: list[tuple[int, int, int]] = []

        def recording_run(*args, **kwargs):
            seen_cmds.append(args)
            if args[0] == 'cybexos-firmware-update':
                return json.dumps({'devices': []})
            if '-Sy' in args:
                if '--config' in args:
                    conf_path = Path(args[args.index('--config') + 1])
                    seen_confs.append(conf_path.read_text())
                db_path = Path(args[args.index('--dbpath') + 1])
                seen_modes.append((
                    stat.S_IMODE(os.lstat(db_path.parent).st_mode),
                    stat.S_IMODE(os.lstat(db_path).st_mode),
                    stat.S_IMODE(os.lstat(db_path / 'sync').st_mode),
                ))
                (db_path / 'sync/cybexos.db').write_bytes(b'CYBEXOS-REPO-DB')
                (db_path / 'sync/cybexos.db.sig').write_bytes(b'CYBEXOS-REPO-SIG')
                return ''
            if '-Qu' in args:
                return 'mesa 24.3.4-1 -> 24.3.5-1\n'
            return ''

        engine = staging.ArchStagingEngine(
            state=self.root / 'state-check-modes',
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5),
            run=recording_run,
            active_root_fn=lambda: self.active_id,
            now=lambda: FIXED_NOW.timestamp(),
        )

        # 1. Unprivileged: exact contiguous argv order (no --config spliced into --logfile /dev/null)!
        with patch.object(staging.os, 'geteuid', return_value=1000):
            res_unpriv = engine.check_updates(cached=False)
        self.assertEqual(res_unpriv['arch']['state'], 'available')
        sy_cmd = next(c for c in seen_cmds if '-Sy' in c)
        self.assertEqual(
            sy_cmd[:6],
            ('fakeroot', '--', 'pacman', '--disable-sandbox', '--logfile', '/dev/null'),
        )
        self.assertEqual(sy_cmd[6], '--config')
        self.assertTrue(sy_cmd[7].endswith('/pacman.conf'))
        self.assertEqual(sy_cmd[8], '--dbpath')
        self.assertEqual(sy_cmd[10:], ('-Sy', '--noconfirm'))
        self.assertNotIn('DownloadUser', seen_confs[-1])

        # 2. Root: NO fakeroot, passes --logfile /dev/null, keeps DownloadUser = alpm, 0o755 on tmpdir/tmp_db/sync!
        seen_cmds.clear()
        seen_confs.clear()
        seen_modes.clear()
        with patch.object(staging.os, 'geteuid', return_value=0):
            res_root = engine.check_updates(cached=False)
        self.assertEqual(res_root['arch']['state'], 'available')
        sy_root = next(c for c in seen_cmds if '-Sy' in c)
        self.assertEqual(sy_root[:3], ('pacman', '--logfile', '/dev/null'))
        self.assertEqual(sy_root[3], '--config')
        self.assertTrue(sy_root[4].endswith('/pacman.conf'))
        self.assertEqual(sy_root[5], '--dbpath')
        self.assertEqual(sy_root[7:], ('-Sy', '--noconfirm'))
        self.assertIn('DownloadUser = alpm', seen_confs[-1])
        self.assertEqual(seen_modes[-1], (0o755, 0o755, 0o755))

        # 3. cached=True verifies sync-cache provenance + cybexos.db/.sig digest before -Qu!
        #    When cached sync DB + sync-meta.json match manifest, -Sy is skipped!
        seen_cmds.clear()
        with patch.object(staging.os, 'geteuid', return_value=0):
            res_cached_ok = engine.check_updates(cached=True)
        self.assertEqual(res_cached_ok['arch']['state'], 'available')
        self.assertFalse(any('-Sy' in c for c in seen_cmds))

        #    When cached sync DB fails digest check, refuses tampered cache and re-syncs!
        (engine.state / 'cache/sync-cache/cybexos.db').write_bytes(b'TAMPERED-DB')
        seen_cmds.clear()
        with patch.object(staging.os, 'geteuid', return_value=0):
            res_cached_refresh = engine.check_updates(cached=True)
        self.assertEqual(res_cached_refresh['arch']['state'], 'available')
        self.assertTrue(any('-Sy' in c for c in seen_cmds))

        # 4. ArchHoldStaleFailure surfaces as calm 'held' state in check_updates and stage_update!
        canary_dir = self.root / 'stale-hold-keys'
        canary_dir.mkdir()
        canary_priv, canary_pub = make_ed25519_keypair(canary_dir)
        hold_keys = {trust.ARCH_CANARY_KEY_ID: canary_pub}
        stable_url = 'https://download.cybex.net/arch/channels/stable.json'
        hold_url = 'https://download.cybex.net/arch/channels/stable-hold.json'
        expired_hold = self._signed_hold(
            canary_priv_key=canary_priv,
            serial=1,
            hold=False,
            issued_at=FIXED_NOW - timedelta(days=3),
            expires_at=FIXED_NOW - timedelta(hours=1),
        )
        stale_engine = staging.ArchStagingEngine(
            state=self.root / 'state-stale-hold',
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            hold_keys=hold_keys,
            fetcher=FakeFetcher({stable_url: manifest_bytes, hold_url: expired_hold}),
            run=recording_run,
            active_root_fn=lambda: self.active_id,
            space_check_fn=lambda *a: self.fail('should not run space check on stale hold'),
            now=lambda: FIXED_NOW.timestamp(),
        )
        chk_stale = stale_engine.check_updates()
        self.assertEqual(chk_stale['upstream']['state'], 'held')
        self.assertEqual(chk_stale['arch']['state'], 'held')
        self.assertTrue(chk_stale['hold']['active'])
        self.assertIn('expired', chk_stale['hold']['reason'])

        with self.assertRaises(staging.ManifestHold):
            stale_engine.stage_update('both')
        self.assertEqual(stale_engine.update_status()['state'], 'held')

    def test_apply_arm_failure_rollback_failure_and_recover_unknown_root_lock_pending(self):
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

        boot_state = {'id': 'boot-1'}
        active_state = {'id': self.active_id}
        state = self.root / 'state-recovery-guards'
        engine = staging.ArchStagingEngine(
            state=state,
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5),
            run=fake_run,
            active_root_fn=lambda: active_state['id'],
            boot_id_fn=lambda: boot_state['id'],
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            health_check_fn=lambda mode: {'ok': True},
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            check_grub_script=False,
            now=lambda: FIXED_NOW.timestamp(),
        )

        # 1. apply_update: arm_trial fails AND restore_default fails -> pending.json STAYS LOCKED!
        rec = engine.stage_update('both')
        with patch.object(arch_boot, 'arm_trial', side_effect=Failure('arm failed')), \
                patch.object(arch_boot, 'restore_default', side_effect=Failure('efi readonly')):
            with self.assertRaisesRegex(Failure, 'arm failed'):
                engine.apply_update(rec['id'], rec['reviewToken'])
        self.assertTrue(engine.pending_path.is_file())
        locked_doc = json.loads(engine.pending_path.read_text())
        self.assertEqual(locked_doc['state'], 'recovery-failed')
        self.assertEqual(locked_doc['guard'], 'locked')
        self.assertEqual(engine.update_status()['state'], 'recovery-failed')

        # Password guard rejects password change while pending.json is recovery-failed!
        arch_rel = self.root / 'arch-rel-pw.json'
        arch_rel.write_text(json.dumps({'schema': 1, 'base': 'arch', 'version': '2.0.0'}))
        with patch.dict(os.environ, {'CYBEXOS_RELEASE_FILE': str(arch_rel)}):
            with self.assertRaises(Failure):
                password._require_not_awaiting_arch_boot(engine.pending_path)

        # Clear manually and verify: when arm_trial fails AND restore_default succeeds cleanly,
        # pending.json IS unlinked!
        engine.pending_path.unlink()
        engine.status(state='ready', transaction=rec['id'], reviewToken=rec['reviewToken'])
        with patch.object(arch_boot, 'arm_trial', side_effect=Failure('arm failed')):
            with self.assertRaisesRegex(Failure, 'arm failed'):
                engine.apply_update(rec['id'], rec['reviewToken'])
        self.assertFalse(engine.pending_path.exists())
        self.assertEqual(engine.update_status()['state'], 'failed')

        # 2. recover(): unknown active root does NOT delete pending.json -> stays recovery-failed!
        engine.status(state='ready', transaction=rec['id'], reviewToken=rec['reviewToken'])
        engine.apply_update(rec['id'], rec['reviewToken'])
        boot_state['id'] = 'boot-2'
        active_state['id'] = 'unexpected-third-root'
        rec_unknown = engine.recover()
        self.assertEqual(rec_unknown['state'], 'recovery-failed')
        self.assertTrue(engine.pending_path.is_file())
        self.assertEqual(json.loads(engine.pending_path.read_text())['state'], 'recovery-failed')

        # 3. _rollback_locked(): failure BEFORE GRUB changes removes pending.json;
        #    failure AFTER GRUB modified keeps pending.json locked (state='recovery-failed')!
        engine.pending_path.unlink()
        engine.boot_journal_path.unlink(missing_ok=True)
        engine.status(state='idle', reviewToken=None)
        active_state['id'] = rec['snapshotId']
        # First fail before GRUB changes:
        with patch.object(arch_boot, 'restore_default', side_effect=Failure('pre-grub failure')):
            with self.assertRaisesRegex(Failure, 'pre-grub failure'):
                engine.rollback_update(rec['id'])
        self.assertFalse(engine.pending_path.exists())
        self.assertEqual(engine.update_status()['state'], 'failed')

        # Now let restore_default modify grubenv, then fail in generate_grub_cfg:
        with patch.object(arch_boot, 'generate_grub_cfg', side_effect=Failure('grub cfg broken')):
            with self.assertRaisesRegex(Failure, 'grub cfg broken'):
                engine.rollback_update(rec['id'])
        self.assertTrue(engine.pending_path.is_file())
        self.assertEqual(json.loads(engine.pending_path.read_text())['state'], 'recovery-failed')
        self.assertEqual(engine.update_status()['state'], 'recovery-failed')

    def test_resolvable_etc_conflicts_and_conflict_resolution_modes(self):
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

        state = self.root / 'state-conflicts'
        engine = staging.ArchStagingEngine(
            state=state,
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5),
            run=fake_run,
            active_root_fn=lambda: self.active_id,
            boot_id_fn=lambda: 'boot-1',
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            check_grub_script=False,
            now=lambda: FIXED_NOW.timestamp(),
        )
        (self.live_root / 'etc/user-app.conf').write_text('val=base\n')
        rec = engine.stage_update('both')
        cand_dir = self.roots_dir / rec['snapshotId']
        (self.live_root / 'etc/user-app.conf').write_text('val=mine\n')
        (cand_dir / 'etc/user-app.conf').write_text('val=upstream\n')

        # Default fails closed, prints runnable CLI commands, AND keeps state=ready + reviewToken!
        with self.assertRaises(Failure) as ctx:
            engine.apply_update(rec['id'], rec['reviewToken'])
        msg = str(ctx.exception)
        self.assertIn('/etc/user-app.conf', msg)
        self.assertIn(str(state / 'etc-conflicts.json'), msg)
        self.assertIn(
            f"cybex update apply {rec['id']} {rec['reviewToken']} --etc-conflict keep-mine",
            msg,
        )
        self.assertIn(
            f"cybex update apply {rec['id']} {rec['reviewToken']} --etc-conflict take-new",
            msg,
        )
        self.assertNotIn('.cybexos-conflict', msg)
        self.assertEqual((state / 'etc-conflicts/user-app.conf').read_text(), 'val=upstream\n')
        st_after_conflict = engine.update_status()
        self.assertEqual(st_after_conflict['state'], 'ready')
        self.assertEqual(st_after_conflict['reviewToken'], rec['reviewToken'])

        # Explicit conflict_resolution='take-new' immediately unblocks WITHOUT resetting status!
        engine.apply_update(rec['id'], rec['reviewToken'], conflict_resolution='take-new')
        self.assertEqual((cand_dir / 'etc/user-app.conf').read_text(), 'val=upstream\n')
        engine.pending_path.unlink()
        engine.boot_journal_path.unlink(missing_ok=True)

        # Explicit conflict_resolution='keep-mine' via stage_update keeps user's live file!
        rec2 = engine.stage_update('both', conflict_resolution='keep-mine')
        cand_dir2 = self.roots_dir / rec2['snapshotId']
        (self.live_root / 'etc/user-app.conf').write_text('val=mine-v2\n')
        (cand_dir2 / 'etc/user-app.conf').write_text('val=upstream-v2\n')
        engine.apply_update(rec2['id'], rec2['reviewToken'])
        self.assertEqual((cand_dir2 / 'etc/user-app.conf').read_text(), 'val=mine-v2\n')

    def test_discard_surfaces_errors_intent_before_snapshot_titlebar_symlink_worker_unit_and_umask(self):
        # 1. read_titlebars_hyprland_build_id NEVER follows absolute symlinks onto the live host!
        host_evil = self.root / 'host-outside-titlebars.so'
        host_evil.write_bytes(b'\x7fELF CYBEXOS_HYPRLAND_BUILD_ID=' + b'd' * 32 + b'\x00')
        cand_root = self.root / 'cand-symlink-test'
        (cand_root / 'etc/cybexos').mkdir(parents=True)
        (cand_root / 'usr/lib/cybexos').mkdir(parents=True)
        # Symlink inside candidate pointing to /usr/lib/cybexos/titlebars.so resolves INSIDE candidate!
        (cand_root / 'usr/lib/cybexos/titlebars.so').write_bytes(
            b'\x7fELF CYBEXOS_HYPRLAND_BUILD_ID=' + b'1' * 32 + b'\x00'
        )
        (cand_root / 'etc/cybexos/titlebars.so').symlink_to('/usr/lib/cybexos/titlebars.so')
        self.assertEqual(staging.read_titlebars_hyprland_build_id(cand_root), '1' * 32)
        # Symlink pointing to an outside host path must NOT read the host file!
        (cand_root / 'usr/lib/cybexos/titlebars.so').unlink()
        (cand_root / 'etc/cybexos/titlebars.so').unlink()
        (cand_root / 'etc/cybexos/titlebars.so').symlink_to(str(host_evil))
        self.assertIsNone(staging.read_titlebars_hyprland_build_id(cand_root))

        # 2. intent.json written BEFORE btrfs.snapshot, umask 022 in candidate, workerUnit preserved,
        #    and discard_update surfaces deletion failures cleanly!
        intent_existed_before_snap: list[bool] = []
        observed_umasks: list[int] = []
        fail_delete = {'flag': False}
        state = self.root / 'state-intent-discard'

        def fake_run(*args, **kwargs):
            if args[0] == 'cybexos-firmware-update':
                return json.dumps({'devices': []})
            if args[:3] == ('btrfs', 'subvolume', 'snapshot'):
                dst = Path(args[-1])
                if not dst.name.endswith('-base'):
                    intent_existed_before_snap.append(
                        (state / 'transactions' / dst.name / 'intent.json').is_file()
                    )
                shutil.copytree(args[-2], dst, symlinks=True)
                return ''
            if args[:3] == ('btrfs', 'subvolume', 'list'):
                return ''
            if args[:3] == ('btrfs', 'subvolume', 'delete'):
                if fail_delete['flag']:
                    raise CommandFailure('btrfs', 1, 'busy')
                shutil.rmtree(args[-1])
                return ''
            if args[0] == 'unshare':
                cur = os.umask(0o022)
                os.umask(cur)
                observed_umasks.append(cur)
                self.assertIn('umask 022', args[-1])
            return ''

        req_id = 'c' * 32
        atomic(
            state / 'request-status' / f'{req_id}.json',
            {'id': req_id, 'state': 'running', 'unit': f'cybexos-software@{req_id}.service', 'createdAt': 100.0},
            0o644,
        )
        engine = staging.ArchStagingEngine(
            state=state,
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5),
            run=fake_run,
            active_root_fn=lambda: self.active_id,
            boot_id_fn=lambda: 'boot-1',
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            now=lambda: FIXED_NOW.timestamp(),
        )
        old_umask = os.umask(0o077)
        try:
            rec = engine.stage_update(
                'local',
                request_id=req_id,
                software={'packages': ['ripgrep'], 'previous': []},
                add_packages=['ripgrep'],
            )
        finally:
            os.umask(old_umask)
        self.assertEqual(intent_existed_before_snap, [True])
        self.assertEqual(rec['baseSnapshotId'], f"{rec['snapshotId']}-base")
        self.assertTrue((self.roots_dir / rec['baseSnapshotId']).is_dir())
        self.assertTrue(observed_umasks)
        self.assertTrue(all(m == 0o022 for m in observed_umasks))

        # workerUnit preserved as cybexos-software@<req_id>.service (NOT cybexos-update@)!
        st = engine.update_status()
        self.assertEqual(st['workerUnit'], f'cybexos-software@{req_id}.service')

        # discard_update must surface snapshot deletion errors instead of returning idle!
        fail_delete['flag'] = True
        with self.assertRaisesRegex(Failure, 'Could not delete Btrfs snapshot'):
            engine.discard_update(rec['id'])
        self.assertEqual(engine.update_status()['state'], 'ready')
        fail_delete['flag'] = False
        engine.discard_update(rec['id'])
        self.assertEqual(engine.update_status()['state'], 'idle')
        self.assertFalse((self.roots_dir / rec['snapshotId']).exists())
        self.assertFalse((self.roots_dir / rec['baseSnapshotId']).exists())

    def test_feature_reconciliation_and_rollback_software_selected_sync(self):
        unshare_scripts: list[str] = []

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
            if args[0] == 'unshare':
                unshare_scripts.append(args[-1])
            return ''

        # 1. machine_override toggling features triggers pacman sync & installs/removes feature pkgs!
        write_pacman_pkg(self.live_root, 'cybexos-assistant', '2.0.0-1')
        cfg_override = json.loads((self.live_root / 'etc/cybexos/machine.json').read_text())
        cfg_override['features']['docker'] = True
        cfg_override['features']['tailscale'] = True
        cfg_override['features']['steam'] = True
        cfg_override['features']['assistant'] = False
        cfg_override['hardware']['nvidia'] = True
        cfg_override['hardware']['nvidiaOpen'] = True

        boot_state = {'id': 'boot-1'}
        active_state = {'id': self.active_id}
        state = self.root / 'state-features-sw'
        engine = staging.ArchStagingEngine(
            state=state,
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5),
            run=fake_run,
            active_root_fn=lambda: active_state['id'],
            boot_id_fn=lambda: boot_state['id'],
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            health_check_fn=lambda mode: {'ok': True},
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            check_grub_script=False,
            now=lambda: FIXED_NOW.timestamp(),
        )
        feat_rec = engine.stage_update('local', machine_override=cfg_override)
        su_script = next(s for s in unshare_scripts if ' -Su ' in s and 'pacman' in s)
        self.assertIn('cybexos-feature-docker', su_script)
        self.assertIn('cybexos-feature-tailscale', su_script)
        self.assertIn('cybexos-feature-steam', su_script)
        self.assertIn('cybexos-hardware-nvidia-open', su_script)
        self.assertIn('[multilib]', su_script)
        self.assertTrue(any('-Rs --noconfirm cybexos-assistant' in s for s in unshare_scripts))
        engine.discard_update(feat_rec['id'])

        # 2. software-selected.json written inside candidate root, synced on confirm, and
        #    restored from active root after rollback!
        arch_software.write_selected(['gimp'], state / 'software-selected.json')
        arch_software.write_selected(['gimp'], self.live_root / arch_software.ROOT_SELECTED_REL)

        sw_rec = engine.stage_update(
            'local',
            software={'packages': ['gimp', 'ripgrep'], 'previous': ['gimp']},
            add_packages=['ripgrep'],
        )
        cand_root = self.roots_dir / sw_rec['snapshotId']
        self.assertEqual(
            arch_software.read_selected(cand_root / arch_software.ROOT_SELECTED_REL),
            ['gimp', 'ripgrep'],
        )
        engine.apply_update(sw_rec['id'], sw_rec['reviewToken'])
        boot_state['id'] = 'boot-2'
        active_state['id'] = sw_rec['snapshotId']
        engine.recover()
        engine.confirm_update()
        self.assertEqual(
            arch_software.read_selected(state / 'software-selected.json'),
            ['gimp', 'ripgrep'],
        )

        # Roll back to initial root (which had ['gimp']) and reboot into it:
        engine.rollback_update(sw_rec['id'])
        boot_state['id'] = 'boot-3'
        active_state['id'] = self.active_id
        engine.recover()
        self.assertEqual(
            arch_software.read_selected(state / 'software-selected.json'),
            ['gimp'],
        )

    def test_trust_wave5a_exclusive_overrides_combined_keys_and_unprovisioned_fail_closed(self):
        canary_dir = self.root / 'trust-w5a-canary'
        canary_dir.mkdir()
        canary_priv, canary_pub = make_ed25519_keypair(canary_dir)
        canary_map = {trust.ARCH_CANARY_KEY_ID: canary_pub}
        prod_fake = {trust.ARCH_CANARY_KEY_ID: self.canary_pub}

        env_with_canary = self.root / 'env-with-canary.json'
        env_with_canary.write_text(json.dumps(self.keys | canary_map))
        env_without_canary = self.root / 'env-without-canary.json'
        env_without_canary.write_text(json.dumps(self.keys))
        rt_without_canary = self.root / 'rt-without-canary.json'
        rt_without_canary.write_text(json.dumps(self.keys))

        # 1. Existing root-owned RUNTIME_KEYS_PATH omitting arch-canary-1 returns {} (NO fallthrough!).
        with patch.object(trust, 'ARCH_CANARY_KEYS', prod_fake), \
                patch.object(trust, 'RUNTIME_KEYS_PATH', rt_without_canary), \
                patch.object(trust, '_root_owned_safe', return_value=True), \
                patch.dict(os.environ, {'CYBEXOS_TRUST_KEYS': str(env_with_canary)}):
            self.assertEqual(trust.active_arch_canary_keys(), {})

        # 2. CYBEXOS_TRUST_KEYS set and omitting arch-canary-1 returns {} (NO fallthrough to prod!).
        with patch.object(trust, 'ARCH_CANARY_KEYS', prod_fake), \
                patch.object(trust, '_root_owned_safe', return_value=False), \
                patch.dict(os.environ, {'CYBEXOS_TRUST_KEYS': str(env_without_canary)}):
            self.assertEqual(trust.active_arch_canary_keys(), {})

        # 3. _verified_payload with explicit empty keys={} fails closed even with ambient keys!
        hold_bytes = self._signed_hold(canary_priv_key=canary_priv, serial=1, hold=False)
        with patch.object(trust, 'ARCH_CANARY_KEYS', canary_map), \
                patch.dict(os.environ, {'CYBEXOS_TRUST_KEYS': str(env_with_canary)}):
            with self.assertRaisesRegex(Failure, 'not been provisioned'):
                trust._verified_payload(hold_bytes, {}, canary=True)

        # 4. fetch_arch_channel_state with combined keys enforces <channel>-hold.json even with hold_url=None!
        stable_url = f'{trust.ARCH_BASE}/channels/stable.json'
        hold_url = f'{trust.ARCH_BASE}/channels/stable-hold.json'
        good_manifest = self._signed_manifest(serial=5)
        combined = self.keys | canary_map
        # Missing hold -> ArchHoldStaleFailure.
        with self.assertRaises(trust.ArchHoldStaleFailure):
            trust.fetch_arch_channel_state(
                FakeFetcher({stable_url: good_manifest}),
                channel='stable',
                now=FIXED_NOW.timestamp(),
                keys=combined,
            )
        # Held canary -> hold=True propagated.
        held_canary = self._signed_hold(
            canary_priv_key=canary_priv, serial=2, hold=True, reason='Canary caught regression',
        )
        merged_held = trust.fetch_arch_channel_state(
            FakeFetcher({stable_url: good_manifest, hold_url: held_canary}),
            channel='stable',
            now=FIXED_NOW.timestamp(),
            keys=combined,
        )
        self.assertTrue(merged_held['hold'])
        self.assertEqual(merged_held['holdReason'], 'Canary caught regression')

        # 5. Release-only keys + explicit hold_url ALWAYS fails closed (even with allow_unprovisioned_canary=True
        #    or ambient CYBEXOS_TRUST_KEYS)!
        with patch.object(trust, 'ARCH_CANARY_KEYS', canary_map), \
                patch.dict(os.environ, {'CYBEXOS_TRUST_KEYS': str(env_with_canary)}):
            with self.assertRaisesRegex(Failure, 'not been provisioned'):
                trust.fetch_arch_channel_state(
                    FakeFetcher({stable_url: good_manifest, hold_url: hold_bytes}),
                    channel='stable',
                    now=FIXED_NOW.timestamp(),
                    keys=self.keys,
                    hold_url=hold_url,
                    allow_unprovisioned_canary=True,
                )

        # 6. Unprovisioned canary (no hold_url) fails closed by default; succeeds ONLY when opted in!
        with patch.dict(os.environ, {'CYBEXOS_ALLOW_UNPROVISIONED_CANARY': ''}):
            with self.assertRaisesRegex(Failure, 'refusing unverified Arch update'):
                trust.fetch_arch_channel_state(
                    FakeFetcher({stable_url: good_manifest}),
                    channel='stable',
                    now=FIXED_NOW.timestamp(),
                    keys=self.keys,
                )
            ok_flag = trust.fetch_arch_channel_state(
                FakeFetcher({stable_url: good_manifest}),
                channel='stable',
                now=FIXED_NOW.timestamp(),
                keys=self.keys,
                allow_unprovisioned_canary=True,
            )
            self.assertEqual(ok_flag['serial'], 5)
        with patch.dict(os.environ, {'CYBEXOS_ALLOW_UNPROVISIONED_CANARY': '1'}):
            ok_env = trust.fetch_arch_channel_state(
                FakeFetcher({stable_url: good_manifest}),
                channel='stable',
                now=FIXED_NOW.timestamp(),
                keys=self.keys,
            )
            self.assertEqual(ok_env['serial'], 5)

    def test_check_updates_skips_pacman_on_holds_verifies_sync_provenance_and_float_timestamps(self):
        # 1. Active holds (offline manifest hold, canary hold, stale hold) MUST skip pacman -Sy/-Qu
        #    completely and never overwrite 'held' with 'unavailable' even if pacman fails!
        pacman_calls: list[tuple] = []

        def failing_pacman_run(*args, **kwargs):
            if args[0] == 'cybexos-firmware-update':
                return json.dumps({'devices': []})
            pacman_calls.append(args)
            raise CommandFailure('pacman', 1, 'mirror unreachable')

        hold_fetchers = [
            ('offline', self._channel_fetcher(serial=5, hold=True, hold_reason='Offline hold')),
            ('canary', self._channel_fetcher(serial=5, canary_hold=True, canary_reason='Canary hold')),
            (
                'stale',
                self._channel_fetcher(
                    serial=5,
                    hold_issued_at=FIXED_NOW - timedelta(days=3),
                    hold_expires_at=FIXED_NOW - timedelta(hours=1),
                ),
            ),
        ]
        for idx, (label, fetcher) in enumerate(hold_fetchers):
            pacman_calls.clear()
            eng = staging.ArchStagingEngine(
                state=self.root / f'state-hold-skip-{idx}-{label}',
                roots_dir=self.roots_dir,
                live_root=self.live_root,
                efi_dir=self.efi,
                manifest_keys=self.keys,
                hold_keys=self.hold_keys,
                fetcher=fetcher,
                run=failing_pacman_run,
                active_root_fn=lambda: self.active_id,
                now=lambda: FIXED_NOW.timestamp(),
            )
            res = eng.check_updates(cached=False)
            self.assertEqual(res['arch']['state'], 'held', msg=label)
            self.assertEqual(res['upstream']['state'], 'held', msg=label)
            self.assertEqual(pacman_calls, [], msg=f'pacman ran during {label} hold')

        # 2. cached=True enforces full provenance metadata (including testedSnapshotUrl and serial)
        #    even when cybexos.db and cybexos.db.sig bytes are identical!
        (self.live_root / 'etc/pacman.conf').write_text(
            '[options]\nDBPath = /usr/lib/sysimage/pacman\n'
            '[core]\nInclude = /etc/pacman.d/mirrorlist\n'
            '[cybexos]\nServer = https://download.cybex.net/arch/stable/x86_64\n'
        )
        sync_runs: list[tuple] = []

        def sync_run(*args, **kwargs):
            if args[0] == 'cybexos-firmware-update':
                return json.dumps({'devices': []})
            if '-Sy' in args:
                sync_runs.append(args)
                db_path = Path(args[args.index('--dbpath') + 1])
                (db_path / 'sync/cybexos.db').write_bytes(b'CYBEXOS-REPO-DB')
                (db_path / 'sync/cybexos.db.sig').write_bytes(b'CYBEXOS-REPO-SIG')
                return ''
            if '-Qu' in args:
                return 'mesa 24.3.4-1 -> 24.3.5-1\n'
            return ''

        snap_18 = 'https://archive.archlinux.org/repos/2026/12/18/$repo/os/$arch'
        snap_19 = 'https://archive.archlinux.org/repos/2026/12/19/$repo/os/$arch'
        prov_state = self.root / 'state-provenance'
        base_ts = float(int(FIXED_NOW.timestamp()))
        clock = {'t': base_ts + 0.25}

        eng1 = staging.ArchStagingEngine(
            state=prov_state,
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5, hold_serial=1, tested_snapshot_url=snap_18),
            run=sync_run,
            active_root_fn=lambda: self.active_id,
            now=lambda: clock['t'],
        )
        with patch.object(staging.os, 'geteuid', return_value=0):
            eng1.check_updates(cached=False)
        self.assertEqual(len(sync_runs), 1)
        meta = json.loads((prov_state / 'cache/sync-meta.json').read_text())
        self.assertEqual(meta['channel'], 'stable')
        self.assertEqual(meta['serial'], 5)
        self.assertEqual(meta['testedSnapshotUrl'], snap_18)
        self.assertEqual(meta['dbSha256'], hashlib.sha256(b'CYBEXOS-REPO-DB').hexdigest())
        self.assertEqual(meta['dbSigSha256'], hashlib.sha256(b'CYBEXOS-REPO-SIG').hexdigest())

        # Same manifest + same snapshot URL -> cached=True skips -Sy!
        sync_runs.clear()
        with patch.object(staging.os, 'geteuid', return_value=0):
            eng1.check_updates(cached=True)
        self.assertEqual(sync_runs, [])

        # New testedSnapshotUrl (same cybexos.db bytes!) -> cached=True invalidates cache & re-syncs!
        eng2 = staging.ArchStagingEngine(
            state=prov_state,
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5, hold_serial=2, tested_snapshot_url=snap_19),
            run=sync_run,
            active_root_fn=lambda: self.active_id,
            now=lambda: clock['t'],
        )
        with patch.object(staging.os, 'geteuid', return_value=0):
            eng2.check_updates(cached=True)
        self.assertEqual(len(sync_runs), 1)
        meta2 = json.loads((prov_state / 'cache/sync-meta.json').read_text())
        self.assertEqual(meta2['testedSnapshotUrl'], snap_19)

        # 3. Same-second float timestamps: checkedAt >= finishedAt!
        eng2.status(state='building', phase='testing')
        clock['t'] = base_ts + 0.40
        finished_st = eng2.status(state='held', phase='held')
        clock['t'] = base_ts + 0.75
        with patch.object(staging.os, 'geteuid', return_value=0):
            checked = eng2.check_updates(cached=True)
        self.assertIsInstance(finished_st['finishedAt'], float)
        self.assertIsInstance(checked['checkedAt'], float)
        self.assertGreaterEqual(checked['checkedAt'], finished_st['finishedAt'])

    def test_recover_handles_malformed_pending_and_verifies_rollback_grub_before_unlocking(self):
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

        boot_state = {'id': 'boot-1'}
        active_state = {'id': self.active_id}
        state = self.root / 'state-recover-w5a'
        engine = staging.ArchStagingEngine(
            state=state,
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5),
            run=fake_run,
            active_root_fn=lambda: active_state['id'],
            boot_id_fn=lambda: boot_state['id'],
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            health_check_fn=lambda mode: {'ok': True},
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            check_grub_script=False,
            now=lambda: FIXED_NOW.timestamp(),
        )

        # 1. Malformed / {} / missing id / unrecognized phase / corrupt / non-dict pending.json
        #    MUST never crash with KeyError and MUST remain locked in recovery-failed!
        malformed_cases = [
            '{}',
            json.dumps({'phase': 'boot'}),
            json.dumps({'id': 'a' * 32, 'phase': 'unknown-phase'}),
            '{not-valid-json',
            '[1, 2, 3]',
            json.dumps({'phase': 'rollback', 'bootId': 'old-boot', 'targetSnapshotId': '../bad'}),
        ]
        for idx, raw in enumerate(malformed_cases):
            state.mkdir(parents=True, exist_ok=True)
            engine.pending_path.write_text(raw, encoding='utf-8')
            res = engine.recover()
            self.assertEqual(res['state'], 'recovery-failed', msg=f'case {idx}: {raw}')
            self.assertTrue(engine.pending_path.is_file(), msg=f'case {idx} unlinked pending.json')
            locked = json.loads(engine.pending_path.read_text())
            self.assertEqual(locked['state'], 'recovery-failed')
            self.assertEqual(locked['guard'], 'locked')
            engine.pending_path.unlink()
        engine.boot_journal_path.unlink(missing_ok=True)
        engine.status(state='idle', reviewToken=None)

        # 2. phase == 'rollback' with active_id == target_id MUST run restore_default +
        #    generate_grub_cfg AND positively verify grubenv + absent boot journal before unlinking!
        rec = engine.stage_update('both')
        engine.apply_update(rec['id'], rec['reviewToken'])
        boot_state['id'] = 'boot-2'
        active_state['id'] = rec['snapshotId']
        engine.recover()
        engine.confirm_update()
        engine.rollback_update(rec['id'])
        self.assertTrue(engine.pending_path.is_file())

        # Boot into rollback target, but fail restore_default -> MUST stay locked in recovery-failed!
        boot_state['id'] = 'boot-3'
        active_state['id'] = self.active_id
        with patch.object(arch_boot, 'restore_default', side_effect=Failure('efi write failed')):
            res_fail_restore = engine.recover()
        self.assertEqual(res_fail_restore['state'], 'recovery-failed')
        self.assertTrue(engine.pending_path.is_file())
        self.assertEqual(json.loads(engine.pending_path.read_text())['guard'], 'locked')

        # Fail generate_grub_cfg -> MUST stay locked in recovery-failed!
        with patch.object(arch_boot, 'generate_grub_cfg', side_effect=Failure('grub cfg failed')):
            res_fail_grub = engine.recover()
        self.assertEqual(res_fail_grub['state'], 'recovery-failed')
        self.assertTrue(engine.pending_path.is_file())

        # Dirty grubenv verification (nextEntry still set) -> MUST stay locked in recovery-failed!
        with patch.object(
            arch_boot,
            'read_boot_state',
            return_value={
                'savedEntry': arch_boot.entry_id(self.active_id),
                'nextEntry': arch_boot.entry_id(rec['snapshotId']),
            },
        ):
            res_dirty = engine.recover()
        self.assertEqual(res_dirty['state'], 'recovery-failed')
        self.assertTrue(engine.pending_path.is_file())

        # Once restore_default + generate_grub_cfg + verification all succeed -> unlinks pending.json!
        called_steps: list[str] = []
        orig_restore = arch_boot.restore_default
        orig_gen = arch_boot.generate_grub_cfg

        def track_restore(*a, **kw):
            called_steps.append('restore_default')
            return orig_restore(*a, **kw)

        def track_gen(*a, **kw):
            called_steps.append('generate_grub_cfg')
            return orig_gen(*a, **kw)

        with patch.object(arch_boot, 'restore_default', side_effect=track_restore), \
                patch.object(arch_boot, 'generate_grub_cfg', side_effect=track_gen):
            res_ok = engine.recover()
        self.assertEqual(res_ok['state'], 'rolled-back')
        self.assertEqual(called_steps, ['restore_default', 'generate_grub_cfg'])
        self.assertFalse(engine.pending_path.exists())
        final_boot = arch_boot.read_boot_state(self.efi)
        self.assertEqual(final_boot['nextEntry'], '')
        self.assertEqual(final_boot['savedEntry'], arch_boot.entry_id(self.active_id))
        self.assertFalse(engine.boot_journal_path.exists())

    def test_kernel_digest_decimal_pkgrel_esp_copy_and_locale_gen_after_merge(self):
        # 1. Decimal pkgrel accepted, escaping symlink rejected, /boot/vmlinuz-linux mismatch rejected!
        kroot = self.root / 'kroot-w5a'
        self._populate_root(kroot, build_id='a1b2c3d4e5f60718293a4b5c6d7e8f90')
        shutil.rmtree(kroot / 'usr/lib/sysimage/pacman/local/linux-6.13.5.arch1-1')
        write_pacman_pkg(kroot, 'linux', '6.13.5.arch1-1.1')
        (kroot / 'usr/lib/modules/6.13.5-arch1-1').rename(
            kroot / 'usr/lib/modules/6.13.5-arch1-1.1',
        )
        self.assertEqual(staging.verify_arch_kernel_tree(kroot), '6.13.5-arch1-1.1')

        # Mismatched /boot/vmlinuz-linux vs /usr/lib/modules/<kver>/vmlinuz fails closed!
        (kroot / 'boot/vmlinuz-linux').write_bytes(b'TAMPERED-BOOT-KERNEL')
        with self.assertRaisesRegex(Failure, 'does not match'):
            staging.verify_arch_kernel_tree(kroot)

        # Absent /boot/vmlinuz-linux is allowed when /usr/lib/modules/<kver>/vmlinuz is verified!
        (kroot / 'boot/vmlinuz-linux').unlink()
        self.assertEqual(staging.verify_arch_kernel_tree(kroot), '6.13.5-arch1-1.1')

        # Symlink escaping root for /usr/lib/modules/<kver>/vmlinuz fails closed!
        outside_kernel = self.root / 'outside-vmlinuz'
        outside_kernel.write_bytes(b'OUTSIDE-KERNEL')
        mod_vmlinuz = kroot / 'usr/lib/modules/6.13.5-arch1-1.1/vmlinuz'
        mod_vmlinuz.unlink()
        mod_vmlinuz.symlink_to(outside_kernel)
        with self.assertRaisesRegex(Failure, 'escapes candidate root|regular file|vmlinuz is missing'):
            staging.verify_arch_kernel_tree(kroot)

        # 2. apply_update copies verified /usr/lib/modules/<kver>/vmlinuz into ESP AND runs
        #    locale-gen + locale -a inside isolated candidate when /etc/locale.gen changes or is kept!
        (self.live_root / 'etc/locale.gen').write_text('en_US.UTF-8 UTF-8\n')
        (self.live_root / 'etc/locale.conf').write_text('LANG=en_US.UTF-8\n')
        unshare_cmds: list[str] = []
        locale_a_output = {'text': 'C\nPOSIX\nen_US.utf8\n'}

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
            if args[0] == 'unshare':
                script = args[-1]
                unshare_cmds.append(script)
                if 'locale -a' in script:
                    return locale_a_output['text']
            return ''

        efi_locale = self.root / 'efi-locale'
        efi_locale.mkdir()
        engine = staging.ArchStagingEngine(
            state=self.root / 'state-locale',
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=efi_locale,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5),
            run=fake_run,
            active_root_fn=lambda: self.active_id,
            boot_id_fn=lambda: 'boot-1',
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            check_grub_script=False,
            now=lambda: FIXED_NOW.timestamp(),
        )
        rec = engine.stage_update('both')
        cand_dir = self.roots_dir / rec['snapshotId']
        # Remove /boot/vmlinuz-linux in candidate and update verified /usr/lib/modules/.../vmlinuz
        # to prove apply_update copies strictly from /usr/lib/modules/<kver>/vmlinuz!
        (cand_dir / 'boot/vmlinuz-linux').unlink()
        (cand_dir / 'usr/lib/modules/6.13.5-arch1-1/vmlinuz').write_bytes(b'VERIFIED-MODULE-KERNEL')
        # Simulate conflicting /etc/locale.gen resolved with keep-mine -> MUST run locale-gen!
        (self.live_root / 'etc/locale.gen').write_text('en_US.UTF-8 UTF-8\nde_DE.UTF-8 UTF-8\n')
        (cand_dir / 'etc/locale.gen').write_text('en_US.UTF-8 UTF-8\nfr_FR.UTF-8 UTF-8\n')

        # If configured locale is missing after locale-gen -> fail closed BEFORE arming GRUB!
        locale_a_output['text'] = 'C\nPOSIX\n'
        unshare_cmds.clear()
        with self.assertRaisesRegex(Failure, 'missing after locale-gen'):
            engine.apply_update(rec['id'], rec['reviewToken'], conflict_resolution='keep-mine')
        self.assertTrue(any('locale-gen' in s for s in unshare_cmds))
        self.assertTrue(any('locale -a' in s for s in unshare_cmds))
        self.assertFalse(engine.pending_path.exists())
        engine.discard_update(rec['id'])

        # Re-stage cleanly; once locale -a includes en_US.utf8, keep-mine succeeds and copies
        # the verified /usr/lib/modules/<kver>/vmlinuz bytes to ESP!
        locale_a_output['text'] = 'C\nPOSIX\nen_US.utf8\n'
        rec2 = engine.stage_update('both')
        cand_dir2 = self.roots_dir / rec2['snapshotId']
        (cand_dir2 / 'boot/vmlinuz-linux').unlink()
        (cand_dir2 / 'usr/lib/modules/6.13.5-arch1-1/vmlinuz').write_bytes(b'VERIFIED-MODULE-KERNEL')
        (self.live_root / 'etc/locale.gen').write_text('en_US.UTF-8 UTF-8\nnl_NL.UTF-8 UTF-8\n')
        (cand_dir2 / 'etc/locale.gen').write_text('en_US.UTF-8 UTF-8\nfr_FR.UTF-8 UTF-8\n')
        unshare_cmds.clear()
        engine.apply_update(rec2['id'], rec2['reviewToken'], conflict_resolution='keep-mine')
        self.assertTrue(any('locale-gen' in s for s in unshare_cmds))
        self.assertTrue(any('locale -a' in s for s in unshare_cmds))
        snap_doc = json.loads(
            (efi_locale / arch_boot.SNAPSHOTS_SUBDIR / f"{rec2['snapshotId']}.json").read_text()
        )
        expected_hash = hashlib.sha256(b'VERIFIED-MODULE-KERNEL').hexdigest()
        self.assertEqual(snap_doc['kernelBlob'], expected_hash)
        self.assertEqual(
            (efi_locale / arch_boot.BLOBS_SUBDIR / expected_hash).read_bytes(),
            b'VERIFIED-MODULE-KERNEL',
        )

    def test_per_txn_base_avoids_false_conflicts_keep_mine_rebuilds_and_cli_admin_forwards_conflict(self):
        unshare_cmds: list[str] = []
        fail_mkinit = {'flag': False}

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
            if args[0] == 'unshare':
                script = args[-1]
                unshare_cmds.append(script)
                if fail_mkinit['flag'] and 'mkinitcpio -p linux' in script:
                    raise CommandFailure('mkinitcpio', 1, 'simulated stage failure')
            return ''

        # 1. Pre-existing stale <active>-base with older /etc/custom.conf MUST NOT cause false
        #    conflict when live /etc/custom.conf was edited BEFORE staging!
        stale_base = self.roots_dir / f'{self.active_id}-base'
        if stale_base.exists():
            shutil.rmtree(stale_base)
        shutil.copytree(self.live_root, stale_base, symlinks=True)
        (stale_base / 'etc/custom.conf').write_text('very-old-base\n')
        (self.live_root / 'etc/custom.conf').write_text('edited-before-staging\n')
        (self.live_root / 'etc/mkinitcpio.conf').write_text('HOOKS=(base udev)\n')

        engine = staging.ArchStagingEngine(
            state=self.root / 'state-per-txn-base',
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5),
            run=fake_run,
            active_root_fn=lambda: self.active_id,
            boot_id_fn=lambda: 'boot-1',
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            check_grub_script=False,
            now=lambda: FIXED_NOW.timestamp(),
        )

        # Staging failure cleans up BOTH <txn> and <txn>-base!
        fail_mkinit['flag'] = True
        before_snaps = {p.name for p in self.roots_dir.iterdir()}
        with self.assertRaises(Failure):
            engine.stage_update('both')
        after_fail_snaps = {p.name for p in self.roots_dir.iterdir()}
        self.assertEqual(after_fail_snaps, before_snaps)
        fail_mkinit['flag'] = False

        # Successful stage creates fresh <txn>-base; candidate updating /etc/custom.conf does NOT
        # falsely conflict against stale <active>-base!
        rec = engine.stage_update('both')
        self.assertEqual(rec['baseSnapshotId'], f"{rec['snapshotId']}-base")
        cand_dir = self.roots_dir / rec['snapshotId']
        (cand_dir / 'etc/custom.conf').write_text('upstream-updated-cleanly\n')
        # Now create a real conflict on /etc/mkinitcpio.conf, resolved via keep-mine -> MUST trigger
        # post-merge mkinitcpio rebuild because keep-mine paths are reported in merge_report['changed']!
        (self.live_root / 'etc/mkinitcpio.conf').write_text('HOOKS=(base systemd custom)\n')
        (cand_dir / 'etc/mkinitcpio.conf').write_text('HOOKS=(base systemd upstream)\n')

        unshare_cmds.clear()
        engine.apply_update(rec['id'], rec['reviewToken'], conflict_resolution='keep-mine')
        self.assertEqual((cand_dir / 'etc/custom.conf').read_text(), 'upstream-updated-cleanly\n')
        self.assertEqual(
            (cand_dir / 'etc/mkinitcpio.conf').read_text(), 'HOOKS=(base systemd custom)\n',
        )
        self.assertTrue(any('mkinitcpio -p linux' in s for s in unshare_cmds))

        # 2. cli._admin_arch forwards optional conflict_resolution for both stage and apply!
        admin_state = self.root / 'admin-conflict-state'
        forwarded: list[tuple] = []

        class ConflictStubBackend:
            def stage_update(self, scope, *, request_id=None, conflict_resolution=None):
                forwarded.append(('stage', scope, request_id, conflict_resolution))

            def apply_update(self, tx, tok, *, request_id=None, conflict_resolution=None):
                forwarded.append(('apply', tx, tok, request_id, conflict_resolution))

        cases = [
            ('5' * 32, 'stage', ['both', 'keep-mine']),
            ('6' * 32, 'apply', ['a' * 32, 'f' * 64, 'take-new']),
        ]
        with patch('cybexos.backends.get_backend', return_value=ConflictStubBackend()), \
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
        self.assertEqual(forwarded, [
            ('stage', 'both', '5' * 32, 'keep-mine'),
            ('apply', 'a' * 32, 'f' * 64, '6' * 32, 'take-new'),
        ])

    def test_ordinary_local_staging_reconciles_machine_features_and_preserves_user_packages(self):
        unshare_scripts: list[str] = []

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
            if args[0] == 'unshare':
                script = args[-1]
                unshare_scripts.append(script)
                if ' -Su ' in script and 'pacman' in script:
                    # Simulate installing docker & steam feature packages into the latest candidate.
                    for cand in self.roots_dir.iterdir():
                        if cand.name != self.active_id and not cand.name.endswith('-base'):
                            if 'cybexos-feature-docker' in script:
                                write_pacman_pkg(cand, 'cybexos-feature-docker', '1.0-1')
                            if 'cybexos-feature-steam' in script:
                                write_pacman_pkg(cand, 'cybexos-feature-steam', '1.0-1')
                            if 'lib32-mesa' in script:
                                write_pacman_pkg(cand, 'lib32-mesa', '24.3.4-1')
                            if 'lib32-vulkan-radeon' in script:
                                write_pacman_pkg(cand, 'lib32-vulkan-radeon', '24.3.4-1')
            return ''

        # User manually installed ripgrep and cybexos-feature-tailscale (NOT Cybex-managed!).
        write_pacman_pkg(self.live_root, 'ripgrep', '14.1.0-1')
        write_pacman_pkg(self.live_root, 'cybexos-feature-tailscale', '1.0-1')
        state = self.root / 'state-ordinary-features'
        # Seed managed-features.json showing only cybexos-assistant is Cybex-managed!
        arch_machine.write_managed_features(
            ['cybexos-assistant'], state / 'managed-features.json',
        )
        arch_machine.write_managed_features(
            ['cybexos-assistant'], self.live_root / arch_machine.MANAGED_FEATURES_REL,
        )

        # Edit live machine.json directly (NO machine_override!): enable steam + docker, disable assistant.
        live_cfg = json.loads((self.live_root / 'etc/cybexos/machine.json').read_text())
        live_cfg['features'] = {'assistant': False, 'docker': True, 'steam': True, 'tailscale': False}
        (self.live_root / 'etc/cybexos/machine.json').write_text(json.dumps(live_cfg))

        boot_state = {'id': 'boot-1'}
        active_state = {'id': self.active_id}
        engine = staging.ArchStagingEngine(
            state=state,
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5),
            run=fake_run,
            active_root_fn=lambda: active_state['id'],
            boot_id_fn=lambda: boot_state['id'],
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            health_check_fn=lambda mode: {'ok': True},
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            check_grub_script=False,
            now=lambda: FIXED_NOW.timestamp(),
        )

        # Ordinary local staging WITHOUT machine_override reconciles features + AMD steam GPU pkgs!
        rec = engine.stage_update('local')
        su_script = next(s for s in unshare_scripts if ' -Su ' in s and 'pacman' in s)
        self.assertIn('cybexos-feature-docker', su_script)
        self.assertIn('cybexos-feature-steam', su_script)
        self.assertIn('lib32-mesa', su_script)
        self.assertIn('lib32-vulkan-radeon', su_script)
        self.assertIn('[multilib]', su_script)
        # Removes Cybex-managed cybexos-assistant, NEVER removes unmanaged tailscale or ripgrep!
        rs_scripts = [s for s in unshare_scripts if '-Rs --noconfirm' in s]
        self.assertEqual(len(rs_scripts), 1)
        self.assertIn('cybexos-assistant', rs_scripts[0])
        self.assertNotIn('cybexos-feature-tailscale', rs_scripts[0])
        self.assertNotIn('ripgrep', rs_scripts[0])

        expected_managed = {
            'cybexos-feature-docker',
            'cybexos-feature-steam',
            'lib32-mesa',
            'lib32-vulkan-radeon',
        }
        cand_root = self.roots_dir / rec['snapshotId']
        self.assertEqual(
            arch_machine.read_managed_features(cand_root / arch_machine.MANAGED_FEATURES_REL),
            expected_managed,
        )

        # Apply -> boot -> confirm syncs /var/lib/cybexos/managed-features.json!
        engine.apply_update(rec['id'], rec['reviewToken'])
        boot_state['id'] = 'boot-2'
        active_state['id'] = rec['snapshotId']
        engine.recover()
        engine.confirm_update()
        self.assertEqual(
            arch_machine.read_managed_features(state / 'managed-features.json'),
            expected_managed,
        )

        # Rollback restores /var/lib/cybexos/managed-features.json from previous active root!
        engine.rollback_update(rec['id'])
        boot_state['id'] = 'boot-3'
        active_state['id'] = self.active_id
        engine.recover()
        self.assertEqual(
            arch_machine.read_managed_features(state / 'managed-features.json'),
            {'cybexos-assistant'},
        )

    def test_arch_hold_last_tested_snapshot_url_validation_and_never_used_as_mirror(self):
        canary_dir = self.root / 'last-tested-keys'
        canary_dir.mkdir()
        canary_priv, canary_pub = make_ed25519_keypair(canary_dir)
        hold_keys = {trust.ARCH_CANARY_KEY_ID: canary_pub}
        manifest_bytes = self._signed_manifest(channel='stable', serial=5)
        manifest = trust.verify_arch_manifest(
            manifest_bytes, channel='stable', keys=self.keys, now=FIXED_NOW,
        )
        valid_url = 'https://archive.archlinux.org/repos/2026/04/10/$repo/os/$arch'

        def sign_hold(payload: dict) -> bytes:
            return trust.sign_manifest(payload, trust.ARCH_CANARY_KEY_ID, canary_priv)

        base_hold = {
            'schema': 1,
            'kind': 'arch-hold',
            'channel': 'stable',
            'serial': 5,
            'issuedAt': (FIXED_NOW - timedelta(minutes=30)).strftime('%Y-%m-%dT%H:%M:%SZ'),
            'expiresAt': (FIXED_NOW + timedelta(days=2)).strftime('%Y-%m-%dT%H:%M:%SZ'),
            'hold': True,
            'reason': 'Canary failed.',
            'testedSnapshotUrl': None,
            'lastTestedSnapshotUrl': valid_url,
        }
        verified_held = trust.verify_arch_hold(
            sign_hold(base_hold), channel='stable', keys=hold_keys, now=FIXED_NOW,
        )
        self.assertEqual(verified_held['lastTestedSnapshotUrl'], valid_url)
        merged = trust.merge_arch_hold(manifest, verified_held)
        self.assertTrue(merged['hold'])
        self.assertIsNone(merged['testedSnapshotUrl'])

        # hold=True with bad URL or invalid calendar date fails closed.
        for bad_url in (
            'https://evil.example/repos/2026/04/10/$repo/os/$arch',
            'https://archive.archlinux.org/repos/2026/02/30/$repo/os/$arch',
            'not-a-url',
        ):
            with self.subTest(bad_url=bad_url), self.assertRaises(Failure):
                trust.verify_arch_hold(
                    sign_hold(base_hold | {'lastTestedSnapshotUrl': bad_url}),
                    channel='stable', keys=hold_keys, now=FIXED_NOW,
                )

        # hold=False allows lastTestedSnapshotUrl=None, rejects non-None lastTestedSnapshotUrl.
        clear_ok = base_hold | {
            'hold': False,
            'reason': None,
            'testedSnapshotUrl': valid_url,
            'lastTestedSnapshotUrl': None,
        }
        verified_clear = trust.verify_arch_hold(
            sign_hold(clear_ok), channel='stable', keys=hold_keys, now=FIXED_NOW,
        )
        self.assertEqual(verified_clear['testedSnapshotUrl'], valid_url)
        with self.assertRaises(Failure):
            trust.verify_arch_hold(
                sign_hold(clear_ok | {'lastTestedSnapshotUrl': valid_url}),
                channel='stable', keys=hold_keys, now=FIXED_NOW,
            )

    def test_stage_supersedes_previous_preview_clears_conflicts_and_confirm_rollback_delete_base(self):
        state = self.root / 'state-supersede-base'
        boot_state = {'id': 'boot-1'}
        active_state = {'id': self.active_id}

        def fake_run(*args, **kwargs):
            if args[:3] == ('btrfs', 'subvolume', 'snapshot'):
                src, dst = Path(args[-2]), Path(args[-1])
                shutil.copytree(src, dst, symlinks=True)
                return ''
            if args[:3] == ('btrfs', 'subvolume', 'delete'):
                p = Path(args[-1])
                if p.exists():
                    shutil.rmtree(p)
                return ''
            if args and args[0] == 'unshare' and 'locale -a' in ' '.join(str(a) for a in args):
                return 'C\nPOSIX\nen_US.utf8\n'
            return ''

        engine = staging.ArchStagingEngine(
            state=state,
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5),
            run=fake_run,
            active_root_fn=lambda: active_state['id'],
            boot_id_fn=lambda: boot_state['id'],
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            health_check_fn=lambda mode: {'ok': True},
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            check_grub_script=False,
            now=lambda: FIXED_NOW.timestamp(),
        )

        # Stage preview 1 and simulate a real /etc conflict during apply.
        (self.live_root / 'etc/custom-app.conf').write_text('val=base\n')
        rec1 = engine.stage_update('local')
        (self.live_root / 'etc/custom-app.conf').write_text('val=live\n')
        (self.roots_dir / rec1['snapshotId'] / 'etc/custom-app.conf').write_text('val=cand\n')
        with self.assertRaisesRegex(Failure, 'conflict'):
            engine.apply_update(rec1['id'], rec1['reviewToken'])
        self.assertTrue((state / 'etc-conflicts.json').is_file())
        self.assertTrue((state / 'etc-conflicts').is_dir())
        self.assertEqual(len(engine.update_status()['etcConflicts']), 1)

        # Staging preview 2 supersedes preview 1 and clears stale etc-conflicts immediately!
        rec2 = engine.stage_update('local')
        dep1 = json.loads((state / 'transactions' / rec1['id'] / 'deployment.json').read_text())
        self.assertEqual(dep1.get('outcome'), 'superseded')
        self.assertIsInstance(dep1.get('endedAt'), int)
        out1 = json.loads((state / 'transactions' / rec1['id'] / 'outcome.json').read_text())
        self.assertEqual(out1.get('outcome'), 'superseded')
        self.assertFalse((state / 'etc-conflicts.json').exists())
        self.assertFalse((state / 'etc-conflicts').exists())
        self.assertEqual(engine.update_status()['etcConflicts'], [])

        # Discard also clears any etc-conflicts.json / etc-conflicts/.
        (self.live_root / 'etc/custom-app.conf').write_text('val=live2\n')
        (self.roots_dir / rec2['snapshotId'] / 'etc/custom-app.conf').write_text('val=cand2\n')
        with self.assertRaisesRegex(Failure, 'conflict'):
            engine.apply_update(rec2['id'], rec2['reviewToken'])
        self.assertTrue((state / 'etc-conflicts.json').is_file())
        engine.discard_update(rec2['id'])
        self.assertFalse((state / 'etc-conflicts.json').exists())
        self.assertFalse((state / 'etc-conflicts').exists())
        self.assertEqual(engine.update_status()['etcConflicts'], [])

        # Confirm deletes <tx>-base while preserving <tx>!
        rec3 = engine.stage_update('local')
        base3 = self.roots_dir / rec3['baseSnapshotId']
        self.assertTrue(base3.is_dir())
        engine.apply_update(rec3['id'], rec3['reviewToken'])
        boot_state['id'] = 'boot-2'
        active_state['id'] = rec3['snapshotId']
        engine.recover()
        engine.confirm_update()
        self.assertFalse(base3.exists())
        self.assertTrue((self.roots_dir / rec3['snapshotId']).is_dir())

        # Confirmed fallback rollback in recover() deletes <tx>-base and restores managed-features.json
        # even when the previous root has no /etc/cybexos/managed-features.json (derived fallback)!
        prev_root = self.roots_dir / rec3['snapshotId']
        (prev_root / arch_machine.MANAGED_FEATURES_REL).unlink(missing_ok=True)
        (self.live_root / arch_machine.MANAGED_FEATURES_REL).unlink(missing_ok=True)
        rec4 = engine.stage_update('local')
        base4 = self.roots_dir / rec4['baseSnapshotId']
        self.assertTrue(base4.is_dir())
        engine.apply_update(rec4['id'], rec4['reviewToken'])
        # Pretend state's managed-features.json was mutated to a different set before reboot.
        arch_machine.write_managed_features(['cybexos-feature-docker'], state / 'managed-features.json')
        # Trial boot failed and GRUB fell back to rec3['snapshotId'].
        boot_state['id'] = 'boot-3'
        active_state['id'] = rec3['snapshotId']
        engine.recover()
        self.assertFalse(base4.exists())
        # Derived fallback from prev_root's machine.json + installed DB restores assistant + AMD GPU pkgs!
        restored = arch_machine.read_managed_features(state / 'managed-features.json')
        self.assertEqual(restored, {'cybexos-assistant', 'linux-firmware-amdgpu', 'vulkan-radeon'})

    def test_apply_rejects_package_and_dkms_affecting_machine_drift_fail_closed(self):
        state = self.root / 'state-pkg-drift'

        def fake_run(*args, **kwargs):
            if args[:3] == ('btrfs', 'subvolume', 'snapshot'):
                shutil.copytree(Path(args[-2]), Path(args[-1]), symlinks=True)
                return ''
            return ''

        engine = staging.ArchStagingEngine(
            state=state,
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5),
            run=fake_run,
            active_root_fn=lambda: self.active_id,
            boot_id_fn=lambda: 'boot-1',
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            health_check_fn=lambda mode: {'ok': True},
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            check_grub_script=False,
            now=lambda: FIXED_NOW.timestamp(),
        )

        orig_machine = json.loads((self.live_root / 'etc/cybexos/machine.json').read_text())

        # Each package- or DKMS-affecting mutation after staging must fail closed & mark status 'stale'!
        drift_cases = [
            ('docker', lambda cfg: cfg['features'].__setitem__('docker', True)),
            ('tailscale', lambda cfg: cfg['features'].__setitem__('tailscale', True)),
            ('steam', lambda cfg: cfg['features'].__setitem__('steam', True)),
            ('nvidia', lambda cfg: cfg['hardware'].__setitem__('nvidia', True)),
            ('profile', lambda cfg: cfg['hardware'].__setitem__('profile', 'framework-13-amd-7040')),
            ('xpsCamera', lambda cfg: cfg['hardware'].setdefault('xps', {}).__setitem__('camera', True)),
        ]
        for label, mutate in drift_cases:
            with self.subTest(drift=label):
                (self.live_root / 'etc/cybexos/machine.json').write_text(json.dumps(orig_machine))
                rec = engine.stage_update('local')
                self.assertEqual(
                    rec['desiredFeaturePackages'],
                    ['cybexos-assistant', 'linux-firmware-amdgpu', 'vulkan-radeon'],
                )
                self.assertIsInstance(rec['packageAffectingHardware'], dict)
                cand_machine_path = self.roots_dir / rec['snapshotId'] / 'etc/cybexos/machine.json'
                cand_before = cand_machine_path.read_bytes()

                edited = json.loads(json.dumps(orig_machine))
                mutate(edited)
                (self.live_root / 'etc/cybexos/machine.json').write_text(json.dumps(edited))

                with self.assertRaisesRegex(Failure, 'machine\\.json|Stage again'):
                    engine.apply_update(rec['id'], rec['reviewToken'])
                st = engine.update_status()
                self.assertEqual(st['state'], 'stale')
                self.assertIsNone(st['reviewToken'])
                # Candidate machine.json was NOT overwritten before failing closed!
                self.assertEqual(cand_machine_path.read_bytes(), cand_before)

        # Non-package-affecting edit (hostname/timezone) after staging is STILL allowed at apply time!
        (self.live_root / 'etc/cybexos/machine.json').write_text(json.dumps(orig_machine))
        rec_ok = engine.stage_update('local')
        harmless = json.loads(json.dumps(orig_machine))
        harmless['hostname'] = 'renamed-host'
        harmless['timezone'] = 'Europe/Amsterdam'
        (self.live_root / 'etc/cybexos/machine.json').write_text(json.dumps(harmless))
        applied = engine.apply_update(rec_ok['id'], rec_ok['reviewToken'])
        self.assertEqual(applied['state'], 'awaiting-boot')
        self.assertEqual(
            (self.roots_dir / rec_ok['snapshotId'] / 'etc/hostname').read_text().strip(),
            'renamed-host',
        )

    def test_pending_validation_before_grub_mutation_and_corrupt_preservation(self):
        state = self.root / 'state-pending-valid'
        state.mkdir(parents=True)
        (self.efi / 'EFI/CybexOS').mkdir(parents=True, exist_ok=True)
        arch_boot.install_snapshot_blobs(
            self.efi,
            self.live_root,
            self.active_id,
            cybexos_version='2.0.0',
            kernel_version='6.13.5-arch1-1',
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            created_at=int(FIXED_NOW.timestamp()),
        )
        arch_boot.restore_default(
            self.efi, self.active_id,
            journal_path=state / 'arch-boot-journal.json',
            lock_path=state / 'boot.lock',
        )
        grubenv_path = self.efi / arch_boot.GRUBENV_REL
        grubenv_before = grubenv_path.read_bytes()

        engine = staging.ArchStagingEngine(
            state=state,
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5),
            run=lambda *a, **kw: '',
            active_root_fn=lambda: self.active_id,
            boot_id_fn=lambda: 'boot-2',
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            health_check_fn=lambda mode: {'ok': True},
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            check_grub_script=False,
            now=lambda: FIXED_NOW.timestamp(),
        )

        # Invalid pending.json (missing previousSnapshotId / bad id) blocks confirm_update BEFORE mutating GRUB!
        bad_pending = {'schema': 1, 'id': 'not-32-hex', 'snapshotId': self.active_id, 'phase': 'boot'}
        (state / 'pending.json').write_text(json.dumps(bad_pending))
        with self.assertRaisesRegex(Failure, 'invalid|corrupt'):
            engine.confirm_update()
        self.assertEqual(grubenv_path.read_bytes(), grubenv_before)
        self.assertTrue((state / 'pending.json').is_file())

        # Corrupt raw JSON in recover() preserves original raw bytes in pending.json.corrupt,
        # never mutates GRUB, locks pending.json, and provides clear manual recovery guidance!
        raw_corrupt = b'{corrupt-pending-bytes\n'
        (state / 'pending.json').write_bytes(raw_corrupt)
        res1 = engine.recover()
        self.assertEqual(res1['state'], 'recovery-failed')
        self.assertEqual(grubenv_path.read_bytes(), grubenv_before)
        self.assertEqual((state / 'pending.json.corrupt').read_bytes(), raw_corrupt)
        locked_pending = json.loads((state / 'pending.json').read_text())
        self.assertEqual(locked_pending['state'], 'recovery-failed')
        self.assertEqual(locked_pending['guard'], 'locked')
        self.assertIn('grubenv', res1['recovery'])
        self.assertIn('pending.json.corrupt', res1['recovery'])

        # Second recover() run must NOT overwrite pending.json.corrupt!
        res2 = engine.recover()
        self.assertEqual(res2['state'], 'recovery-failed')
        self.assertEqual((state / 'pending.json.corrupt').read_bytes(), raw_corrupt)

        # Structurally invalid pending.json (bad previousSnapshotId) in recover() also refuses GRUB mutation!
        (state / 'pending.json.corrupt').unlink()
        invalid_struct = json.dumps({
            'schema': 1,
            'id': 'a' * 32,
            'snapshotId': 'b' * 32,
            'previousSnapshotId': '../escape',
            'phase': 'rollback',
            'bootId': 'boot-1',
        }).encode('utf-8')
        (state / 'pending.json').write_bytes(invalid_struct)
        res3 = engine.recover()
        self.assertEqual(res3['state'], 'recovery-failed')
        self.assertEqual(grubenv_path.read_bytes(), grubenv_before)
        self.assertEqual((state / 'pending.json.corrupt').read_bytes(), invalid_struct)

    def test_normalize_locale_preserves_modifier_and_take_new_locale_gen_reenables_locale(self):
        self.assertEqual(staging._normalize_locale('sr_RS.UTF-8@latin'), 'sr_rs.utf8@latin')
        self.assertEqual(staging._normalize_locale('sr_RS.utf8@latin'), 'sr_rs.utf8@latin')
        self.assertEqual(staging._normalize_locale('ca_ES.UTF-8@valencia'), 'ca_es.utf8@valencia')
        self.assertNotEqual(staging._normalize_locale('sr_RS.UTF-8@latin'), staging._normalize_locale('sr_RS.UTF-8'))

        # Applying with --etc-conflict take-new when /etc/locale.gen conflicted re-enables the
        # configured @modifier locale and runs locale-gen inside the candidate!
        state = self.root / 'state-locale-modifier'
        locale_gen_calls: list[str] = []

        def fake_run(*args, **kwargs):
            if args[:3] == ('btrfs', 'subvolume', 'snapshot'):
                shutil.copytree(Path(args[-2]), Path(args[-1]), symlinks=True)
                return ''
            if args and args[0] == 'unshare':
                script = ' '.join(str(a) for a in args)
                if 'locale-gen' in script:
                    locale_gen_calls.append(script)
                if 'locale -a' in script:
                    return 'C\nPOSIX\nen_US.utf8\nsr_RS.utf8@latin\n'
            return ''

        live_cfg = json.loads((self.live_root / 'etc/cybexos/machine.json').read_text())
        live_cfg['locale'] = 'sr_RS.UTF-8@latin'
        (self.live_root / 'etc/cybexos/machine.json').write_text(json.dumps(live_cfg))
        (self.live_root / 'etc/locale.gen').write_text('#en_US.UTF-8 UTF-8\n#sr_RS.UTF-8@latin UTF-8\n')

        engine = staging.ArchStagingEngine(
            state=state,
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5),
            run=fake_run,
            active_root_fn=lambda: self.active_id,
            boot_id_fn=lambda: 'boot-1',
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            health_check_fn=lambda mode: {'ok': True},
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            check_grub_script=False,
            now=lambda: FIXED_NOW.timestamp(),
        )
        rec = engine.stage_update('local')
        # Create a 3-way conflict on /etc/locale.gen where candidate has everything commented out!
        (self.live_root / 'etc/locale.gen').write_text('en_US.UTF-8 UTF-8\nsr_RS.UTF-8@latin UTF-8\n# custom\n')
        (self.roots_dir / rec['snapshotId'] / 'etc/locale.gen').write_text('# upstream reset\n#sr_RS.UTF-8@latin UTF-8\n')
        engine.apply_update(rec['id'], rec['reviewToken'], conflict_resolution='take-new')
        cand_locale_gen = (self.roots_dir / rec['snapshotId'] / 'etc/locale.gen').read_text().splitlines()
        self.assertIn('sr_RS.UTF-8@latin UTF-8', cand_locale_gen)
        self.assertIn('en_US.UTF-8 UTF-8', cand_locale_gen)
        self.assertTrue(locale_gen_calls)

    def test_nvidia_transitions_and_dependency_guarded_feature_removal(self):
        # 1. Direct unit tests for _filter_removable_packages: versioned deps, providers, fixed-point!
        dep_root = self.root / 'dep-filter-root'
        write_pacman_pkg(
            dep_root, 'linux-firmware', '20250211-1',
            depends=('linux-firmware-nvidia>=20250211', 'linux-firmware-amdgpu'),
        )
        write_pacman_pkg(dep_root, 'linux-firmware-nvidia', '20250211-1')
        write_pacman_pkg(dep_root, 'linux-firmware-amdgpu', '20250211-1')
        write_pacman_pkg(
            dep_root, 'cybexos-hardware-nvidia-open', '1.0-1',
            depends=('linux-firmware-nvidia',),
        )
        write_pacman_pkg(dep_root, 'vulkan-app', '1.0-1', depends=('vulkan-driver',))
        write_pacman_pkg(dep_root, 'vulkan-radeon', '24.3.4-1', provides=('vulkan-driver',))
        write_pacman_pkg(dep_root, 'vulkan-intel', '24.3.4-1', provides=('vulkan-driver',))
        write_pacman_pkg(dep_root, 'chain-mid', '1.0-1', depends=('chain-leaf',))
        write_pacman_pkg(dep_root, 'chain-leaf', '1.0-1')
        write_pacman_pkg(dep_root, 'chain-top', '1.0-1', depends=('chain-mid',))

        safe, kept = staging._filter_removable_packages(
            dep_root,
            [
                'cybexos-hardware-nvidia-open',
                'linux-firmware-nvidia',
                'vulkan-radeon',
                'chain-mid',
                'chain-leaf',
                'already-gone',
            ],
        )
        # cybexos-hardware-nvidia-open has no dependents -> safe to remove.
        # vulkan-radeon provides vulkan-driver, but remaining vulkan-intel satisfies it -> safe!
        # linux-firmware-nvidia is required by linux-firmware>=20250211 -> kept!
        # chain-mid is required by chain-top, and transitively requires chain-leaf -> both kept!
        self.assertEqual(safe, ['cybexos-hardware-nvidia-open', 'vulkan-radeon'])
        self.assertEqual(set(kept), {'linux-firmware-nvidia', 'chain-mid', 'chain-leaf'})

        # Removing sole remaining provider of vulkan-driver is refused (kept)!
        shutil.rmtree(dep_root / 'usr/lib/sysimage/pacman/local/vulkan-intel-24.3.4-1')
        safe2, kept2 = staging._filter_removable_packages(dep_root, ['vulkan-radeon'])
        self.assertEqual(safe2, [])
        self.assertEqual(kept2, ['vulkan-radeon'])

        # 2. Full staging transitions: withoutDriver -> nvidia-open AND nvidia-open -> withoutDriver
        #    AND GPU vendor switch (nvidia -> amd) with realistic linux-firmware + nvidia-open deps!
        nv_roots = self.root / 'btrfs-nvidia-trans/@roots'
        nv_live = nv_roots / 'rootnv1'
        self._populate_root(nv_live, build_id='a1b2c3d4e5f60718293a4b5c6d7e8f90')
        write_pacman_pkg(
            nv_live, 'linux-firmware', '20250211-1',
            depends=('linux-firmware-nvidia>=20250211', 'linux-firmware-amdgpu'),
        )
        write_pacman_pkg(nv_live, 'linux-firmware-nvidia', '20250211-1')
        cfg_nv_off = json.loads((nv_live / 'etc/cybexos/machine.json').read_text())
        cfg_nv_off['hardware'] = {
            'profile': None, 'nvidia': False, 'nvidiaOpen': True, 'gpuVendors': ['nvidia'],
        }
        (nv_live / 'etc/cybexos/machine.json').write_text(json.dumps(cfg_nv_off))
        state_nv = self.root / 'state-nvidia-trans'
        arch_machine.write_managed_features(
            ['cybexos-assistant', 'linux-firmware-nvidia'], state_nv / 'managed-features.json',
        )
        arch_machine.write_managed_features(
            ['cybexos-assistant', 'linux-firmware-nvidia'],
            nv_live / arch_machine.MANAGED_FEATURES_REL,
        )

        unshare_scripts: list[str] = []

        def fake_run(*args, **kwargs):
            if args[:3] == ('btrfs', 'subvolume', 'snapshot'):
                shutil.copytree(Path(args[-2]), Path(args[-1]), symlinks=True)
                return ''
            if args[:3] == ('btrfs', 'subvolume', 'delete'):
                p = Path(args[-1])
                if p.exists():
                    shutil.rmtree(p)
                return ''
            if args and args[0] == 'unshare':
                script = args[-1]
                unshare_scripts.append(script)
                for cand in nv_roots.iterdir():
                    if cand.name != active_holder['id'] and not cand.name.endswith('-base'):
                        if ' -Su ' in script and 'cybexos-hardware-nvidia-open' in script:
                            write_pacman_pkg(
                                cand, 'cybexos-hardware-nvidia-open', '1.0.71-1',
                                depends=('linux-firmware-nvidia',),
                            )
                        if '-Rs --noconfirm' in script:
                            # Enforce realistic pacman dependency check on -Rs targets!
                            db = arch_software.read_local_db(cand)
                            marker = '-Rs --noconfirm '
                            targets = script.split(marker, 1)[1].splitlines()[0].split()
                            remaining = set(db) - set(targets)
                            for rem_pkg in remaining:
                                for dep in db[rem_pkg]['depends']:
                                    if dep in targets:
                                        raise CommandFailure(
                                            'pacman', 1,
                                            f'breaking dependency {dep} required by {rem_pkg}',
                                        )
                            for t in targets:
                                for d in (cand / 'usr/lib/sysimage/pacman/local').glob(f'{t}-*'):
                                    shutil.rmtree(d)
            return ''

        active_holder = {'id': 'rootnv1'}
        boot_holder = {'id': 'boot-1'}
        engine = staging.ArchStagingEngine(
            state=state_nv,
            roots_dir=nv_roots,
            live_root=nv_live,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5),
            run=fake_run,
            active_root_fn=lambda: active_holder['id'],
            boot_id_fn=lambda: boot_holder['id'],
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            health_check_fn=lambda mode: {'ok': True},
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            check_grub_script=False,
            now=lambda: FIXED_NOW.timestamp(),
        )

        # (a) withoutDriver -> nvidia-open: installs cybexos-hardware-nvidia-open, NEVER removes firmware!
        cfg_nv_on = json.loads(json.dumps(cfg_nv_off))
        cfg_nv_on['hardware']['nvidia'] = True
        rec_on = engine.stage_update('local', machine_override=cfg_nv_on)
        self.assertTrue(any('cybexos-hardware-nvidia-open' in s and ' -Su ' in s for s in unshare_scripts))
        self.assertFalse(any('-Rs --noconfirm' in s for s in unshare_scripts))
        cand_on = nv_roots / rec_on['snapshotId']
        self.assertEqual(
            arch_machine.read_managed_features(cand_on / arch_machine.MANAGED_FEATURES_REL),
            {'cybexos-assistant', 'cybexos-hardware-nvidia-open', 'linux-firmware-nvidia'},
        )
        engine.apply_update(rec_on['id'], rec_on['reviewToken'])
        boot_holder['id'] = 'boot-2'
        active_holder['id'] = rec_on['snapshotId']
        engine.live_root = cand_on
        engine.recover()
        engine.confirm_update()

        # (b) nvidia-open -> withoutDriver: removes ONLY cybexos-hardware-nvidia-open, keeps firmware!
        unshare_scripts.clear()
        rec_off = engine.stage_update('local', machine_override=cfg_nv_off)
        rs_cmds = [s for s in unshare_scripts if '-Rs --noconfirm' in s]
        self.assertEqual(len(rs_cmds), 1)
        self.assertIn('cybexos-hardware-nvidia-open', rs_cmds[0])
        self.assertNotIn('linux-firmware-nvidia', rs_cmds[0])
        cand_off = nv_roots / rec_off['snapshotId']
        self.assertEqual(
            arch_machine.read_managed_features(cand_off / arch_machine.MANAGED_FEATURES_REL),
            {'cybexos-assistant', 'linux-firmware-nvidia'},
        )
        engine.discard_update(rec_off['id'])

        # (c) Switching GPU vendor completely away from NVIDIA (['nvidia'] -> ['amd'], nvidia=False)
        #     schedules BOTH cybexos-hardware-nvidia-open and linux-firmware-nvidia for removal,
        #     but linux-firmware still depends on linux-firmware-nvidia -> staging skips removing
        #     linux-firmware-nvidia, succeeds cleanly, and drops it from managed-features.json!
        unshare_scripts.clear()
        cfg_amd_only = json.loads(json.dumps(cfg_nv_off))
        cfg_amd_only['hardware'] = {
            'profile': None, 'nvidia': False, 'nvidiaOpen': True, 'gpuVendors': ['amd'],
        }
        rec_amd = engine.stage_update('local', machine_override=cfg_amd_only)
        rs_amd = [s for s in unshare_scripts if '-Rs --noconfirm' in s]
        self.assertEqual(len(rs_amd), 1)
        self.assertIn('cybexos-hardware-nvidia-open', rs_amd[0])
        self.assertNotIn('linux-firmware-nvidia', rs_amd[0])
        cand_amd = nv_roots / rec_amd['snapshotId']
        self.assertNotIn(
            'linux-firmware-nvidia',
            arch_machine.read_managed_features(cand_amd / arch_machine.MANAGED_FEATURES_REL),
        )

    def test_recover_validates_pending_before_boot_journal_and_timestamped_corrupt_files(self):
        state = self.root / 'state-recover-journal-order'
        state.mkdir(parents=True)
        efi_dir = self.root / 'efi-recover-journal-order'
        efi_dir.mkdir(parents=True)
        other_snap = 'b' * 32
        shutil.copytree(self.live_root, self.roots_dir / other_snap, symlinks=True)
        for snap_id, ts_off in ((self.active_id, 0), (other_snap, 10)):
            arch_boot.install_snapshot_blobs(
                efi_dir,
                self.roots_dir / snap_id,
                snap_id,
                cybexos_version='2.0.0',
                kernel_version='6.13.5-arch1-1',
                root_uuid='root-uuid-1234',
                luks_uuid='luks-uuid-5678',
                created_at=int(FIXED_NOW.timestamp()) + ts_off,
            )
        arch_boot.restore_default(
            efi_dir, self.active_id,
            journal_path=state / 'arch-boot-journal.json',
            lock_path=state / 'boot.lock',
        )
        grubenv_path = efi_dir / arch_boot.GRUBENV_REL
        grubenv_before = grubenv_path.read_bytes()

        # Plant an interrupted 'committing' boot journal that WOULD commit other_snap into GRUB
        # if recover_boot_journal ran before pending.json validation!
        journal_path = state / 'arch-boot-journal.json'
        atomic(journal_path, {
            'schema': 1,
            'phase': 'committing',
            'candidate': other_snap,
            'at': int(FIXED_NOW.timestamp()),
        })

        clock = {'t': int(FIXED_NOW.timestamp())}
        engine = staging.ArchStagingEngine(
            state=state,
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=efi_dir,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5),
            run=lambda *a, **kw: '',
            active_root_fn=lambda: self.active_id,
            boot_id_fn=lambda: 'boot-2',
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            health_check_fn=lambda mode: {'ok': True},
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            check_grub_script=False,
            now=lambda: clock['t'],
        )

        # 1. Corrupt pending.json + committing boot journal -> recover_boot_journal MUST NOT run!
        raw1 = b'{first-corrupt-pending\n'
        (state / 'pending.json').write_bytes(raw1)
        with patch.object(arch_boot, 'recover_boot_journal') as mock_recover_journal:
            res1 = engine.recover()
        mock_recover_journal.assert_not_called()
        self.assertEqual(res1['state'], 'recovery-failed')
        self.assertEqual(grubenv_path.read_bytes(), grubenv_before)
        self.assertTrue(journal_path.is_file())
        corrupt1 = state / f'pending.json.corrupt.{clock["t"]}'
        self.assertTrue(corrupt1.is_file())
        self.assertEqual(corrupt1.read_bytes(), raw1)
        self.assertEqual((state / 'pending.json.corrupt').read_bytes(), raw1)
        self.assertIn(str(corrupt1), res1['recovery'])

        # 2. Second corrupt incident at a later timestamp preserves a distinct .corrupt.<ts2>
        #    WITHOUT clobbering either the first timestamped file or pending.json.corrupt!
        clock['t'] += 42
        raw2 = b'{second-corrupt-pending\n'
        (state / 'pending.json').write_bytes(raw2)
        with patch.object(arch_boot, 'recover_boot_journal') as mock_recover_journal2:
            res2 = engine.recover()
        mock_recover_journal2.assert_not_called()
        self.assertEqual(res2['state'], 'recovery-failed')
        corrupt2 = state / f'pending.json.corrupt.{clock["t"]}'
        self.assertTrue(corrupt2.is_file())
        self.assertEqual(corrupt2.read_bytes(), raw2)
        self.assertEqual(corrupt1.read_bytes(), raw1)
        self.assertEqual((state / 'pending.json.corrupt').read_bytes(), raw1)
        self.assertIn(str(corrupt2), res2['recovery'])

        # 3. Third corrupt incident within the exact SAME second uses a unique suffix (.1)
        #    and still never clobbers corrupt2!
        raw3 = b'{same-second-corrupt-pending\n'
        (state / 'pending.json').write_bytes(raw3)
        res3 = engine.recover()
        self.assertEqual(res3['state'], 'recovery-failed')
        corrupt3 = state / f'pending.json.corrupt.{clock["t"]}.1'
        self.assertTrue(corrupt3.is_file())
        self.assertEqual(corrupt3.read_bytes(), raw3)
        self.assertEqual(corrupt2.read_bytes(), raw2)

        # 4. If user quarantines pending.json first while leaving arch-boot-journal.json
        #    behind in recovery-failed, recover() MUST NOT replay the boot journal!
        ts = clock['t'] + 100
        os.replace(state / 'pending.json', state / f'pending.json.lock-stub.{ts}')
        with patch.object(arch_boot, 'recover_boot_journal') as mock_no_replay:
            res_still_journal = engine.recover()
        mock_no_replay.assert_not_called()
        self.assertEqual(res_still_journal['state'], 'recovery-failed')
        self.assertTrue(journal_path.is_file())
        self.assertEqual(grubenv_path.read_bytes(), grubenv_before)

        # Once BOTH pending.json AND arch-boot-journal.json are quarantined, recover()
        # verifies grubenv matches active_id, transitions to idle and clears bootArmed!
        os.replace(journal_path, state / f'arch-boot-journal.json.manual.{ts}')
        res_after_manual = engine.recover()
        self.assertEqual(grubenv_path.read_bytes(), grubenv_before)
        self.assertEqual(res_after_manual['state'], 'idle')
        self.assertFalse(engine.update_status().get('bootArmed'))
        self.assertFalse((state / 'pending.json').exists())

        # 5. Unreadable pending.json (OSError on read_bytes) hard-links original to .corrupt.<ts>
        #    before atomically replacing pending.json (zero lockless window!), and if os.link
        #    fails leaves pending.json completely untouched!
        orig_read_bytes = Path.read_bytes

        def _deny_pending_read(path_self):
            if path_self == state / 'pending.json':
                raise PermissionError('EACCES')
            return orig_read_bytes(path_self)

        clock['t'] += 200
        unreadable_bytes = b'{"secret":"unreadable-evidence"}'
        (state / 'pending.json').write_bytes(unreadable_bytes)
        with patch.object(Path, 'read_bytes', autospec=True, side_effect=_deny_pending_read):
            res_unreadable = engine.recover()
        self.assertEqual(res_unreadable['state'], 'recovery-failed')
        preserved_unreadable = state / f'pending.json.corrupt.{clock["t"]}'
        self.assertTrue(preserved_unreadable.is_file())
        self.assertEqual(preserved_unreadable.read_bytes(), unreadable_bytes)
        # Subsequent boot preserves the detailed guidance including the journal instruction.
        res_second_boot = engine.recover()
        self.assertEqual(res_second_boot['state'], 'recovery-failed')
        self.assertIn(str(preserved_unreadable), res_second_boot['recovery'])
        self.assertIn('arch-boot-journal.json', res_second_boot['recovery'])

        clock['t'] += 10
        (state / 'pending.json').write_bytes(unreadable_bytes)
        with (patch.object(Path, 'read_bytes', autospec=True, side_effect=_deny_pending_read),
              patch.object(staging.os, 'link', side_effect=OSError('EROFS'))):
            res_rofs = engine.recover()
        self.assertEqual(res_rofs['state'], 'recovery-failed')
        self.assertEqual((state / 'pending.json').read_bytes(), unreadable_bytes)

    def test_confirm_rollback_and_locked_awaiting_boot_messages_and_rollback_id_validation(self):
        state = self.root / 'state-confirm-rollback-valid'
        state.mkdir(parents=True)
        efi_dir = self.root / 'efi-confirm-rollback-valid'
        efi_dir.mkdir(parents=True)
        arch_boot.install_snapshot_blobs(
            efi_dir,
            self.live_root,
            self.active_id,
            cybexos_version='2.0.0',
            kernel_version='6.13.5-arch1-1',
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            created_at=int(FIXED_NOW.timestamp()),
        )
        arch_boot.restore_default(
            efi_dir, self.active_id,
            journal_path=state / 'arch-boot-journal.json',
            lock_path=state / 'boot.lock',
        )
        grubenv_before = (efi_dir / arch_boot.GRUBENV_REL).read_bytes()

        engine = staging.ArchStagingEngine(
            state=state,
            roots_dir=self.roots_dir,
            live_root=self.live_root,
            efi_dir=efi_dir,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5),
            run=lambda *a, **kw: '',
            active_root_fn=lambda: self.active_id,
            boot_id_fn=lambda: 'boot-2',
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            health_check_fn=lambda mode: {'ok': True},
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            check_grub_script=False,
            now=lambda: FIXED_NOW.timestamp(),
        )

        # 1. Valid 'rollback' pending record reports 'No running trial deployment to confirm.'!
        valid_rollback_pending = {
            'schema': 1,
            'id': 'a' * 32,
            'snapshotId': 'b' * 32,
            'previousSnapshotId': self.active_id,
            'targetSnapshotId': self.active_id,
            'phase': 'rollback',
            'state': 'awaiting-boot',
            'bootId': 'boot-1',
        }
        atomic(state / 'pending.json', valid_rollback_pending)
        with self.assertRaisesRegex(Failure, r'^No running trial deployment to confirm\.$'):
            engine.confirm_update()

        # 2. Locked 'awaiting-boot' pending record (from failed arm) also reports clean message!
        locked_awaiting = {
            'schema': 1,
            'id': 'a' * 32,
            'snapshotId': 'b' * 32,
            'previousSnapshotId': self.active_id,
            'phase': 'awaiting-boot',
            'state': 'recovery-failed',
            'guard': 'locked',
            'bootId': 'boot-1',
        }
        atomic(state / 'pending.json', locked_awaiting)
        with self.assertRaisesRegex(Failure, r'^No running trial deployment to confirm\.$'):
            engine.confirm_update()

        # 3. _rollback_locked rejects invalid target_id (e.g. path traversal) BEFORE touching
        #    reconcile_accounts_on_rollback or GRUB!
        bad_target_pending = {
            'schema': 1,
            'id': 'a' * 32,
            'snapshotId': 'b' * 32,
            'previousSnapshotId': '../escape',
            'phase': 'boot',
            'bootId': 'boot-1',
        }
        atomic(state / 'pending.json', bad_target_pending)
        with patch.object(arch_etc_merge, 'reconcile_accounts_on_rollback') as mock_reconcile, \
                patch.object(arch_boot, 'restore_default') as mock_restore:
            with self.assertRaisesRegex(Failure, 'Invalid root snapshot identifier'):
                engine.rollback_update()
        mock_reconcile.assert_not_called()
        mock_restore.assert_not_called()
        self.assertEqual((efi_dir / arch_boot.GRUBENV_REL).read_bytes(), grubenv_before)

        # 4. _rollback_locked rejects malformed record['id'] BEFORE touching accounts or GRUB!
        bad_id_pending = {
            'schema': 1,
            'id': 'not-a-valid-32-hex-tx',
            'snapshotId': 'b' * 32,
            'previousSnapshotId': self.active_id,
            'phase': 'boot',
            'bootId': 'boot-1',
        }
        atomic(state / 'pending.json', bad_id_pending)
        with patch.object(arch_etc_merge, 'reconcile_accounts_on_rollback') as mock_reconcile2, \
                patch.object(arch_boot, 'restore_default') as mock_restore2:
            with self.assertRaisesRegex(Failure, 'Invalid deployment identifier'):
                engine.rollback_update()
        mock_reconcile2.assert_not_called()
        mock_restore2.assert_not_called()
        self.assertEqual((efi_dir / arch_boot.GRUBENV_REL).read_bytes(), grubenv_before)

    def test_failed_apply_concludes_for_maintenance_and_discard_cleans_efi_manifest_and_grub(self):
        state = self.root / 'state-failed-apply-cleanup'
        efi_dir = self.root / 'efi-failed-apply-cleanup'
        efi_dir.mkdir(parents=True)
        roots = self.root / 'btrfs-failed-apply/@roots'
        live = roots / self.active_id
        self._populate_root(live, build_id='a1b2c3d4e5f60718293a4b5c6d7e8f90')

        def fake_run(*args, **kwargs):
            if args[:3] == ('btrfs', 'subvolume', 'snapshot'):
                shutil.copytree(Path(args[-2]), Path(args[-1]), symlinks=True)
                return ''
            if args[:3] == ('btrfs', 'subvolume', 'delete'):
                p = Path(args[-1])
                if p.exists():
                    shutil.rmtree(p)
                return ''
            return ''

        clock = {'t': int(FIXED_NOW.timestamp())}
        engine = staging.ArchStagingEngine(
            state=state,
            roots_dir=roots,
            live_root=live,
            efi_dir=efi_dir,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5),
            run=fake_run,
            active_root_fn=lambda: self.active_id,
            boot_id_fn=lambda: 'boot-1',
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            health_check_fn=lambda mode: {'ok': True},
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            check_grub_script=False,
            now=lambda: clock['t'],
        )

        # 1. Pre-arm failed apply (generate_grub_cfg fails after install_snapshot_blobs):
        #    - writes outcome.json ('failed')
        #    - cleans up candidate EFI manifest immediately
        #    - when user stages a new update WITHOUT discarding, maintenance reclaims both
        #      @roots/<tx> and @roots/<tx>-base once ABANDONED passes!
        rec1 = engine.stage_update('local')
        snap1 = rec1['snapshotId']
        with patch.object(arch_boot, 'generate_grub_cfg', side_effect=Failure('grub syntax fail')):
            with self.assertRaisesRegex(Failure, 'grub syntax fail'):
                engine.apply_update(rec1['id'], rec1['reviewToken'])
        out1 = json.loads((state / 'transactions' / rec1['id'] / 'outcome.json').read_text())
        self.assertEqual(out1['outcome'], 'failed')
        self.assertFalse((efi_dir / arch_boot.SNAPSHOTS_SUBDIR / f'{snap1}.json').exists())

        # User stages a second preview WITHOUT discarding rec1, and fails arm_trial (restored_clean=True):
        #    - writes outcome.json ('failed') too!
        rec2 = engine.stage_update('local')
        snap2 = rec2['snapshotId']
        with patch.object(arch_boot, 'arm_trial', side_effect=Failure('arm write failed')):
            with self.assertRaisesRegex(Failure, 'arm write failed'):
                engine.apply_update(rec2['id'], rec2['reviewToken'])
        out2 = json.loads((state / 'transactions' / rec2['id'] / 'outcome.json').read_text())
        self.assertEqual(out2['outcome'], 'failed')
        self.assertFalse((efi_dir / arch_boot.SNAPSHOTS_SUBDIR / f'{snap2}.json').exists())
        self.assertNotIn(snap2, (efi_dir / arch_boot.GRUB_CFG_REL).read_text())

        # Stage a 3rd preview so neither rec1 nor rec2 is live_tx, advance past ABANDONED (3d),
        # and verify ArchMaintenance reclaims rec1 and rec2 + their -base snapshots!
        rec3 = engine.stage_update('local')
        clock['t'] += 4 * 86400
        maint = arch_maintenance.ArchMaintenance(
            state=state, roots_dir=roots, live_root=live, efi_dir=efi_dir,
            run=fake_run, active_root_fn=lambda: self.active_id, now=lambda: clock['t'],
            check_grub_script=False,
        )
        preview = maint.preview()
        for failed_id in (rec1['id'], rec2['id']):
            self.assertIn(failed_id, preview['candidates'])
            self.assertIn(failed_id, preview['snapshots'])
            self.assertIn(f'{failed_id}-base', preview['snapshots'])
        cleaned = maint.clean(preview['id'], preview['token'])
        self.assertEqual(cleaned['state'], 'done')
        for failed_id in (rec1['id'], rec2['id']):
            self.assertFalse((roots / failed_id).exists())
            self.assertFalse((roots / f'{failed_id}-base').exists())

        # 2. discard_update after a failed post-blob apply_update where <snap>.json and grub.cfg
        #    entry still remain (e.g. EFI cleanup transiently failed during apply) removes
        #    /efi/cybexos/snapshots/<snap>.json AND regenerates grub.cfg with default_id=active_id!
        snap3 = rec3['snapshotId']
        orig_gen = arch_boot.generate_grub_cfg
        gen_calls = {'n': 0}

        def _fail_second_gen(*args, **kwargs):
            gen_calls['n'] += 1
            if gen_calls['n'] >= 2:
                raise OSError('efi busy')
            return orig_gen(*args, **kwargs)

        with patch.object(arch_boot, 'arm_trial', side_effect=Failure('arm transient')), \
                patch.object(arch_boot, 'generate_grub_cfg', side_effect=_fail_second_gen):
            with self.assertRaisesRegex(Failure, 'arm transient'):
                engine.apply_update(rec3['id'], rec3['reviewToken'])
        manifest3 = efi_dir / arch_boot.SNAPSHOTS_SUBDIR / f'{snap3}.json'
        grub_cfg = efi_dir / arch_boot.GRUB_CFG_REL
        self.assertTrue(manifest3.is_file())
        self.assertIn(snap3, grub_cfg.read_text())

        engine.discard_update(rec3['id'])
        self.assertFalse(manifest3.exists())
        self.assertFalse((roots / snap3).exists())
        self.assertFalse((roots / f'{snap3}-base').exists())
        grub_after = grub_cfg.read_text()
        self.assertNotIn(snap3, grub_after)
        self.assertIn(self.active_id, grub_after)

    def test_maintenance_resume_recomputes_live_protection_for_rebooted_older_root_fallback(self):
        state = self.root / 'state-maint-resume-live'
        roots = self.root / 'btrfs-maint-resume/@roots'
        efi_dir = self.root / 'efi-maint-resume'
        efi_dir.mkdir(parents=True)
        now_ts = int(FIXED_NOW.timestamp())
        old_base = now_ts - 60 * 86400

        # Create a chain of 8 confirmed roots: tx[0] -> tx[1] -> ... -> tx[7] (all > 30d old).
        # With keepConfirmed=5 and active=tx[7]:
        #   retained confirmed: tx[7], tx[6], tx[5], tx[4], tx[3]
        #   tx[3]'s previousSnapshotId = tx[2] (protected as fallback)
        #   tx[1] and tx[0] (and tx[0]'s previousSnapshotId = 'root000') are eligible for deletion!
        tx_ids = [f'{i + 1:032x}' for i in range(8)]
        all_snaps = ['root000'] + tx_ids
        for idx, snap_id in enumerate(all_snaps):
            snap_dir = roots / snap_id
            (snap_dir / 'boot').mkdir(parents=True, exist_ok=True)
            (snap_dir / 'boot/vmlinuz-linux').write_bytes(f'K-{snap_id}'.encode())
            (snap_dir / 'boot/initramfs-linux.img').write_bytes(f'I-{snap_id}'.encode())
            arch_boot.install_snapshot_blobs(
                efi_dir, snap_dir, snap_id,
                cybexos_version=f'2.0.{idx}',
                kernel_version='6.13.5-arch1-1',
                root_uuid='root-uuid-1234',
                created_at=old_base + idx * 3600,
            )

        for idx, tid in enumerate(tx_ids):
            tx_dir = state / 'transactions' / tid
            tx_dir.mkdir(parents=True, exist_ok=True)
            atomic(tx_dir / 'deployment.json', {
                'id': tid,
                'snapshotId': tid,
                'previousSnapshotId': 'root000' if idx == 0 else tx_ids[idx - 1],
                'createdAt': old_base + (idx + 1) * 3600,
            })
            atomic(tx_dir / 'good.json', {'at': old_base + (idx + 1) * 3600 + 60})

        arch_boot.restore_default(
            efi_dir, tx_ids[7],
            journal_path=state / 'arch-boot-journal.json',
            lock_path=state / 'boot.lock',
        )

        def fake_run(*args, **kwargs):
            if args[:3] == ('btrfs', 'subvolume', 'delete'):
                p = Path(args[-1])
                if p.exists():
                    shutil.rmtree(p)
                return ''
            return ''

        active_holder = {'id': tx_ids[7]}
        maint = arch_maintenance.ArchMaintenance(
            state=state,
            roots_dir=roots,
            live_root=roots / tx_ids[7],
            efi_dir=efi_dir,
            run=fake_run,
            active_root_fn=lambda: active_holder['id'],
            now=lambda: now_ts,
            check_grub_script=False,
        )

        # Plan cleanup while booted on tx[7]: tx[1], tx[0], and root000 are planned for deletion!
        plan = maint.preview()
        self.assertIn(tx_ids[1], plan['snapshots'])
        self.assertIn(tx_ids[0], plan['snapshots'])
        self.assertIn('root000', plan['snapshots'])

        # Simulate crash right after persisting maintenance-pending.json (phase='snapshots').
        atomic(maint.pending_path, plan | {'phase': 'snapshots'})

        # Between planning and resume, user boots into older confirmed root tx[1]
        # (whose previousSnapshotId is tx[0]!) and resume() runs on the new boot!
        active_holder['id'] = tx_ids[1]
        res = maint.resume()
        self.assertEqual(res['state'], 'done')

        # BOTH newly active tx[1] AND its previousSnapshotId fallback tx[0] MUST be protected & skipped!
        self.assertIn(tx_ids[1], res['skippedSnapshots'])
        self.assertIn(tx_ids[0], res['skippedSnapshots'])
        self.assertTrue((roots / tx_ids[1]).is_dir())
        self.assertTrue((roots / tx_ids[0]).is_dir())
        self.assertTrue((efi_dir / arch_boot.SNAPSHOTS_SUBDIR / f'{tx_ids[1]}.json').is_file())
        self.assertTrue((efi_dir / arch_boot.SNAPSHOTS_SUBDIR / f'{tx_ids[0]}.json').is_file())
        self.assertFalse((state / 'transactions' / tx_ids[1] / 'retired.json').exists())
        self.assertFalse((state / 'transactions' / tx_ids[0] / 'retired.json').exists())
        # Unprotected older root000 (not tx[1]'s fallback) WAS reclaimed cleanly!
        self.assertFalse((roots / 'root000').exists())

    def test_stage_update_runs_locale_gen_when_machine_locale_changes(self):
        state = self.root / 'state-stage-locale-gen'
        roots = self.root / 'btrfs-stage-locale/@roots'
        live = roots / self.active_id
        self._populate_root(live, build_id='a1b2c3d4e5f60718293a4b5c6d7e8f90')
        (live / 'etc/locale.gen').write_text('en_US.UTF-8 UTF-8\n#de_DE.UTF-8 UTF-8\n')

        unshare_cmds: list[str] = []
        locale_a_out = {'text': 'C\nPOSIX\nen_US.utf8\nde_DE.utf8\n'}

        def fake_run(*args, **kwargs):
            if args[:3] == ('btrfs', 'subvolume', 'snapshot'):
                shutil.copytree(Path(args[-2]), Path(args[-1]), symlinks=True)
                return ''
            if args[:3] == ('btrfs', 'subvolume', 'delete'):
                p = Path(args[-1])
                if p.exists():
                    shutil.rmtree(p)
                return ''
            if args and args[0] == 'unshare':
                script = args[-1]
                unshare_cmds.append(script)
                if 'locale -a' in script:
                    return locale_a_out['text']
            return ''

        engine = staging.ArchStagingEngine(
            state=state,
            roots_dir=roots,
            live_root=live,
            efi_dir=self.efi,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5),
            run=fake_run,
            active_root_fn=lambda: self.active_id,
            boot_id_fn=lambda: 'boot-1',
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            check_grub_script=False,
            now=lambda: FIXED_NOW.timestamp(),
        )

        # 1. Unchanged locale (already enabled in /etc/locale.gen) skips locale-gen.
        rec_same = engine.stage_update('local')
        self.assertFalse(any('locale-gen' in s for s in unshare_cmds))
        engine.discard_update(rec_same['id'])

        # 2. Changing machine.json locale, keyboard, hostname & timezone survives apply_update!
        unshare_cmds.clear()
        cfg_de = json.loads((live / 'etc/cybexos/machine.json').read_text())
        cfg_de['locale'] = 'de_DE.UTF-8'
        cfg_de['keyboard'] = 'de'
        cfg_de['hostname'] = 'cybex-de'
        cfg_de['timezone'] = 'Europe/Berlin'
        rec_de = engine.stage_update('local', machine_override=cfg_de)
        self.assertTrue(any('locale-gen' in s for s in unshare_cmds))
        self.assertTrue(any('locale -a' in s for s in unshare_cmds))
        cand_dir = roots / rec_de['snapshotId']
        cand_locale_gen = (cand_dir / 'etc/locale.gen').read_text().splitlines()
        self.assertIn('de_DE.UTF-8 UTF-8', cand_locale_gen)
        engine.apply_update(rec_de['id'], rec_de['reviewToken'])
        self.assertIn('LANG=de_DE.UTF-8', (cand_dir / 'etc/locale.conf').read_text())
        self.assertIn('KEYMAP=de', (cand_dir / 'etc/vconsole.conf').read_text())
        self.assertEqual((cand_dir / 'etc/hostname').read_text().strip(), 'cybex-de')
        self.assertEqual(os.readlink(cand_dir / 'etc/localtime'), '../usr/share/zoneinfo/Europe/Berlin')
        (state / 'pending.json').unlink(missing_ok=True)
        (state / 'arch-boot-journal.json').unlink(missing_ok=True)
        engine.status(state='idle', reviewToken=None)

        # 3. Missing compiled locale from `locale -a` fails stage_update closed!
        unshare_cmds.clear()
        locale_a_out['text'] = 'C\nPOSIX\nen_US.utf8\n'
        with self.assertRaisesRegex(Failure, 'missing after locale-gen'):
            engine.stage_update('local', machine_override=cfg_de)
        self.assertTrue(any('locale-gen' in s for s in unshare_cmds))
        self.assertEqual(engine.update_status()['state'], 'failed')

    def test_versioned_provider_constraint_cleanup_retry_and_reconcile_error(self):
        # 0. Official libalpm vercmp separator-length & pre-release vectors.
        for lhs, rhs, expected in (
            ('1.0rc1', '1.0.rc1', -1),
            ('2.0a', '2.0.a', -1),
            ('2___a', '2_a', 1),
            ('1.0b', '1.0.a', -1),
            ('1.0', '1.0a', 1),
            ('1.0', '1.0.1', -1),
            ('1:1.0', '2.0', 1),
            ('1.0-1', '1.0-2', -1),
        ):
            with self.subTest(lhs=lhs, rhs=rhs):
                self.assertEqual(staging._arch_vercmp(lhs, rhs), expected)

        # 1. Versioned provider: remaining foo-old provides foo=1, candidate foo-new provides
        #    foo=2, consumer requires foo>=2 -> foo-new MUST be kept!
        cand = self.root / 'cand-ver-prov'
        cand.mkdir()
        write_pacman_pkg(cand, 'consumer', '1.0-1', depends=['foo>=2'])
        write_pacman_pkg(cand, 'foo-old', '1.0-1', provides=['foo=1'])
        write_pacman_pkg(cand, 'foo-new', '2.0-1', provides=['foo=2'])
        removable, kept = staging._filter_removable_packages(cand, ['foo-new'])
        self.assertEqual(removable, [])
        self.assertEqual(kept, ['foo-new'])
        # If remaining foo-old instead provides foo=2.1, foo-new can be removed cleanly!
        write_pacman_pkg(cand, 'foo-old', '2.1-1', provides=['foo=2.1'])
        shutil.rmtree(cand / 'usr/lib/sysimage/pacman/local/foo-old-1.0-1')
        removable2, kept2 = staging._filter_removable_packages(cand, ['foo-new'])
        self.assertEqual(removable2, ['foo-new'])
        self.assertEqual(kept2, [])

        # 2. _cleanup_efi_snapshot regenerates grub.cfg BEFORE unlinking manifest so a GRUB
        #    error leaves the manifest intact and a retry succeeds.
        state = self.root / 'state-efi-retry'
        state.mkdir()
        efi_dir = self.root / 'efi-retry'
        efi_dir.mkdir()
        other_snap = '2'
        arch_boot.install_snapshot_blobs(
            efi_dir, self.live_root, self.active_id, cybexos_version='2.0.0',
            kernel_version='6.13.5-arch1-1', root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678', created_at=int(FIXED_NOW.timestamp()),
        )
        arch_boot.install_snapshot_blobs(
            efi_dir, self.live_root, other_snap, cybexos_version='2.0.1',
            kernel_version='6.13.5-arch1-1', root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678', created_at=int(FIXED_NOW.timestamp()) + 1,
        )
        arch_boot.generate_grub_cfg(
            efi_dir, arch_boot.load_snapshots(efi_dir), default_id=self.active_id,
            check_script=False,
        )

        def fake_snap_run(*args, **kwargs):
            if len(args) >= 5 and args[0] == 'btrfs' and args[1] == 'subvolume' and args[2] == 'snapshot':
                src_idx = 4 if args[3] == '-r' else 3
                shutil.copytree(Path(args[src_idx]), Path(args[src_idx + 1]), symlinks=True)
            elif len(args) >= 4 and args[0] == 'btrfs' and args[1] == 'subvolume' and args[2] == 'delete':
                shutil.rmtree(Path(args[3]), ignore_errors=True)
            return ''

        engine = staging.ArchStagingEngine(
            state=state, roots_dir=self.roots_dir, live_root=self.live_root, efi_dir=efi_dir,
            manifest_keys=self.keys, hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5), run=fake_snap_run,
            active_root_fn=lambda: self.active_id, boot_id_fn=lambda: 'boot-1',
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda c, tx: None, root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678', check_grub_script=False,
            now=lambda: FIXED_NOW.timestamp(),
        )
        manifest_other = efi_dir / arch_boot.SNAPSHOTS_SUBDIR / f'{other_snap}.json'
        grub_cfg_path = efi_dir / arch_boot.GRUB_CFG_REL
        orig_read_text = Path.read_text

        def _deny_grub_read(path_self, *args, **kwargs):
            if path_self == grub_cfg_path:
                raise PermissionError('grub unreadable')
            return orig_read_text(path_self, *args, **kwargs)

        with patch.object(Path, 'read_text', autospec=True, side_effect=_deny_grub_read):
            with self.assertRaises(PermissionError):
                engine._cleanup_efi_snapshot(other_snap, self.active_id)
        self.assertTrue(manifest_other.is_file(), 'manifest must remain on grub.cfg read error')
        with patch.object(arch_boot, 'generate_grub_cfg', side_effect=Failure('grub disk full')):
            with self.assertRaisesRegex(Failure, 'grub disk full'):
                engine._cleanup_efi_snapshot(other_snap, self.active_id)
        self.assertTrue(manifest_other.is_file(), 'manifest must remain on failed GRUB regen')
        engine._cleanup_efi_snapshot(other_snap, self.active_id)
        self.assertFalse(manifest_other.exists())
        self.assertNotIn(f'{arch_boot.ENTRY_PREFIX}{other_snap}',
                         (efi_dir / arch_boot.GRUB_CFG_REL).read_text())

        # 3. Unexpected etc_merge.reconcile error inside apply_update transitions cleanly to
        #    'failed' and concludes the transaction instead of stranding in 'activating'!
        rec = engine.stage_update('local')
        with patch.object(staging.etc_merge, 'reconcile', side_effect=OSError('I/O error')):
            with self.assertRaises(OSError):
                engine.apply_update(rec['id'], rec['reviewToken'])
        self.assertEqual(engine.update_status()['state'], 'failed')
        self.assertTrue((state / 'transactions' / rec['id'] / 'outcome.json').is_file())

    def test_recovery_guards_rollback_symlink_recovery_text_and_machine_override_merge(self):
        state = self.root / 'state-wave10'
        efi_dir = self.root / 'efi-wave10'
        efi_dir.mkdir(parents=True)
        roots = self.root / 'btrfs-wave10/@roots'
        live = roots / self.active_id
        self._populate_root(live, build_id='a1b2c3d4e5f60718293a4b5c6d7e8f90')
        (live / 'usr/share/zoneinfo/Europe').mkdir(parents=True, exist_ok=True)
        (live / 'usr/share/zoneinfo/Europe/Amsterdam').write_bytes(b'TZif2')
        (live / 'usr/share/zoneinfo/UTC').write_bytes(b'TZif2')

        active_state = {'id': self.active_id}
        boot_state = {'id': 'boot-1'}

        def fake_run(*args, **kwargs):
            if args[:3] == ('btrfs', 'subvolume', 'snapshot'):
                src_idx = 4 if args[3] == '-r' else 3
                shutil.copytree(Path(args[src_idx]), Path(args[src_idx + 1]), symlinks=True)
                return ''
            if args[:3] == ('btrfs', 'subvolume', 'delete'):
                shutil.rmtree(Path(args[3]), ignore_errors=True)
                return ''
            if args and args[0] == 'unshare':
                script = args[-1]
                if 'locale -a' in script:
                    return 'C\nPOSIX\nen_US.utf8\n'
                return ''
            return ''

        engine = staging.ArchStagingEngine(
            state=state,
            roots_dir=roots,
            live_root=live,
            efi_dir=efi_dir,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5),
            run=fake_run,
            active_root_fn=lambda: active_state['id'],
            boot_id_fn=lambda: boot_state['id'],
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            health_check_fn=lambda mode: {'ok': True},
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            check_grub_script=False,
            now=lambda: FIXED_NOW.timestamp(),
        )
        arch_boot.install_snapshot_blobs(
            efi_dir, live, self.active_id, cybexos_version='2.0.0',
            kernel_version='6.13.5-arch1-1', root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678', created_at=int(FIXED_NOW.timestamp()),
        )
        arch_boot.restore_default(
            efi_dir, self.active_id,
            journal_path=state / 'arch-boot-journal.json',
            lock_path=state / 'boot.lock',
        )

        # 1. machineOverride changing ONLY hostname preserves unrelated post-staging live
        #    machine.json edits (timezone + extraKernelParams) and keeps /etc & ESP in sync!
        base_cfg = json.loads((live / 'etc/cybexos/machine.json').read_text())
        override_cfg = dict(base_cfg)
        override_cfg['hostname'] = 'cybex-override'
        rec = engine.stage_update('local', machine_override=override_cfg)

        live_cfg = json.loads((live / 'etc/cybexos/machine.json').read_text())
        live_cfg['timezone'] = 'Europe/Amsterdam'
        live_cfg['extraKernelParams'] = ['loglevel=3']
        (live / 'etc/cybexos/machine.json').write_text(json.dumps(live_cfg, indent=2) + '\n')
        (live / 'etc/localtime').unlink(missing_ok=True)
        os.symlink('../usr/share/zoneinfo/Europe/Amsterdam', live / 'etc/localtime')

        engine.apply_update(rec['id'], rec['reviewToken'])
        cand_dir = roots / rec['snapshotId']
        merged_cand_cfg = json.loads((cand_dir / 'etc/cybexos/machine.json').read_text())
        self.assertEqual(merged_cand_cfg['hostname'], 'cybex-override')
        self.assertEqual(merged_cand_cfg['timezone'], 'Europe/Amsterdam')
        self.assertEqual(merged_cand_cfg['extraKernelParams'], ['loglevel=3'])
        self.assertEqual((cand_dir / 'etc/hostname').read_text().strip(), 'cybex-override')
        self.assertEqual(
            os.readlink(cand_dir / 'etc/localtime'),
            '../usr/share/zoneinfo/Europe/Amsterdam',
        )
        esp_manifest = json.loads(
            (efi_dir / arch_boot.SNAPSHOTS_SUBDIR / f'{rec["snapshotId"]}.json').read_text()
        )
        self.assertIn('loglevel=3', esp_manifest['kernelParams'])

        # 2. Booting an unexpected root after ordinary apply_update MUST write real manual
        #    recovery guidance — NEVER the stale awaiting-boot reassurance from status.json!
        self.assertIn('Previous root snapshot remains the default', engine.update_status()['recovery'])
        boot_state['id'] = 'boot-2'
        active_state['id'] = 'unexpected-third-root'
        rec_unknown = engine.recover()
        self.assertEqual(rec_unknown['state'], 'recovery-failed')
        self.assertNotIn('Previous root snapshot remains the default', rec_unknown['recovery'])
        self.assertIn('grub-editenv', rec_unknown['recovery'])
        self.assertIn('arch-boot-journal.json', rec_unknown['recovery'])
        self.assertIn('sudo cybexos-admin recover', rec_unknown['recovery'])
        locked_pending = json.loads((state / 'pending.json').read_text())
        self.assertNotIn('Previous root snapshot remains the default', locked_pending['recovery'])
        self.assertIn('grub-editenv', locked_pending['recovery'])

        # 3. Locked pending.json refuses explicit rollback_update(tx_id) without touching accounts/GRUB.
        with patch.object(arch_etc_merge, 'reconcile_accounts_on_rollback') as mock_acc, \
                patch.object(arch_boot, 'restore_default') as mock_grub:
            with self.assertRaisesRegex(Failure, 'locked in recovery-failed'):
                engine.rollback_update(rec['id'])
        mock_acc.assert_not_called()
        mock_grub.assert_not_called()

        # 4. Half-quarantine: moving pending.json aside while arch-boot-journal.json remains
        #    OR while status.json is still recovery-failed MUST block stage_update & rollback_update!
        (state / 'pending.json').unlink()
        self.assertTrue((state / 'arch-boot-journal.json').is_file())
        with self.assertRaisesRegex(Failure, 'unrecovered boot journal'):
            engine.stage_update('local')
        with self.assertRaisesRegex(Failure, 'unrecovered boot journal'):
            engine.rollback_update(rec['id'])
        self.assertEqual(engine.update_status()['state'], 'recovery-failed')

        # Even after moving arch-boot-journal.json aside, stage_update & rollback_update stay
        # blocked until recover() verifies GRUB and clears recovery-failed!
        (state / 'arch-boot-journal.json').unlink()
        with self.assertRaisesRegex(Failure, 'cybexos-admin recover'):
            engine.stage_update('local')
        with self.assertRaisesRegex(Failure, 'cybexos-admin recover'):
            engine.rollback_update(rec['id'])
        self.assertEqual(engine.update_status()['state'], 'recovery-failed')

        # Once active root and GRUB are verified by recover(), status becomes idle and staging works.
        active_state['id'] = self.active_id
        arch_boot.restore_default(
            efi_dir, self.active_id,
            journal_path=state / 'arch-boot-journal.json',
            lock_path=state / 'boot.lock',
        )
        res_ok = engine.recover()
        self.assertEqual(res_ok['state'], 'idle')
        self.assertFalse(engine.update_status().get('bootArmed'))
        rec_ready = engine.stage_update('local')

        # apply_update also refuses if a stray boot journal exists!
        (state / 'arch-boot-journal.json').write_text('{"phase":"committing"}')
        with self.assertRaisesRegex(Failure, 'unrecovered boot journal'):
            engine.apply_update(rec_ready['id'], rec_ready['reviewToken'])
        (state / 'arch-boot-journal.json').unlink()

        # 5. Dangling symlink and non-dict JSON pending.json refuse rollback_update(tx_id)!
        os.symlink(self.root / 'missing-pending-target', state / 'pending.json')
        with patch.object(arch_etc_merge, 'reconcile_accounts_on_rollback') as mock_acc2, \
                patch.object(arch_boot, 'restore_default') as mock_grub2:
            with self.assertRaisesRegex(Failure, 'unreadable or malformed'):
                engine.rollback_update(rec['id'])
        mock_acc2.assert_not_called()
        mock_grub2.assert_not_called()
        self.assertTrue((state / 'pending.json').is_symlink())
        (state / 'pending.json').unlink()

        (state / 'pending.json').write_text('[]')
        with patch.object(arch_etc_merge, 'reconcile_accounts_on_rollback') as mock_acc3, \
                patch.object(arch_boot, 'restore_default') as mock_grub3:
            with self.assertRaisesRegex(Failure, 'unreadable or malformed'):
                engine.rollback_update(rec['id'])
        mock_acc3.assert_not_called()
        mock_grub3.assert_not_called()
        (state / 'pending.json').unlink()

        # 6. Rollback awaiting-boot text ('Human account credentials carried forward...') is ALSO
        #    never recycled as manual recovery guidance when rollback hits an unexpected root!
        active_state['id'] = rec['snapshotId']
        engine.rollback_update(rec['id'])
        self.assertIn('Human account credentials carried forward', engine.update_status()['recovery'])
        boot_state['id'] = 'boot-3'
        active_state['id'] = 'unexpected-fourth-root'
        rb_unknown = engine.recover()
        self.assertEqual(rb_unknown['state'], 'recovery-failed')
        self.assertNotIn('Human account credentials carried forward', rb_unknown['recovery'])
        self.assertIn('grub-editenv', rb_unknown['recovery'])

    def test_wave11_override_deletions_conflict_retry_status_recovery_orphan_journal_and_rollback_retry(self):
        # 1. _merge_machine_override handles live deletions, override deletions, nested deletions,
        #    and concurrent additions under a previously absent nested mapping (JSON-serializable!).
        merged_live_del = staging._merge_machine_override(
            {'hostname': 'a', 'extraKernelParams': ['quiet'], 'nested': {'keep': 1, 'drop': 2}},
            {'hostname': 'a', 'nested': {'keep': 1}},
            {'hostname': 'b', 'extraKernelParams': ['quiet'], 'nested': {'keep': 9, 'drop': 2}},
        )
        self.assertEqual(merged_live_del, {'hostname': 'b', 'nested': {'keep': 9}})
        json.dumps(merged_live_del)

        merged_override_del = staging._merge_machine_override(
            {'hostname': 'a', 'extraKernelParams': ['quiet']},
            {'hostname': 'a', 'extraKernelParams': ['quiet']},
            {'hostname': 'b'},
        )
        self.assertEqual(merged_override_del, {'hostname': 'b'})
        json.dumps(merged_override_del)

        merged_concurrent_nested = staging._merge_machine_override(
            {'hostname': 'a'},
            {'hostname': 'a', 'meta': {'liveKey': 1}},
            {'hostname': 'b', 'meta': {'candKey': 2}},
        )
        self.assertEqual(
            merged_concurrent_nested,
            {'hostname': 'b', 'meta': {'candKey': 2, 'liveKey': 1}},
        )
        json.dumps(merged_concurrent_nested)

        state = self.root / 'state-wave11'
        efi_dir = self.root / 'efi-wave11'
        efi_dir.mkdir(parents=True)
        roots = self.root / 'btrfs-wave11/@roots'
        live = roots / self.active_id
        self._populate_root(live, build_id='a1b2c3d4e5f60718293a4b5c6d7e8f90')
        (live / 'usr/share/zoneinfo/Europe').mkdir(parents=True, exist_ok=True)
        (live / 'usr/share/zoneinfo/Europe/Amsterdam').write_bytes(b'TZif2')
        (live / 'usr/share/zoneinfo/UTC').write_bytes(b'TZif2')
        (live / 'etc/user-app.conf').write_text('val=base\n')

        active_state = {'id': self.active_id}
        boot_state = {'id': 'boot-1'}
        clock = {'t': FIXED_NOW.timestamp()}

        def fake_run(*args, **kwargs):
            if args[:3] == ('btrfs', 'subvolume', 'snapshot'):
                src_idx = 4 if args[3] == '-r' else 3
                shutil.copytree(Path(args[src_idx]), Path(args[src_idx + 1]), symlinks=True)
                return ''
            if args[:3] == ('btrfs', 'subvolume', 'delete'):
                shutil.rmtree(Path(args[3]), ignore_errors=True)
                return ''
            if args and args[0] == 'unshare':
                script = args[-1]
                if 'locale -a' in script:
                    return 'C\nPOSIX\nen_US.utf8\n'
                return ''
            return ''

        engine = staging.ArchStagingEngine(
            state=state,
            roots_dir=roots,
            live_root=live,
            efi_dir=efi_dir,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5),
            run=fake_run,
            active_root_fn=lambda: active_state['id'],
            boot_id_fn=lambda: boot_state['id'],
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            health_check_fn=lambda mode: {'ok': True},
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            check_grub_script=False,
            now=lambda: clock['t'],
        )
        arch_boot.install_snapshot_blobs(
            efi_dir, live, self.active_id, cybexos_version='2.0.0',
            kernel_version='6.13.5-arch1-1', root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678', created_at=int(clock['t']),
        )
        arch_boot.restore_default(
            efi_dir, self.active_id,
            journal_path=state / 'arch-boot-journal.json',
            lock_path=state / 'boot.lock',
        )

        # 2. machineOverride + /etc conflict pause does NOT pre-mutate candidate machine.json,
        #    so retrying with --etc-conflict re-applies live extraKernelParams into ESP manifest!
        base_cfg = json.loads((live / 'etc/cybexos/machine.json').read_text())
        base_cfg['extraKernelParams'] = ['quiet']
        (live / 'etc/cybexos/machine.json').write_text(json.dumps(base_cfg, indent=2) + '\n')
        override_cfg = dict(base_cfg)
        override_cfg['hostname'] = 'cybex-override-retry'
        rec = engine.stage_update('local', machine_override=override_cfg)
        cand_dir = roots / rec['snapshotId']
        cand_before_conflict = (cand_dir / 'etc/cybexos/machine.json').read_bytes()

        (live / 'etc/user-app.conf').write_text('val=mine\n')
        (cand_dir / 'etc/user-app.conf').write_text('val=upstream\n')
        live_cfg = json.loads((live / 'etc/cybexos/machine.json').read_text())
        live_cfg['extraKernelParams'] = ['loglevel=3']
        (live / 'etc/cybexos/machine.json').write_text(json.dumps(live_cfg, indent=2) + '\n')

        with self.assertRaisesRegex(Failure, '/etc/user-app.conf'):
            engine.apply_update(rec['id'], rec['reviewToken'])
        # Candidate machine.json MUST stay untouched while paused on /etc conflict!
        self.assertEqual((cand_dir / 'etc/cybexos/machine.json').read_bytes(), cand_before_conflict)

        # Live edit between conflict pause and retry is picked up cleanly!
        live_cfg['extraKernelParams'] = ['loglevel=4']
        (live / 'etc/cybexos/machine.json').write_text(json.dumps(live_cfg, indent=2) + '\n')
        engine.apply_update(rec['id'], rec['reviewToken'], conflict_resolution='keep-mine')
        esp_manifest = json.loads(
            (efi_dir / arch_boot.SNAPSHOTS_SUBDIR / f'{rec["snapshotId"]}.json').read_text()
        )
        self.assertIn('loglevel=4', esp_manifest['kernelParams'])
        merged_cand = json.loads((cand_dir / 'etc/cybexos/machine.json').read_text())
        self.assertEqual(merged_cand['hostname'], 'cybex-override-retry')
        self.assertEqual(merged_cand['extraKernelParams'], ['loglevel=4'])

        # 3. Boot trial, confirm, then fail rollback mid-GRUB:
        #    - status.json & pending.json MUST have real manual recovery guidance (NOT stale text!)
        #    - Next boot back into origin_id retries rollback cleanly via recover() (NO crash!)
        #    - If retry ALSO fails GRUB, recover() returns recovery-failed cleanly (NO exception!)
        #    - If target boot fails restore_default, manual guidance stays intact (NO stale text!)
        boot_state['id'] = 'boot-2'
        active_state['id'] = rec['snapshotId']
        engine.recover()
        engine.confirm_update()
        self.assertIn('Confirmed snapshot', engine.update_status()['recovery'])

        with patch.object(arch_boot, 'generate_grub_cfg', side_effect=Failure('grub boom')):
            with self.assertRaisesRegex(Failure, 'grub boom'):
                engine.rollback_update(rec['id'])
        rb_fail_status = engine.update_status()
        rb_fail_pending = json.loads((state / 'pending.json').read_text())
        self.assertEqual(rb_fail_status['state'], 'recovery-failed')
        self.assertEqual(rb_fail_pending['state'], 'recovery-failed')
        self.assertNotIn('Confirmed snapshot', rb_fail_status['recovery'])
        self.assertNotIn('Confirmed snapshot', rb_fail_pending['recovery'])
        self.assertIn('grub-editenv', rb_fail_status['recovery'])
        self.assertIn('sudo cybexos-admin recover', rb_fail_pending['recovery'])

        # Boot back into origin_id (rec['snapshotId']) while GRUB STILL fails -> clean recovery-failed!
        boot_state['id'] = 'boot-3'
        with patch.object(arch_boot, 'generate_grub_cfg', side_effect=Failure('still broken')):
            res_still_broken = engine.recover()
        self.assertEqual(res_still_broken['state'], 'recovery-failed')
        self.assertIn('grub-editenv', res_still_broken['recovery'])

        # Boot back into origin_id with GRUB working -> recover() retries rollback cleanly!
        boot_state['id'] = 'boot-4'
        res_retry_ok = engine.recover()
        self.assertEqual(res_retry_ok['state'], 'rolled-back')
        retried_pending = json.loads((state / 'pending.json').read_text())
        self.assertEqual(retried_pending['state'], 'awaiting-boot')
        self.assertNotIn('guard', retried_pending)

        # Now boot target_id with restore_default failing -> keeps real manual recovery guidance!
        boot_state['id'] = 'boot-5'
        active_state['id'] = self.active_id
        with patch.object(arch_boot, 'restore_default', side_effect=Failure('restore boom')):
            res_target_fail = engine.recover()
        self.assertEqual(res_target_fail['state'], 'recovery-failed')
        self.assertNotIn('Human account credentials carried forward', res_target_fail['recovery'])
        self.assertIn('grub-editenv', res_target_fail['recovery'])

        # Clean up rollback via real recover() on target_id.
        (state / 'pending.json').unlink(missing_ok=True)
        (state / 'arch-boot-journal.json').unlink(missing_ok=True)
        arch_boot.restore_default(
            efi_dir, self.active_id,
            journal_path=state / 'arch-boot-journal.json',
            lock_path=state / 'boot.lock',
        )
        self.assertEqual(engine.recover()['state'], 'idle')

        # 4. Explicit rollback_update(tx_id) rejects malformed pending object ({'id': tx_id})
        #    AND rejects an unrelated 'armed' boot journal BEFORE touching accounts or GRUB!
        atomic(state / 'pending.json', {'id': rec['id']})
        atomic(state / 'arch-boot-journal.json', {
            'schema': 1, 'phase': 'armed', 'candidate': 'other-snap', 'previous': self.active_id,
        })
        with patch.object(arch_etc_merge, 'reconcile_accounts_on_rollback') as mock_acc, \
                patch.object(arch_boot, 'restore_default') as mock_grub:
            with self.assertRaisesRegex(Failure, 'Malformed pending.json'):
                engine.rollback_update(rec['id'])
        mock_acc.assert_not_called()
        mock_grub.assert_not_called()

        # Valid complete pending.json with mismatched 'armed' journal ALSO fails closed!
        atomic(state / 'pending.json', {
            'schema': 1,
            'id': rec['id'],
            'phase': 'boot',
            'snapshotId': rec['snapshotId'],
            'previousSnapshotId': self.active_id,
            'bootId': 'boot-5',
        })
        with patch.object(arch_etc_merge, 'reconcile_accounts_on_rollback') as mock_acc2, \
                patch.object(arch_boot, 'restore_default') as mock_grub2:
            with self.assertRaisesRegex(Failure, 'mismatched boot journal'):
                engine.rollback_update(rec['id'])
        mock_acc2.assert_not_called()
        mock_grub2.assert_not_called()
        (state / 'pending.json').unlink()
        (state / 'arch-boot-journal.json').unlink()

        # 5. Orphan 'committing' boot journal (pending.json absent) targeting ANOTHER root MUST
        #    lock into recovery-failed rather than unlocking passwords against the wrong root!
        atomic(state / 'arch-boot-journal.json', {
            'schema': 1, 'phase': 'committing', 'candidate': rec['snapshotId'],
        })
        res_orphan_wrong = engine.recover()
        self.assertEqual(res_orphan_wrong['state'], 'recovery-failed')
        self.assertTrue((state / 'pending.json').is_file())
        self.assertEqual(json.loads((state / 'pending.json').read_text())['guard'], 'locked')
        # Clean up and test when running ON the committed root -> unlocks cleanly to idle!
        (state / 'pending.json').unlink()
        engine.status(state='idle', bootArmed=False, error='', recovery='')
        active_state['id'] = rec['snapshotId']
        atomic(state / 'arch-boot-journal.json', {
            'schema': 1, 'phase': 'committing', 'candidate': rec['snapshotId'],
        })
        res_orphan_match = engine.recover()
        self.assertEqual(res_orphan_match['state'], 'idle')
        self.assertFalse((state / 'pending.json').exists())
        self.assertFalse((state / 'arch-boot-journal.json').exists())

        # Restore active_id and grubenv to self.active_id for corrupt status.json recovery tests.
        active_state['id'] = self.active_id
        arch_boot.restore_default(
            efi_dir, self.active_id,
            journal_path=state / 'arch-boot-journal.json',
            lock_path=state / 'boot.lock',
        )

        # 6. Corrupt JSON, non-dict JSON ([]), and dangling symlink status.json all recover cleanly
        #    via recover() (archiving damaged files, never replaying stray journals, never crashing
        #    apply_update/discard_update/update_status/ArchMaintenance with AttributeError)!
        maint = arch_maintenance.ArchMaintenance(
            state=state, roots_dir=roots, live_root=live, efi_dir=efi_dir,
            run=fake_run, active_root_fn=lambda: active_state['id'],
            now=lambda: clock['t'],
        )
        # 6a. Corrupt status.json + stray journal -> preserves corrupt copy, does NOT replay journal!
        clock['t'] += 10
        (state / 'status.json').write_text('{corrupt')
        atomic(state / 'arch-boot-journal.json', {
            'schema': 1, 'phase': 'committing', 'candidate': rec['snapshotId'],
        })
        with self.assertRaisesRegex(Failure, 'storage cleanup'):
            maint.preview()
        with patch.object(arch_boot, 'recover_boot_journal') as mock_no_replay:
            res_bad_status = engine.recover()
        mock_no_replay.assert_not_called()
        self.assertEqual(res_bad_status['state'], 'recovery-failed')
        self.assertTrue((state / f'status.json.corrupt.{int(clock["t"])}').is_file())
        self.assertTrue((state / 'arch-boot-journal.json').is_file())
        (state / 'arch-boot-journal.json').unlink()
        self.assertEqual(engine.recover()['state'], 'idle')

        # 6b. Non-dict JSON ([]) status.json -> clean Failure in apply/discard/maintenance,
        #     recovery-failed in update_status, and recover() restores idle cleanly!
        clock['t'] += 10
        (state / 'status.json').write_text('[]')
        self.assertEqual(engine.update_status()['state'], 'recovery-failed')
        with self.assertRaisesRegex(Failure, 'unreadable'):
            engine.apply_update(rec['id'], rec['reviewToken'])
        with self.assertRaisesRegex(Failure, 'unreadable'):
            engine.discard_update(rec['id'])
        with self.assertRaisesRegex(Failure, 'storage cleanup'):
            maint.preview()
        self.assertEqual(engine.recover()['state'], 'idle')
        self.assertEqual(engine.update_status()['state'], 'idle')

        # 6c. Dangling symlink status.json -> archived and atomically replaced with clean idle!
        clock['t'] += 10
        (state / 'status.json').unlink()
        os.symlink(self.root / 'missing-status-target', state / 'status.json')
        with self.assertRaisesRegex(Failure, 'storage cleanup'):
            maint.preview()
        self.assertEqual(engine.recover()['state'], 'idle')
        self.assertFalse((state / 'status.json').is_symlink())
        self.assertEqual(engine.update_status()['state'], 'idle')

        # 6d. Stray arch-boot-journal.json blocks ArchMaintenance.preview() and resume()!
        atomic(state / 'arch-boot-journal.json', {'schema': 1, 'phase': 'arming'})
        with self.assertRaisesRegex(Failure, 'storage cleanup'):
            maint.preview()
        atomic(state / arch_maintenance.PENDING_FILE, {
            'schema': 1, 'phase': 'snapshots', 'snapshots': [], 'deployments': [],
        })
        with self.assertRaisesRegex(Failure, 'storage cleanup'):
            maint.resume()
        (state / 'arch-boot-journal.json').unlink()
        (state / arch_maintenance.PENDING_FILE).unlink()

    def test_wave12_journal_ownership_deployment_crosscheck_orphan_crash_lock_good_confirm_and_status_nits(self):
        state = self.root / 'state-wave12'
        efi_dir = self.root / 'efi-wave12'
        efi_dir.mkdir(parents=True)
        roots = self.root / 'btrfs-wave12/@roots'
        live = roots / self.active_id
        self._populate_root(live, build_id='a1b2c3d4e5f60718293a4b5c6d7e8f90')

        active_state = {'id': self.active_id}
        boot_state = {'id': 'boot-1'}
        clock = {'t': FIXED_NOW.timestamp()}
        health_calls: list[str] = []
        fail_modes: set[str] = set()

        def fake_health(mode: str) -> dict[str, bool]:
            health_calls.append(mode)
            if mode in fail_modes:
                raise Failure(f'{mode} unhealthy')
            return {'ok': True}

        def fake_run(*args, **kwargs):
            if args[:3] == ('btrfs', 'subvolume', 'snapshot'):
                src_idx = 4 if args[3] == '-r' else 3
                shutil.copytree(Path(args[src_idx]), Path(args[src_idx + 1]), symlinks=True)
                return ''
            if args[:3] == ('btrfs', 'subvolume', 'delete'):
                shutil.rmtree(Path(args[3]), ignore_errors=True)
                return ''
            return ''

        engine = staging.ArchStagingEngine(
            state=state,
            roots_dir=roots,
            live_root=live,
            efi_dir=efi_dir,
            manifest_keys=self.keys,
            hold_keys=self.hold_keys,
            fetcher=self._channel_fetcher(serial=5),
            run=fake_run,
            active_root_fn=lambda: active_state['id'],
            boot_id_fn=lambda: boot_state['id'],
            space_check_fn=lambda *a: {'rootFree': 50 * 1024**3},
            desktop_check_fn=lambda cand, tx: None,
            health_check_fn=fake_health,
            root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678',
            check_grub_script=False,
            now=lambda: clock['t'],
        )
        arch_boot.install_snapshot_blobs(
            efi_dir, live, self.active_id, cybexos_version='2.0.0',
            kernel_version='6.13.5-arch1-1', root_uuid='root-uuid-1234',
            luks_uuid='luks-uuid-5678', created_at=int(clock['t']),
        )
        arch_boot.restore_default(
            efi_dir, self.active_id,
            journal_path=state / 'arch-boot-journal.json',
            lock_path=state / 'boot.lock',
        )

        rec = engine.stage_update('local')
        engine.apply_update(rec['id'], rec['reviewToken'])
        grubenv_after_apply = (efi_dir / arch_boot.GRUBENV_REL).read_bytes()

        # 1. Corrupt or mismatched boot journal on pending-present path MUST lock into
        #    recovery-failed WITHOUT calling recover_boot_journal or mutating GRUB!
        (state / 'arch-boot-journal.json').write_text('{corrupt-journal')
        with patch.object(arch_boot, 'recover_boot_journal') as mock_no_replay:
            res_corrupt_j = engine.recover()
        mock_no_replay.assert_not_called()
        self.assertEqual(res_corrupt_j['state'], 'recovery-failed')
        self.assertEqual((efi_dir / arch_boot.GRUBENV_REL).read_bytes(), grubenv_after_apply)

        # Mismatched 'committing' journal for an unrelated snapshot is also refused before GRUB!
        pending_clean = {
            'schema': 1,
            'id': rec['id'],
            'phase': 'boot',
            'snapshotId': rec['snapshotId'],
            'previousSnapshotId': self.active_id,
            'bootId': 'boot-1',
        }
        atomic(state / 'pending.json', pending_clean)
        atomic(state / 'arch-boot-journal.json', {
            'schema': 1, 'phase': 'committing', 'candidate': 'unrelated-root-99',
        })
        with patch.object(arch_boot, 'recover_boot_journal') as mock_no_replay2:
            res_mismatch_j = engine.recover()
        mock_no_replay2.assert_not_called()
        self.assertEqual(res_mismatch_j['state'], 'recovery-failed')
        self.assertEqual((efi_dir / arch_boot.GRUBENV_REL).read_bytes(), grubenv_after_apply)

        # Even with matching journal, recover_boot_journal() raising Failure locks cleanly!
        atomic(state / 'pending.json', pending_clean)
        atomic(state / 'arch-boot-journal.json', {
            'schema': 1, 'phase': 'armed',
            'candidate': rec['snapshotId'], 'previous': self.active_id, 'bootId': 'boot-1',
        })
        with patch.object(arch_boot, 'recover_boot_journal', side_effect=Failure('efi ro')):
            res_j_fail = engine.recover()
        self.assertEqual(res_j_fail['state'], 'recovery-failed')
        self.assertIn('efi ro', res_j_fail['error'])

        # 2. Same-boot recover() repairs a corrupt status.json while pending.json exists,
        #    restoring transaction/schema/base metadata!
        atomic(state / 'pending.json', pending_clean)
        clock['t'] += 5
        (state / 'status.json').write_text('[1]')
        res_same_boot = engine.recover()
        self.assertEqual(res_same_boot['state'], 'awaiting-boot')
        repaired_st = engine.update_status()
        self.assertEqual(repaired_st['state'], 'awaiting-boot')
        self.assertEqual(repaired_st['transaction'], rec['id'])
        self.assertEqual(repaired_st['schema'], 1)
        self.assertEqual(repaired_st['base'], 'arch')
        self.assertTrue((state / f'status.json.corrupt.{int(clock["t"])}').is_file())

        # Mismatched bootId on an 'armed' journal is rejected before recover_boot_journal!
        atomic(state / 'arch-boot-journal.json', {
            'schema': 1, 'phase': 'armed',
            'candidate': rec['snapshotId'], 'previous': self.active_id, 'bootId': 'other-boot',
        })
        with patch.object(arch_boot, 'recover_boot_journal') as mock_no_replay_bootid:
            res_bad_bootid = engine.recover()
        mock_no_replay_bootid.assert_not_called()
        self.assertEqual(res_bad_bootid['state'], 'recovery-failed')
        atomic(state / 'pending.json', pending_clean)
        atomic(state / 'arch-boot-journal.json', {
            'schema': 1, 'phase': 'armed',
            'candidate': rec['snapshotId'], 'previous': self.active_id, 'bootId': 'boot-1',
        })

        # 3. channel_changed() returns False cleanly on corrupt or non-dict status.json!
        for raw_status in ('{corrupt', '[1]'):
            (state / 'status.json').write_text(raw_status)
            self.assertFalse(engine.channel_changed())
        engine.status(state='awaiting-boot', bootArmed=True, error='')

        # 4. Trial boot health failure where _rollback_locked fails (e.g., missing target root or
        #    GRUB error) MUST NOT raise out of recover(); locks cleanly with phase='rollback'!
        boot_state['id'] = 'boot-2'
        active_state['id'] = rec['snapshotId']
        fail_modes.add('system')
        with patch.object(arch_etc_merge, 'reconcile_accounts_on_rollback', side_effect=Failure('shadow err')):
            res_hb_fail = engine.recover()
        fail_modes.clear()
        self.assertEqual(res_hb_fail['state'], 'recovery-failed')
        self.assertIn('shadow err', res_hb_fail['error'])
        locked_hb = json.loads((state / 'pending.json').read_text())
        self.assertEqual(locked_hb['phase'], 'rollback')
        self.assertEqual(locked_hb['targetSnapshotId'], self.active_id)

        # 5. Tampered deployment.json targeting a different snapshot is rejected by _rollback_locked
        #    AND recover()'s rollback retry BEFORE touching accounts or GRUB!
        tx_dep_path = state / 'transactions' / rec['id'] / 'deployment.json'
        orig_dep = json.loads(tx_dep_path.read_text())
        tampered_dep = dict(orig_dep)
        tampered_dep['previousSnapshotId'] = 'unrelated-target-77'
        atomic(tx_dep_path, tampered_dep)
        boot_state['id'] = 'boot-3'
        with patch.object(arch_etc_merge, 'reconcile_accounts_on_rollback') as mock_acc, \
                patch.object(arch_boot, 'restore_default') as mock_grub:
            res_tampered = engine.recover()
        mock_acc.assert_not_called()
        mock_grub.assert_not_called()
        self.assertEqual(res_tampered['state'], 'recovery-failed')
        self.assertIn('do not match', res_tampered['error'])
        atomic(tx_dep_path, orig_dep)

        # 6. Successful rollback retry clears stale `error` from status.json!
        boot_state['id'] = 'boot-4'
        res_rb_clean = engine.recover()
        self.assertEqual(res_rb_clean['state'], 'rolled-back')
        self.assertEqual(res_rb_clean['error'], '')
        self.assertEqual(engine.update_status()['error'], '')

        # 7. Invalid good.json (empty, malformed, wrong snapshotId, symlink) MUST NOT skip
        #    health checks or commit GRUB; only a valid matching good.json allows idempotent confirm!
        good_path = state / 'transactions' / rec['id'] / 'good.json'
        for label, setup_fn in (
            ('empty', lambda: good_path.write_text('')),
            ('malformed', lambda: good_path.write_text('{bad-json')),
            ('wrong-snapshot', lambda: atomic(good_path, {'at': 1, 'snapshotId': 'other-snap'})),
            ('symlink', lambda: (good_path.unlink(missing_ok=True),
                                 os.symlink(state / 'status.json', good_path))),
        ):
            with self.subTest(invalid_good=label):
                atomic(state / 'pending.json', pending_clean)
                (state / 'arch-boot-journal.json').unlink(missing_ok=True)
                good_path.unlink(missing_ok=True)
                setup_fn()
                health_calls.clear()
                res_invalid_good = engine.recover()
                self.assertEqual(res_invalid_good['state'], 'awaiting-login')
                self.assertIn('system', health_calls)
                self.assertTrue((state / 'pending.json').is_file())
        good_path.unlink(missing_ok=True)

        # Health-failure rollback failing mid-GRUB preserves inner rollback lock (rolledBackAt + current bootId)!
        atomic(state / 'pending.json', pending_clean)
        fail_modes.add('system')
        with patch.object(arch_boot, 'generate_grub_cfg', side_effect=Failure('mid-grub fail')):
            res_mid_grub = engine.recover()
        fail_modes.clear()
        self.assertEqual(res_mid_grub['state'], 'recovery-failed')
        mid_grub_pending = json.loads((state / 'pending.json').read_text())
        self.assertEqual(mid_grub_pending['bootId'], 'boot-4')
        self.assertIn('rolledBackAt', mid_grub_pending)

        # Valid matching good.json finishes confirmation idempotently without desktop-required!
        atomic(state / 'pending.json', pending_clean)
        (state / 'arch-boot-journal.json').unlink(missing_ok=True)
        atomic(good_path, {'at': int(clock['t']), 'snapshotId': rec['snapshotId']})
        engine.status(state='done', bootArmed=False, error='old error')
        fail_modes.add('desktop-required')
        health_calls.clear()
        res_idemp = engine.recover()
        fail_modes.clear()
        self.assertEqual(res_idemp['state'], 'done')
        self.assertEqual(res_idemp['error'], '')
        self.assertNotIn('desktop-required', health_calls)
        self.assertFalse((state / 'pending.json').exists())

        # 8. Orphan journal recovery:
        #    8a. Crash window right after journal.unlink() inside recover_boot_journal keeps a
        #        durable recovery lock at pending.json so password.py STILL fails closed, AND
        #        auto-heals to idle on the next recover() once GRUB positively matches active_id!
        active_state['id'] = self.active_id
        arch_boot.restore_default(
            efi_dir, self.active_id,
            journal_path=state / 'arch-boot-journal.json',
            lock_path=state / 'boot.lock',
        )
        engine.status(state='awaiting-boot', bootArmed=True, error='')
        atomic(state / 'arch-boot-journal.json', {
            'schema': 1, 'phase': 'armed',
            'candidate': rec['snapshotId'], 'previous': self.active_id, 'bootId': 'boot-1',
        })
        real_recover_j = arch_boot.recover_boot_journal

        def _crash_after_unlink(*args, **kwargs):
            real_recover_j(*args, **kwargs)
            raise BaseException('simulated power loss')

        with patch.object(arch_boot, 'recover_boot_journal', side_effect=_crash_after_unlink):
            with self.assertRaisesRegex(BaseException, 'simulated power loss'):
                engine.recover()
        # Journal is gone, but durable recovery guard lock MUST still be on disk!
        self.assertFalse((state / 'arch-boot-journal.json').exists())
        self.assertTrue((state / 'pending.json').is_file())
        arch_release = self.root / 'arch-rel-wave12.json'
        arch_release.write_text(json.dumps({'schema': 1, 'base': 'arch', 'version': '2.0.0'}))
        with patch.dict(os.environ, {'CYBEXOS_RELEASE_FILE': str(arch_release)}):
            with self.assertRaises(Failure):
                password._require_not_awaiting_arch_boot(state / 'pending.json')

        # Next recover() auto-heals our own pre-replay guard once journal is gone and GRUB matches!
        res_auto_heal = engine.recover()
        self.assertEqual(res_auto_heal['state'], 'idle')
        self.assertFalse((state / 'pending.json').exists())
        self.assertFalse(engine.update_status().get('bootArmed'))

        #    8b. Clean orphan fallback recovery persists idle status BEFORE unlinking guard lock!
        engine.status(state='awaiting-boot', bootArmed=True, error='')
        atomic(state / 'arch-boot-journal.json', {
            'schema': 1, 'phase': 'armed',
            'candidate': rec['snapshotId'], 'previous': self.active_id, 'bootId': 'boot-1',
        })
        status_at_unlink = {}
        orig_unlink = Path.unlink

        def _spy_unlink(path_self, *args, **kwargs):
            if path_self == state / 'pending.json':
                status_at_unlink['doc'] = json.loads((state / 'status.json').read_text())
            return orig_unlink(path_self, *args, **kwargs)

        with patch.object(Path, 'unlink', autospec=True, side_effect=_spy_unlink):
            res_orphan_ok = engine.recover()
        self.assertEqual(res_orphan_ok['state'], 'idle')
        self.assertEqual(status_at_unlink.get('doc', {}).get('state'), 'idle')
        self.assertFalse(status_at_unlink.get('doc', {}).get('bootArmed'))
        st_after_orphan = engine.update_status()
        self.assertEqual(st_after_orphan['state'], 'idle')
        self.assertFalse(st_after_orphan.get('bootArmed'))
        self.assertFalse((state / 'pending.json').exists())

    def test_update_status_rereads_status_on_fast_worker_failure(self):
        state = self.root / 'state-fast-fail-race'
        state.mkdir(parents=True)
        engine = staging.ArchStagingEngine(
            state=state,
            live_root=self.live_root,
            efi_dir=self.root / 'efi',
            policy=self.live_root / 'etc/cybexos/update.json',
            release=self.live_root / 'etc/cybexos/release.json',
        )
        req_id = 'a' * 32
        atomic(state / 'status.json', {
            'schema': 1, 'base': 'arch', 'state': 'discovering',
            'requestId': req_id, 'transaction': 'tx-fast-fail',
            'phase': 'Checking disk space', 'error': '',
            'startedAt': 100.0, 'updatedAt': 100.0,
        })
        req_dir = state / 'request-status'
        req_dir.mkdir(parents=True)
        atomic(req_dir / f'{req_id}.json', {
            'action': 'stage', 'state': 'failed', 'error': 'Not enough free space',
            'createdAt': 100.0, 'finishedAt': 100.1,
        })
        atomic(state / 'update-request.json', {'id': req_id})

        # Simulate worker writing failed status.json during pacman_local_digest(),
        # after update_status()'s initial read but before request_status().
        real_digest = arch_software.pacman_local_digest

        def _finish_during_digest(root_path):
            atomic(state / 'status.json', {
                'schema': 1, 'base': 'arch', 'state': 'failed',
                'requestId': req_id, 'transaction': 'tx-fast-fail',
                'phase': 'Staging failed; running system was not changed',
                'error': 'Not enough free space',
                'startedAt': 100.0, 'updatedAt': 100.1, 'finishedAt': 100.1,
            })
            return real_digest(root_path)

        with patch.object(arch_software, 'pacman_local_digest', side_effect=_finish_during_digest):
            st = engine.update_status()
        self.assertEqual(st['state'], 'failed')
        self.assertEqual(st['error'], 'Not enough free space')

    def test_automatic_refresh_skips_same_arch_snapshot_and_recover_distinguishes_started_trial(self):
        import copy
        from cybexos import automatic as shared_automatic
        from cybexos import cli_format

        # 1. automatic.refresh() does not re-stage an identical Arch snapshot after 3 days.
        now_ts = 10_000_000.0
        current = {
            'base': 'arch',
            'state': 'ready',
            'scope': 'both',
            'availableVersion': '1.0.71',
            'finishedAt': now_ts - shared_automatic.OUTDATED_SECONDS - 10,
            'inputs': {'arch': {'snapshot': 'gen-4'}},
            'requestId': 'req-auto',
        }
        discovery = {
            'base': 'arch',
            'arch': {'state': 'available', 'available': 'gen-4'},
            'upstream': {'state': 'available', 'available': 'gen-4'},
            'cybexos': {'state': 'current', 'available': '1.0.71'},
            'apps': {'state': 'current'},
        }
        self.assertIsNone(shared_automatic.refresh(current, discovery, {'req-auto'}, now_ts))
        discovery_newer = copy.deepcopy(discovery)
        discovery_newer['arch']['available'] = 'gen-5'
        discovery_newer['upstream']['available'] = 'gen-5'
        self.assertIsNotNone(shared_automatic.refresh(current, discovery_newer, {'req-auto'}, now_ts))

        # 2. cli_format renders Arch label, held state, and cybexosVersion history.
        self.assertEqual(cli_format.COMPONENT_LABELS['arch'], 'Arch Linux')
        hist = cli_format.format_update_history(
            [{'id': 'a' * 32, 'createdAt': 1_700_000_000, 'cybexosVersion': '1.0.77', 'good': True}],
            style=cli_format.Style(enabled=False),
        )
        self.assertIn('1.0.77', hist)
        held_overview = cli_format.format_status_overview(
            {'version': '1.0.77', 'channel': 'stable', 'base': 'arch', 'arch': 'gen-4',
             'updates': {'state': 'held', 'phase': 'Paused while snapshot is checked'}},
            style=cli_format.Style(enabled=False),
        )
        self.assertIn('Arch Linux gen-4', held_overview)
        self.assertIn('Paused while snapshot is checked', held_overview)

        # 3. recover() records trialStarted and reports accurate phase if powered off before login confirm.
        state = self.root / 'state-trial-started'
        state.mkdir(parents=True)
        efi_dir = self.root / 'efi-trial-started'
        efi_dir.mkdir(parents=True)
        arch_boot.install_snapshot_blobs(
            efi_dir, self.live_root, self.active_id, cybexos_version='1.0.71',
            kernel_version='7.3.9', root_uuid='u1',
        )
        cand_root = self.root / 'cand-trial-started'
        cand_root.mkdir()
        (cand_root / 'boot').mkdir()
        (cand_root / 'boot/vmlinuz-linux').write_bytes(b'k2')
        (cand_root / 'boot/initramfs-linux.img').write_bytes(b'i2')
        arch_boot.install_snapshot_blobs(
            efi_dir, cand_root, 'tx1234', cybexos_version='1.0.71',
            kernel_version='7.3.9', root_uuid='u1',
        )
        arch_boot.arm_trial(
            efi_dir, 'tx1234', self.active_id,
            journal_path=state / 'arch-boot-journal.json', lock_path=state / 'boot.lock', boot_id='boot-1',
        )
        tx_dir = state / 'transactions' / ('b' * 32)
        tx_dir.mkdir(parents=True)
        atomic(state / 'pending.json', {
            'schema': 1, 'id': 'b' * 32, 'phase': 'boot',
            'snapshotId': 'tx1234', 'previousSnapshotId': self.active_id, 'bootId': 'boot-1',
        }, 0o600)
        boot_state = {'active': 'tx1234', 'boot': 'boot-2'}
        engine = staging.ArchStagingEngine(
            state=state, live_root=self.live_root, efi_dir=efi_dir,
            policy=self.live_root / 'etc/cybexos/update.json',
            release=self.live_root / 'etc/cybexos/release.json',
            active_root_fn=lambda: boot_state['active'],
            boot_id_fn=lambda: boot_state['boot'],
            health_check_fn=lambda mode: None,
            check_grub_script=False,
        )
        # First boot into trial root passes system health -> marks trialStarted=True.
        st_trial = engine.recover()
        self.assertEqual(st_trial['state'], 'awaiting-login')
        self.assertTrue(json.loads((state / 'pending.json').read_text()).get('trialStarted'))
        # Power off before desktop confirm -> next boot starts previous root.
        boot_state['active'] = self.active_id
        boot_state['boot'] = 'boot-3'
        st_rb = engine.recover()
        self.assertEqual(st_rb['state'], 'rolled-back')
        self.assertIn('did not complete desktop sign-in', st_rb['phase'])


if __name__ == '__main__':
    unittest.main()
