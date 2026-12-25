"""Health-command fixtures, not graphical runtime qualification."""
import json
import os
from pathlib import Path
import pwd
import shlex
import subprocess
import sys
import tempfile
import unittest
from unittest import mock
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'lifecycle'))
from cybexos import health
from cybexos.common import Failure
from cybexos.desktop_check import compositor_command, verify_compositor
from cybexos.health import (LIVE_BEGIN, LIVE_END, USER_UNIT, baseline, desktop, desktop_sessions,
                            inactive_units, preexisting_arguments, reported, system_services, user_services)

SYSTEM = '/nix/store/' + 'a' * 32 + '-nixos-system-test'
GUARD = Path(__file__).resolve().parents[1] / 'lib/quickshell-live'
INVOCATION, RESTARTED = 'a' * 32, 'b' * 32

# A stateful fake user manager for the real guard. Every systemctl/kill call is
# logged; any unit or process mutation is recorded separately so read-only
# checks can prove that none happened.
FAKE_SYSTEMD = r"""
STATE=__STATE__
systemctl() {
    printf '%s\n' "$*" >>"$STATE/calls"
    [[ $1 == --user ]] || return 90
    case $2 in
        is-active) [[ $(<"$STATE/active") == active ]] ;;
        show)
            case " $* " in
                *' MainPID '*) cat "$STATE/pid" ;;
                *' InvocationID '*) cat "$STATE/invocation" ;;
                *' ControlGroup '*) echo /managed ;;
                *) return 91 ;;
            esac ;;
        status) return 0 ;;
        *) printf '%s\n' "$*" >>"$STATE/mutations"; echo active >"$STATE/active"
           echo 303 >"$STATE/pid"; echo cccccccccccccccccccccccccccccccc >"$STATE/invocation" ;;
    esac
}
journalctl() {
    local argument invocation='' show_cursor=0 after='' file count=0
    for argument; do
        case $argument in
            _SYSTEMD_INVOCATION_ID=*) invocation=${argument#*=} ;;
            --show-cursor) show_cursor=1 ;;
            --after-cursor=*) after=${argument#--after-cursor=} ;;
        esac
    done
    [[ -n $invocation ]] || return 0
    file="$STATE/journal-$invocation"
    if ((show_cursor)); then
        if [[ -f $STATE/journal-cursor-fail ]]; then
            echo 'Failed to open journal' >&2
            return 1
        fi
        if [[ -s $file ]]; then
            count=$(awk 'END { print NR }' "$file")
            printf -- '-- cursor: s=%s;i=%d\n' "$invocation" "$count"
        fi
        return 0
    fi
    printf '%s\n' "$invocation" >>"$STATE/journals"
    printf '%s %s\n' "$invocation" "$after" >>"$STATE/journal-queries"
    [[ -f $file ]] || return 0
    if [[ -z $after ]]; then
        cat "$file"
        return 0
    fi
    if [[ $after == "s=${invocation};i="* ]]; then
        tail -n "+$(( ${after#*;i=} + 1 ))" "$file"
        return 0
    fi
    echo 'Failed to seek to cursor: Invalid argument' >&2
    return 1
}
id() { echo 1000; }
pgrep() { [[ $1 == -u && $2 == 1000 ]] || return 90; cat "$STATE/pid"; }
ps() { echo 1000; }
kill() { [[ $1 == -0 ]] && return 0; printf 'kill %s\n' "$*" >>"$STATE/mutations"; }
qs() { [[ $1 == ipc && $2 == --pid ]] || return 0; printf '%s\n' "$3" >>"$STATE/ipc"; echo ok; }
"""


class SystemHealthTests(unittest.TestCase):

    def test_only_units_inactive_before_the_change_are_tolerated(self):
        declaration = {'schema': 1, 'units': ['NetworkManager.service', 'xps-ipu7-abi.service']}
        def run(*args):
            return 'failed' if args[-1] == 'xps-ipu7-abi.service' else 'active'
        self.assertEqual(inactive_units(run, declaration), ['xps-ipu7-abi.service'])
        system_services(run, declaration, {'xps-ipu7-abi.service'})
        with self.assertRaisesRegex(Failure, 'xps-ipu7-abi.service'):
            system_services(run, declaration, {'v4l2-relayd-ipu7.service'})
        with self.assertRaisesRegex(Failure, 'NetworkManager.service'):
            system_services(lambda *args: 'inactive', declaration, {'xps-ipu7-abi.service'})

    def test_preexisting_arguments_name_only_declarable_units(self):
        self.assertEqual(preexisting_arguments(['--preexisting=xps-ipu7-abi.service']), {'xps-ipu7-abi.service'})
        self.assertEqual(preexisting_arguments(['--preexisting=multi-user.target']), {'multi-user.target'})
        self.assertEqual(preexisting_arguments([]), set())
        for invalid in (['xps-ipu7-abi.service'], ['--preexisting=--all'], ['--preexisting='],
                        ['--preexisting=personal.socket'], ['--force']):
            with self.subTest(invalid=invalid), self.assertRaises(Failure):
                preexisting_arguments(invalid)
        self.assertEqual(preexisting_arguments(['--preexisting=xps-speaker-tuning.service'], USER_UNIT),
                         {'xps-speaker-tuning.service'})
        with self.assertRaises(Failure):
            preexisting_arguments(['--preexisting=graphical-session.target'], USER_UNIT)

    def test_desktop_units_inactive_before_the_change_are_tolerated(self):
        declaration = {'schema': 1, 'userUnits': ['hypridle.service', 'xps-speaker-tuning.service']}
        def run(*args):
            return 'activating\n' if args[-1] == 'xps-speaker-tuning.service' else 'active\n'
        user_services(['runuser', '-u', 'owner', '--'], run, declaration, {'xps-speaker-tuning.service'})
        with self.assertRaisesRegex(Failure, 'xps-speaker-tuning.service is not active in the desktop session'):
            user_services([], run, declaration)
        with self.assertRaisesRegex(Failure, 'hypridle.service'):
            user_services([], lambda *args: 'failed', declaration, {'xps-speaker-tuning.service'})

    def test_baseline_covers_the_system_and_every_signed_in_desktop(self):
        declaration = {'schema': 1, 'units': ['NetworkManager.service', 'xps-ipu7-abi.service'],
                       'userUnits': ['hypridle.service', 'xps-speaker-tuning.service']}
        def run(*args):
            # Desktop b's portal is broken, and nobody's sound works.
            if 'wpctl' in args or 'busctl' in args and args[2] == 'b':
                raise subprocess.CalledProcessError(1, args)
            missing = {'xps-ipu7-abi.service'} | ({'xps-speaker-tuning.service'} if args[:3] == ('runuser', '-u', 'b') else set())
            return 'failed\n' if args[-1] in missing else 'active\n'
        self.patch_probes('keyring', 'administrator')
        sessions = [('a', ['runuser', '-u', 'a', '--']), ('b', ['runuser', '-u', 'b', '--'])]
        self.assertEqual(baseline(run, declaration, sessions),
                         {'units': ['xps-ipu7-abi.service'], 'userUnits': ['xps-speaker-tuning.service'],
                          'probes': ['administrator', 'keyring']})
        self.assertEqual(baseline(run, declaration, sessions[:1])['probes'], ['portal', 'administrator', 'keyring'])
        self.assertEqual(baseline(run, declaration, [])['userUnits'], [])
        self.assertEqual(baseline(run, declaration, [])['probes'], [], 'nothing was looked at')

    def patch_probes(self, *working):
        found = {name: (((lambda prefix, run: None), title) if name in working else (probe, title))
                 for name, (probe, title) in health.PROBES.items()}
        patched = mock.patch.dict(health.PROBES, found)
        patched.start()
        self.addCleanup(patched.stop)

    def test_only_what_worked_before_can_reject_an_update(self):
        def broken(*args):
            raise subprocess.CalledProcessError(1, args)
        with mock.patch.object(health.time, 'sleep'):
            health.probe_desktop([], broken, [])
            with self.assertRaisesRegex(Failure, 'The desktop portal stopped working'):
                health.probe_desktop([], broken, ['portal'])
            # Activation runs in the session that is open: its login says nothing.
            health.probe_desktop([], broken, ['keyring'])
            with self.assertRaisesRegex(Failure, 'The login keyring stopped working'):
                health.probe_desktop([], broken, ['keyring'], login=True)

    def test_a_service_that_just_restarted_gets_another_try(self):
        answers = iter([subprocess.CalledProcessError(1, 'busctl'), 'u 4'])
        def run(*args):
            answer = next(answers)
            if isinstance(answer, Exception):
                raise answer
            return answer
        with mock.patch.object(health.time, 'sleep') as slept:
            health.probe_desktop([], run, ['portal'])
        slept.assert_called_once()

    def test_a_locked_keyring_counts_only_after_automatic_login(self):
        def session(service, locked):
            def run(*args):
                if args[:2] == ('loginctl', 'list-sessions'):
                    return json.dumps([{'session': '1', 'uid': 0}, {'session': 'c2', 'uid': 1000}])
                if args[:2] == ('loginctl', 'show-session'):
                    return service + '\n' if args[2] == 'c2' else 'sshd\n'
                return '1000\n' if args[-2:] == ('id', '-u') else f'b {locked}\n'
            return run
        health.keyring([], session('sddm', 'true'))
        health.keyring([], session('sddm-autologin', 'false'))
        with self.assertRaisesRegex(Failure, 'keyring is locked'):
            health.keyring([], session('sddm-autologin', 'true'))

    def test_reported_devices_are_listed_never_required(self):
        declaration = {'schema': 1, 'units': ['NetworkManager.service'], 'userUnits': ['hypridle.service'],
                       'reportedUnits': ['xps-ipu7-abi.service', 'xps-haptic-touchpad.service'],
                       'reportedUserUnits': ['xps-speaker-tuning.service']}
        down = {'xps-ipu7-abi.service', 'xps-speaker-tuning.service'}
        def run(*args):
            return 'failed\n' if args[-1] in down else 'active\n'
        system_services(run, declaration)
        user_services([], run, declaration)
        self.assertEqual(reported(run, declaration, [('owner', ['runuser', '-u', 'owner', '--'])]),
                         {'units': ['xps-ipu7-abi.service'], 'userUnits': ['xps-speaker-tuning.service']})
        self.assertEqual(reported(run, {'schema': 1, 'units': ['NetworkManager.service']}, []),
                         {'units': [], 'userUnits': []})
        for invalid in ({'schema': 1, 'reportedUnits': ['--all']}, {'schema': 1, 'reportedUnits': 'camera.service'},
                        {'schema': 1, 'reportedUserUnits': ['graphical-session.target']}, None):
            with self.subTest(invalid=invalid), self.assertRaises(Failure):
                reported(run, invalid, [])

    def test_only_signed_in_hyprland_sessions_are_checked(self):
        with tempfile.TemporaryDirectory(prefix='cybexos-health-runtime-') as directory:
            runtime = Path(directory)
            uid = os.getuid()
            (runtime / str(uid)).mkdir()
            (runtime / 'not-a-session').mkdir()
            calls = []
            def run(*args):
                calls.append(args)
                return 'active\n'
            sessions = desktop_sessions(run, runtime)
            self.assertEqual([name for name, _ in sessions], [pwd.getpwuid(uid).pw_name])
            self.assertEqual(calls[0][-4:], ('systemctl', '--user', 'is-active', 'hyprland-session.target'))
            def logged_out(*args):
                raise subprocess.CalledProcessError(3, args)
            self.assertEqual(desktop_sessions(logged_out, runtime), [])

    def test_command_accepts_the_updater_baseline(self):
        # The packaged command, with a fake systemctl and declaration.
        with tempfile.TemporaryDirectory(prefix='cybexos-health-') as directory:
            root = Path(directory)
            (root / 'systemctl').write_text('#!/bin/sh\n[ "$2" = xps-ipu7-abi.service ] && { echo failed; exit 3; }\necho active\n')
            (root / 'systemctl').chmod(0o755)
            declaration = root / 'health-services.json'
            declaration.write_text(json.dumps({'schema': 1, 'units': ['NetworkManager.service', 'xps-ipu7-abi.service'],
                                               'reportedUnits': ['xps-ipu7-abi.service', 'NetworkManager.service']}))
            source = (Path(__file__).resolve().parents[2] / 'lifecycle/bin/cybexos-health').read_text()
            command = root / 'cybexos-health'
            sessions = root / 'run-user'
            sessions.mkdir()
            command.write_text(source.replace("'/etc/cybexos/health-services.json'", repr(str(declaration)))
                               .replace("'/run/booted-system'", repr(str(root)))
                               .replace("Path('/run/user')", f"Path({str(sessions)!r})"))
            environment = os.environ | {'PATH': f'{root}:{os.environ["PATH"]}',
                                        'PYTHONPATH': str(Path(__file__).resolve().parents[2] / 'lifecycle')}
            def health(*arguments, mode='system'):
                return subprocess.run([sys.executable, str(command), mode, *arguments],
                                      env=environment, capture_output=True, text=True)
            strict = health()
            self.assertEqual(strict.returncode, 1)
            self.assertIn('xps-ipu7-abi.service is not active', strict.stderr)
            self.assertEqual(health('--preexisting=xps-ipu7-abi.service').returncode, 0)
            self.assertEqual(health('--preexisting=v4l2-relayd-ipu7.service').returncode, 1)
            self.assertIn('Invalid health argument', health('--preexisting=--all').stderr)
            recorded = health(mode='baseline')
            self.assertEqual(recorded.returncode, 0, recorded.stderr)
            self.assertEqual(json.loads(recorded.stdout), {'units': ['xps-ipu7-abi.service'], 'userUnits': [], 'probes': []})
            self.assertEqual(health('--probe=portal', mode='desktop').returncode, 0)
            self.assertIn('Invalid health argument', health('--probe=--all', mode='desktop').stderr)
            self.assertEqual(health('--preexisting=xps-speaker-tuning.service', mode='desktop').returncode, 0)
            self.assertIn('Invalid health argument', health('--preexisting=multi-user.target', mode='desktop').stderr)
            shown = health(mode='report')
            self.assertEqual(shown.returncode, 0, shown.stderr)
            self.assertEqual(json.loads(shown.stdout), {'units': ['xps-ipu7-abi.service'], 'userUnits': []})
            unknown = health(mode='desktop-baseline')
            self.assertEqual(unknown.returncode, 1)
            self.assertIn('Unknown health mode', unknown.stderr)

    def test_invalid_or_missing_declaration_cannot_skip_health(self):
        for declaration in (None, {'schema': 1, 'units': []}, {'schema': 2, 'units': ['ipsec.service']},
                            {'schema': 1, 'units': ['--all']}, {'schema': 1, 'units': [None]}):
            with self.subTest(declaration=declaration), self.assertRaises(Failure):
                system_services(lambda *args: 'active', declaration)

    def test_selected_hardware_services_and_user_audio_are_required(self):
        units = ['xps-ipu7-abi.service', 'v4l2-relayd-ipu7.service', 'xps-haptic-touchpad.service']
        for failed in units:
            def run(*args):
                return 'failed' if args[-1] == failed else 'active'
            with self.subTest(unit=failed), self.assertRaisesRegex(Failure, failed):
                system_services(run, {'schema': 1, 'units': units})
        calls = []
        declaration = {'schema': 1, 'userUnits': ['xps-speaker-tuning.service']}
        user_services(['runuser', '-u', 'owner', '--'], lambda *args: calls.append(args) or 'active', declaration)
        self.assertEqual(calls, [('runuser', '-u', 'owner', '--', 'systemctl', '--user', 'is-active', 'xps-speaker-tuning.service')])
        with self.assertRaisesRegex(Failure, 'xps-speaker-tuning.service.*systemctl --user status'):
            user_services([], lambda *args: 'failed', declaration)
        user_services([], lambda *args: self.fail('Disabled optional audio must not be checked'),
                      {'schema': 1, 'userUnits': []})
        for invalid in (None, {'schema': 1}, {'schema': 1, 'userUnits': ['--all']}):
            with self.subTest(invalid=invalid), self.assertRaises(Failure):
                user_services([], lambda *args: 'active', invalid)


class ShellProcessGuardTests(unittest.TestCase):
    def guard(self, extra=False):
        guard = Path(__file__).resolve().parents[1] / 'lib/quickshell-live'
        script = r"""
source "$1"
QS_LIVE_READ_ONLY=1
qs_live_main_pid() { echo 101; }
qs_live_control_group() { echo /managed; }
id() { echo 1000; }
pgrep() {
    [[ $1 == -u && $2 == 1000 && $3 == -x ]] || return 90
    echo 101
    [[ $EXTRA == 1 ]] && echo 202
    return 0
}
qs_live_pid_command() { echo 'qs -p /personal/dev'; }
qs_live_pid_cgroup() { echo /developer; }
ps() { echo 1000; }
kill() { [[ $1 == -0 ]] || { echo unexpected-termination >&2; exit 99; }; }
qs_live_reconcile_processes
"""
        import os
        return subprocess.run(['bash', '-c', script, 'guard-fixture', str(guard)],
                              env=os.environ | {'EXTRA': '1' if extra else '0'}, capture_output=True, text=True)

    def test_process_scan_is_scoped_to_the_authenticated_user(self):
        result = self.guard()
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_updater_health_does_not_terminate_a_developer_process(self):
        result = self.guard(extra=True)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn('stop it before applying or confirming', result.stderr)
        self.assertNotIn('unexpected-termination', result.stderr)


class FakeUserManager:
    """Service state shared by the real guard script and Python probes."""

    def __init__(self, test):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-health-live-')
        test.addCleanup(directory.cleanup)
        self.state = Path(directory.name)
        self.reset()
        # The installed guard is sourced first; the fake user manager replaces
        # only the external commands it invokes.
        self.guard = self.state / 'guard'
        self.guard.write_text(f'source {GUARD}\nQS_LIVE_TIMEOUT=2\n' + FAKE_SYSTEMD.replace('__STATE__', str(self.state)))

    def reset(self):
        self.run(active='active', pid='101', invocation=INVOCATION)
        for name in ('calls', 'mutations', 'journals', 'journal-queries', 'ipc'):
            (self.state / name).write_text('')
        (self.state / 'journal-cursor-fail').unlink(missing_ok=True)

    def run(self, **values):
        for name, value in values.items():
            (self.state / name).write_text(value + '\n')

    def restart(self, pid='202', invocation=RESTARTED):
        self.run(pid=pid, invocation=invocation)

    def journal(self, invocation, text):
        if text and not text.endswith('\n'):
            text += '\n'
        (self.state / f'journal-{invocation}').write_text(text)

    def append_journal(self, invocation, text):
        if text and not text.endswith('\n'):
            text += '\n'
        with (self.state / f'journal-{invocation}').open('a') as handle:
            handle.write(text)

    def clear_journals(self):
        for path in self.state.glob('journal-*'):
            path.unlink()

    def lines(self, name):
        return (self.state / name).read_text().splitlines()

    def script(self, body, read_only=True):
        script = f'export QS_LIVE_READ_ONLY={1 if read_only else 0}\nsource "$1"\n{body}'
        return subprocess.run(['bash', '-c', script, 'live-fixture', str(self.guard)],
                              capture_output=True, text=True, timeout=60)


class ShellInvocationGuardTests(unittest.TestCase):
    def setUp(self):
        self.manager = FakeUserManager(self)

    def bracket(self, between='', read_only=True):
        return self.manager.script(f'qs_live_begin || exit 10\n{between}\nqs_live_end', read_only)

    def test_restart_or_crash_during_read_only_check_fails_without_mutation(self):
        manager = self.manager
        cases = {'restart': f'echo 202 >{manager.state}/pid; echo {RESTARTED} >{manager.state}/invocation',
                 'invocation only': f'echo {RESTARTED} >{manager.state}/invocation',
                 'pid only': f'echo 202 >{manager.state}/pid',
                 'stopped': f'echo inactive >{manager.state}/active'}
        for name, between in cases.items():
            with self.subTest(name):
                manager.reset()
                result = self.bracket(between)
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertEqual(manager.lines('mutations'), [], 'read-only health changed a unit or process')
                self.assertFalse(any(call.split()[1:2] in (['start'], ['restart'], ['stop']) for call in manager.lines('calls')))
                # The invocation that was inspected is always validated.
                self.assertIn(INVOCATION, manager.lines('journals'))
                self.assertRegex(result.stderr, 'restarted during the test' if name != 'stopped' else 'read-only health does not start it')

    def test_expired_notification_icon_does_not_reject_an_unchanged_shell(self):
        warning = ('Dec 12 15:46:09 laptop cybexos-runtime[101]:   WARN scene: QML QQuickImage at '
                   'file:///nix/store/' + 'a' * 32 + '-cybexos-desktop-1.0.67/share/cybexos/runtime/'
                   'quickshell/Common/NotifIcon.qml[57:9]: Cannot open: '
                   'file:///tmp/com.google.Chrome.scoped_dir.2AGH6X/icon.png')
        log = shlex.quote(str(self.manager.state / f'journal-{INVOCATION}'))
        result = self.bracket(f'printf "%s\\n%s\\n" {shlex.quote(warning)} {shlex.quote(warning)} >>{log}')
        self.assertEqual(result.returncode, 0, result.stderr)
        for fatal in (warning.replace('NotifIcon.qml', 'BrandIcon.qml'),
                      warning.replace('/tmp/', '/nix/store/'),
                      warning.replace('Cannot open', 'Failed to load'),
                      'qml: ReferenceError: panel is not defined'):
            with self.subTest(fatal):
                self.manager.clear_journals()
                self.manager.reset()
                result = self.bracket(f'printf "%s\\n%s\\n" {shlex.quote(warning)} {shlex.quote(fatal)} >>{log}')
                self.assertEqual(result.returncode, 1)
                self.assertIn(fatal, result.stderr)

    def test_preexisting_warnings_do_not_fail_while_new_errors_do(self):
        stale = ('Dec 10 09:12:00 laptop cybexos-runtime[101]:   WARN scene: QML Media at '
                 'file:///nix/store/' + 'a' * 32 + '-cybexos-desktop-1.0.68/share/cybexos/runtime/'
                 'quickshell/Common/Media.qml[17:1]: Binding loop detected for property "playerStreams"')
        fresh = 'Dec 13 10:00:01 laptop cybexos-runtime[101]: qml: ReferenceError: panel is not defined'
        log = shlex.quote(str(self.manager.state / f'journal-{INVOCATION}'))

        # (a) Pre-existing warnings before qs_live_begin do not fail qs_live_end, including under set -euo pipefail.
        for read_only in (True, False):
            with self.subTest(preexisting=read_only):
                self.manager.clear_journals()
                self.manager.reset()
                self.manager.journal(INVOCATION, stale + '\n' + stale)
                result = self.manager.script('set -euo pipefail\nqs_live_begin\nqs_live_end', read_only)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(self.manager.lines('journal-queries'), [f'{INVOCATION} s={INVOCATION};i=2'])

        # (b) An error logged between begin and end still fails, reporting only the new entry.
        self.manager.clear_journals()
        self.manager.reset()
        self.manager.journal(INVOCATION, stale)
        result = self.bracket(f'printf "%s\\n" {shlex.quote(fresh)} >>{log}')
        self.assertEqual(result.returncode, 1)
        self.assertIn(fresh, result.stderr)
        self.assertNotIn(stale, result.stderr)

        # (c) An invocation with no entries at begin has an empty cursor and catches any new error.
        self.manager.clear_journals()
        self.manager.reset()
        result = self.bracket(f'printf "%s\\n" {shlex.quote(fresh)} >>{log}')
        self.assertEqual(result.returncode, 1)
        self.assertIn(fresh, result.stderr)
        self.assertEqual(self.manager.lines('journal-queries'), [f'{INVOCATION} '])

        # (d) A replacement invocation after an unexpected restart is scanned in full (no cursor).
        self.manager.clear_journals()
        self.manager.reset()
        self.manager.journal(INVOCATION, stale)
        self.manager.journal(RESTARTED, fresh)
        result = self.bracket(f'echo 202 >{self.manager.state}/pid; echo {RESTARTED} >{self.manager.state}/invocation')
        self.assertEqual(result.returncode, 1)
        self.assertIn(f'service invocation {RESTARTED} contains QML/runtime errors', result.stderr)
        self.assertNotIn(stale, result.stderr)
        self.assertEqual(self.manager.lines('journal-queries'),
                         [f'{INVOCATION} s={INVOCATION};i=1', f'{RESTARTED} '])

        # (e) Rebaselining after an intentional restart drops the old invocation's cursor.
        self.manager.clear_journals()
        self.manager.reset()
        self.manager.journal(INVOCATION, stale)
        restarted_log = shlex.quote(str(self.manager.state / f'journal-{RESTARTED}'))
        result = self.bracket(f'echo {RESTARTED} >{self.manager.state}/invocation; '
                              f'qs_live_begin || exit 12; printf "%s\\n" {shlex.quote(fresh)} >>{restarted_log}')
        self.assertEqual(result.returncode, 1)
        self.assertIn(fresh, result.stderr)
        self.assertEqual(self.manager.lines('journal-queries'), [f'{RESTARTED} '])

        # (f) Direct qs_live_check_journal still scans the whole invocation journal.
        self.manager.clear_journals()
        self.manager.reset()
        self.manager.journal(INVOCATION, stale)
        result = self.manager.script('qs_live_check_journal')
        self.assertEqual(result.returncode, 1)
        self.assertIn(stale, result.stderr)

        # (g) Cursor read failure in qs_live_begin and invalid cursor in qs_live_end both fail closed.
        self.manager.reset()
        (self.manager.state / 'journal-cursor-fail').write_text('1')
        result = self.manager.script('qs_live_begin')
        self.assertEqual(result.returncode, 1)
        self.manager.reset()
        result = self.manager.script(
            f'QS_LIVE_BEGIN_PID=101 QS_LIVE_BEGIN_INVOCATION={INVOCATION} QS_LIVE_BEGIN_CURSOR=bad qs_live_end')
        self.assertEqual(result.returncode, 1)

    def test_errors_in_the_original_invocation_fail_after_a_clean_replacement(self):
        log = shlex.quote(str(self.manager.state / f'journal-{INVOCATION}'))
        result = self.bracket(f'echo "qml: ReferenceError: panel is not defined" >>{log}; '
                              f'echo 202 >{self.manager.state}/pid; echo {RESTARTED} >{self.manager.state}/invocation')
        self.assertEqual(result.returncode, 1)
        self.assertIn(f'service invocation {INVOCATION} contains QML/runtime errors', result.stderr)
        self.assertEqual(self.manager.lines('journals'), [INVOCATION, RESTARTED])
        self.manager.clear_journals()
        self.manager.reset()
        result = self.bracket(f'echo "qml: ReferenceError: panel is not defined" >>{log}')
        self.assertEqual(result.returncode, 1, 'an unchanged invocation with QML errors passed')

    def test_developer_recovery_restores_the_service_but_still_fails(self):
        result = self.bracket(f'echo inactive >{self.manager.state}/active', read_only=False)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(self.manager.lines('mutations'), ['--user start quickshell.service'])
        self.assertIn('restoring it, but the test has failed', result.stderr)
        self.assertEqual(self.manager.lines('journals'), [INVOCATION, 'c' * 32])

    def test_end_without_a_recorded_invocation_fails(self):
        for read_only in (True, False):
            with self.subTest(read_only=read_only):
                result = self.manager.script('qs_live_end', read_only)
                self.assertEqual(result.returncode, 1)
                self.assertIn('did not record the service invocation', result.stderr)
        self.assertEqual(self.manager.lines('mutations'), [])

    def test_begin_requires_a_valid_invocation_and_rebaselines(self):
        self.manager.run(invocation='')
        result = self.manager.script('qs_live_begin')
        self.assertEqual(result.returncode, 1)
        self.assertIn('no valid InvocationID', result.stderr)
        # An intentional restart is accepted only after a fresh begin.
        self.manager.run(invocation=INVOCATION)
        result = self.bracket(f'echo {RESTARTED} >{self.manager.state}/invocation; qs_live_begin || exit 12')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.manager.lines('journals'), [RESTARTED])


class HealthTests(unittest.TestCase):
    def setUp(self):
        self.calls = []
        self.actual = '0.56.2'
        self.configerrors = []
        self.lua = 'ok'
        self.plugins = {'plugins': [], 'errors': {}, 'discovering': False, 'discoveryError': ''}

    def command(self, *args):
        self.calls.append(args)
        if LIVE_BEGIN in args:
            return f'quickshell live check: waiting for IPC client PID 7 to finish\nqs-live-identity 123 {INVOCATION} s=abc;i=2'
        if LIVE_END in args:
            self.assertEqual(args[-3:], ('123', INVOCATION, 's=abc;i=2'))
            return ''
        if 'show-environment' in args:
            return 'HYPRLAND_INSTANCE_SIGNATURE=test-instance\n'
        if args[-2:] == ('-j', 'version'):
            return json.dumps({'version': self.actual})
        if args[-2:] == ('-j', 'configerrors'):
            return json.dumps(self.configerrors)
        if 'eval' in args:
            return self.lua
        if 'listPlugins' in args:
            return json.dumps(self.plugins)
        return ''

    def test_compositor_errors_and_contained_lua_failures(self):
        for attribute, value in [('actual', '0.55.4'), ('configerrors', ['bad option']), ('lua', 'Lua assertion failed')]:
            with self.subTest(attribute=attribute):
                self.setUp()
                setattr(self, attribute, value)
                with self.assertRaises(Failure):
                    desktop([], self.command, '/guard', {'hyprland': '0.56.2'})

    def test_empty_compositor_error_buffer_accepts_only_blank_strings(self):
        for errors in ([], [''], ['', ' \t\n']):
            self.configerrors = errors
            with self.subTest(healthy=errors):
                desktop([], self.command, '/guard')
        for errors in (None, {}, '', [None], [False], [0], [{}], ['', 'unknown config key']):
            self.configerrors = errors
            with self.subTest(invalid=errors), self.assertRaisesRegex(Failure, 'Hyprland configuration errors'):
                desktop([], self.command, '/guard')

    def test_personal_plugin_failures_are_not_accepted_as_healthy(self):
        for plugins in [{'errors': {'personal:bar': 'API failed'}},
                        {'plugins': [{'id': 'personal', 'enabled': True, 'error': 'unsupported API'}]},
                        {'discoveryError': 'Cannot inspect personal registry'}]:
            self.setUp()
            self.plugins.update(plugins)
            with self.subTest(plugins=plugins), self.assertRaises(Failure):
                desktop([], self.command, '/guard')

    def test_unavailable_or_stuck_discovery_cannot_pass_health(self):
        for value in (None, True):
            self.plugins['discovering'] = value
            with self.subTest(value=value), patch('cybexos.health.time.sleep'), self.assertRaises(Failure):
                desktop([], self.command, '/guard')

    def test_end_guard_cannot_mask_failed_begin(self):
        with tempfile.TemporaryDirectory(prefix='cybexos-health-guard-') as directory:
            guard = Path(directory) / 'guard'
            guard.write_text('qs_live_begin() { return 1; }\nqs_live_end() { return 0; }\n')
            def run(*args):
                if args[0] == 'bash':
                    return subprocess.check_output(args, text=True)
                return self.command(*args)
            with self.assertRaises(subprocess.CalledProcessError):
                desktop([], run, guard)
        self.assertEqual(self.calls, [], 'probes ran after a failed guard begin')

    def test_every_probe_is_bracketed_by_the_original_invocation(self):
        for name, change in {'healthy': None, 'restart': 'restart', 'crash': 'crash'}.items():
            with self.subTest(name):
                self.setUp()
                manager = FakeUserManager(self)
                def run(*args):
                    if args[0] == 'bash':
                        return subprocess.check_output(args, text=True, stderr=subprocess.STDOUT, timeout=60).strip()
                    if 'listPlugins' in args and change == 'restart':
                        manager.restart()
                    elif 'listPlugins' in args and change == 'crash':
                        manager.run(active='inactive')
                    return self.command(*args)
                if change is None:
                    desktop([], run, manager.guard)
                else:
                    with self.assertRaises(subprocess.CalledProcessError) as raised:
                        desktop([], run, manager.guard)
                    self.assertIn('restarted during the test' if change == 'restart' else 'does not start it', raised.exception.output)
                # Plugin IPC addressed the recorded process, not a replacement.
                self.assertIn(('--pid', '101'), tuple(args[i:i+2] for args in self.calls for i in range(len(args)-1)))
                self.assertEqual(manager.lines('mutations'), [])
                self.assertEqual(manager.lines('journals')[:1], [INVOCATION])

    def test_desktop_health_hands_cursor_across_read_only_processes(self):
        stale = 'WARN scene: QML Media: Binding loop detected for property "playerStreams"'
        fresh = 'qml: TypeError: Cannot read property of null'
        for name, initial, during, should_pass in (
            ('stale only', stale, None, True),
            ('stale then fresh', stale, fresh, False),
            ('empty then fresh', None, fresh, False),
        ):
            with self.subTest(name):
                self.setUp()
                manager = FakeUserManager(self)
                if initial is not None:
                    manager.journal(INVOCATION, initial)
                def run(*args):
                    if args[0] == 'bash':
                        return subprocess.check_output(args, text=True, stderr=subprocess.STDOUT, timeout=60).strip()
                    if 'listPlugins' in args and during is not None:
                        manager.append_journal(INVOCATION, during)
                    return self.command(*args)
                if should_pass:
                    desktop([], run, manager.guard)
                else:
                    with self.assertRaises(subprocess.CalledProcessError) as raised:
                        desktop([], run, manager.guard)
                    self.assertIn(during, raised.exception.output)
                    if initial is not None:
                        self.assertNotIn(initial, raised.exception.output)
                self.assertEqual(manager.lines('mutations'), [])

    def test_unparseable_guard_identity_blocks_probes(self):
        for output in ('', 'qs-live-identity 0 ' + INVOCATION, 'qs-live-identity 12 short',
                       f'qs-live-identity 1 {INVOCATION} s=1 extra',
                       f'qs-live-identity 1 {INVOCATION}\nqs-live-identity 2 {INVOCATION}'):
            self.calls.clear()
            with self.subTest(output=output), self.assertRaisesRegex(Failure, 'service identity is unavailable'):
                desktop([], lambda *args: output if args[0] == 'bash' else self.command(*args), '/guard')
            self.assertEqual(self.calls, [])

    def test_probes_accept_trailing_newline_from_raw_runner(self):
        # Runner() returns raw command stdout ("ok\n"), unlike cybexos-health's stripped helper.
        def raw_run(*args):
            if args[0] == 'bash' and LIVE_BEGIN in args[2]:
                return f'qs-live-identity 101 {INVOCATION}\n'
            if args[0] == 'bash' and LIVE_END in args[2]:
                return ''
            return self.command(*args) + '\n'
        desktop([], raw_run, '/guard')


class ConfigurationSandboxTests(unittest.TestCase):
    def test_candidate_absolute_paths_are_bound_without_host_configuration(self):
        with patch('cybexos.desktop_check.shutil.which', side_effect=lambda name: '/nix/store/test/bin/' + name):
            command = compositor_command(SYSTEM, '/tmp/task-check.lua')
        self.assertIn('--unshare-all', command)
        self.assertIn('--clearenv', command)
        self.assertIn('--verify-config', command)
        binds = [command[i+1:i+3] for i, value in enumerate(command) if value == '--ro-bind']
        self.assertIn([SYSTEM + '/etc/cybexos', '/etc/cybexos'], binds)
        self.assertNotIn(['/etc', '/etc'], binds)
        self.assertFalse(any(source.startswith('/home/') for source, target in binds))

    def test_namespace_or_compositor_failure_blocks_staging(self):
        with tempfile.TemporaryDirectory(prefix='cybexos-compositor-check-') as directory:
            with patch('cybexos.desktop_check.shutil.which', return_value='/nix/store/test/bin/command'):
                with self.assertRaises(Failure):
                    verify_compositor(SYSTEM, directory,
                                      run=lambda *args, **kwargs: subprocess.CompletedProcess(args, 1, '', 'namespace unavailable'))


if __name__ == '__main__':
    unittest.main()
