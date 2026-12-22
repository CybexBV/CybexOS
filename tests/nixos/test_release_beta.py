"""release/beta against a throwaway Git origin, a stand-in gh and a recording release/publish; no network."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[2]
TITLE = 'NixOS qualification'
# Keeps the runs in $GH_STATE/runs.json; a started one gets the next outcome in $GH_STATE/outcomes.json.
GH = r'''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
from urllib.parse import parse_qs, urlsplit
import subprocess
state, arguments = Path(os.environ['GH_STATE']), sys.argv[1:]
runs = json.loads((state / 'runs.json').read_text())
with open(state / 'calls.log', 'a') as log:
    log.write(' '.join(arguments) + '\n')
def save():
    (state / 'runs.json').write_text(json.dumps(runs))
if arguments[:2] == ['workflow', 'run']:
    branch = arguments[arguments.index('--ref') + 1]
    sha = subprocess.run(['git', 'ls-remote', os.environ['ORIGIN'], 'refs/heads/' + branch], capture_output=True, text=True).stdout.split()[0]
    outcomes = json.loads((state / 'outcomes.json').read_text())
    status, conclusion, step = outcomes.pop(0)
    (state / 'outcomes.json').write_text(json.dumps(outcomes))
    runs.insert(0, {'id': 100 + len(runs), 'head_branch': branch, 'head_sha': sha, 'status': status, 'conclusion': conclusion,
                    'step': step, 'event': 'workflow_dispatch', 'display_title': 'NixOS qualification', 'html_url': 'run'})
    save()
elif arguments[:2] == ['run', 'cancel']:
    for run in runs:
        if str(run['id']) == arguments[2]:
            run.update(status='completed', conclusion='cancelled')
    save()
elif arguments[0] == 'api':
    url = urlsplit(arguments[1]); path = url.path.split('/actions/')[1]; query = parse_qs(url.query)
    if path == 'workflows/nixos.yml/runs':
        wanted = {'branch': 'head_branch', 'head_sha': 'head_sha', 'status': 'conclusion'}
        print(json.dumps({'workflow_runs': [run for run in runs if all(
            run[wanted[key]] == value[0] for key, value in query.items() if key in wanted)]}))
    elif path.endswith('/jobs'):
        run = next(run for run in runs if str(run['id']) == path.split('/')[1])
        print(json.dumps({'jobs': [{'id': 1, 'name': 'source', 'html_url': 'job', 'steps': [
            {'name': 'tests', 'status': 'completed', 'conclusion': run['step'],
             'started_at': '2026-12-22T10:00:00Z', 'completed_at': '2026-12-22T10:01:00Z'}]}]}))
    elif path.endswith('/logs'):
        print('2026-12-22T10:00:30.0Z the launcher test failed')
    else:
        print(json.dumps(next(run for run in runs if str(run['id']) == path.split('/')[1])))
'''


class BetaTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-beta-test-')
        self.addCleanup(directory.cleanup)
        self.base = base = Path(directory.name)
        self.origin, self.work, self.state = base / 'origin.git', base / 'work', base / 'gh'
        self.state.mkdir()
        self.git('init', '--quiet', '--bare', '--initial-branch=main', str(self.origin), cwd=base)
        self.git('init', '--quiet', '--initial-branch=main', str(self.work), cwd=base)
        for name, value in (('user.name', 'Release Test'), ('user.email', 'release@example.invalid')):
            self.git('config', name, value)
        for path in ('release/beta', 'release/product.json', 'scripts/watch-full-check', 'scripts/image-reuse'):
            (self.work / path).parent.mkdir(exist_ok=True)
            shutil.copy2(ROOT / path, self.work / path)
        # The real one has its own tests (test_release.py).
        (self.work / 'release/publish').write_text(
            '#!/bin/sh\n[ "$(git rev-parse --abbrev-ref HEAD)" = "release-$1" ] || exit 9\n'
            '[ -z "$(git status --porcelain)" ] || exit 9\necho "$@" >> "$GH_STATE/published"\n')
        (self.work / 'release/publish').chmod(0o755)
        self.write('VERSION', '1.0.1\n', 'First release')
        self.write('product.txt', 'one\n', 'Product')
        self.git('remote', 'add', 'origin', str(self.origin))
        self.git('push', '--quiet', 'origin', 'main')
        self.git('switch', '--quiet', '-c', 'release-1.0.2')
        self.write('VERSION', '1.0.2\n', 'Prepare Cybex OS 1.0.2 release\n\nCo-Authored-By: Someone <someone@example.invalid>')
        self.push()
        tools = base / 'bin'
        tools.mkdir()
        (tools / 'gh').write_text(GH)
        (tools / 'gh').chmod(0o755)
        self.environment = os.environ | {'PATH': f'{tools}:{os.environ["PATH"]}', 'GH_STATE': str(self.state),
                                         'ORIGIN': str(self.origin), 'TMPDIR': str(base), 'PYTHONDONTWRITEBYTECODE': '1',
                                         'CYBEXOS_RELEASE_DETACH': 'process'}
        self.gh([], [])

    def git(self, *arguments, cwd=None):
        return subprocess.run(['git', *arguments], cwd=cwd or self.work, check=True, capture_output=True, text=True).stdout.strip()

    def write(self, path, text, message):
        (self.work / path).parent.mkdir(parents=True, exist_ok=True)
        (self.work / path).write_text(text)
        self.git('add', '.')
        self.git('commit', '--quiet', '-m', message)

    def push(self):
        self.git('push', '--quiet', 'origin', 'release-1.0.2')

    def gh(self, runs, outcomes):
        (self.state / 'runs.json').write_text(json.dumps(runs))
        (self.state / 'outcomes.json').write_text(json.dumps(outcomes))

    def runs(self):
        return json.loads((self.state / 'runs.json').read_text())

    def background(self, number, branch, sha='other', status='in_progress'):
        return {'id': number, 'head_branch': branch, 'head_sha': sha, 'status': status, 'conclusion': None, 'step': None,
                'event': 'workflow_dispatch', 'display_title': TITLE, 'html_url': 'run'}

    def beta(self, *arguments):
        return subprocess.run([str(self.work / 'release/beta'), '1.0.2', *arguments], cwd=self.work, env=self.environment,
                              capture_output=True, text=True, timeout=60)

    def published(self):
        path = self.state / 'published'
        return path.read_text().splitlines() if path.exists() else []

    PASS, FAIL = ('completed', 'success', 'success'), ('in_progress', None, 'failure')

    def test_a_passing_check_is_published_and_merged(self):
        self.gh([self.background(1, 'main'), self.background(2, 'vendor-update')], [self.PASS])
        # Work that landed on main meanwhile stays.
        other = self.base / 'other'
        self.git('clone', '--quiet', str(self.origin), str(other))
        (other / 'later.txt').write_text('later\n')
        for command in (('config', 'user.name', 'x'), ('config', 'user.email', 'x@example.invalid'), ('add', '.'),
                        ('commit', '--quiet', '-m', 'Later'), ('push', '--quiet', 'origin', 'main')):
            self.git(*command, cwd=other)
        result = self.beta()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.published(), ['1.0.2'])
        self.assertEqual({run['id']: run['conclusion'] for run in self.runs()}, {102: 'success', 1: 'cancelled', 2: 'cancelled'})
        self.assertEqual(self.git('show', 'main:VERSION', cwd=self.origin), '1.0.2')
        self.assertEqual(self.git('show', 'main:later.txt', cwd=self.origin), 'later')
        self.assertEqual(self.git('log', '-1', '--format=%B', 'main', cwd=self.origin),
                         'Merge Cybex OS 1.0.2 beta release\n\nCo-Authored-By: Someone <someone@example.invalid>')
        # Once more is harmless: it finds the passed run and the merged branch.
        self.assertEqual(self.beta().returncode, 0)
        self.assertEqual(len(self.runs()), 3)

    def test_the_first_failure_ends_the_round_and_publishes_nothing(self):
        self.gh([], [self.FAIL])
        result = self.beta()
        self.assertEqual(result.returncode, 1)
        self.assertIn('source: tests failed', result.stdout)
        self.assertIn('the launcher test failed', result.stdout)
        self.assertEqual(self.published(), [])
        self.assertEqual(self.git('show', 'main:VERSION', cwd=self.origin), '1.0.1')
        self.assertIn('ended with exit code 1', self.beta('--status').stdout)

    def next_round(self, path):
        self.gh([], [self.FAIL, self.PASS])
        self.assertEqual(self.beta().returncode, 1)
        self.write(path, 'fixed\n', 'Fix')
        self.push()
        result = self.beta()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return self.runs()[1]

    def test_a_fixed_test_leaves_the_round_before_going(self):
        self.assertEqual(self.next_round('tests/test_x.py')['status'], 'in_progress')

    def test_a_fixed_product_cancels_the_round_before(self):
        self.assertEqual(self.next_round('product.txt')['conclusion'], 'cancelled')

    def test_a_running_check_of_the_commit_is_followed_not_started_again(self):
        self.gh([dict(self.background(5, 'release-1.0.2', self.git('rev-parse', 'HEAD')), step='failure')], [])
        self.assertEqual(self.beta().returncode, 1)
        self.assertEqual(len(self.runs()), 1)

    def test_it_goes_on_when_the_thread_that_started_it_ends(self):
        self.gh([], [('in_progress', None, None)])
        started = subprocess.Popen([str(self.work / 'release/beta'), '1.0.2'], cwd=self.work, env=self.environment,
                                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        record = self.work / '.git/cybexos-release/1.0.2/state.json'
        deadline = time.monotonic() + 30
        while not self.runs() or not json.loads(record.read_text()).get('pid'):
            self.assertLess(time.monotonic(), deadline)
            time.sleep(0.05)
        started.kill()
        started.wait()
        self.assertIn('1.0.2 at ' + self.git('rev-parse', 'HEAD')[:12] + ': running', self.beta('--status').stdout)
        # A new commit takes over from the round that still runs.
        self.gh(self.runs(), [self.PASS])
        self.write('product.txt', 'two\n', 'Fix')
        self.push()
        result = self.beta()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.published(), ['1.0.2'])

    def test_only_a_pushed_release_branch_is_released(self):
        (self.work / 'product.txt').write_text('uncommitted\n')
        self.assertIn('commit your changes first', self.beta().stderr)
        self.git('commit', '--quiet', '-am', 'Local')
        self.assertIn('push it first', self.beta().stderr)
        self.git('switch', '--quiet', 'main')
        result = self.beta()
        self.assertEqual(result.returncode, 2)
        self.assertIn('run it from the branch release-1.0.2, not main', result.stderr)
        self.assertEqual(self.runs(), [])


if __name__ == '__main__':
    unittest.main()
