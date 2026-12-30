"""The guards around the VM tests: each has a time limit of its own, fast-test
runs the ones a change touches (scripts/vm-test) and the full check's
watcher stops waiting on a stuck step (scripts/watch-full-check)."""
from datetime import UTC, datetime, timedelta
import importlib.machinery
import io
import importlib.util
import json
from pathlib import Path
import re
import sys
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]


def load(name, path):
    loader = importlib.machinery.SourceFileLoader(name, str(ROOT / path))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


vm_test = load('vm_test', 'scripts/vm-test')
vm_test_beast = load('vm_test_beast', 'scripts/vm-test-beast')
watch = load('watch_full_check', 'scripts/watch-full-check')


class TimeLimitTests(unittest.TestCase):
    def test_every_vm_test_fails_a_hang_within_half_an_hour(self):
        # The driver's default is an hour, and the full check runs a failed
        # test once more: a hang cost two hours on 2026-11-28. At least ten
        # minutes, so a slow runner alone doesn't fail one.
        tests = vm_test.vm_tests()
        self.assertIn('nix/tests/hyprland-pointer.nix', tests)
        for path in tests:
            with self.subTest(path):
                limits = re.findall(r'^  globalTimeout = (\d+);', (ROOT / path).read_text(), re.M)
                self.assertEqual(len(limits), 1)
                self.assertGreaterEqual(int(limits[0]), 600)
                self.assertLessEqual(int(limits[0]), 1800)


    def test_a_vm_test_that_asks_the_shell_gives_it_time(self):
        # The product's limit is short; on 2026-12-22 a busy host missed it.
        for path in vm_test.vm_tests():
            text = (ROOT / path).read_text()
            if 'cybexos-runtime ipc' in text:
                with self.subTest(path):
                    self.assertIn('CYBEXOS_IPC_TIMEOUT=', text)
        # Settings and Omarchy make their calls from a shared Python helper.
        self.assertIn('CYBEXOS_IPC_TIMEOUT=', (ROOT / 'tests/settings-runtime.py').read_text())


class ChangedTests(unittest.TestCase):
    def test_a_changed_test_runs(self):
        self.assertEqual(vm_test.changed_tests(['nix/tests/lid-guard.nix']), ['lid-guard'])
        self.assertEqual(vm_test.changed_tests(['nix/tests/lifecycle.nix']), ['vm'])

    def test_a_changed_helper_runs_the_tests_using_it(self):
        self.assertEqual(vm_test.changed_tests(['nix/tests/portal-open.py']), ['hyprland-pointer'])

    def test_code_a_test_covers_runs_it(self):
        self.assertEqual(vm_test.changed_tests(['nix/modules/applications.nix']), ['browser-1password', 'hyprland-pointer'])
        self.assertEqual(vm_test.changed_tests(['assets/scripts/cybexos-apps']), ['hyprland-pointer'])
        self.assertEqual(vm_test.changed_tests(['desktop/hypr/looknfeel.lua']), ['hyprland-pointer'])

    def test_other_changes_run_none(self):
        self.assertEqual(vm_test.changed_tests(['README.md', 'nix/tests/parity.nix', 'desktop/hyprland.txt']), [])

    def test_a_change_to_many_tests_leaves_them_to_the_release_check(self):
        files = sorted(vm_test.vm_tests())
        self.assertGreater(len(files), vm_test.MOST)
        with mock.patch.object(sys, 'argv', ['vm-test', '--changed', *files]), \
                mock.patch.object(vm_test, 'run') as run, \
                mock.patch('sys.stdout', new_callable=io.StringIO) as out:
            self.assertEqual(vm_test.main(), 0)
        run.assert_not_called()
        self.assertIn('the release check runs them', out.getvalue())

    def test_a_change_to_a_few_tests_runs_them(self):
        files = sorted(vm_test.vm_tests())[:vm_test.MOST]
        with mock.patch.object(sys, 'argv', ['vm-test', '--changed', *files]), \
                mock.patch.object(vm_test, 'run', return_value=0) as run:
            self.assertEqual(vm_test.main(), 0)
        run.assert_called_once_with(vm_test.changed_tests(files), 3)

    def test_two_halves_of_a_test_count_as_one(self):
        # A change to the window plugin: the pointer, the windows and both halves of the tiles.
        changed = ['desktop/hypr/titlebars-native-057.patch']
        names = vm_test.changed_tests(changed)
        self.assertEqual(names, ['hyprland-pointer', 'tiling-motion', 'tiling-motion-2', 'window-motion'])
        with mock.patch.object(sys, 'argv', ['vm-test', '--changed', *changed]), \
                mock.patch.object(vm_test, 'run', return_value=0) as run:
            self.assertEqual(vm_test.main(), 0)
        run.assert_called_once_with(names, 3)

    def test_fast_test_runs_the_step_for_exactly_these_paths(self):
        steps = {step['name']: step for step in json.loads((ROOT / '.fast-test.json').read_text())['steps']}
        step = steps['vm-tests']
        covered = [pattern for patterns in vm_test.COVERS.values() for pattern in patterns]
        self.assertEqual(step['when'], ['nix/tests/**', *covered])
        self.assertEqual(step['run'], 'scripts/vm-test --changed {files}')
        self.assertEqual(step.get('worksOn'), 'beast')
        self.assertIs(step.get('retry'), False)
        self.assertIs(steps['control-center'].get('retry'), False)


class VmTestOrderingAndRetryTests(unittest.TestCase):
    def test_vm_test_preserves_longest_order_in_beast_args(self):
        # nix eval --json returns keys sorted alphabetically; run() must still pass
        # NAME=DRIVER.drv pairs to vm-test-beast in LONGEST-first order.
        names = ['hyprland-pointer', 'tiling-motion', 'tiling-motion-2', 'window-motion']
        expected = ['tiling-motion-2', 'tiling-motion', 'window-motion', 'hyprland-pointer']
        self.assertEqual(vm_test.ordered(names), expected)
        eval_result = {n: f'/nix/store/{n}.drv' for n in sorted(names)}
        with mock.patch.object(vm_test, 'drivers', return_value=eval_result), \
                mock.patch.object(vm_test.subprocess, 'run') as sub_run, \
                mock.patch('sys.stdout', new_callable=io.StringIO):
            sub_run.return_value.returncode = 0
            self.assertEqual(vm_test.run(names, 3), 0)
        beast_cmd = sub_run.call_args_list[-1].args[0]
        pairs = beast_cmd[beast_cmd.index('3') + 1:]
        self.assertEqual(pairs, [f'{n}=/nix/store/{n}.drv' for n in expected])

    def test_beast_isolates_shell_startup_alone(self):
        events = []

        def fake_run(number, name, driver):
            events.append(('start', number, name))
            # If parallel tests ran concurrently with shell-startup, we'd see them overlap;
            # fake_run records sequential order and checks shell-startup finishes first.
            events.append(('end', number, name))
            return True

        def fake_sub(cmd, **kwargs):
            res = mock.Mock(returncode=0)
            if '--query' in cmd:
                res.stdout = cmd[-1].replace('.drv', '-out') + '\n'
            return res

        with mock.patch.object(vm_test_beast.os, 'access', return_value=True), \
                mock.patch.object(vm_test_beast.subprocess, 'run', side_effect=fake_sub), \
                mock.patch.object(vm_test_beast, 'run', side_effect=fake_run), \
                mock.patch('sys.stdout', new_callable=io.StringIO):
            rc = vm_test_beast.main(['3', 'boot=/nix/store/boot.drv',
                                     'shell-startup=/nix/store/shell-startup.drv',
                                     'vm=/nix/store/vm.drv'])
        self.assertEqual(rc, 0)
        # shell-startup must finish before boot or vm start.
        end_shell = events.index(('end', 0, 'shell-startup'))
        start_boot = next(i for i, e in enumerate(events) if e[0] == 'start' and e[2] == 'boot')
        start_vm = next(i for i, e in enumerate(events) if e[0] == 'start' and e[2] == 'vm')
        self.assertLess(end_shell, start_boot)
        self.assertLess(end_shell, start_vm)

    def test_beast_retries_only_failed_vm_once_alone_with_fresh_number(self):
        calls = []
        attempts = {'boot': 0, 'vm': 0, 'dictation': 0}

        def fake_run(number, name, driver):
            attempts[name] += 1
            calls.append((number, name, attempts[name]))
            if name == 'vm' and attempts[name] == 1:
                return False
            return True

        def fake_sub(cmd, **kwargs):
            res = mock.Mock(returncode=0)
            if '--query' in cmd:
                res.stdout = cmd[-1].replace('.drv', '-out') + '\n'
            return res

        with mock.patch.object(vm_test_beast.os, 'access', return_value=True), \
                mock.patch.object(vm_test_beast.subprocess, 'run', side_effect=fake_sub), \
                mock.patch.object(vm_test_beast, 'run', side_effect=fake_run), \
                mock.patch('sys.stdout', new_callable=io.StringIO) as out:
            rc = vm_test_beast.main(['3', 'boot=/nix/store/boot.drv',
                                     'vm=/nix/store/vm.drv',
                                     'dictation=/nix/store/dictation.drv'])
        self.assertEqual(rc, 0)
        self.assertEqual(attempts, {'boot': 1, 'vm': 2, 'dictation': 1})
        # Work numbers must all be distinct so retry sockets/dirs never collide.
        numbers = [number for number, _, _ in calls]
        self.assertEqual(len(numbers), len(set(numbers)))
        # Retry must happen after attempt 1 finished for all VMs, and print the retry line.
        self.assertEqual(calls[-1][1:], ('vm', 2))
        self.assertIn('vm-test: retrying failed test alone: vm', out.getvalue())

    def test_beast_fails_when_retry_also_fails(self):
        attempts = {'boot': 0, 'vm': 0}

        def fake_run(number, name, driver):
            attempts[name] += 1
            return name != 'vm'

        def fake_sub(cmd, **kwargs):
            res = mock.Mock(returncode=0)
            if '--query' in cmd:
                res.stdout = cmd[-1].replace('.drv', '-out') + '\n'
            return res

        with mock.patch.object(vm_test_beast.os, 'access', return_value=True), \
                mock.patch.object(vm_test_beast.subprocess, 'run', side_effect=fake_sub), \
                mock.patch.object(vm_test_beast, 'run', side_effect=fake_run), \
                mock.patch('sys.stdout', new_callable=io.StringIO) as out:
            rc = vm_test_beast.main(['2', 'boot=/nix/store/boot.drv', 'vm=/nix/store/vm.drv'])
        self.assertEqual(rc, 1)
        self.assertEqual(attempts, {'boot': 1, 'vm': 2})
        self.assertIn('vm-test: failed: vm', out.getvalue())

    def test_beast_exit_2_without_retry_on_missing_kvm_or_build_failure(self):
        with mock.patch.object(vm_test_beast.os, 'access', return_value=False), \
                mock.patch.object(vm_test_beast, 'run') as run_mock, \
                mock.patch('sys.stdout', new_callable=io.StringIO):
            self.assertEqual(vm_test_beast.main(['3', 'boot=/nix/store/boot.drv']), 2)
        run_mock.assert_not_called()

        with mock.patch.object(vm_test_beast.os, 'access', return_value=True), \
                mock.patch.object(vm_test_beast.subprocess, 'run', return_value=mock.Mock(returncode=1)), \
                mock.patch.object(vm_test_beast, 'run') as run_mock, \
                mock.patch('sys.stdout', new_callable=io.StringIO):
            self.assertEqual(vm_test_beast.main(['3', 'boot=/nix/store/boot.drv']), 2)
        run_mock.assert_not_called()


def step(name, status, started=None, completed=None):
    stamp = lambda moment: moment and moment.strftime('%Y-%m-%dT%H:%M:%SZ')
    return {'name': name, 'status': status, 'started_at': stamp(started), 'completed_at': stamp(completed)}


class WatchTests(unittest.TestCase):
    start = datetime(2026, 11, 28, 8, 0, tzinfo=UTC)

    def usual(self):
        passing = [{'name': 'checks', 'steps': [
            step('Build the desktop VM tests', 'completed', self.start, self.start + timedelta(minutes=20))]}]
        return watch.durations(passing)

    def running(self, minutes, name='Build the desktop VM tests'):
        return [{'name': 'checks', 'steps': [step(name, 'in_progress', self.start)]}], self.start + timedelta(minutes=minutes)

    def test_a_step_within_its_usual_time_is_not_overdue(self):
        jobs, now = self.running(39)
        self.assertEqual(watch.overdue(jobs, self.usual(), now), [])

    def test_a_step_far_past_its_usual_time_is_overdue(self):
        # 20 minutes then: overdue after 20 × 1.5 + 10 = 40 minutes.
        jobs, now = self.running(41)
        [(job, name, spent, before)] = watch.overdue(jobs, self.usual(), now)
        self.assertEqual((job, name, spent, before), ('checks', 'Build the desktop VM tests', 41 * 60, 20 * 60))

    def test_a_step_the_last_run_had_not_gets_an_hour(self):
        jobs, now = self.running(59, 'A new step')
        self.assertEqual(watch.overdue(jobs, self.usual(), now), [])
        jobs, now = self.running(61, 'A new step')
        self.assertEqual(len(watch.overdue(jobs, self.usual(), now)), 1)


if __name__ == '__main__':
    unittest.main()
