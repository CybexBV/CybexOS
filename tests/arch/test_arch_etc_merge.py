"""Hermetic unit tests for 3-way `/etc` reconciliation and human-account merges."""
from __future__ import annotations

import json
import os
from pathlib import Path
import stat
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'lifecycle'))

from cybexos.backends.arch import etc_merge


class ArchEtcMergeTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='cybexos-arch-etc-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.base = self.root / 'base/etc'
        self.live = self.root / 'live/etc'
        self.cand = self.root / 'cand/etc'
        for d in (self.base, self.live, self.cand):
            d.mkdir(parents=True)

    def _write(self, root: Path, rel: str, text: str, mode: int = 0o644) -> Path:
        path = root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding='utf-8')
        os.chmod(path, mode)
        return path

    def test_vendor_group_follows_helpers_and_reconciles_memberships(self):
        self._write(self.cand.parent, 'usr/lib/sysusers.d/cybexos-vendor-1password.conf',
                    'g onepassword 59010 -\ng onepassword-mcp 59011 -\n')
        for root in (self.live, self.cand):
            self._write(root, 'passwd', 'alice:x:1000:1000::/home/alice:/bin/sh\n')
        for old in (951, 1500, None):
            with self.subTest(old=old):
                self._write(self.live, 'group', 'alice:x:1000:\n' + (
                    f'onepassword:x:{old}:alice\n' if old else ''))
                self._write(self.live, 'gshadow', 'onepassword:!:alice:alice\n' if old else '')
                self._write(self.cand, 'group', 'onepassword:x:59010:svc\nonepassword-mcp:x:59011:\n')
                self._write(self.cand, 'gshadow', 'onepassword:!::svc\nonepassword-mcp:!::\n')
                etc_merge.reconcile_accounts(self.live, self.cand)
                suffix = ',alice' if old else ''
                self.assertEqual((self.cand / 'group').read_text(),
                                 f'onepassword:x:59010:svc{suffix}\nonepassword-mcp:x:59011:\nalice:x:1000:\n')
                self.assertEqual((self.cand / 'gshadow').read_text(),
                                 f'onepassword:!:{"alice" if old else ""}:svc{suffix}\nonepassword-mcp:!::\n')
                etc_merge.reconcile_accounts_on_rollback(self.cand.parent, self.live.parent)
                self.assertEqual((self.live / 'group').read_text(),
                                 (f'onepassword:x:{old}:alice\n' if old else '') + 'alice:x:1000:\n')

    def test_personal_group_created_after_staging_cannot_claim_vendor_gid(self):
        with self.assertRaisesRegex(etc_merge.Failure, 'already belongs to design'):
            etc_merge.merge_group('design:x:59010:alice\n', 'onepassword:x:59010:\n',
                                  {'alice'}, {'alice'}, {'onepassword'})

    def test_human_password_change_before_reboot_and_system_account_preservation(self):
        # Live user alice changed password & left docker; candidate added sysuser _newsvc.
        live_passwd = (
            'root:x:0:0:root:/root:/bin/bash\n'
            'nobody:x:65534:65534:Kernel Overflow User:/:/usr/bin/nologin\n'
            'alice:x:1000:1000:Alice Updated:/home/alice:/usr/bin/fish\n'
            'bob:x:1001:1001:Bob:/home/bob:/usr/bin/fish\n'
        )
        cand_passwd = (
            'root:x:0:0:root:/root:/bin/bash\n'
            '_newsvc:x:972:972:New Service:/:/usr/bin/nologin\n'
            'nobody:x:65534:65534:Kernel Overflow User:/:/usr/bin/nologin\n'
            'alice:x:1000:1000:Alice Old:/home/alice:/usr/bin/bash\n'
            'revoked:x:1002:1002:Revoked:/home/revoked:/usr/bin/bash\n'
        )
        live_shadow = (
            'root:!::0:99999:7:::\n'
            'nobody:!::0:99999:7:::\n'
            'alice:$6$NEW_LUKS_SYNCED_HASH:20001:0:99999:7:::\n'
            'bob:$6$BOB_HASH:20001:0:99999:7:::\n'
        )
        cand_shadow = (
            'root:!::0:99999:7:::\n'
            '_newsvc:!::0:99999:7:::\n'
            'nobody:!::0:99999:7:::\n'
            'alice:$6$OLD_HASH:19990:0:99999:7:::\n'
            'revoked:$6$REVOKED_HASH:19990:0:99999:7:::\n'
        )
        live_group = (
            'root:x:0:root\n'
            'wheel:x:998:alice\n'
            'docker:x:997:\n'
            'alice:x:1000:\n'
            'bob:x:1001:\n'
        )
        cand_group = (
            'root:x:0:root\n'
            'wheel:x:998:alice,revoked\n'
            'docker:x:997:alice,_syshelper\n'
            '_newsvc:x:972:\n'
            'alice:x:1000:\n'
            'revoked:x:1002:\n'
        )
        live_gshadow = (
            'root:::root\n'
            'wheel:!::alice\n'
            'docker:!::\n'
            'alice:!::\n'
            'bob:!::\n'
        )
        cand_gshadow = (
            'root:::root\n'
            'wheel:!::alice,revoked\n'
            'docker:!::alice,_syshelper\n'
            '_newsvc:!::\n'
            'alice:!::\n'
            'revoked:!::\n'
        )

        self._write(self.live, 'passwd', live_passwd, 0o644)
        self._write(self.cand, 'passwd', cand_passwd, 0o644)
        self._write(self.live, 'shadow', live_shadow, 0o600)
        self._write(self.cand, 'shadow', cand_shadow, 0o600)
        self._write(self.live, 'group', live_group, 0o644)
        self._write(self.cand, 'group', cand_group, 0o644)
        self._write(self.live, 'gshadow', live_gshadow, 0o600)
        self._write(self.cand, 'gshadow', cand_gshadow, 0o600)

        report = etc_merge.reconcile(self.base, self.live, self.cand)
        self.assertEqual(report['accounts']['humanUsers'], ['alice', 'bob'])

        merged_passwd = (self.cand / 'passwd').read_text()
        self.assertIn('_newsvc:x:972:972:', merged_passwd)
        self.assertIn('alice:x:1000:1000:Alice Updated:/home/alice:/usr/bin/fish', merged_passwd)
        self.assertIn('bob:x:1001:1001:', merged_passwd)
        self.assertNotIn('revoked:', merged_passwd)
        self.assertEqual(merged_passwd.count('nobody:'), 1)

        merged_shadow = (self.cand / 'shadow').read_text()
        self.assertIn('alice:$6$NEW_LUKS_SYNCED_HASH:', merged_shadow)
        self.assertIn('_newsvc:!:', merged_shadow)
        self.assertNotIn('OLD_HASH', merged_shadow)
        self.assertNotIn('revoked:', merged_shadow)
        self.assertEqual(stat.S_IMODE(os.lstat(self.cand / 'shadow').st_mode), 0o600)

        merged_group = (self.cand / 'group').read_text()
        self.assertIn('wheel:x:998:alice\n', merged_group)
        # alice removed from docker on live, but system member _syshelper from candidate survives!
        self.assertIn('docker:x:997:_syshelper\n', merged_group)
        self.assertIn('_newsvc:x:972:\n', merged_group)
        self.assertNotIn('revoked', merged_group)

        merged_gshadow = (self.cand / 'gshadow').read_text()
        self.assertIn('docker:!::_syshelper\n', merged_gshadow)
        self.assertIn('wheel:!::alice\n', merged_gshadow)
        self.assertEqual(stat.S_IMODE(os.lstat(self.cand / 'gshadow').st_mode), 0o600)

    def test_rollback_account_reconciliation_preserves_luks_synced_password(self):
        new_root = self.root / 'snap-new'
        old_root = self.root / 'snap-old'
        (new_root / 'etc').mkdir(parents=True)
        (old_root / 'etc').mkdir(parents=True)

        # User changed password AFTER confirming snap-new, then rolls back to snap-old.
        self._write(new_root / 'etc', 'passwd', (
            'root:x:0:0:root:/root:/bin/bash\n'
            '_newer_daemon:x:980:980::/:/usr/bin/nologin\n'
            'john:x:1000:1000:John:/home/john:/usr/bin/fish\n'
        ))
        self._write(new_root / 'etc', 'shadow', (
            'root:!::0:99999:7:::\n'
            '_newer_daemon:!::0:99999:7:::\n'
            'john:$6$POST_CONFIRM_NEW_PASSWORD:20100:0:99999:7:::\n'
        ), 0o600)
        self._write(old_root / 'etc', 'passwd', (
            'root:x:0:0:root:/root:/bin/bash\n'
            '_older_daemon:x:970:970::/:/usr/bin/nologin\n'
            'john:x:1000:1000:John:/home/john:/usr/bin/fish\n'
        ))
        self._write(old_root / 'etc', 'shadow', (
            'root:!::0:99999:7:::\n'
            '_older_daemon:!::0:99999:7:::\n'
            'john:$6$STALE_OLD_PASSWORD:19800:0:99999:7:::\n'
        ), 0o600)

        etc_merge.reconcile_accounts_on_rollback(new_root, old_root)

        rolled_passwd = (old_root / 'etc/passwd').read_text()
        self.assertIn('_older_daemon:', rolled_passwd)
        self.assertNotIn('_newer_daemon:', rolled_passwd)
        rolled_shadow = (old_root / 'etc/shadow').read_text()
        self.assertIn('john:$6$POST_CONFIRM_NEW_PASSWORD:', rolled_shadow)
        self.assertNotIn('STALE_OLD_PASSWORD', rolled_shadow)

    def test_immediate_region_and_live_machine_state_survive_apply(self):
        # Base & candidate had UTC / en_US; live changed region immediately after staging!
        (self.base / 'localtime').symlink_to('/usr/share/zoneinfo/UTC')
        (self.cand / 'localtime').symlink_to('/usr/share/zoneinfo/UTC')
        (self.live / 'localtime').symlink_to('/usr/share/zoneinfo/Europe/Amsterdam')

        self._write(self.base, 'locale.conf', 'LANG=en_US.UTF-8\n')
        self._write(self.cand, 'locale.conf', 'LANG=en_US.UTF-8\n')
        self._write(self.live, 'locale.conf', 'LANG=nl_NL.UTF-8\n')

        self._write(self.base, 'vconsole.conf', 'KEYMAP=us\n')
        self._write(self.cand, 'vconsole.conf', 'KEYMAP=us\n')
        self._write(self.live, 'vconsole.conf', 'KEYMAP=nl\n')

        self._write(self.base, 'hostname', 'oldhost\n')
        self._write(self.cand, 'hostname', 'oldhost\n')
        self._write(self.live, 'hostname', 'workstation\n')

        self._write(
            self.live, 'NetworkManager/system-connections/HomeWifi.nmconnection',
            '[connection]\nid=HomeWifi\n', 0o600,
        )
        self._write(
            self.live, 'cybexos/machine.json',
            json.dumps({'schema': 1, 'hostname': 'workstation', 'timezone': 'Europe/Amsterdam'}),
        )
        self._write(
            self.cand, 'cybexos/machine.json',
            json.dumps({'schema': 1, 'hostname': 'oldhost', 'timezone': 'UTC'}),
        )

        report = etc_merge.reconcile(self.base, self.live, self.cand)
        self.assertEqual(
            os.readlink(self.cand / 'localtime'), '/usr/share/zoneinfo/Europe/Amsterdam',
        )
        self.assertEqual((self.cand / 'locale.conf').read_text(), 'LANG=nl_NL.UTF-8\n')
        self.assertEqual((self.cand / 'vconsole.conf').read_text(), 'KEYMAP=nl\n')
        self.assertEqual((self.cand / 'hostname').read_text(), 'workstation\n')
        nm = self.cand / 'NetworkManager/system-connections/HomeWifi.nmconnection'
        self.assertTrue(nm.is_file())
        self.assertEqual(stat.S_IMODE(os.lstat(nm).st_mode), 0o600)
        self.assertIn('/etc/localtime', report['preservedLiveState'])
        self.assertEqual(report['conflicts'], [])

    def test_three_way_merge_and_real_conflict_report(self):
        # Case 1: live == base, candidate updated -> takes candidate.
        self._write(self.base, 'pkg.conf', 'version=1\n')
        self._write(self.live, 'pkg.conf', 'version=1\n')
        self._write(self.cand, 'pkg.conf', 'version=2\n')

        # Case 2: candidate == base, live edited -> keeps live.
        self._write(self.base, 'custom.conf', 'default=1\n')
        self._write(self.live, 'custom.conf', 'default=custom\n')
        self._write(self.cand, 'custom.conf', 'default=1\n')

        # Case 3: real 3-way conflict -> keeps live and writes .cybexos-conflict + report.
        self._write(self.base, 'ssh/custom.conf', 'Option base\n')
        self._write(self.live, 'ssh/custom.conf', 'Option live-admin\n')
        self._write(self.cand, 'ssh/custom.conf', 'Option package-new\n')

        report_path = self.root / 'etc-conflicts.json'
        report = etc_merge.reconcile(
            self.base, self.live, self.cand, conflict_report_path=report_path,
        )

        self.assertEqual((self.cand / 'pkg.conf').read_text(), 'version=2\n')
        self.assertEqual((self.cand / 'custom.conf').read_text(), 'default=custom\n')
        self.assertEqual((self.cand / 'ssh/custom.conf').read_text(), 'Option live-admin\n')
        conflict_file = self.cand / 'ssh/custom.conf.cybexos-conflict'
        self.assertTrue(conflict_file.is_file())
        self.assertEqual(conflict_file.read_text(), 'Option package-new\n')

        self.assertEqual(len(report['conflicts']), 1)
        self.assertEqual(report['conflicts'][0]['path'], '/etc/ssh/custom.conf')
        self.assertEqual(
            report['conflicts'][0]['conflictFile'], '/etc/ssh/custom.conf.cybexos-conflict',
        )
        saved = json.loads(report_path.read_text())
        self.assertEqual(saved['conflicts'][0]['kept'], 'live')

    def test_write_entry_preserves_uid_and_gid_when_root(self):
        chown_calls = []
        lchown_calls = []
        def record_chown(p, u, g):
            chown_calls.append((Path(p), u, g))

        def record_lchown(p, u, g):
            lchown_calls.append((Path(p), u, g))

        with patch.object(etc_merge.os, 'geteuid', return_value=0), \
                patch.object(etc_merge.os, 'chown', side_effect=record_chown), \
                patch.object(etc_merge.os, 'lchown', side_effect=record_lchown):
            etc_merge._write_entry(self.cand, 'owned.conf', ('file', b'secret\n', 0o640, 0, 42))
            etc_merge._write_entry(self.cand, 'owned.link', ('symlink', '/etc/target', 0, 0, 42))

        self.assertEqual(chown_calls, [(self.cand / 'owned.conf', 0, 42)])
        self.assertEqual(len(lchown_calls), 1)
        self.assertEqual(lchown_calls[0][1:], (0, 42))
        self.assertEqual(stat.S_IMODE(os.lstat(self.cand / 'owned.conf').st_mode), 0o640)

    def test_managed_configs_win_with_backup_and_conflicts_stage_proposed_files(self):
        # Cybex-managed config under etc/cybexos/ or with Managed header: candidate wins + backup.
        self._write(self.base, 'cybexos/xps-haptic.conf', 'INTENSITY=50\n')
        self._write(self.live, 'cybexos/xps-haptic.conf', 'INTENSITY=10\n')
        self._write(self.cand, 'cybexos/xps-haptic.conf', 'INTENSITY=100\n')

        self._write(self.base, 'sysctl.d/90-cybexos.conf', '# Managed by Cybex OS\na=1\n')
        self._write(self.live, 'sysctl.d/90-cybexos.conf', '# Managed by Cybex OS\na=2\n')
        self._write(self.cand, 'sysctl.d/90-cybexos.conf', '# Managed by Cybex OS\na=3\n')

        # Non-managed user-edited file: true conflict staged to conflict_staging_dir.
        self._write(self.base, 'custom/app.conf', 'mode=base\n')
        self._write(self.live, 'custom/app.conf', 'mode=mine\n')
        self._write(self.cand, 'custom/app.conf', 'mode=upstream\n')

        report_path = self.root / 'etc-conflicts.json'
        staging_dir = self.root / 'etc-conflicts'
        report = etc_merge.reconcile(
            self.base, self.live, self.cand,
            conflict_report_path=report_path,
            conflict_staging_dir=staging_dir,
        )

        # Managed files had zero conflicts and saved .cybexos-backup!
        self.assertEqual((self.cand / 'cybexos/xps-haptic.conf').read_text(), 'INTENSITY=100\n')
        self.assertEqual(
            (self.cand / 'cybexos/xps-haptic.conf.cybexos-backup').read_text(),
            'INTENSITY=10\n',
        )
        self.assertEqual(
            (self.cand / 'sysctl.d/90-cybexos.conf').read_text(),
            '# Managed by Cybex OS\na=3\n',
        )
        self.assertEqual(
            (self.cand / 'sysctl.d/90-cybexos.conf.cybexos-backup').read_text(),
            '# Managed by Cybex OS\na=2\n',
        )

        # Non-managed conflict staged candidate's proposed copy and recorded detailed entry!
        self.assertEqual(len(report['conflicts']), 1)
        entry = report['conflicts'][0]
        self.assertEqual(entry['livePath'], '/etc/custom/app.conf')
        self.assertEqual(entry['relativePath'], 'custom/app.conf')
        self.assertEqual(entry['proposedPath'], str(staging_dir / 'custom/app.conf'))
        self.assertEqual(Path(entry['proposedPath']).read_text(), 'mode=upstream\n')
        self.assertEqual(stat.S_IMODE(os.lstat(staging_dir).st_mode), 0o700)
        self.assertEqual(stat.S_IMODE(os.lstat(entry['proposedPath']).st_mode), 0o600)

        saved = json.loads(report_path.read_text())
        self.assertEqual(saved['conflicts'][0]['livePath'], '/etc/custom/app.conf')
        self.assertEqual(saved['conflicts'][0]['proposedPath'], str(staging_dir / 'custom/app.conf'))

    def test_reconcile_under_worker_umask_0077_keeps_public_dirs_and_strict_shadow(self):
        self._write(self.live, 'passwd', 'root:x:0:0:root:/root:/bin/bash\nalice:x:1000:1000::/home/alice:/bin/sh\n')
        self._write(self.cand, 'passwd', 'root:x:0:0:root:/root:/bin/bash\n')
        self._write(self.live, 'shadow', 'root:!::0:99999:7:::\nalice:$6$H:20000:0:99999:7:::\n', 0o600)
        self._write(self.cand, 'shadow', 'root:!::0:99999:7:::\n', 0o600)
        self._write(self.live, 'newdir/user.conf', 'ok=1\n', 0o644)
        os.chmod(self.live / 'newdir', 0o755)
        nm_dir = self.live / 'NetworkManager/system-connections'
        nm_dir.mkdir(parents=True)
        os.chmod(nm_dir, 0o700)
        self._write(self.live, 'NetworkManager/system-connections/wifi.nmconnection', '[wifi]\n', 0o600)

        old_umask = os.umask(0o077)
        try:
            etc_merge.reconcile(self.base, self.live, self.cand)
            # Caller umask restored!
            after = os.umask(0o077)
            os.umask(after)
            self.assertEqual(after, 0o077)
        finally:
            os.umask(old_umask)

        self.assertEqual(stat.S_IMODE(os.lstat(self.cand / 'newdir').st_mode), 0o755)
        self.assertEqual(stat.S_IMODE(os.lstat(self.cand / 'newdir/user.conf').st_mode), 0o644)
        self.assertEqual(stat.S_IMODE(os.lstat(self.cand / 'shadow').st_mode), 0o600)
        self.assertEqual(
            stat.S_IMODE(os.lstat(self.cand / 'NetworkManager/system-connections').st_mode),
            0o700,
        )
        self.assertEqual(
            stat.S_IMODE(
                os.lstat(self.cand / 'NetworkManager/system-connections/wifi.nmconnection').st_mode
            ),
            0o600,
        )

    def test_pacnew_recording_and_keep_mine_retained_paths_in_changed(self):
        # Package created a .pacnew file in candidate alongside a user-edited config.
        self._write(self.base, 'locale.gen', 'en_US.UTF-8 UTF-8\n')
        self._write(self.live, 'locale.gen', 'en_US.UTF-8 UTF-8\nnl_NL.UTF-8 UTF-8\n')
        self._write(self.cand, 'locale.gen', 'en_US.UTF-8 UTF-8\nde_DE.UTF-8 UTF-8\n')
        self._write(self.cand, 'locale.gen.pacnew', '#new default\nen_US.UTF-8 UTF-8\n')
        self._write(self.base, 'cybexos/managed-features.json', '{"schema":1,"packages":[]}\n')
        self._write(self.live, 'cybexos/managed-features.json', '{"schema":1,"packages":[]}\n')
        self._write(
            self.cand, 'cybexos/managed-features.json',
            '{"schema":1,"packages":["cybexos-feature-docker"]}\n',
        )

        report_path = self.root / 'etc-conflicts.json'
        staging_dir = self.root / 'etc-conflicts'

        # fail_on_conflict=True records BOTH conflicts and .pacnew without mutating candidate.
        pre = etc_merge.reconcile(
            self.base, self.live, self.cand,
            conflict_report_path=report_path,
            conflict_staging_dir=staging_dir,
            fail_on_conflict=True,
        )
        self.assertEqual(len(pre['conflicts']), 1)
        self.assertEqual(pre['changed'], [])
        self.assertEqual(len(pre['pacnew']), 1)
        self.assertEqual(pre['pacnew'][0]['path'], '/etc/locale.gen')
        self.assertEqual(pre['pacnew'][0]['pacnewPath'], '/etc/locale.gen.pacnew')
        saved_pre = json.loads(report_path.read_text())
        self.assertEqual(saved_pre['pacnew'][0]['pacnewPath'], '/etc/locale.gen.pacnew')

        # policy='keep-mine' includes retained conflict path '/etc/locale.gen' in report['changed']!
        merged_mine = etc_merge.reconcile(
            self.base, self.live, self.cand,
            policy='keep-mine',
            conflict_report_path=report_path,
            conflict_staging_dir=staging_dir,
        )
        self.assertIn('/etc/locale.gen', merged_mine['changed'])
        self.assertEqual(len(merged_mine['pacnew']), 1)
        self.assertEqual((self.cand / 'locale.gen').read_text(), 'en_US.UTF-8 UTF-8\nnl_NL.UTF-8 UTF-8\n')
        # Candidate's managed-features.json wins cleanly (never overwritten by live).
        self.assertIn('cybexos-feature-docker', (self.cand / 'cybexos/managed-features.json').read_text())

        # policy='take-new' does NOT include candidate-kept conflict path in report['changed'].
        (self.cand / 'locale.gen').write_text('en_US.UTF-8 UTF-8\nde_DE.UTF-8 UTF-8\n')
        merged_new = etc_merge.reconcile(
            self.base, self.live, self.cand,
            policy='take-new',
            conflict_report_path=report_path,
            conflict_staging_dir=staging_dir,
        )
        self.assertNotIn('/etc/locale.gen', merged_new['changed'])
        self.assertEqual((self.cand / 'locale.gen').read_text(), 'en_US.UTF-8 UTF-8\nde_DE.UTF-8 UTF-8\n')

    def test_reconcile_detects_same_size_same_mtime_edits_and_conflicts(self):
        fixed_ns = (1_700_000_000_000_000_000, 1_700_000_000_000_000_000)

        # 1. Live edit with identical size AND identical mtime_ns as base/cand MUST be preserved!
        for tree, body in (
            (self.base, 'setting=alpha\n'),
            (self.live, 'setting=BRAVO\n'),
            (self.cand, 'setting=alpha\n'),
        ):
            p = self._write(tree, 'conf.d/exact.conf', body)
            os.utime(p, ns=fixed_ns)

        res = etc_merge.reconcile(self.base, self.live, self.cand, fail_on_conflict=True)
        self.assertEqual(res['conflicts'], [])
        self.assertIn('/etc/conf.d/exact.conf', res['keptLive'])
        self.assertEqual((self.cand / 'conf.d/exact.conf').read_text(), 'setting=BRAVO\n')

        # 2. Same-size, same-mtime divergence in BOTH live and cand MUST report a 3-way conflict!
        for tree, body in (
            (self.base, 'setting=alpha\n'),
            (self.live, 'setting=BRAVO\n'),
            (self.cand, 'setting=DELTA\n'),
        ):
            p = self._write(tree, 'conf.d/exact.conf', body)
            os.utime(p, ns=fixed_ns)

        pre = etc_merge.reconcile(self.base, self.live, self.cand, fail_on_conflict=True)
        self.assertEqual(len(pre['conflicts']), 1)
        self.assertEqual(pre['conflicts'][0]['path'], '/etc/conf.d/exact.conf')
        self.assertEqual((self.cand / 'conf.d/exact.conf').read_text(), 'setting=DELTA\n')

        resolved = etc_merge.reconcile(self.base, self.live, self.cand, policy='keep-mine')
        self.assertEqual(len(resolved['conflicts']), 1)
        self.assertEqual((self.cand / 'conf.d/exact.conf').read_text(), 'setting=BRAVO\n')
        self.assertEqual(
            (self.cand / 'conf.d/exact.conf.cybexos-conflict').read_text(),
            'setting=DELTA\n',
        )

    def test_reconcile_skips_unix_sockets_and_fifos_in_etc(self):
        import socket

        self._write(self.base, 'regular.conf', 'v1\n')
        self._write(self.live, 'regular.conf', 'v1-live\n')
        self._write(self.cand, 'regular.conf', 'v1\n')

        sock_path = self.live / 'daemon.sock'
        srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.addCleanup(srv.close)
        srv.bind(str(sock_path))

        fifo_path = self.live / 'events.fifo'
        os.mkfifo(fifo_path)

        res = etc_merge.reconcile(self.base, self.live, self.cand, fail_on_conflict=True)
        self.assertEqual(res['conflicts'], [])
        self.assertEqual((self.cand / 'regular.conf').read_text(), 'v1-live\n')
        self.assertFalse((self.cand / 'daemon.sock').exists())
        self.assertFalse((self.cand / 'events.fifo').exists())


if __name__ == '__main__':
    unittest.main()
