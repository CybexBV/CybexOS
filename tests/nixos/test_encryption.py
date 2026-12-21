"""Exercise storage ancestry, including layouts that must refuse autologin."""
import importlib.machinery
import importlib.util
import json
from pathlib import Path
import stat
import unittest
from unittest.mock import patch


loader = importlib.machinery.SourceFileLoader('encryption_guard', str(
    Path(__file__).resolve().parents[2] / 'lifecycle/bin/cybexos-verify-encryption'))
spec = importlib.util.spec_from_loader(loader.name, loader)
guard = importlib.util.module_from_spec(spec)
loader.exec_module(guard)


class EncryptionTests(unittest.TestCase):
    def ancestry(self, nodes):
        return patch.object(guard, 'output', return_value=json.dumps({'blockdevices': nodes}))

    def test_crypt_and_lvm_above_crypt(self):
        for tree in ([{'type': 'crypt'}], [{'type': 'lvm', 'children': [{'type': 'crypt'}]}]):
            with self.ancestry(tree):
                self.assertTrue(guard.encrypted_device('/dev/mapper/root'))

    def test_plaintext_or_one_plain_raid_branch_refused(self):
        for tree in ([], [{'type': 'part', 'children': [{'type': 'disk'}]}],
                     [{'type': 'raid1', 'children': [{'type': 'crypt'}, {'type': 'part'}]}]):
            with self.ancestry(tree):
                self.assertFalse(guard.encrypted_device('/dev/md0'))

    def test_every_btrfs_member_must_be_encrypted(self):
        mount = json.dumps({'filesystems': [{'fstype': 'btrfs', 'source': '/dev/mapper/a[/home]'}]})
        members = 'devid 1 size 100 used 20 path /dev/mapper/a\ndevid 2 size 100 used 20 path /dev/sdb1'
        with patch.object(guard, 'output', side_effect=[mount, members]), \
                patch.object(guard, 'encrypted_device', side_effect=[True, False]) as prove:
            self.assertFalse(guard.encrypted('/home'))
            self.assertEqual(prove.call_count, 2)

    def test_btrfs_missing_members_refused(self):
        mount = json.dumps({'filesystems': [{'fstype': 'btrfs', 'source': '/dev/mapper/a'}]})
        with patch.object(guard, 'output', side_effect=[mount, 'missing devices']):
            self.assertFalse(guard.encrypted('/'))

    def test_btrfs_subdirectory_queries_mountpoint_target(self):
        mount = json.dumps({
            'filesystems': [{'target': '/var', 'fstype': 'btrfs', 'source': '/dev/mapper/cryptroot[/@var]'}],
        })
        members = 'devid 1 size 100 used 20 path /dev/mapper/cryptroot'
        with patch.object(guard, 'output', side_effect=[mount, members]) as out, \
                patch.object(guard, 'encrypted_device', return_value=True) as prove:
            self.assertTrue(guard.encrypted('/var/lib/cybexos/secrets'))
            self.assertEqual(
                out.call_args_list[1],
                unittest.mock.call('btrfs', 'filesystem', 'show', '--raw', '/var'),
            )
            prove.assert_called_once_with('/dev/mapper/cryptroot')

    def test_extra_persistent_mount_refused_but_esp_exempt(self):
        mounts = {'filesystems': [{'target': '/boot', 'fstype': 'vfat'},
                                  {'target': '/srv/private', 'fstype': 'ext4'}]}
        with patch.object(guard, 'output', return_value=json.dumps(mounts)), \
                patch.object(guard, 'encrypted', side_effect=lambda p: p != '/srv/private') as prove:
            with self.assertRaisesRegex(ValueError, '/srv/private'):
                guard.verify()
            self.assertNotIn(unittest.mock.call('/boot'), prove.call_args_list)

    def test_arch_efi_vfat_exempt_but_non_fat_efi_refused(self):
        for fstype in ('vfat', 'fat', 'fat32'):
            mounts = {'filesystems': [{'target': '/efi', 'fstype': fstype}]}
            with self.subTest(fstype=fstype), \
                    patch.object(guard, 'output', return_value=json.dumps(mounts)), \
                    patch.object(guard, 'encrypted', side_effect=lambda p: p != '/efi') as prove, \
                    patch.object(
                        Path, 'read_text', return_value='Filename Type Size Used Priority\n',
                    ):
                guard.verify()
                self.assertNotIn(unittest.mock.call('/efi'), prove.call_args_list)

        non_fat = {'filesystems': [{'target': '/efi', 'fstype': 'ext4'}]}
        with patch.object(guard, 'output', return_value=json.dumps(non_fat)), \
                patch.object(guard, 'encrypted', side_effect=lambda p: p != '/efi'):
            with self.assertRaisesRegex(ValueError, '/efi'):
                guard.verify()

    def test_swap_device_swapfile_and_zram(self):
        mounts = json.dumps({'filesystems': []})
        swaps = 'Filename Type Size Used Priority\n/dev/zram0 partition 1 0 1\n/dev/sda3 partition 1 0 1\n/swapfile file 1 0 1\n'
        with patch.object(guard, 'output', return_value=mounts), \
                patch.object(guard, 'encrypted', return_value=True) as filesystem, \
                patch.object(guard, 'encrypted_device', return_value=True) as device, \
                patch.object(Path, 'read_text', return_value=swaps), \
                patch.object(Path, 'stat', side_effect=[type('S', (), {'st_mode': stat.S_IFBLK})(),
                                                       type('S', (), {'st_mode': stat.S_IFREG})()]):
            guard.verify()
            device.assert_called_once_with('/dev/sda3')
            filesystem.assert_any_call('/swapfile')

    def test_verify_deduplicates_btrfs_subvolumes_and_block_devices_fail_closed(self):
        # 7 Btrfs subvolumes on one LUKS device + /efi vfat, with /var/lib/cybexos/secrets
        # as a subdirectory under /var: only 5 total subprocesses (2 findmnt --list,
        # 1 findmnt --target for the subdirectory, 1 btrfs filesystem show, 1 lsblk).
        mounts = {
            'filesystems': [
                {'target': '/', 'source': '/dev/mapper/cryptroot[/@]', 'fstype': 'btrfs', 'options': 'rw'},
                {'target': '/home', 'source': '/dev/mapper/cryptroot[/@home]', 'fstype': 'btrfs', 'options': 'rw'},
                {'target': '/var', 'source': '/dev/mapper/cryptroot[/@var]', 'fstype': 'btrfs', 'options': 'rw'},
                {'target': '/nix', 'source': '/dev/mapper/cryptroot[/@nix]', 'fstype': 'btrfs', 'options': 'rw'},
                {'target': '/tmp', 'source': '/dev/mapper/cryptroot[/@tmp]', 'fstype': 'btrfs', 'options': 'rw'},
                {'target': '/data', 'source': '/dev/mapper/cryptroot[/@data]', 'fstype': 'btrfs', 'options': 'rw'},
                {'target': '/efi', 'source': '/dev/nvme0n1p1', 'fstype': 'vfat', 'options': 'rw'},
            ],
        }
        calls = []

        def fake_output(*args):
            calls.append(args)
            if args[0] == 'findmnt' and '--list' in args:
                return json.dumps(mounts)
            if args[0] == 'findmnt' and '--target' in args:
                return json.dumps({
                    'filesystems': [{'target': '/var', 'source': '/dev/mapper/cryptroot[/@var]', 'fstype': 'btrfs'}],
                })
            if args[0] == 'btrfs':
                return 'devid 1 size 500GiB used 20GiB path /dev/mapper/cryptroot'
            if args[0] == 'lsblk':
                return json.dumps({'blockdevices': [{'name': '/dev/mapper/cryptroot', 'type': 'crypt'}]})
            raise AssertionError(f'unexpected command: {args}')

        with patch.object(guard, 'output', side_effect=fake_output), \
                patch.object(Path, 'read_text', return_value='Filename Type Size Used Priority\n'):
            guard.verify()
        self.assertEqual(len(calls), 5)
        self.assertEqual(sum(c[0] == 'findmnt' for c in calls), 3)
        self.assertEqual(sum(c[0] == 'btrfs' for c in calls), 1)
        self.assertEqual(sum(c[0] == 'lsblk' for c in calls), 1)

        # Fail closed when a second Btrfs member is unencrypted.
        def fake_mixed_btrfs(*args):
            if args[0] == 'btrfs':
                return (
                    'devid 1 size 500GiB used 20GiB path /dev/mapper/cryptroot\n'
                    'devid 2 size 500GiB used 20GiB path /dev/sdb1'
                )
            if args[0] == 'lsblk':
                dev = args[-1]
                kind = 'crypt' if dev == '/dev/mapper/cryptroot' else 'part'
                return json.dumps({'blockdevices': [{'name': dev, 'type': kind}]})
            return fake_output(*args)

        with patch.object(guard, 'output', side_effect=fake_mixed_btrfs), \
                patch.object(Path, 'read_text', return_value='Filename Type Size Used Priority\n'):
            with self.assertRaisesRegex(ValueError, 'not proven encrypted'):
                guard.verify()

    def test_verify_fails_closed_on_pseudo_fs_overmount(self):
        real_mounts = {
            'filesystems': [
                {'target': '/', 'source': '/dev/mapper/cryptroot[/@]', 'fstype': 'btrfs', 'options': 'rw'},
                {'target': '/home', 'source': '/dev/mapper/cryptroot[/@home]', 'fstype': 'btrfs', 'options': 'rw'},
                {'target': '/var', 'source': '/dev/mapper/cryptroot[/@var]', 'fstype': 'btrfs', 'options': 'rw'},
            ],
        }
        all_mounts = {
            'filesystems': [
                *real_mounts['filesystems'],
                {'target': '/home', 'source': 'tmpfs', 'fstype': 'tmpfs', 'options': 'rw'},
            ],
        }

        def fake_output(*args):
            if args[0] == 'findmnt' and '--real' in args:
                return json.dumps(real_mounts)
            if args[0] == 'findmnt' and '--list' in args:
                return json.dumps(all_mounts)
            if args[0] == 'findmnt' and '--target' in args:
                target = args[-1]
                if target == '/home':
                    return json.dumps({'filesystems': [{'target': '/home', 'source': 'tmpfs', 'fstype': 'tmpfs'}]})
                return json.dumps({'filesystems': [{'target': '/var', 'source': '/dev/mapper/cryptroot[/@var]', 'fstype': 'btrfs'}]})
            if args[0] == 'btrfs':
                return 'devid 1 size 500GiB used 20GiB path /dev/mapper/cryptroot'
            if args[0] == 'lsblk':
                if args[-1] == 'tmpfs':
                    return json.dumps({'blockdevices': []})
                return json.dumps({'blockdevices': [{'name': '/dev/mapper/cryptroot', 'type': 'crypt'}]})
            raise AssertionError(f'unexpected command: {args}')

        with patch.object(guard, 'output', side_effect=fake_output), \
                patch.object(Path, 'read_text', return_value='Filename Type Size Used Priority\n'):
            with self.assertRaisesRegex(ValueError, '/home is not proven encrypted'):
                guard.verify()


if __name__ == '__main__':
    unittest.main()
