"""Hermetic unit tests for Arch Linux Btrfs snapshot lifecycle and space checks."""
from __future__ import annotations

from pathlib import Path
import shutil
import sys
import tempfile
from types import SimpleNamespace
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'lifecycle'))

from cybexos.backends.arch import btrfs
from cybexos.common import Failure


SAMPLE_BTRFS_USAGE_OK = """Overall:
    Device size:                 500000000000
    Device allocated:            100000000000
    Device unallocated:          400000000000
    Device missing:                         0
    Used:                         80000000000
    Free (estimated):            420000000000      (min: 220000000000)

Data,single: Size:96000000000, Used:78000000000 (81.25%)
   /dev/mapper/cryptroot      96000000000

Metadata,DUP: Size:2000000000, Used:1000000000 (50.00%)
   /dev/mapper/cryptroot       4000000000

System,DUP: Size:33554432, Used:16384 (0.05%)
   /dev/mapper/cryptroot         67108864
"""

SAMPLE_BTRFS_USAGE_LOW_META = """Overall:
    Device size:                 100000000000
    Device allocated:            100000000000
    Device unallocated:                     0
    Used:                         85000000000
    Free (estimated):             15000000000      (min: 15000000000)

Data,single: Size:98000000000, Used:83000000000 (84.69%)
Metadata,DUP: Size:1000000000, Used:950000000 (95.00%)
"""

SAMPLE_BTRFS_USAGE_LOW_DATA = """Overall:
    Device size:                 100000000000
    Device allocated:             99000000000
    Device unallocated:            1000000000
    Used:                         98000000000
    Free (estimated):              1000000000      (min: 1000000000)

Data,single: Size:97000000000, Used:97000000000 (100.00%)
Metadata,DUP: Size:1000000000, Used:200000000 (20.00%)
"""


class ArchBtrfsTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='cybexos-arch-btrfs-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

    def test_valid_root_id_and_subvol_names(self):
        self.assertEqual(btrfs.valid_root_id('abc123'), 'abc123')
        self.assertEqual(btrfs.subvol_name('abc123'), '@roots/abc123')
        self.assertEqual(btrfs.subvol_name('abc123', base=True), '@roots/abc123-base')
        self.assertEqual(btrfs.root_id_from_subvol('/@roots/snap-01'), 'snap-01')

        for bad in ('', '.', '..', '../evil', 'a/b', '@var', 'bad id'):
            with self.subTest(bad=bad):
                with self.assertRaises(Failure):
                    btrfs.valid_root_id(bad)

        with self.assertRaises(Failure):
            btrfs.root_id_from_subvol('/@var')

    def test_active_root_detection_from_mountinfo_and_findmnt_fallback(self):
        mountinfo = self.root / 'mountinfo'
        mountinfo.write_text(
            '29 1 0:25 /@roots/snap001 / rw,relatime shared:1 - btrfs '
            '/dev/mapper/cryptroot rw,compress=zstd:3,subvolid=257,subvol=/@roots/snap001\n'
            '30 29 0:25 /@var /var rw,relatime shared:2 - btrfs '
            '/dev/mapper/cryptroot rw,subvol=/@var\n'
        )
        self.assertEqual(btrfs.active_root_subvol(mountinfo_path=mountinfo), '@roots/snap001')
        self.assertEqual(btrfs.active_root_id(mountinfo_path=mountinfo), 'snap001')

        # Fallback to findmnt when mountinfo has no btrfs root.
        non_btrfs = self.root / 'mountinfo-ext4'
        non_btrfs.write_text('29 1 8:2 / / rw - ext4 /dev/sda2 rw\n')
        calls = []

        def fake_run(*args, **kwargs):
            calls.append(args)
            return '/dev/mapper/cryptroot[/@roots/snap002] rw,subvol=/@roots/snap002\n'

        self.assertEqual(
            btrfs.active_root_id(mountinfo_path=non_btrfs, run=fake_run),
            'snap002',
        )
        self.assertEqual(calls[0][0], 'findmnt')

    def test_check_space_verifies_data_metadata_and_efi(self):
        def fake_statvfs_ok(_path):
            return SimpleNamespace(f_frsize=4096, f_blocks=131072, f_bavail=65536)  # 256 MiB free

        result = btrfs.check_space(
            '/', '/efi',
            run=lambda *a, **kw: SAMPLE_BTRFS_USAGE_OK,
            statvfs=fake_statvfs_ok,
        )
        self.assertEqual(result['rootFree'], 420000000000)
        self.assertGreater(result['metadataFree'], btrfs.DEFAULT_MIN_METADATA_BYTES)
        self.assertEqual(result['efiFree'], 65536 * 4096)

        # Low data space fails closed.
        with self.assertRaisesRegex(Failure, 'Not enough free space on the system disk'):
            btrfs.check_space(
                '/', '/efi',
                run=lambda *a, **kw: SAMPLE_BTRFS_USAGE_LOW_DATA,
                statvfs=fake_statvfs_ok,
            )

        # Low metadata space fails closed even when data has 15 GiB free.
        with self.assertRaisesRegex(Failure, 'Not enough Btrfs metadata space'):
            btrfs.check_space(
                '/', '/efi',
                run=lambda *a, **kw: SAMPLE_BTRFS_USAGE_LOW_META,
                statvfs=fake_statvfs_ok,
            )

        # Low /efi FAT32 space fails closed.
        def fake_statvfs_low(_path):
            return SimpleNamespace(f_frsize=4096, f_blocks=131072, f_bavail=4096)  # 16 MiB free

        with self.assertRaisesRegex(Failure, 'EFI system partition'):
            btrfs.check_space(
                '/', '/efi',
                run=lambda *a, **kw: SAMPLE_BTRFS_USAGE_OK,
                statvfs=fake_statvfs_low,
            )

    def test_snapshot_create_and_protected_deletion_guards(self):
        roots = self.root / '@roots'
        active = roots / 'cur01'
        active.mkdir(parents=True)
        calls = []

        def fake_run(*args, **kwargs):
            calls.append(args)
            if args[:3] == ('btrfs', 'subvolume', 'snapshot'):
                dest = Path(args[-1])
                dest.mkdir(parents=True)
                return ''
            if args[:3] == ('btrfs', 'subvolume', 'list'):
                return ''
            if args[:3] == ('btrfs', 'subvolume', 'delete'):
                Path(args[-1]).rmdir()
                return ''
            return ''

        base = btrfs.snapshot(active, roots / 'cur01-base', readonly=True, run=fake_run)
        self.assertTrue(base.is_dir())
        self.assertIn('-r', calls[0])

        cand = btrfs.snapshot(active, roots / 'old99', readonly=False, run=fake_run)
        self.assertTrue(cand.is_dir())

        # Protected roots (active, its -base, protected_ids, persistent subvols) are refused.
        for protected_path in (active, base, self.root / '@var', self.root / '@home'):
            with self.subTest(path=protected_path.name):
                with self.assertRaisesRegex(Failure, 'protected'):
                    btrfs.delete_snapshot(
                        protected_path,
                        protected_ids={'keep01'},
                        active_id='cur01',
                        run=fake_run,
                    )

        with self.assertRaisesRegex(Failure, 'protected'):
            btrfs.delete_snapshot(
                roots / 'keep01-base',
                protected_ids={'keep01'},
                active_id='cur01',
                run=fake_run,
            )

        # Unprotected snapshot deletes cleanly.
        self.assertTrue(
            btrfs.delete_snapshot(cand, protected_ids={'keep01'}, active_id='cur01', run=fake_run)
        )
        self.assertFalse(cand.exists())

    def test_nested_subvolume_guard(self):
        roots = self.root / '@roots'
        target = roots / 'old-nested'
        (target / 'var/lib/machines').mkdir(parents=True)
        (target / 'var/lib/machines/deep').mkdir(parents=True)
        calls = []

        def fake_run(*args, **kwargs):
            calls.append(args)
            if args[:3] == ('btrfs', 'subvolume', 'list'):
                # Real Btrfs returns paths relative to subvolid=5 (`@roots/<snap>/...`).
                return (
                    'ID 301 gen 44 top level 257 path @roots/old-nested/var/lib/machines\n'
                    'ID 302 gen 45 top level 301 path @roots/old-nested/var/lib/machines/deep\n'
                )
            if args[:3] == ('btrfs', 'subvolume', 'delete'):
                p = Path(args[-1])
                if p.exists():
                    shutil.rmtree(p)
                return ''
            return ''

        # Refused by default when nested subvolume exists.
        with self.assertRaisesRegex(Failure, 'nested Btrfs subvolumes'):
            btrfs.delete_snapshot(target, active_id='cur01', run=fake_run)

        # With allow_nested=True, subvolid=5-relative paths resolve via roots_dir.parent
        # and delete deepest nested subvolume first before parent.
        deleted = btrfs.delete_snapshot(
            target, active_id='cur01', run=fake_run, allow_nested=True,
        )
        self.assertTrue(deleted)
        delete_calls = [c[-1] for c in calls if c[:3] == ('btrfs', 'subvolume', 'delete')]
        self.assertEqual(
            delete_calls,
            [
                str(target / 'var/lib/machines/deep'),
                str(target / 'var/lib/machines'),
                str(target),
            ],
        )

    def test_toplevel_roots_mounts_subvolid5_privately_and_unmounts_on_error(self):
        mountpoint = self.root / 'run-btrfs'
        empty_mountinfo = self.root / 'mountinfo-empty'
        empty_mountinfo.write_text('')
        calls = []

        def fake_run(*args, **kwargs):
            calls.append(args)
            if args[0] == 'findmnt':
                return '/dev/mapper/cryptroot[/@roots/snap1]\n'
            if args[0] == 'mount':
                (Path(args[-1]) / '@roots').mkdir(parents=True, exist_ok=True)
                return ''
            return ''

        # Default path mounts subvolid=5 with nosuid,nodev (exec allowed!) and unmounts on error.
        with self.assertRaisesRegex(RuntimeError, 'boom'):
            with btrfs.toplevel_roots(
                None, mountpoint=mountpoint, run=fake_run, mountinfo_path=empty_mountinfo,
            ) as roots:
                self.assertEqual(roots, mountpoint / '@roots')
                raise RuntimeError('boom')

        self.assertEqual(calls[0][:4], ('findmnt', '-n', '-o', 'SOURCE'))
        self.assertEqual(
            calls[1],
            (
                'mount', '-t', 'btrfs', '-o', 'nosuid,nodev,subvolid=5',
                '/dev/mapper/cryptroot', str(mountpoint),
            ),
        )
        self.assertEqual(calls[2], ('umount', str(mountpoint)))

        # Pre-existing matching subvolid=5 mount is reused WITHOUT stacking mount or unmounting it!
        lingering = self.root / 'run-btrfs-lingering'
        (lingering / '@roots').mkdir(parents=True)
        lingering_info = self.root / 'mountinfo-lingering'
        lingering_info.write_text(
            f'45 1 0:25 / {lingering} rw,nosuid,nodev - btrfs '
            '/dev/mapper/cryptroot rw,subvolid=5,subvol=/\n'
        )
        calls.clear()
        with btrfs.toplevel_roots(
            None, mountpoint=lingering, run=fake_run, mountinfo_path=lingering_info,
        ) as roots:
            self.assertEqual(roots, lingering / '@roots')
        self.assertFalse(any(c[0] == 'mount' for c in calls))
        self.assertFalse(any(c[0] == 'umount' for c in calls))

        # Pre-existing mount with different device alias matching via Btrfs UUID is accepted safely.
        uuid_match_info = self.root / 'mountinfo-uuid-match'
        uuid_match_info.write_text(
            f'45 1 0:25 / {lingering} rw,nosuid,nodev - btrfs '
            '/dev/dm-0 rw,subvolid=5,subvol=/\n'
        )
        uuid_calls = []

        def fake_run_uuid(*args, **kwargs):
            uuid_calls.append(args)
            if args[:4] == ('findmnt', '-n', '-o', 'SOURCE'):
                return '/dev/mapper/cryptroot[/@roots/snap1]\n'
            if args[:4] == ('findmnt', '-n', '-o', 'UUID'):
                return '11111111-2222-3333-4444-555555555555\n'
            return ''

        with btrfs.toplevel_roots(
            None, mountpoint=lingering, run=fake_run_uuid, mountinfo_path=uuid_match_info,
        ) as roots:
            self.assertEqual(roots, lingering / '@roots')
        self.assertFalse(any(c[0] == 'mount' for c in uuid_calls))
        self.assertFalse(any(c[0] == 'umount' for c in uuid_calls))

        # Unrelated mount occupying mountpoint (different device, wrong fstype, wrong subvol,
        # or noexec) fails closed and NEVER calls umount!
        bad_mountinfos = [
            (
                'different device',
                f'45 1 0:26 / {lingering} rw,nosuid,nodev - btrfs '
                '/dev/sdb2 rw,subvolid=5,subvol=/\n',
            ),
            (
                'unexpected filesystem',
                f'45 1 8:2 / {lingering} rw,nosuid,nodev - ext4 /dev/mapper/cryptroot rw\n',
            ),
            (
                'unexpected filesystem',
                f'45 1 0:25 /@roots/snap1 {lingering} rw,nosuid,nodev - btrfs '
                '/dev/mapper/cryptroot rw,subvolid=257,subvol=/@roots/snap1\n',
            ),
            (
                'noexec',
                f'45 1 0:25 / {lingering} rw,nosuid,nodev,noexec - btrfs '
                '/dev/mapper/cryptroot rw,subvolid=5,subvol=/\n',
            ),
        ]
        for idx, (pattern, line) in enumerate(bad_mountinfos):
            bad_info = self.root / f'mountinfo-bad-{idx}'
            bad_info.write_text(line)
            calls.clear()
            with self.subTest(pattern=pattern, idx=idx):
                with self.assertRaisesRegex(Failure, pattern):
                    with btrfs.toplevel_roots(
                        None, mountpoint=lingering, run=fake_run, mountinfo_path=bad_info,
                    ):
                        pass
                self.assertFalse(any(c[0] == 'umount' for c in calls))

        # umount failure surfaces cleanly instead of being silently suppressed.
        def fake_run_umount_fail(*args, **kwargs):
            if args[0] == 'findmnt':
                return '/dev/mapper/cryptroot\n'
            if args[0] == 'mount':
                (Path(args[-1]) / '@roots').mkdir(parents=True, exist_ok=True)
                return ''
            if args[0] == 'umount':
                raise Failure('target is busy')
            return ''

        with self.assertRaisesRegex(Failure, 'Could not unmount'):
            with btrfs.toplevel_roots(
                None,
                mountpoint=self.root / 'run-btrfs-busy',
                run=fake_run_umount_fail,
                mountinfo_path=empty_mountinfo,
            ):
                pass

        # Missing @roots inside mounted top-level fails closed and still unmounts.
        calls.clear()
        empty_mount = self.root / 'run-btrfs-empty'

        def fake_run_empty(*args, **kwargs):
            calls.append(args)
            if args[0] == 'findmnt':
                return '/dev/mapper/cryptroot\n'
            return ''

        with self.assertRaisesRegex(Failure, '@roots'):
            with btrfs.toplevel_roots(
                None, mountpoint=empty_mount, run=fake_run_empty, mountinfo_path=empty_mountinfo,
            ):
                pass
        self.assertEqual(calls[-1], ('umount', str(empty_mount)))

        # Custom test roots_dir yields directly without mounting; '/' is refused.
        custom = self.root / 'custom-roots'
        custom.mkdir()
        calls.clear()
        with btrfs.toplevel_roots(custom, run=fake_run) as yielded:
            self.assertEqual(yielded, custom)
        self.assertEqual(calls, [])

        with self.assertRaisesRegex(Failure, 'Refusing to use /'):
            with btrfs.toplevel_roots('/', run=fake_run):
                pass


if __name__ == '__main__':
    unittest.main()
