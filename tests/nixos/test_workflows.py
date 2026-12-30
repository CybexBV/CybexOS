"""The shell the update workflows run, outside GitHub: their steps' scripts,
taken from the workflow files, against a throwaway Git origin and stand-ins
for nix and gh. No network."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import textwrap
import unittest

ROOT = Path(__file__).resolve().parents[2]
WORKFLOWS = ROOT / '.github/workflows'


def step_script(workflow, name):
    """The `run: |` block of the step called `name`, dedented as YAML does."""
    lines = (WORKFLOWS / workflow).read_text().splitlines()
    start = next(i for i, line in enumerate(lines) if line.strip() == f'- name: {name}')
    run = next(i for i in range(start + 1, len(lines)) if lines[i].strip() == 'run: |')
    indent = len(lines[run]) - len(lines[run].lstrip())
    block = []
    for line in lines[run + 1:]:
        if line.strip() and len(line) - len(line.lstrip()) <= indent:
            break
        block.append(line)
    return textwrap.dedent('\n'.join(block)) + '\n'


class NixpkgsUpdateTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-workflow-')
        self.addCleanup(directory.cleanup)
        self.base = base = Path(directory.name)
        self.work, self.origin, tools = base / 'work', base / 'origin.git', base / 'bin'
        tools.mkdir()
        self.git('init', '--quiet', '--bare', str(self.origin), cwd=base)
        self.git('init', '--quiet', '--initial-branch=main', str(self.work), cwd=base)
        for key, value in (('user.name', 'Workflow Test'), ('user.email', 'workflow@example.invalid')):
            self.git('config', key, value)
        (self.work / 'flake.lock').write_text(json.dumps(self.lock('1' * 40)) + '\n')
        self.git('add', '.')
        self.git('commit', '--quiet', '-m', 'Fixture')
        self.git('remote', 'add', 'origin', str(self.origin))
        self.git('push', '--quiet', 'origin', 'main')
        # A stand-in nix: `flake update nixpkgs` moves the lock to $NEXT_REV.
        (tools / 'nix').write_text(
            '#!/bin/sh\nexec python3 -c "import json, os\n'
            "l = json.load(open('flake.lock'))\n"
            "l['nodes']['nixpkgs']['locked']['rev'] = os.environ['NEXT_REV']\n"
            "json.dump(l, open('flake.lock', 'w'))\"\n")
        (tools / 'nix').chmod(0o755)
        self.environment = os.environ | {'PATH': f'{tools}:{os.environ["PATH"]}',
                                         'GITHUB_OUTPUT': str(base / 'output'),
                                         'GITHUB_STEP_SUMMARY': str(base / 'summary')}

    @staticmethod
    def lock(rev):
        return {'version': 7, 'root': 'root', 'nodes': {'root': {'inputs': {'nixpkgs': 'nixpkgs'}},
                                                        'nixpkgs': {'locked': {'rev': rev}}}}

    def git(self, *arguments, cwd=None):
        return subprocess.run(['git', *arguments], cwd=cwd or self.work, check=True,
                              capture_output=True, text=True).stdout

    def run_step(self, rev):
        (self.base / 'output').write_text('')
        return subprocess.run(['bash', '-e', '-c', step_script('nixpkgs-update.yml', 'Move Nixpkgs on a branch')],
                              cwd=self.work, env=self.environment | {'NEXT_REV': rev},
                              capture_output=True, text=True)

    def test_a_moved_nixpkgs_is_committed_on_a_branch_and_pushed(self):
        result = self.run_step('2' * 40)
        self.assertEqual(result.returncode, 0, result.stderr)
        output = dict(line.split('=', 1) for line in (self.base / 'output').read_text().splitlines())
        self.assertEqual(output['changed'], 'true')
        self.assertEqual(output['branch'], 'nixpkgs-update')
        self.assertEqual((output['before'], output['after']), ('1' * 40, '2' * 40))
        pushed = self.git('show', f'{output["branch"]}:flake.lock', cwd=self.origin)
        self.assertEqual(json.loads(pushed)['nodes']['nixpkgs']['locked']['rev'], '2' * 40)
        self.assertIn('Update Nixpkgs to 222222222222',
                      self.git('log', '--format=%s', '-1', output['branch'], cwd=self.origin))
        # main never moves.
        self.assertEqual(json.loads(self.git('show', 'main:flake.lock', cwd=self.origin))
                         ['nodes']['nixpkgs']['locked']['rev'], '1' * 40)

    def test_the_next_update_replaces_the_branch(self):
        self.assertEqual(self.run_step('2' * 40).returncode, 0)
        self.git('checkout', '--quiet', 'main')
        self.git('branch', '--quiet', '-D', 'nixpkgs-update')
        result = self.run_step('3' * 40)
        self.assertEqual(result.returncode, 0, result.stderr)
        pushed = self.git('show', 'nixpkgs-update:flake.lock', cwd=self.origin)
        self.assertEqual(json.loads(pushed)['nodes']['nixpkgs']['locked']['rev'], '3' * 40)
        self.assertEqual(self.git('rev-list', '--count', 'main..nixpkgs-update', cwd=self.origin).strip(), '1')

    def test_an_unchanged_nixpkgs_pushes_nothing(self):
        result = self.run_step('1' * 40)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.base / 'output').read_text(), 'changed=false\n')
        self.assertEqual(self.git('branch', '--list', 'nixpkgs-update', cwd=self.origin), '')


class VendorReportTests(unittest.TestCase):
    def test_only_this_attempts_live_review_artifacts_get_a_download_link(self):
        script = step_script('vendor-updates.yml', 'Report pins that need review')
        start = script.index('python3 -I - "$RUNNER_TEMP/artifacts.json"')
        snippet = script[start:script.index('\nPY\n', start) + len('\nPY\n')]
        with tempfile.TemporaryDirectory() as temporary:
            artifacts = [{'id': 42, 'name': 'review-folio-2', 'expired': False},
                         {'id': 43, 'name': 'review-omawrite-1', 'expired': False},
                         {'id': 44, 'name': 'review-omawrite-2', 'expired': True},
                         {'id': 45, 'name': 'pins', 'expired': False}]
            (Path(temporary) / 'artifacts.json').write_text(json.dumps({'artifacts': artifacts}))
            env = dict(os.environ, RUNNER_TEMP=temporary, run='https://example.invalid/runs/7', GITHUB_RUN_ATTEMPT='2')
            result = subprocess.run(['bash', '-e', '-c', snippet], env=env, check=True, capture_output=True, text=True)
            self.assertEqual(result.stdout, '- [Folio patch and test results](https://example.invalid/runs/7/artifacts/42)\n')

    def test_the_branch_report_lists_each_update(self):
        script = step_script('vendor-updates.yml', 'Push the update branch')
        start = script.index('python3 -I - "$RUNNER_TEMP/pins/changes.json" <<')
        snippet = script[start:script.index('\nEOF\n', start) + len('\nEOF\n')]
        with tempfile.TemporaryDirectory(prefix='cybexos-workflow-') as temporary:
            (Path(temporary) / 'pins').mkdir()
            (Path(temporary) / 'pins/changes.json').write_text(json.dumps([
                {'title': 'Codex', 'from': '0.167.0', 'to': '0.167.2'},
                {'title': 'Brave Origin', 'from': '1.99.55', 'to': '1.99.57'}]))
            result = subprocess.run(['bash', '-e', '-c', snippet], env=os.environ | {'RUNNER_TEMP': temporary},
                                    capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, '- Codex 0.167.0 → 0.167.2\n- Brave Origin 1.99.55 → 1.99.57\n')


class SourceJobTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-source-step-')
        self.addCleanup(directory.cleanup)
        self.base = base = Path(directory.name)
        self.work, tools = base / 'work', base / 'bin'
        (self.work / 'tests').mkdir(parents=True)
        (self.work / 'scripts').mkdir(parents=True)
        tools.mkdir()
        # Copy the real parallel runner and retry helper.
        for rel in ('tests/checks.bash', 'scripts/once-more'):
            target = self.work / rel
            target.write_text((ROOT / rel).read_text())
            target.chmod((ROOT / rel).stat().st_mode)
        # Stand-in shell_fonts.py that records how many times installed_fonts_etc() runs.
        (self.work / 'tests/shell_fonts.py').write_text(
            'import os\nfrom pathlib import Path\n'
            'def installed_fonts_etc():\n'
            '    with open(os.environ["FONT_LOG"], "a") as fh: fh.write("fonts\\n")\n'
            '    return Path("/fake/etc/fonts")\n')
        # Stand-in nix: records invocation and executes `nix develop -c ...`.
        (tools / 'nix').write_text(
            '#!/usr/bin/env bash\n'
            'echo "$@" >> "$NIX_LOG"\n'
            'shift 2\n'
            'exec "$@"\n')
        (tools / 'nix').chmod(0o755)
        self.script = step_script('nixos.yml', 'Run standalone desktop and native checks')
        self.env = {k: v for k, v in os.environ.items() if k != 'CYBEXOS_TEST_FONTS_ETC'} | {
            'PATH': f'{tools}:{os.environ["PATH"]}',
            'FONT_LOG': str(base / 'fonts.log'),
            'NIX_LOG': str(base / 'nix.log'),
            'CALL_LOG': str(base / 'calls.log'),
        }

    def write_checks(self, outcomes):
        """Create stand-in scripts for the 4 standalone checks with per-run exit codes."""
        state = self.base / 'state'
        state.mkdir(exist_ok=True)
        for name, codes in outcomes.items():
            (state / f'{name}.json').write_text(json.dumps(codes))
            script = self.work / 'tests' / name
            script.write_text(
                'import json, os, sys, time\n'
                'from pathlib import Path\n'
                f'state = Path({str(state / (name + ".json"))!r})\n'
                'codes = json.loads(state.read_text())\n'
                'code = codes.pop(0)\n'
                'state.write_text(json.dumps(codes))\n'
                'with open(os.environ["CALL_LOG"], "a") as fh:\n'
                f'    fh.write({name!r} + " " + os.environ.get("CYBEXOS_TEST_FONTS_ETC", "") + "\\n")\n'
                'sys.exit(code)\n')

    def test_single_flake_retries_only_that_check_under_one_dev_shell(self):
        self.write_checks({
            'assistant-overlay.py': [0],
            'assistant-reply-views.py': [1, 0],
            'launcher.py': [0],
            'nixos-native': [0],
        })
        result = subprocess.run(['bash', '-e', '-c', self.script], cwd=self.work, env=self.env,
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        # Single nix develop invocation and single fonts build.
        self.assertEqual(len((self.base / 'nix.log').read_text().splitlines()), 1)
        self.assertEqual((self.base / 'fonts.log').read_text().splitlines(), ['fonts'])
        calls = (self.base / 'calls.log').read_text().splitlines()
        self.assertEqual(calls.count('assistant-overlay.py /fake/etc/fonts'), 1)
        self.assertEqual(calls.count('assistant-reply-views.py /fake/etc/fonts'), 2)
        self.assertEqual(calls.count('launcher.py /fake/etc/fonts'), 1)
        self.assertEqual(calls.count('nixos-native /fake/etc/fonts'), 1)
        self.assertIn('::warning title=Step retried::python3 -B tests/assistant-reply-views.py failed and runs once more',
                      result.stdout)

    def test_permanent_failures_report_all_failing_checks(self):
        self.write_checks({
            'assistant-overlay.py': [1, 1],
            'assistant-reply-views.py': [0],
            'launcher.py': [1, 1],
            'nixos-native': [0],
        })
        result = subprocess.run(['bash', '-e', '-c', self.script], cwd=self.work, env=self.env,
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 1)
        calls = (self.base / 'calls.log').read_text().splitlines()
        self.assertEqual(calls.count('assistant-overlay.py /fake/etc/fonts'), 2)
        self.assertEqual(calls.count('launcher.py /fake/etc/fonts'), 2)
        self.assertEqual(calls.count('assistant-reply-views.py /fake/etc/fonts'), 1)
        self.assertEqual(calls.count('nixos-native /fake/etc/fonts'), 1)
        self.assertIn('FAILED, 2 of 4 checks:', result.stdout)
        self.assertIn('tests/assistant-overlay.py (exit 1)', result.stdout)
        self.assertIn('tests/launcher.py (exit 1)', result.stdout)


if __name__ == '__main__':
    unittest.main()
