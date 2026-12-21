"""Hermetic unit tests for Arch ESP blob store, standalone GRUB, grub.cfg and recovery journal."""
from __future__ import annotations

from pathlib import Path
import shutil
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'lifecycle'))

from cybexos.backends.arch import boot as arch_boot
from cybexos.common import Failure, atomic


class ArchBootTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='cybexos-arch-boot-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.efi = self.root / 'efi'
        self.efi.mkdir()
        self.journal = self.root / 'arch-boot-journal.json'
        self.lock = self.root / 'boot.lock'

    def _make_root(self, name: str, kernel: bytes, initrd: bytes) -> Path:
        snap = self.root / 'roots' / name
        (snap / 'boot').mkdir(parents=True)
        (snap / 'boot/vmlinuz-linux').write_bytes(kernel)
        (snap / 'boot/initramfs-linux.img').write_bytes(initrd)
        return snap

    def test_content_addressed_blob_deduplication_and_refcounted_gc(self):
        snap1 = self._make_root('snap1', b'kernel-v1', b'initrd-v1')
        snap2 = self._make_root('snap2', b'kernel-v1', b'initrd-v2')  # shares kernel-v1!
        snap3 = self._make_root('snap3', b'kernel-v2', b'initrd-v3')

        m1 = arch_boot.install_snapshot_blobs(
            self.efi, snap1, 'snap1',
            cybexos_version='2.0.0', kernel_version='6.13.1-arch1-1',
            kernel_params=['quiet', 'splash'], encrypted=False, root_uuid='1111-2222',
            created_at=1000,
        )
        m2 = arch_boot.install_snapshot_blobs(
            self.efi, snap2, 'snap2',
            cybexos_version='2.0.1', kernel_version='6.13.1-arch1-1',
            kernel_params=['quiet', 'splash'], encrypted=False, root_uuid='1111-2222',
            created_at=2000,
        )
        arch_boot.install_snapshot_blobs(
            self.efi, snap3, 'snap3',
            cybexos_version='2.0.2', kernel_version='6.13.2-arch1-1',
            kernel_params=['quiet', 'splash'], encrypted=False, root_uuid='1111-2222',
            created_at=3000,
        )

        # snap1 and snap2 share the exact same content-addressed kernel blob.
        self.assertEqual(m1['kernelBlob'], m2['kernelBlob'])
        self.assertNotEqual(m1['initrdBlob'], m2['initrdBlob'])
        blobs_dir = self.efi / arch_boot.BLOBS_SUBDIR
        self.assertEqual(len(list(blobs_dir.iterdir())), 5)  # 2 kernels + 3 initrds

        # Retire snap1; keep snap2/snap3 -> kernel-v1 survives (snap2), initrd-v1 removed!
        res = arch_boot.gc_blobs(self.efi, {'snap2', 'snap3'})
        self.assertEqual(res['removed'], [m1['initrdBlob']])
        self.assertTrue((blobs_dir / m1['kernelBlob']).is_file())
        self.assertFalse((blobs_dir / m1['initrdBlob']).is_file())

        # Empty kept_ids fails closed.
        with self.assertRaises(Failure):
            arch_boot.gc_blobs(self.efi, set())

    def test_generate_grub_cfg_validates_with_grub_script_check(self):
        snap1 = self._make_root('snap1', b'kernel-1', b'initrd-1')
        snap2 = self._make_root('snap2', b'kernel-2', b'initrd-2')
        m1 = arch_boot.install_snapshot_blobs(
            self.efi, snap1, 'snap1',
            cybexos_version='2.0.0', kernel_version='6.13.1-arch1-1',
            kernel_params=['quiet', 'splash', 'lsm=landlock,lockdown,yama,integrity,apparmor,bpf'],
            encrypted=True, luks_uuid='aaaa-bbbb-cccc', root_uuid='1111-2222',
            created_at=1700000000,
        )
        m2 = arch_boot.install_snapshot_blobs(
            self.efi, snap2, 'snap2',
            cybexos_version='2.0.1', kernel_version='6.13.2-arch1-1',
            kernel_params=['quiet', 'splash', 'lsm=landlock,lockdown,yama,integrity,apparmor,bpf'],
            encrypted=True, luks_uuid='aaaa-bbbb-cccc', root_uuid='1111-2222',
            created_at=1700003600,
        )

        has_checker = shutil.which('grub-script-check') is not None
        closing = ROOT / 'desktop/boot/closing.cfg'
        cfg = arch_boot.generate_grub_cfg(
            self.efi, [m2, m1],
            default_id='snap2',
            closing_cfg=closing,
            check_script=has_checker,
        )
        self.assertIn('set cybexos_boot=pending', cfg)
        self.assertIn('export cybexos_dir', cfg)
        self.assertLess(cfg.index('fi\nexport cybexos_dir'), cfg.index('submenu '))
        self.assertIn('save_env -f $cybexos_dir/grubenv cybexos_boot', cfg)
        self.assertIn('load_env -f $cybexos_dir/grubenv', cfg)
        self.assertNotIn('$prefix/grubenv', cfg)
        self.assertIn('rd.luks.name=aaaa-bbbb-cccc=cryptroot', cfg)
        self.assertIn('rootflags=subvol=@roots/snap2', cfg)
        self.assertIn('rootflags=subvol=@roots/snap1', cfg)
        self.assertIn(f'linux /cybexos/blobs/{m2["kernelBlob"]}', cfg)
        self.assertIn('Firmware settings', cfg)
        self.assertIn('Shut down', cfg)
        self.assertTrue((self.efi / arch_boot.GRUB_CFG_REL).is_file())

        # Verify parser reads the generated menu cleanly.
        parsed = arch_boot.boot_entries(efi_dir=self.efi)
        self.assertGreaterEqual(len(parsed['children']), 3)

        # Embedded standalone cfg must NOT overwrite $prefix, MUST export cybexos_dir,
        # pass grub-script-check, and efifwsetup must be bundled.
        self.assertIn('efifwsetup', arch_boot.GRUB_STANDALONE_MODULES)
        self.assertNotIn('set prefix=', arch_boot._EMBEDDED_STANDALONE_CFG)
        self.assertIn('set cybexos_dir=($root)/EFI/CybexOS', arch_boot._EMBEDDED_STANDALONE_CFG)
        self.assertIn('export cybexos_dir', arch_boot._EMBEDDED_STANDALONE_CFG)
        self.assertLess(
            arch_boot._EMBEDDED_STANDALONE_CFG.index('export cybexos_dir'),
            arch_boot._EMBEDDED_STANDALONE_CFG.index('configfile $cybexos_dir/grub.cfg'),
        )
        self.assertIn('configfile $cybexos_dir/grub.cfg', arch_boot._EMBEDDED_STANDALONE_CFG)
        if has_checker:
            embedded_file = self.root / 'standalone-embedded.cfg'
            embedded_file.write_text(arch_boot._EMBEDDED_STANDALONE_CFG, encoding='utf-8')
            arch_boot.validate_grub_cfg(embedded_file)

        # validate_grub_cfg respects injected runner even when grub-script-check is off PATH!
        runner_calls = []
        with patch.object(arch_boot.shutil, 'which', return_value=None):
            arch_boot.generate_grub_cfg(
                self.efi, [m2, m1],
                default_id='snap2',
                check_script=True,
                run=lambda *a, **kw: runner_calls.append(a),
            )
        self.assertEqual(len(runner_calls), 1)
        self.assertEqual(runner_calls[0][0], 'grub-script-check')

    def test_standalone_grub_only_allowed_at_install_or_post_confirm(self):
        calls = []

        def fake_run(*args, **kwargs):
            calls.append(args)
            out_idx = args.index('-o') + 1
            Path(args[out_idx]).write_bytes(b'MZ-FAKE-GRUB-EFI')
            return ''

        # Refused pre-trial-boot!
        with self.assertRaisesRegex(Failure, 'install time or after boot confirmation'):
            arch_boot.install_standalone_grub(self.efi, phase='pre-trial', run=fake_run)
        self.assertEqual(calls, [])

        # Allowed at install and post-confirm; writes both primary and removable fallback.
        res = arch_boot.install_standalone_grub(self.efi, phase='install', run=fake_run)
        self.assertEqual(Path(res['primary']).read_bytes(), b'MZ-FAKE-GRUB-EFI')
        self.assertEqual(Path(res['fallback']).read_bytes(), b'MZ-FAKE-GRUB-EFI')
        self.assertEqual(calls[0][0], 'grub-mkstandalone')

        arch_boot.install_standalone_grub(self.efi, phase='post-confirm', run=fake_run)
        self.assertEqual(len(calls), 2)

    def test_grubenv_trial_boot_arm_confirm_restore_and_journal_recovery(self):
        snap1 = self._make_root('snap1', b'k1', b'i1')
        snap2 = self._make_root('snap2', b'k2', b'i2')
        arch_boot.install_snapshot_blobs(
            self.efi, snap1, 'snap1', cybexos_version='2.0.0',
            kernel_version='6.13.1', root_uuid='u1',
        )
        arch_boot.install_snapshot_blobs(
            self.efi, snap2, 'snap2', cybexos_version='2.0.1',
            kernel_version='6.13.2', root_uuid='u1',
        )

        # Arm trial boot: snap1 stays saved_entry, snap2 becomes one-shot next_entry.
        armed = arch_boot.arm_trial(
            self.efi, 'snap2', 'snap1',
            journal_path=self.journal, lock_path=self.lock, boot_id='boot-1',
        )
        self.assertEqual(armed['savedEntry'], arch_boot.entry_id('snap1'))
        self.assertEqual(armed['nextEntry'], arch_boot.entry_id('snap2'))
        self.assertEqual(armed['bootId'], 'boot-1')
        state = arch_boot.read_boot_state(self.efi)
        self.assertEqual(state['nextEntry'], arch_boot.entry_id('snap2'))

        # Re-running recover during the SAME boot must NOT disarm the armed trial!
        rec_same = arch_boot.recover_boot_journal(
            self.efi, journal_path=self.journal, active_id='snap1',
            lock_path=self.lock, boot_id='boot-1',
        )
        self.assertFalse(rec_same['recovered'])
        self.assertEqual(rec_same['action'], 'awaiting-reboot')
        self.assertEqual(
            arch_boot.read_boot_state(self.efi)['nextEntry'],
            arch_boot.entry_id('snap2'),
        )
        self.assertTrue(self.journal.exists())

        # Recovery when booted on candidate leaves awaiting-confirm.
        rec = arch_boot.recover_boot_journal(
            self.efi, journal_path=self.journal, active_id='snap2',
            lock_path=self.lock, boot_id='boot-2',
        )
        self.assertEqual(rec['action'], 'awaiting-confirm')

        # Recovery on a NEW boot when fell back to previous cleans next_entry and clears journal.
        rec_fb = arch_boot.recover_boot_journal(
            self.efi, journal_path=self.journal, active_id='snap1',
            lock_path=self.lock, boot_id='boot-2',
        )
        self.assertTrue(rec_fb['recovered'])
        self.assertEqual(rec_fb['action'], 'cleaned-fallback')
        self.assertEqual(arch_boot.read_boot_state(self.efi)['nextEntry'], '')
        self.assertFalse(self.journal.exists())

        # Power loss mid-arming disarms and restores previous.
        atomic(
            self.journal,
            {'schema': 1, 'phase': 'arming', 'candidate': 'snap2', 'previous': 'snap1'},
        )
        rec_arm = arch_boot.recover_boot_journal(
            self.efi, journal_path=self.journal, lock_path=self.lock,
        )
        self.assertEqual(rec_arm['action'], 'disarmed-interrupted-arm')
        self.assertEqual(
            arch_boot.read_boot_state(self.efi)['savedEntry'], arch_boot.entry_id('snap1'),
        )

        # Power loss mid-commit finishes committing snap2.
        atomic(self.journal, {'schema': 1, 'phase': 'committing', 'candidate': 'snap2'})
        rec_com = arch_boot.recover_boot_journal(
            self.efi, journal_path=self.journal, lock_path=self.lock,
        )
        self.assertEqual(rec_com['action'], 'finished-commit')
        self.assertEqual(
            arch_boot.read_boot_state(self.efi)['savedEntry'], arch_boot.entry_id('snap2'),
        )

        # Explicit confirm_entry clears cybexos_boot pending mark when snapshot_id is None.
        env_path = self.efi / arch_boot.GRUBENV_REL
        vals, comments = arch_boot.parse_environment(env_path.read_bytes())
        vals['cybexos_boot'] = 'pending'
        env_path.write_bytes(arch_boot.dump_environment(vals, 1024, comments))
        self.assertTrue(arch_boot.confirm_entry(self.efi, None, lock_path=self.lock))
        self.assertEqual(arch_boot.read_boot_state(self.efi)['pending'], '')
        self.assertFalse(arch_boot.confirm_entry(self.efi, None, lock_path=self.lock))

        # arm_trial writes durable journal BEFORE writing grubenv and never masks journal errors!
        events = []
        orig_atomic = arch_boot.atomic
        orig_write_env = arch_boot._write_grubenv

        def track_atomic(path, value, *a, **kw):
            events.append(('journal', value.get('phase')))
            if value.get('phase') == 'armed':
                raise OSError('disk full on post-arm journal')
            return orig_atomic(path, value, *a, **kw)

        def track_env(*a, **kw):
            events.append(('grubenv', None))
            return orig_write_env(*a, **kw)

        with patch.object(arch_boot, 'atomic', side_effect=track_atomic), \
                patch.object(arch_boot, '_write_grubenv', side_effect=track_env):
            with self.assertRaises(OSError):
                arch_boot.arm_trial(
                    self.efi, 'snap2', 'snap1',
                    journal_path=self.journal, lock_path=self.lock, boot_id='boot-3',
                )
        self.assertEqual(events, [('journal', 'arming'), ('grubenv', None), ('journal', 'armed')])

    def test_grub_cfg_parity_timeout_gfxmode_and_candidate_closing_cfg(self):
        snap1 = self._make_root('snap1', b'k1', b'i1')
        closing = snap1 / 'usr/share/cybexos/boot/closing.cfg'
        closing.parent.mkdir(parents=True, exist_ok=True)
        closing.write_text('menuentry "Candidate Closing" {\n  reboot\n}\n', encoding='utf-8')
        m1 = arch_boot.install_snapshot_blobs(
            self.efi, snap1, 'snap1', cybexos_version='1.0.77',
            kernel_version='7.3.9', root_uuid='u1',
        )
        cfg = arch_boot.generate_grub_cfg(
            self.efi, [m1], default_id='snap1', root_path=snap1, check_script=False,
        )
        self.assertIn('set timeout=1', cfg)
        self.assertIn("background_color '#000000'", cfg)
        self.assertIn('1920x1080', cfg)
        self.assertIn('Candidate Closing', cfg)

    def test_store_blob_hash_before_write_dedup_hit_corrupt_dest_and_concurrent_change(self):
        src = self.root / 'vmlinuz-test'
        payload = b'kernel-image-payload-' * 1024
        src.write_bytes(payload)

        # 1. Dedup miss: writes blob atomically and performs durability syncs.
        sync_counts = {'fsync': 0, 'syncdir': 0, 'syncfs': 0}
        real_fsync = arch_boot.os.fsync
        real_syncdir = arch_boot.syncdir
        real_syncfs = arch_boot.syncfs

        def track_fsync(fd):
            sync_counts['fsync'] += 1
            return real_fsync(fd)

        def track_syncdir(path):
            sync_counts['syncdir'] += 1
            return real_syncdir(path)

        def track_syncfs(path):
            sync_counts['syncfs'] += 1
            return real_syncfs(path)

        with patch.object(arch_boot.os, 'fsync', side_effect=track_fsync), \
                patch.object(arch_boot, 'syncdir', side_effect=track_syncdir), \
                patch.object(arch_boot, 'syncfs', side_effect=track_syncfs):
            sha = arch_boot.store_blob(self.efi, src)

        dest = self.efi / arch_boot.BLOBS_SUBDIR / sha
        self.assertEqual(dest.read_bytes(), payload)
        # 1 os.fsync for the blob file + 1 os.fsync inside syncdir(blobs_dir).
        self.assertEqual(sync_counts, {'fsync': 2, 'syncdir': 1, 'syncfs': 2})

        # 2. Dedup hit: ZERO temp files, ZERO writes, ZERO fsync/syncdir/syncfs!
        sync_counts = {'fsync': 0, 'syncdir': 0, 'syncfs': 0}
        with patch.object(arch_boot.tempfile, 'mkstemp', side_effect=AssertionError('must not write on dedup hit')), \
                patch.object(arch_boot.os, 'fsync', side_effect=track_fsync), \
                patch.object(arch_boot, 'syncdir', side_effect=track_syncdir), \
                patch.object(arch_boot, 'syncfs', side_effect=track_syncfs):
            hit_sha = arch_boot.store_blob(self.efi, src)
        self.assertEqual(hit_sha, sha)
        self.assertEqual(sync_counts, {'fsync': 0, 'syncdir': 0, 'syncfs': 0})

        # 3. Corrupt existing destination blob is detected and atomically overwritten.
        dest.write_bytes(b'corrupted-blob-data')
        repaired_sha = arch_boot.store_blob(self.efi, src)
        self.assertEqual(repaired_sha, sha)
        self.assertEqual(dest.read_bytes(), payload)

        # 4. Source modified between pre-hash and copy fails closed and cleans up temp file!
        mutated = self.root / 'vmlinuz-racing'
        mutated.write_bytes(b'original-bytes')
        real_hash = arch_boot._hash_file

        def hash_then_mutate(path):
            digest = real_hash(path)
            if path == mutated:
                mutated.write_bytes(b'tampered-bytes')
            return digest

        with patch.object(arch_boot, '_hash_file', side_effect=hash_then_mutate):
            with self.assertRaisesRegex(Failure, 'changed while copying'):
                arch_boot.store_blob(self.efi, mutated)
        blobs_dir = self.efi / arch_boot.BLOBS_SUBDIR
        self.assertEqual([p.name for p in blobs_dir.glob('.blob-*')], [])
        self.assertFalse((blobs_dir / real_hash(self.root / 'vmlinuz-racing')).exists())


if __name__ == '__main__':
    unittest.main()
