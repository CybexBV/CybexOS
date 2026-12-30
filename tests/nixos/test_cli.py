"""Tests for the friendly `cybex` CLI, formatting, guided flows, `--json` and completions."""

import argparse
import contextlib
import io
import json
import os
import re
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'lifecycle'))

from cybexos import cli, cli_flows, cli_format
from cybexos.common import Failure


def run_cli(*argv, stdin_tty=False, answers=()):
    stdout, stderr = io.StringIO(), io.StringIO()
    answer_iter = iter(answers)
    with patch.object(sys, 'argv', ['cybex', *argv]), \
         patch.object(sys.stdin, 'isatty', return_value=stdin_tty), \
         patch('builtins.input', side_effect=lambda _prompt='': next(answer_iter)), \
         contextlib.redirect_stdout(stdout), \
         contextlib.redirect_stderr(stderr):
        try:
            cli.main()
            code = 0
        except SystemExit as exc:
            code = exc.code if isinstance(exc.code, int) else 1
    return code, stdout.getvalue(), stderr.getvalue()


class HelpAndDispatchTests(unittest.TestCase):

    def test_shell_plugin_and_theme_help_are_not_swallowed(self):
        code, out, _ = run_cli('update', '--help')
        self.assertEqual(code, 0)
        self.assertNotIn('==SUPPRESS==', out)
        self.assertNotIn('retry-failed', out)

        code, out, _ = run_cli('shell', '--help')
        self.assertEqual(code, 0)
        self.assertIn('cybex shell', out)
        self.assertIn('recover', out)

        with patch.object(cli.os, 'execvpe', side_effect=SystemExit(0)) as execvpe:
            code, _, _ = run_cli('plugin', '--help')
        self.assertEqual(code, 0)
        self.assertEqual(execvpe.call_args.args[1], ['cybexos-runtime', 'plugin', '--help'])
        self.assertEqual(execvpe.call_args.args[2]['CYBEX_CLI_PROG'], 'cybex plugin')

        with patch.object(cli.os, 'execvp', side_effect=SystemExit(0)) as execvp:
            code, _, _ = run_cli('theme', '--help')
        self.assertEqual(code, 0)
        self.assertEqual(execvp.call_args.args[1], ['cybexos-theme', '--help'])

    def test_ask_forwards_to_assistant_ask(self):
        with patch.object(cli.os, 'execvp', side_effect=SystemExit(0)) as execvp:
            code, _, _ = run_cli('ask', '--agent', 'claude', 'why', 'is', 'the', 'fan', 'loud')
        self.assertEqual(code, 0)
        self.assertEqual(execvp.call_args.args[1], ['cybexos-assistant', 'ask', '--agent', 'claude', 'why', 'is', 'the', 'fan', 'loud'])

    def test_help_lists_every_public_command(self):
        from cybexos import cli_format
        parser = cli._build_parser()
        commands = next(action for action in parser._actions if isinstance(action, argparse._SubParsersAction))
        public = set(commands.choices) - set(cli.PLUMBING) - {'help', 'install'}
        listed = {line.split()[0] for line in cli_format.format_help(installed=True).splitlines()
                  if line.startswith('  ') and line.split()}
        self.assertEqual(public - listed, set())
        self.assertIn('install', {line.split()[0] for line in cli_format.format_help(installed=False).splitlines()
                                  if line.startswith('  ') and line.split()})

    def test_yes_counts_before_or_after_the_subcommand(self):
        parser = cli._build_parser()
        for argv, yes in ((['update', '-y', 'apply'], True), (['update', 'apply', '--yes'], True),
                          (['update', 'apply'], False), (['cleanup', '-y', 'run'], True),
                          (['cleanup', 'run', '-y'], True), (['cleanup', '--yes', 'policy'], True),
                          (['cleanup', 'policy'], False), (['cleanup'], False)):
            with self.subTest(argv=argv):
                self.assertIs(parser.parse_args(argv).yes, yes)

    def test_errors_are_plain_text_for_humans_and_json_for_json_or_plumbing(self):
        stderr = io.StringIO()
        with patch.object(sys, 'argv', ['cybex', 'update', 'status']), \
             patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
             patch.object(cli, 'update_status', side_effect=Failure('Something broke')), \
             contextlib.redirect_stderr(stderr), \
             self.assertRaises(SystemExit) as result:
            cli.entry(cli.main)
        self.assertEqual(result.exception.code, 1)
        self.assertEqual(stderr.getvalue().strip(), 'cybex: Something broke')

        stderr = io.StringIO()
        with patch.object(sys, 'argv', ['cybex', 'update', 'status', '--json']), \
             patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
             patch.object(cli, 'update_status', side_effect=Failure('Something broke')), \
             contextlib.redirect_stderr(stderr), \
             self.assertRaises(SystemExit) as result:
            cli.entry(cli.main)
        self.assertEqual(result.exception.code, 1)
        self.assertEqual(json.loads(stderr.getvalue()), {'error': 'Something broke'})

    def test_fast_path_update_status_json_and_flathub_status_skip_parser_and_engine(self):
        sample_status = {'state': 'idle', 'installedIdentity': 'abc'}
        with patch.object(cli, '_build_parser', side_effect=AssertionError('must use fast path')), \
             patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
             patch.object(cli, 'update_status', return_value=sample_status) as status_fn:
            for argv in (('update', 'status', '--json'), ('--json', 'update', 'status')):
                code, out, err = run_cli(*argv)
                self.assertEqual(code, 0, err)
                self.assertEqual(json.loads(out), sample_status)
        self.assertEqual(status_fn.call_count, 2)

        with tempfile.TemporaryDirectory() as tmp:
            marker = Path(tmp) / 'installer'
            marker.touch()
            with patch.object(cli, '_build_parser', side_effect=AssertionError('must use fast path')), \
                 patch.object(cli, 'LIVE_MARKER', marker):
                code, out, err = run_cli('update', 'status', '--json')
            self.assertEqual(code, 0, err)
            self.assertEqual(
                json.loads(out),
                {'available': False, 'state': 'unavailable', 'phase': cli.LIVE_UPDATE_REASON},
            )

        fh_status = {'available': True, 'installed': []}
        with patch.object(cli, '_build_parser', side_effect=AssertionError('must use fast path')), \
             patch.object(cli, 'require_installed') as req_inst, \
             patch('cybexos.flathub.status', return_value=fh_status) as fh_fn:
            for argv in (('software', 'flathub', 'status'), ('software', 'flathub', 'status', '--json')):
                code, out, err = run_cli(*argv)
                self.assertEqual(code, 0, err)
                self.assertEqual(json.loads(out), fh_status)
        self.assertEqual(req_inst.call_count, 2)
        self.assertEqual(fh_fn.call_count, 2)

        # Fresh subprocess: `update_status()` must not leak `cybexos.engine` or `cybexos.trust`.
        with tempfile.TemporaryDirectory() as tmp:
            t = Path(tmp)
            (t / 'state').mkdir()
            (t / 'nixos').mkdir()
            (t / 'nixos/flake.lock').write_text('{"version": 7, "nodes": {}}')
            probe = (
                'import json, sys; from pathlib import Path; '
                f'sys.path.insert(0, {str(ROOT / "lifecycle")!r}); '
                'from cybexos import cli; '
                f'res = cli.update_status(state=Path({str(t / "state")!r}), working=Path({str(t / "nixos")!r})); '
                'assert res["installedIdentity"]; '
                'leaked = [m for m in ("cybexos.engine", "cybexos.trust", "cybexos.automatic") if m in sys.modules]; '
                'print(json.dumps(leaked))'
            )
            res = subprocess.run([sys.executable, '-B', '-c', probe], capture_output=True, text=True, check=True)
            self.assertEqual(json.loads(res.stdout), [])


class ReadableOutputAndJsonParityTests(unittest.TestCase):
    def test_update_check_status_history_and_hardware_support_both_human_and_json(self):
        discovery = {
            'cybexos': {'state': 'available', 'installed': '1.0.34', 'available': '1.0.35', 'channel': 'stable'},
            'upstream': {'state': 'available', 'release': '1.0.35'},
            'firmware': {'state': 'current', 'devices': []},
        }
        with patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
             patch.object(cli, 'run_check', return_value=discovery):
            code, out, _ = run_cli('update', 'check')
            self.assertEqual(code, 0)
            self.assertIn('1.0.34 → 1.0.35', out)
            self.assertIn("cybex update", out)

            code, out_json, _ = run_cli('update', 'check', '--json')
            self.assertEqual(code, 0)
            self.assertEqual(json.loads(out_json), discovery)

            code, out_json2, _ = run_cli('--json', 'update', 'check')
            self.assertEqual(code, 0)
            # The desktop's own checks reuse GitHub's recent answers; a person's ask again.
            with patch.object(cli, 'run_check', return_value=discovery) as checked:
                self.assertEqual(run_cli('update', 'check', '--json', '--cached')[0], 0)
                self.assertEqual(run_cli('update', 'check', '--json')[0], 0)
            self.assertEqual([call.args for call in checked.call_args_list], [(True,), (False,)])
            self.assertEqual(json.loads(out_json2), discovery)

        records = [
            {'id': 'a' * 32, 'createdAt': 1760000000, 'changeKind': 'update', 'availableVersion': '1.0.34', 'good': True},
            {'id': 'b' * 32, 'createdAt': 1760100000, 'changeKind': 'software', 'scope': 'local', 'failed': {'at': 1760100010}},
        ]
        with patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
             patch.object(cli_flows, 'run_privileged', return_value=records):
            code, out, _ = run_cli('update', 'history')
            self.assertEqual(code, 0)
            self.assertIn('Update history (2 deployments)', out)
            self.assertIn('aaaaaaaa', out)
            self.assertIn('confirmed', out)
            self.assertIn('failed', out)

        hw = {
            'schema': 'cybexos.hardware-inventory.v1',
            'support': {'profileId': 'dell-xps-14', 'profileName': 'Dell XPS 14', 'status': 'experimental', 'summary': 'Matched profile.', 'limitations': []},
            'configuration': {'summary': 'Configured.'},
            'system': {'sys_vendor': 'Dell', 'product_name': 'XPS 14', 'bios_version': '1.2', 'bios_date': '2026-10-01'},
            'cpu': {'model name': 'Intel Core Ultra'},
            'kernel': '6.18.4', 'architecture': 'x86_64',
            'firmware': {'uefi': True, 'secureBoot': False},
            'disks': [{'name': 'nvme0n1', 'sizeBytes': 512 * 1024**3, 'model': 'Samsung'}],
            'assessment': {'graphicsDevices': [{'vendor': '8086', 'device': '1234', 'driver': 'xe'}],
                           'networkDevices': [], 'blockers': [], 'networkIssues': []},
        }
        with patch('cybexos.hardware.report', return_value=hw):
            code, out, _ = run_cli('hardware')
            self.assertEqual(code, 0)
            self.assertIn('Dell XPS 14', out)
            self.assertIn('Intel Core Ultra', out)

            code, out_json, _ = run_cli('hardware', '--json')
            self.assertEqual(code, 0)
            self.assertEqual(json.loads(out_json)['schema'], 'cybexos.hardware-inventory.v1')

    def test_update_check_says_why_packages_stay(self):
        held = 'NixOS packages stay on nixos-unstable: test reason.'
        discovery = {'cybexos': {'state': 'current', 'installed': '1.0.38', 'channel': 'beta'},
                     'upstream': {'state': 'current', 'held': held},
                     'firmware': {'state': 'current', 'devices': []}}
        with patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
             patch.object(cli, 'run_check', return_value=discovery):
            code, out, _ = run_cli('update', 'check')
        self.assertEqual(code, 0)
        self.assertIn(held, out)
        self.assertNotIn('Packages   Up to date', out)

    def test_update_check_says_when_newer_packages_change_nothing(self):
        discovery = {'cybexos': {'state': 'current', 'installed': '1.0.38', 'channel': 'beta'},
                     'upstream': {'state': 'current', 'unchanged': 'a' * 40},
                     'firmware': {'state': 'current', 'devices': []}}
        with patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
             patch.object(cli, 'run_check', return_value=discovery):
            code, out, _ = run_cli('update', 'check')
        self.assertEqual(code, 0)
        self.assertIn('Up to date (the newest change nothing on this computer)', out)

    def test_status_overview_human_and_json(self):
        sample = {
            'version': '1.0.34', 'channel': 'stable', 'nixos': '26.11',
            'updates': {'state': 'ready', 'availableVersion': '1.0.35', 'phase': 'Ready', 'transaction': 'a' * 32},
            'storage': {'available': 142 * 1024**3, 'total': 500 * 1024**3, 'low': False, 'cleanable': 6 * 1024**3},
            'backup': {'state': 'ok', 'destination': 'sftp://nas', 'lastTime': '2026-11-26T04:00:00Z'},
            'desktop': {'safeMode': False, 'enabledPlugins': 3, 'theme': 'cybex-dark'},
            'region': {'timezone': 'Europe/Amsterdam', 'locale': 'en_US.UTF-8'},
        }
        with patch.object(cli_flows, 'collect_status', return_value=sample):
            code, out, _ = run_cli('status')
            self.assertEqual(code, 0)
            self.assertIn('Cybex OS 1.0.34', out)
            self.assertIn('Ready to apply (1.0.35)', out)
            self.assertIn('6.0 GiB cleanable', out)
            self.assertIn('3 plugins enabled', out)
            self.assertIn('Europe/Amsterdam', out)

            code, out_json, _ = run_cli('status', '--json')
            self.assertEqual(code, 0)
            self.assertEqual(json.loads(out_json), sample)

    def test_backup_overview_reads_the_backup_helpers_own_state(self):
        """cybexos-backup keeps ~/.local/state/cybexos/backup.json with
        lastSuccess, lastAttempt, lastResult and lastError."""
        from datetime import UTC, datetime, timedelta
        stamp = lambda days: (datetime.now(UTC) - timedelta(days=days)).isoformat(timespec='seconds')
        with tempfile.TemporaryDirectory() as tmp:
            config, state = Path(tmp, 'config/cybexos'), Path(tmp, 'state/cybexos')
            config.mkdir(parents=True)
            state.mkdir(parents=True)
            (config / 'backup.json').write_text(json.dumps(
                {'destination': {'type': 'sftp', 'display': 'nas:/backups'}, 'recoveryKeyConfirmed': True}))
            environment = {'XDG_CONFIG_HOME': str(Path(tmp, 'config')), 'XDG_STATE_HOME': str(Path(tmp, 'state'))}

            def overview(value):
                (state / 'backup.json').write_text(json.dumps(value))
                with patch.dict(os.environ, environment):
                    return cli_flows._read_backup_overview()

            self.assertEqual(overview({}), {'state': 'configured', 'destination': 'nas:/backups'})
            recent = stamp(1)
            self.assertEqual(overview({'lastSuccess': recent, 'lastAttempt': recent, 'lastResult': 'ok'}),
                             {'state': 'ok', 'destination': 'nas:/backups', 'lastTime': recent})
            self.assertEqual(overview({'lastSuccess': stamp(9), 'lastResult': 'partial'})['state'], 'overdue')
            failed = overview({'lastSuccess': stamp(3), 'lastAttempt': recent, 'lastResult': 'failed',
                               'lastError': 'The backup drive is not connected.'})
            self.assertEqual(failed, {'state': 'failed', 'destination': 'nas:/backups', 'lastTime': recent,
                                      'error': 'The backup drive is not connected.'})
            # A failure older than the last success no longer stands.
            self.assertEqual(overview({'lastSuccess': recent, 'lastAttempt': stamp(3), 'lastResult': 'failed'})['state'], 'ok')

    def test_status_overview_survives_damaged_personal_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            config, state = Path(tmp, 'config/cybexos'), Path(tmp, 'state/cybexos')
            config.mkdir(parents=True)
            state.mkdir(parents=True)
            environment = {'XDG_CONFIG_HOME': str(Path(tmp, 'config')), 'XDG_STATE_HOME': str(Path(tmp, 'state'))}
            for text in ('{"v": 1, "plugins": {', '[]', '"text"'):
                for path in (config / 'backup.json', config / 'plugins.json', config / 'shell.json',
                             state / 'shell-recovery.json'):
                    path.write_text(text)
                with self.subTest(text=text), patch.dict(os.environ, environment):
                    self.assertEqual(cli_flows._read_backup_overview(), {'state': 'unconfigured'})
                    self.assertEqual(cli_flows._read_desktop_overview(),
                                     {'safeMode': False, 'reason': '', 'enabledPlugins': 0, 'theme': ''})

    def test_status_overview_names_recovery_stale_and_rolled_back_updates(self):
        from cybexos import cli_format
        for state, shown in (('recovering', 'Restoring the previous system'), ('stale', 'out of date'),
                             ('rolled-back', 'Rolled back')):
            with self.subTest(state=state):
                out = cli_format.format_status_overview({'updates': {'state': state, 'phase': 'Restoring the previous system'
                                                                     if state == 'recovering' else ''}})
                self.assertIn(shown, out)
                self.assertNotIn('No pending changes', out)

    def test_shell_status_formats_human_and_forwards_json(self):
        fake = SimpleNamespace(returncode=0, stdout=json.dumps({'safe': True, 'active': False, 'reason': 'Repeated crashes', 'failures': [1, 2, 3], 'runtime': '/etc/cybexos/runtime/quickshell/safe-mode'}), stderr='')
        with patch.object(cli.subprocess, 'run', return_value=fake):
            code, out, _ = run_cli('shell', 'status')
        self.assertEqual(code, 0)
        self.assertIn('safe mode', out)
        self.assertIn('cybex shell recover', out)

        with patch.object(cli.os, 'execvp', side_effect=SystemExit(0)) as execvp:
            code, _, _ = run_cli('shell', 'status', '--json')
        self.assertEqual(code, 0)
        self.assertEqual(execvp.call_args.args[1], ['cybexos-runtime', 'shell', 'status'])


class AssistantStatusTests(unittest.TestCase):
    """`cybex assistant status` says what the service's `hello` reports:
    an installed agent is not ready until it is signed in."""

    def status(self, payload):
        result = subprocess.CompletedProcess([], 0, stdout=json.dumps(payload), stderr='')
        with patch.object(cli.subprocess, 'run', return_value=result) as ran:
            code, out, err = run_cli('assistant', 'status')
        self.assertEqual(ran.call_args.args[0], ['cybexos-assistant', 'status'])
        self.assertEqual(code, 0, err)
        return out

    def test_installed_but_signed_out_is_not_ready(self):
        out = self.status({'protocol': 1, 'turn': None, 'agents': {
            'claude': {'available': True, 'label': 'Claude Code', 'auth': 'required'},
            'codex': {'available': False, 'label': 'Codex', 'auth': 'missing'}}})
        self.assertIn('Claude Code: not signed in', out)
        self.assertIn('Codex: not installed', out)
        self.assertNotIn('ready', out)
        self.assertIn('No agent is signed in', out)
        self.assertNotIn('cybex ask', out)
        # The service does not know the shell's chosen agent; nothing claims one.
        self.assertNotIn('Agent ', out)

    def test_signed_in_and_unknown_and_the_question_at_work(self):
        out = self.status({'protocol': 1, 'agents': {
            'claude': {'available': True, 'label': 'Claude Code', 'auth': 'ready'},
            'codex': {'available': True, 'label': 'Codex', 'auth': 'unknown', 'fast': True}},
            'turn': {'status': 'running', 'step': 'Reading shell.json'}})
        self.assertIn('Claude Code: signed in', out)
        self.assertIn('Codex: sign-in not known', out)
        self.assertIn('Now        Reading shell.json', out)
        self.assertIn('cybex ask', out)

    def test_waiting_question_and_json_passthrough(self):
        out = self.status({'agents': {'claude': {'available': True, 'auth': 'ready'}},
                           'turn': {'status': 'waiting', 'step': 'Run a command'}})
        self.assertIn('claude: signed in', out)
        self.assertIn('Now        waiting for your answer', out)
        with patch.object(cli.os, 'execvpe', side_effect=SystemExit(0)) as execvpe:
            code, _, _ = run_cli('assistant', 'status', '--json')
        self.assertEqual(code, 0)
        self.assertEqual(execvpe.call_args.args[1], ['cybexos-assistant', 'status'])


class GuidedFlowTests(unittest.TestCase):
    def test_guided_update_checks_stages_shows_highlights_and_applies_on_confirm(self):
        discovery = {
            'cybexos': {'state': 'available', 'installed': '1.0.34', 'available': '1.0.35', 'channel': 'stable'},
            'upstream': {'state': 'available', 'release': '1.0.35'},
            'firmware': {'state': 'current', 'devices': []},
        }
        prepared = {
            'state': 'ready', 'transaction': 'a' * 32, 'reviewToken': 'b' * 64,
            'highlights': {'schema': 1, 'components': [{'id': 'cybexos', 'before': '1.0.34', 'after': '1.0.35'}],
                           'apps': [], 'tools': [], 'background': 4, 'sizeChange': 10 * 1024**2},
            'restart': 'Restart required after applying.', 'desktopRestart': '',
        }
        applied = {'state': 'awaiting-boot', 'phase': 'Restart when ready.'}
        privileged_calls = []

        def fake_priv(action, *extra, **kwargs):
            privileged_calls.append((action, *extra))
            return {'accepted': True, 'requestId': 'c' * 32}

        with patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
             patch.object(cli, 'update_status', return_value={'state': 'idle'}), \
             patch.object(cli, 'run_check', return_value=discovery), \
             patch.object(cli_flows, 'run_privileged', side_effect=fake_priv), \
             patch.object(cli_flows, 'wait_for_update', side_effect=[prepared, applied]):
            code, out, _ = run_cli('update', stdin_tty=True, answers=('y',))

        self.assertEqual(code, 0)
        self.assertEqual(privileged_calls, [('stage', 'both'), ('apply', 'a' * 32, 'b' * 64)])
        self.assertIn('Cybex OS', out)
        self.assertIn('1.0.34 → 1.0.35', out)
        self.assertIn('Restart when convenient', out)

    def test_the_review_lists_other_packages_and_says_when_nothing_changes(self):
        nixos = {'schema': 1, 'components': [{'id': 'nixos', 'before': '26.11.20261227.a', 'after': '26.11.20261229.b'}],
                 'apps': [], 'tools': [], 'packages': [], 'background': 0, 'rebuilt': 0, 'sizeChange': 0}
        self.assertIn('No package gets a new version', cli_format.format_highlights(nixos))
        for known in ({'rebuilt': 7}, {'rebuilt': None}):
            self.assertNotIn('No package gets a new version', cli_format.format_highlights(nixos | known))
        self.assertIn('7 packages rebuilt at the same version', cli_format.format_highlights(nixos | {'rebuilt': 7}))
        packages = [{'name': f'lib{number}', 'kind': 'updated', 'before': '1', 'after': '2'} for number in range(17)]
        text = cli_format.format_highlights(nixos | {'packages': packages, 'background': 17})
        self.assertIn('lib0 1 → 2', text)
        self.assertIn('and 2 more packages', text)
        self.assertNotIn('background', text)

    def test_guided_update_declining_keeps_prepared_update(self):
        ready = {
            'state': 'ready', 'transaction': 'a' * 32, 'reviewToken': 'b' * 64,
            'highlights': {'schema': 1, 'components': [{'id': 'kernel', 'before': '6.18.1', 'after': '6.18.2'}],
                           'apps': [], 'tools': [], 'background': 0, 'sizeChange': 0},
        }
        with patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
             patch.object(cli, 'update_status', return_value=ready), \
             patch.object(cli_flows, 'run_privileged') as priv:
            code, out, _ = run_cli('update', stdin_tty=True, answers=('n',))
        self.assertEqual(code, 0)
        priv.assert_not_called()
        self.assertIn('Prepared change kept', out)

    def test_apps_install_resolves_catalogue_checks_prebuilt_and_stages_with_previous(self):
        inv = {'schema': 1, 'selected': ['firefox'], 'desired': ['firefox'], 'packages': []}
        checked = {'prebuilt': True, 'downloadBytes': 1024, 'compiles': [],
                   'packages': {'kdePackages.okular': {'state': 'prebuilt', 'version': '25.04'}}}
        prepared = {'state': 'ready', 'transaction': 'a' * 32, 'reviewToken': 'b' * 64,
                    'highlights': {'schema': 1, 'components': [], 'apps': [{'name': 'okular', 'title': 'Okular', 'kind': 'added', 'before': None, 'after': '25.04'}],
                                   'tools': [], 'background': 0, 'sizeChange': 0}}
        applied = {'state': 'done'}
        calls = []

        def fake_priv(action, *extra, **kwargs):
            calls.append((action, *extra))
            return {'accepted': True, 'requestId': 'd' * 32}

        with patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
             patch.object(cli_flows, '_resolve_catalogue_app', return_value={'id': 'okular', 'attribute': 'kdePackages.okular', 'name': 'Okular'}), \
             patch('cybexos.software.inventory', return_value=inv), \
             patch('cybexos.software.check', return_value=checked), \
             patch.object(cli, 'update_status', return_value={'state': 'idle', 'transaction': None}), \
             patch.object(cli_flows, 'run_privileged', side_effect=fake_priv), \
             patch.object(cli_flows, 'wait_for_update', side_effect=[prepared, applied]):
            code, out, _ = run_cli('apps', 'install', 'okular', '--yes')

        self.assertEqual(code, 0)
        self.assertEqual(calls[0][0], 'software')
        self.assertEqual(json.loads(calls[0][1]), {'packages': ['firefox', 'kdePackages.okular'], 'previous': ['firefox']})
        self.assertEqual(calls[1], ('apply', 'a' * 32, 'b' * 64))
        self.assertIn('Okular', out)

    def test_apps_install_refuses_compiling_nix_package(self):
        inv = {'schema': 1, 'selected': [], 'desired': [], 'packages': []}
        checked = {'prebuilt': False, 'downloadBytes': 0, 'compiles': ['linux-6.18'],
                   'packages': {'foo': {'state': 'compiles', 'compiles': ['linux-6.18']}}}
        with patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
             patch.object(cli_flows, '_resolve_catalogue_app', return_value=None), \
             patch('cybexos.software.inventory', return_value=inv), \
             patch('cybexos.software.check', return_value=checked), \
             self.assertRaisesRegex(Failure, 'would compile locally'):
            with patch.object(sys, 'argv', ['cybex', 'apps', 'install', 'foo', '--yes']):
                cli.main()

    def test_arch_catalogue_path_resolution_and_native_source_label(self):
        with tempfile.TemporaryDirectory() as tmp:
            share = Path(tmp) / 'share'
            sw_dir = share / 'software'
            sw_dir.mkdir(parents=True)
            (sw_dir / 'catalogue.json').write_text(json.dumps({
                'schema': 1,
                'categories': ['utilities'],
                'profiles': [],
                'featured': ['ripgrep'],
                'apps': [{
                    'id': 'ripgrep',
                    'attribute': 'ripgrep',
                    'name': 'Ripgrep',
                    'summary': 'Fast recursive search tool',
                    'category': 'utilities',
                }],
            }))
            arch_rel = Path(tmp) / 'arch-release.json'
            arch_rel.write_text(json.dumps({'schema': 1, 'base': 'arch', 'version': '2.0.0'}))
            nix_rel = Path(tmp) / 'nix-release.json'
            nix_rel.write_text(json.dumps({'schema': 1, 'base': 'nixos', 'version': '1.0.70'}))

            inv = {'schema': 1, 'selected': ['ripgrep'], 'desired': ['ripgrep'], 'packages': []}
            checked = {
                'prebuilt': True, 'downloadBytes': 2048, 'compiles': [],
                'packages': {'ripgrep': {'state': 'prebuilt', 'version': '14.1.1-1'}},
            }
            with patch.dict(os.environ, {
                'CYBEXOS_RELEASE_FILE': str(arch_rel),
                'CYBEXOS_SHARE_DIR': str(share),
            }):
                matched = cli_flows._resolve_catalogue_app('Ripgrep')
                self.assertIsNotNone(matched)
                self.assertEqual(matched['attribute'], 'ripgrep')
                with patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
                     patch.object(cli_flows, '_native_inventory', return_value=inv), \
                     patch.object(cli_flows, '_native_check', return_value=checked):
                    code, out_json, _ = run_cli('apps', 'info', 'ripgrep', '--json')
                self.assertEqual(code, 0)
                info = json.loads(out_json)
                self.assertEqual(info['source'], 'arch')
                self.assertEqual(info['summary'], 'Fast recursive search tool')

            # On NixOS, source remains 'nix'.
            with patch.dict(os.environ, {
                'CYBEXOS_RELEASE_FILE': str(nix_rel),
                'CYBEXOS_SHARE_DIR': str(share),
            }), patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
                    patch.object(cli_flows, '_native_inventory', return_value=inv), \
                    patch.object(cli_flows, '_native_check', return_value=checked):
                code, out_json, _ = run_cli('apps', 'info', 'ripgrep', '--json')
            self.assertEqual(code, 0)
            self.assertEqual(json.loads(out_json)['source'], 'nix')

    def test_apps_remove_takes_only_this_accounts_flathub_apps(self):
        inv = {'schema': 1, 'selected': [], 'desired': [], 'packages': []}
        flathub_state = {'installed': [
            {'id': 'org.gimp.GIMP', 'name': 'GIMP', 'installation': 'user'},
            {'id': 'org.inkscape.Inkscape', 'name': 'Inkscape', 'installation': 'system'}]}
        with contextlib.ExitStack() as stack:
            stack.enter_context(patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')))
            stack.enter_context(patch.object(cli_flows, '_resolve_catalogue_app', return_value=None))
            stack.enter_context(patch('cybexos.software.inventory', return_value=inv))
            stack.enter_context(patch('cybexos.flathub.status', return_value=flathub_state))
            start = stack.enter_context(patch('cybexos.flathub.start', return_value={'accepted': True, 'task': 'e' * 32}))
            # `flatpak uninstall --user` would call a system app already gone.
            for name in ('org.inkscape.Inkscape', 'Inkscape'):
                with self.subTest(name=name), self.assertRaises(Failure):
                    with patch.object(sys, 'argv', ['cybex', 'apps', 'remove', name, '--source', 'flathub', '--json']):
                        cli.main()
            start.assert_not_called()
            code, out, _ = run_cli('apps', 'remove', 'GIMP', '--source', 'flathub', '--json')
            self.assertEqual(code, 0)
            start.assert_called_once_with('remove', ['org.gimp.GIMP'])

    def test_flathub_wait_reads_only_the_task_record(self):
        tasks = [{'id': 'e' * 32, 'state': 'queued'}, {'id': 'e' * 32, 'state': 'running'},
                 {'id': 'e' * 32, 'state': 'done', 'error': ''}]
        with patch('cybexos.flathub.current_task', side_effect=tasks) as current, \
             patch('cybexos.flathub.status', side_effect=AssertionError('lists every app')), \
             patch.object(cli_flows.time, 'sleep'):
            self.assertEqual(cli_flows.wait_for_flathub('e' * 32)['state'], 'done')
        self.assertEqual(current.call_count, 3)
        with patch('cybexos.flathub.current_task', return_value={'id': 'e' * 32, 'state': 'failed', 'error': 'No space.'}), \
             self.assertRaisesRegex(Failure, 'No space'):
            cli_flows.wait_for_flathub('e' * 32)

    def test_cleanup_guided_flow_previews_confirms_and_cleans(self):
        preview = {'state': 'ready', 'reviewId': '1' * 32, 'reviewToken': '2' * 64,
                   'estimatedBytes': 6 * 1024**3, 'candidates': ['3' * 32],
                   'policy': {'automatic': True, 'keepConfirmed': 5, 'keepDays': 30},
                   'space': {'available': 100 * 1024**3, 'total': 500 * 1024**3}}
        done = {'state': 'done', 'reclaimedBytes': 6 * 1024**3}
        calls = []

        def fake_priv(action, *extra, **kwargs):
            calls.append((action, *extra))
            return {'accepted': True, 'requestId': 'e' * 32}

        with patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
             patch.object(cli_flows, 'run_privileged', side_effect=fake_priv), \
             patch.object(cli_flows, 'wait_for_maintenance', side_effect=[preview, done]):
            code, out, _ = run_cli('cleanup', stdin_tty=True, answers=('y',))

        self.assertEqual(code, 0)
        self.assertEqual(calls, [('maintenance-preview',), ('maintenance-clean', '1' * 32, '2' * 64)])
        self.assertIn('6.0 GiB', out)

    def test_region_set_populates_previous_automatically(self):
        prepared = {'state': 'ready', 'transaction': 'a' * 32, 'reviewToken': 'b' * 64, 'highlights': None}
        applied = {'state': 'awaiting-boot'}
        calls = []

        def fake_priv(action, *extra, **kwargs):
            calls.append((action, *extra))
            return {'accepted': True}

        with patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
             patch.object(cli_flows, 'read_region_state', return_value={'timezone': 'UTC', 'locale': 'en_US.UTF-8', 'localeValues': ['LANG=en_US.UTF-8']}), \
             patch.object(cli_flows, '_list_timezones', return_value=['Europe/Amsterdam', 'UTC']), \
             patch.object(cli, 'update_status', return_value={'state': 'idle', 'transaction': None}), \
             patch.object(cli_flows, 'run_privileged', side_effect=fake_priv), \
             patch.object(cli_flows, 'wait_for_update', side_effect=[prepared, applied]):
            code, out, _ = run_cli('region', 'set', '--timezone', 'Europe/Amsterdam', '--yes')

        self.assertEqual(code, 0)
        self.assertEqual(calls[0][0], 'region')
        self.assertEqual(json.loads(calls[0][1]), {
            'changes': [{'field': 'timezone', 'value': 'Europe/Amsterdam', 'previous': 'UTC'}],
        })
        self.assertEqual(calls[1], ('apply', 'a' * 32, 'b' * 64))
        self.assertIn('Europe/Amsterdam', out)

    def region_set_after(self, statuses, worker_stopped=False):
        """`cybex region set --yes` through the real wait_for_update, with
        update_status answering from `statuses` (the last one repeats)."""
        statuses, calls = list(statuses), []

        def status():
            return statuses.pop(0) if len(statuses) > 1 else statuses[0]

        def fake_priv(action, *extra, **kwargs):
            calls.append((action, *extra))
            return {'accepted': True} if action == 'region' else {'accepted': True, 'requestId': 'd' * 32}

        clock = iter(range(0, 10**6, 5))
        with patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
             patch.object(cli_flows, 'read_region_state', return_value={'timezone': 'UTC', 'locale': 'en_US.UTF-8', 'localeValues': ['LANG=en_US.UTF-8']}), \
             patch.object(cli_flows, '_list_timezones', return_value=['Europe/Amsterdam', 'UTC']), \
             patch.object(cli, 'update_status', side_effect=status), \
             patch.object(cli, 'request_status', return_value={'state': 'done'}), \
             patch.object(cli_flows, 'run_privileged', side_effect=fake_priv), \
             patch.object(cli_flows, 'worker_stopped', return_value=worker_stopped), \
             patch.object(cli_flows.time, 'monotonic', side_effect=lambda: next(clock)), \
             patch.object(cli_flows.time, 'sleep'):
            code, out, err = run_cli('region', 'set', '--timezone', 'Europe/Amsterdam', '--yes')
        return code, out, err, calls

    def test_region_set_waits_past_the_finished_update_before_it(self):
        # After any confirmed update the status is `done` and names that
        # update's finished request: it is not this change's preview.
        old = {'state': 'done', 'transaction': 'a' * 32, 'phase': 'Boot, login … passed health checks.',
               'request': {'id': 'f' * 32, 'state': 'done'}}
        building = {'state': 'building', 'transaction': 'c' * 32, 'phase': 'Building', 'request': {}}
        ready = {'state': 'ready', 'transaction': 'c' * 32, 'reviewToken': 'b' * 64, 'highlights': None, 'request': {}}
        done = {'state': 'done', 'transaction': 'c' * 32, 'request': {'id': 'd' * 32, 'state': 'done'}}
        code, out, err, calls = self.region_set_after([old, old, old, building, ready, done])
        self.assertEqual(code, 0, err)
        self.assertEqual(calls[0][0], 'region')
        self.assertEqual(calls[1], ('apply', 'c' * 32, 'b' * 64))
        self.assertIn('Applied and active', out)

    def test_region_set_stops_when_its_worker_ends_without_a_preview(self):
        old = {'state': 'done', 'transaction': 'a' * 32, 'request': {'id': 'f' * 32, 'state': 'done'}}
        with self.assertRaisesRegex(Failure, 'cybexos-region.service'):
            self.region_set_after([old], worker_stopped=True)

    def discard(self, statuses, requests):
        statuses, requests = list(statuses), list(requests)
        take = lambda values: values.pop(0) if len(values) > 1 else values[0]
        with patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
             patch.object(cli, 'update_status', side_effect=lambda: take(statuses)), \
             patch.object(cli, 'request_status', side_effect=lambda *_: take(requests)), \
             patch.object(cli_flows, 'run_privileged', return_value={'accepted': True, 'requestId': 'd' * 32}), \
             patch.object(cli_flows.time, 'sleep'), \
             patch.object(sys, 'argv', ['cybex', 'update', 'discard', 'a' * 32]):
            out = io.StringIO()
            with contextlib.redirect_stdout(out):
                cli.main()
        return out.getvalue()

    def test_discard_reports_a_dismissal_that_failed(self):
        failed = {'state': 'failed', 'transaction': 'a' * 32, 'error': 'The build failed.'}
        with self.assertRaisesRegex(Failure, 'Refresh its status'):
            self.discard([failed], [{'state': 'queued'}, {'state': 'failed', 'error': 'Only the current unapplied '
                                     'preview or a finished failure can be dismissed. Refresh its status.'}])
        # An interrupted preparation whose dismissal fails ends the wait too.
        interrupted = {'state': 'interrupted', 'transaction': 'a' * 32}
        with self.assertRaisesRegex(Failure, 'could not'):
            self.discard([interrupted], [{'state': 'running'}, {'state': 'failed', 'error': 'could not'}])

    def test_discard_succeeds_once_the_status_is_idle(self):
        failed = {'state': 'failed', 'transaction': 'a' * 32}
        out = self.discard([failed, failed, {'state': 'idle', 'transaction': None}],
                           [{'state': 'queued'}, {'state': 'running'}, {'state': 'done'}])
        self.assertIn('Prepared update discarded', out)

    def test_run_privileged_always_uses_absolute_pkexec_and_request_bin(self):
        ok = SimpleNamespace(returncode=0, stdout='{"accepted": true}', stderr='')
        with patch.dict(os.environ, {'PATH': '/tmp/hostile'}), \
             patch.object(cli_flows.subprocess, 'run', return_value=ok) as run:
            result = cli_flows.run_privileged('stage', 'local')
        self.assertEqual(result, {'accepted': True})
        self.assertEqual(run.call_args.args[0], [cli.PKEXEC, cli_flows.REQUEST_BIN, 'stage', 'local'])

    def test_records_run_the_resolved_helper_its_polkit_action_names(self):
        ok = SimpleNamespace(returncode=0, stdout='[]', stderr='')
        with tempfile.TemporaryDirectory() as temporary:
            helper = Path(temporary) / 'store-cybexos-update-records'
            helper.touch()
            link = Path(temporary) / 'cybexos-update-records'
            link.symlink_to(helper)
            with patch.object(cli_flows, 'RECORDS_BIN', str(link)), \
                 patch.object(cli_flows.subprocess, 'run', return_value=ok) as run:
                self.assertEqual(cli_flows.run_records('history'), [])
        self.assertEqual(run.call_args.args[0], [cli.PKEXEC, str(helper), 'history'])

    def test_update_steps_that_install_nothing_run_the_resolved_routine_helper(self):
        ok = SimpleNamespace(returncode=0, stdout='{"accepted": true}', stderr='')
        tx = '0123456789abcdef0123456789abcdef'
        with tempfile.TemporaryDirectory() as temporary:
            helper = Path(temporary) / 'store-cybexos-update-routine'
            helper.touch()
            link = Path(temporary) / 'cybexos-update-routine'
            link.symlink_to(helper)
            with patch.object(cli_flows, 'ROUTINE_BIN', str(link)), \
                 patch.object(cli_flows.subprocess, 'run', return_value=ok) as run:
                for arguments in (('stage', 'both'), ('stage', 'firmware'), ('confirm',), ('discard', tx)):
                    cli_flows.run_privileged(*arguments)
                    self.assertEqual(run.call_args.args[0], [cli.PKEXEC, str(helper), *arguments])
                for arguments in (('apply', tx, 'f' * 64), ('rollback',), ('stage', 'local'), ('channel', 'beta')):
                    cli_flows.run_privileged(*arguments)
                    self.assertEqual(run.call_args.args[0], [cli.PKEXEC, cli_flows.REQUEST_BIN, *arguments])

    def test_update_etc_conflict_flag_and_update_arguments_validation(self):
        tx = 'a' * 32
        tok = 'b' * 64
        # update_arguments accepts optional keep-mine|take-new for stage (2nd) and apply (3rd).
        for action, vals in (
            ('stage', ['both']),
            ('stage', ['both', 'keep-mine']),
            ('stage', ['local', 'take-new']),
            ('apply', [tx, tok]),
            ('apply', [tx, tok, 'keep-mine']),
            ('apply', [tx, tok, 'take-new']),
        ):
            cli.update_arguments(action, vals)
        for action, bad in (
            ('stage', ['both', 'invalid']),
            ('stage', ['both', 'keep-mine', 'extra']),
            ('apply', [tx, tok, 'invalid']),
            ('apply', [tx, tok, 'keep-mine', 'extra']),
        ):
            with self.subTest(action=action, bad=bad), self.assertRaises(Failure):
                cli.update_arguments(action, bad)

        # On NixOS (not Arch), --etc-conflict fails BEFORE asking for administrator authentication!
        for argv in (
            ('update', 'apply', tx, tok, '--etc-conflict', 'take-new', '--json'),
            ('update', 'stage', 'both', '--etc-conflict', 'keep-mine', '--json'),
            ('update', 'apply', tx, tok, '--etc-conflict', 'keep-mine'),
            ('update', 'stage', 'both', '--no-wait', '--etc-conflict', 'take-new'),
        ):
            with self.subTest(nixos_reject=argv), \
                    patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
                    patch.object(cli.paths, 'is_arch', return_value=False), \
                    patch.object(cli.os, 'execv') as execv, \
                    patch.object(cli_flows, 'run_privileged') as priv:
                with self.assertRaisesRegex(Failure, 'Arch Linux'):
                    run_cli(*argv)
            execv.assert_not_called()
            priv.assert_not_called()

        # On Arch, CLI forwards --etc-conflict in both --json and human modes for stage and apply.
        with patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
                patch.object(cli.paths, 'is_arch', return_value=True), \
                patch.object(cli.os, 'execv', side_effect=SystemExit(0)) as execv:
            code, _, _ = run_cli('update', 'apply', tx, tok, '--etc-conflict', 'take-new', '--json')
        self.assertEqual(code, 0)
        self.assertEqual(execv.call_args.args[1][-4:], ['apply', tx, tok, 'take-new'])

        with patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
                patch.object(cli.paths, 'is_arch', return_value=True), \
                patch.object(cli.os, 'execv', side_effect=SystemExit(0)) as execv:
            code, _, _ = run_cli('update', 'stage', 'both', '--etc-conflict', 'keep-mine', '--json')
        self.assertEqual(code, 0)
        self.assertEqual(execv.call_args.args[1][-3:], ['stage', 'both', 'keep-mine'])

        priv_calls = []

        def fake_priv(action, *extra, **kwargs):
            priv_calls.append((action, *extra))
            return {'accepted': True, 'requestId': 'c' * 32}

        with patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
                patch.object(cli.paths, 'is_arch', return_value=True), \
                patch.object(cli_flows, 'run_privileged', side_effect=fake_priv), \
                patch.object(cli_flows, 'wait_for_update', return_value={'state': 'awaiting-boot'}):
            code, _, _ = run_cli('update', 'apply', tx, tok, '--etc-conflict', 'keep-mine')
        self.assertEqual(code, 0)
        self.assertEqual(priv_calls, [('apply', tx, tok, 'keep-mine')])

        priv_calls.clear()
        with patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
                patch.object(cli.paths, 'is_arch', return_value=True), \
                patch.object(cli_flows, 'run_privileged', side_effect=fake_priv):
            code, _, _ = run_cli('update', 'stage', 'both', '--no-wait', '--etc-conflict', 'take-new')
        self.assertEqual(code, 0)
        self.assertEqual(priv_calls, [('stage', 'both', 'take-new')])

    def test_apply_and_wait_for_update_handle_stale_and_interrupted_as_terminal_failures(self):
        tx = 'a' * 32
        tok = 'b' * 64
        req_id = 'c' * 32

        # 1. wait_for_update raises immediately on req_state='failed' even if caller omitted stale/interrupted!
        for term_state in ('stale', 'interrupted'):
            with self.subTest(wait_omitted=term_state), \
                    patch.object(cli, 'update_status', return_value={'state': term_state, 'error': f'{term_state} error'}), \
                    patch.object(cli, 'request_status', return_value={'state': 'failed', 'error': f'{term_state} req error'}), \
                    patch.object(cli_flows.time, 'sleep', side_effect=AssertionError('must not loop')):
                with self.assertRaisesRegex(Failure, f'{term_state} req error'):
                    cli_flows.wait_for_update(req_id, target_states=('awaiting-boot', 'done', 'failed'))

        # 2. _apply_ready_status and `cybex update apply <tx> <tok>` both fail cleanly on stale/interrupted!
        for term_state in ('stale', 'interrupted'):
            status_doc = {
                'state': term_state,
                'transaction': tx,
                'error': f'Preview became {term_state}; stage again.',
                'request': {'id': req_id, 'state': 'failed', 'error': f'Preview became {term_state}; stage again.'},
            }
            req_doc = {'id': req_id, 'state': 'failed', 'error': f'Preview became {term_state}; stage again.'}
            with self.subTest(apply_ready=term_state), \
                    patch.object(cli_flows, 'run_privileged', return_value={'accepted': True, 'requestId': req_id}), \
                    patch.object(cli, 'update_status', return_value=status_doc), \
                    patch.object(cli, 'request_status', return_value=req_doc), \
                    patch.object(cli_flows.time, 'sleep', side_effect=AssertionError('must not loop')):
                with self.assertRaisesRegex(Failure, term_state):
                    cli_flows._apply_ready_status(
                        {'state': 'ready', 'transaction': tx, 'reviewToken': tok},
                        assume_yes=True,
                    )

            with self.subTest(cli_apply=term_state), \
                    patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
                    patch.object(cli_flows, 'run_privileged', return_value={'accepted': True, 'requestId': req_id}), \
                    patch.object(cli, 'update_status', return_value=status_doc), \
                    patch.object(cli, 'request_status', return_value=req_doc), \
                    patch.object(cli_flows.time, 'sleep', side_effect=AssertionError('must not loop')):
                with self.assertRaisesRegex(Failure, term_state):
                    run_cli('update', 'apply', tx, tok)

    def test_arch_apps_cli_maps_catalogue_packages_and_routes_flathub_delivery(self):
        with tempfile.TemporaryDirectory() as tmp:
            arch_rel = Path(tmp) / 'arch-release.json'
            arch_rel.write_text(json.dumps({'schema': 1, 'base': 'arch', 'version': '2.0.0'}))
            sw_share = ROOT / 'desktop'
            env = {
                'CYBEXOS_RELEASE_FILE': str(arch_rel),
                'CYBEXOS_SHARE_DIR': str(sw_share),
            }

            # 1. Mapped Arch apps: zed-editor -> zed, libreoffice -> libreoffice-fresh,
            #    bitwarden-desktop -> bitwarden, wireshark -> wireshark-qt, kdePackages.kate -> kate!
            inv = {
                'schema': 1,
                'selected': ['zed', 'kate'],
                'desired': ['zed', 'kate'],
                'packages': [
                    {'name': 'zed', 'version': '0.180.0-1', 'origins': ['software'], 'attributes': ['zed']},
                    {'name': 'kate', 'version': '25.04.0-1', 'origins': ['software'], 'attributes': ['kate']},
                ],
            }
            checked = {
                'prebuilt': True,
                'downloadBytes': 4096,
                'compiles': [],
                'packages': {
                    'zed': {'state': 'prebuilt', 'version': '0.180.0-1'},
                    'libreoffice-fresh': {'state': 'prebuilt', 'version': '25.2.0-1'},
                    'bitwarden': {'state': 'prebuilt', 'version': '2025.2.0-1'},
                    'wireshark-qt': {'state': 'prebuilt', 'version': '4.4.3-1'},
                    'kate': {'state': 'prebuilt', 'version': '25.04.0-1'},
                },
            }
            with patch.dict(os.environ, env), \
                    patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
                    patch.object(cli_flows, '_native_inventory', return_value=inv), \
                    patch.object(cli_flows, '_native_check', return_value=checked) as check_mock:
                code, out_json, _ = run_cli('apps', 'info', 'zed-editor', '--json')
                self.assertEqual(code, 0)
                info = json.loads(out_json)
                self.assertEqual(info['source'], 'arch')
                self.assertEqual(info['attribute'], 'zed')
                self.assertTrue(info['installed'])
                check_mock.assert_called_with(['zed'])

                # Install libreoffice, bitwarden-desktop, wireshark -> stages canonical Arch names!
                priv_calls = []

                def fake_priv(action, *extra, **kwargs):
                    priv_calls.append((action, *extra))
                    return {'accepted': True, 'requestId': 'd' * 32}

                with patch.object(cli, 'update_status', return_value={'state': 'idle', 'transaction': None}), \
                        patch.object(cli_flows, 'run_privileged', side_effect=fake_priv):
                    code, _, _ = run_cli(
                        'apps', 'install', 'libreoffice', 'bitwarden-desktop', 'wireshark', '--json',
                    )
                self.assertEqual(code, 0)
                self.assertEqual(priv_calls[0][0], 'software')
                self.assertEqual(
                    json.loads(priv_calls[0][1]),
                    {
                        'packages': ['bitwarden', 'kate', 'libreoffice-fresh', 'wireshark-qt', 'zed'],
                        'previous': ['zed', 'kate'],
                    },
                )

                # Remove kdePackages.kate -> removes canonical 'kate' from desired!
                priv_calls.clear()
                with patch('cybexos.flathub.status', return_value={'installed': []}), \
                        patch.object(cli, 'update_status', return_value={'state': 'idle', 'transaction': None}), \
                        patch.object(cli_flows, 'run_privileged', side_effect=fake_priv):
                    code, _, _ = run_cli('apps', 'remove', 'kdePackages.kate', '--json')
                self.assertEqual(code, 0)
                self.assertEqual(
                    json.loads(priv_calls[0][1]),
                    {'packages': ['zed'], 'previous': ['zed', 'kate']},
                )

            # 2. Flathub-delivered Arch app ("Visual Studio Code" / vscode -> com.visualstudio.code)
            #    routes info, install, and remove to Flathub instead of failing!
            fh_state = {
                'installed': [
                    {'id': 'com.visualstudio.code', 'name': 'Visual Studio Code', 'installation': 'user'},
                ],
            }
            with patch.dict(os.environ, env), \
                    patch.object(cli, 'LIVE_MARKER', Path('/nonexistent-live-marker')), \
                    patch.object(cli_flows, '_native_inventory', return_value=inv), \
                    patch('cybexos.flathub.details', return_value={'id': 'com.visualstudio.code', 'name': 'Visual Studio Code'}) as fh_details, \
                    patch('cybexos.flathub.status', return_value=fh_state), \
                    patch('cybexos.flathub.start', return_value={'accepted': True, 'task': 'e' * 32}) as fh_start:
                code, out_json, _ = run_cli('apps', 'info', 'Visual Studio Code', '--json')
                self.assertEqual(code, 0)
                self.assertEqual(json.loads(out_json)['source'], 'flathub')
                fh_details.assert_called_once_with('com.visualstudio.code')

                code, _, _ = run_cli('apps', 'install', 'Visual Studio Code', '--json')
                self.assertEqual(code, 0)
                fh_start.assert_called_with(
                    'install', ['com.visualstudio.code'],
                    names={'com.visualstudio.code': 'Visual Studio Code'},
                )

                code, _, _ = run_cli('apps', 'remove', 'vscode', '--json')
                self.assertEqual(code, 0)
                fh_start.assert_called_with('remove', ['com.visualstudio.code'])

                # Explicitly forcing --source arch for a Flathub-only app fails with clear guidance.
                with self.assertRaisesRegex(Failure, 'delivered via Flathub'):
                    with patch.object(sys, 'argv', ['cybex', 'apps', 'install', 'vscode', '--source', 'arch']):
                        cli.main()


class FishCompletionTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which('fish'), 'fish is not installed')
    def test_fish_completions_parse_and_complete_top_level_commands(self):
        completion_file = ROOT / 'lifecycle/completions/cybex.fish'
        check = subprocess.run(['fish', '--no-execute', str(completion_file)], capture_output=True, text=True)
        self.assertEqual(check.returncode, 0, check.stderr)

        with tempfile.TemporaryDirectory() as tmp:
            env = {**os.environ, 'HOME': tmp, 'XDG_CONFIG_HOME': tmp + '/cfg', 'XDG_DATA_HOME': tmp + '/data'}
            query = subprocess.run(
                ['fish', '--no-config', '-c', f'source {completion_file}; complete -C "cybex "'],
                capture_output=True, text=True, env=env,
            )
            self.assertEqual(query.returncode, 0, query.stderr)
            words = {line.split('\t', 1)[0] for line in query.stdout.splitlines() if line}
            self.assertTrue({'status', 'update', 'apps', 'cleanup', 'region', 'ask', 'doctor', 'theme'} <= words, words)

    def test_completions_offer_the_parsers_subcommands_flags_and_choices(self):
        """Without fish: the file's own words against cli.py's parser."""
        text = (ROOT / 'lifecycle/completions/cybex.fish').read_text()
        parser = cli._build_parser()
        sub = lambda p: next(a for a in p._actions if isinstance(a, argparse._SubParsersAction))
        top = sub(parser).choices
        for command in ('update', 'apps', 'cleanup', 'region'):
            helped = {action.dest for action in sub(top[command])._choices_actions}
            offered = set(re.findall(rf"__cybex_using_subcommand {command}; and test \(__cybex_arg_count\) -eq 1' -a ([a-z-]+)", text))
            with self.subTest(command=command):
                self.assertEqual(offered, helped)
            for name, child in [('', top[command]), *sub(top[command]).choices.items()]:
                if name and name not in helped:
                    continue
                for action in child._actions:
                    # Each option's first long name; aliases such as --tz need no entry.
                    flag = next((option for option in action.option_strings if option.startswith('--')), None)
                    if flag in (None, '--help', '--json') or action.help is argparse.SUPPRESS:
                        continue
                    with self.subTest(command=command, subcommand=name, flag=flag):
                        pattern = rf"__cybex_using_subcommand {command}{f'( {name})?' if name else ''}\b[^\n]* -l {flag[2:]}\b"
                        self.assertTrue(re.search(pattern, text), f'no completion for {command} {name} {flag}')
                    if '--source' in action.option_strings:
                        lines = [line for line in text.splitlines()
                                 if f'__cybex_using_subcommand {command} {name}' in line and '-l source' in line]
                        with self.subTest(command=command, subcommand=name, flag='--source'):
                            self.assertEqual(len(lines), 1, lines)
                            self.assertEqual(set(re.search(r"-xa '([^']*)'", lines[0])[1].split()), set(action.choices))

    def test_cli_automatic_policy_matches_automatic_module(self):
        from cybexos import automatic
        with tempfile.TemporaryDirectory() as tmp:
            state = Path(tmp)
            cases = [
                None,
                json.dumps({'prepare': False, 'apps': True, 'confirm': False}),
                json.dumps({'prepare': False, 'tools': False, 'confirm': True}),
                json.dumps({'tools': True}),
                json.dumps({'prepare': 'yes'}),
                '{not-json',
            ]
            for raw in cases:
                policy_file = state / 'update-automatic.json'
                if raw is None:
                    policy_file.unlink(missing_ok=True)
                else:
                    policy_file.write_text(raw)
                expected = automatic.policy(state)
                with patch.dict(sys.modules, {'cybexos.automatic': None}):
                    actual = cli._automatic_policy(state)
                self.assertEqual(actual, expected, f'policy mismatch for {raw!r}')


if __name__ == '__main__':
    unittest.main()
