"""The full check's own parts: which results a new round keeps (release/product.json,
scripts/image-reuse), the checks job's builds (scripts/ci-check-groups), the
follower (scripts/watch-full-check) and the background check (scripts/idle-check).
No network."""
import contextlib
from datetime import UTC, datetime, timedelta
import importlib.machinery
import importlib.util
import io
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
WORKFLOW = (ROOT / '.github/workflows/nixos.yml').read_text()
NOW = datetime(2026, 12, 22, 12, 0, tzinfo=UTC)


def load(name, path):
    loader = importlib.machinery.SourceFileLoader(name, str(ROOT / path))
    module = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
    loader.exec_module(module)
    return module


reuse = load('image_reuse', 'scripts/image-reuse')
eval_checks = load('ci_eval_checks', 'scripts/ci-eval-checks')
groups = load('ci_check_groups', 'scripts/ci-check-groups')
run_vms = load('run_vm_checks', 'scripts/run-vm-checks')
vm_test = load('vm_test', 'scripts/vm-test')
watch = load('watch_full_check', 'scripts/watch-full-check')
idle = load('idle_check', 'scripts/idle-check')
PRODUCT = reuse.product_files()


def is_product(path):
    return not reuse.within(path, PRODUCT['not']) or reuse.within(path, PRODUCT['but'])


class ProductFilesTests(unittest.TestCase):
    def test_every_named_file_exists(self):
        for key in ('not', 'but', 'image'):
            for path in PRODUCT[key]:
                with self.subTest(path):
                    self.assertTrue((ROOT / path).exists())

    def test_what_the_packages_and_modules_read_is_product(self):
        # A file left out here fails the full check's builds, half an hour
        # into a release; a file wrongly left out of the image job's hash
        # would let it keep a result that no longer holds.
        named = set()
        for path in [*ROOT.glob('nix/packages/**/*.nix'), *ROOT.glob('nix/modules/**/*.nix'), ROOT / 'nix/kernel-packages.nix']:
            for line in path.read_text().splitlines():
                if not line.lstrip().startswith('#'):
                    named.update(re.findall(r'(?:\.\./)+([\w./-]+)', line))
                    named.update(re.findall(r'(?<![\w./$}-])((?:scripts|tests|docs|release|arch|nix/tests)/[\w./-]+)', line))
        named = {path.rstrip('/.') for path in named if (ROOT / path).exists()}
        self.assertIn('scripts/nvidia-hardware-catalogue.py', named)
        self.assertIn('tests/desktop-smoke', named)
        self.assertIn('nix/tests/desktop-runtime.py', named)
        self.assertEqual({path for path in named if not is_product(path)}, set())

    def test_the_flake_reads_the_same_list(self):
        flake = (ROOT / 'flake.nix').read_text()
        self.assertIn('importJSON ./release/product.json', flake)
        checks = flake.split('      checks = each (system: let', 1)[1].split('      devShells = each', 1)[0]
        # Only these three compare a machine with this exact source.
        real = re.findall(r'(\S+) = import \./nix/tests/[\w-]+\.nix \{\s*inherit [^;}]*\bmodule\b', checks)
        self.assertEqual(sorted(real), ['kernel-policy', 'parity', 'vm'])

    def test_a_test_keeps_the_image_result_and_the_product_or_the_image_job_do_not(self):
        base = [('tests/nixos/test_boot.py', '100644', 'a'), ('release/notes.md', '100644', 'b'),
                ('VERSION', '100644', 'c'), ('desktop/quickshell/shell.qml', '100644', 'd'),
                ('scripts/qualify-installations', '100755', 'e'), ('scripts/vm-test', '100755', 'f'),
                ('tests/lib/quickshell-live', '100644', 'g'), ('docs/arch.md', '100644', 'h')]
        key = reuse.image_key(base, PRODUCT)
        changed = {path: reuse.image_key([(p, m, 'new' if p == path else s) for p, m, s in base], PRODUCT) == key
                   for path, _, _ in base}
        self.assertEqual({path for path, same in changed.items() if same},
                         {'tests/nixos/test_boot.py', 'release/notes.md', 'scripts/vm-test', 'docs/arch.md'})
        self.assertNotEqual(reuse.image_key([(p, '100755' if p == 'VERSION' else m, s) for p, m, s in base], PRODUCT), key)

    def test_the_image_job_never_runs_more_than_28_gib_of_vms(self):
        # The upgrade (16) and one installation (12), or two installations.
        script = (ROOT / 'scripts/full-check-image').read_text()
        order = [script.index(line) for line in ('\nqualify_upgrade &\n', '\nif ! build_iso . ', '\nqualify_installation plain &\n',
                                                 '\nwait "$upgrade" ||', '\nqualify_installation encrypted ||')]
        self.assertEqual(order, sorted(order))

    def test_what_the_image_job_runs_counts(self):
        script = (ROOT / 'scripts/full-check-image').read_text()
        for path in re.findall(r'nix develop -c (scripts/[\w-]+)', script) + ['scripts/full-check-image']:
            self.assertIn(path, PRODUCT['image'])


class ImageReuseTests(unittest.TestCase):
    def find(self, runs, trees, jobs, since=NOW - timedelta(days=30)):
        def api(path):
            if path.startswith('actions/workflows/'):
                return {'workflow_runs': runs}
            if path.startswith('git/trees/'):
                return {'tree': [{'path': 'VERSION', 'mode': '100644', 'type': 'blob', 'sha': trees[path.split('/')[2].split('?')[0]]},
                                 {'path': 'tests', 'mode': '040000', 'type': 'tree', 'sha': 'x'}]}
            return {'jobs': jobs[int(path.split('/')[2])]}
        with mock.patch.object(reuse, 'api', api):
            return reuse.find(reuse.image_key([('VERSION', '100644', 'same')], PRODUCT), NOW, since, own_run=9)

    @staticmethod
    def run_of(number, hours, title=reuse.TITLE):
        stamp = (NOW - timedelta(hours=hours)).strftime('%Y-%m-%dT%H:%M:%SZ')
        return {'id': number, 'created_at': stamp, 'display_title': title, 'head_sha': f'c{number}', 'html_url': f'run/{number}'}

    @staticmethod
    def image(conclusion='success', step='success'):
        return [{'name': 'checks', 'conclusion': 'failure', 'steps': []},
                {'name': 'image', 'conclusion': conclusion, 'steps': [{'name': reuse.STEP, 'conclusion': step}]}]

    def test_the_result_of_the_same_product_is_kept_although_its_run_failed(self):
        found = self.find([self.run_of(9, 0), self.run_of(8, 1)], {'c8': 'same'}, {8: self.image()})
        self.assertEqual(found['id'], 8)

    def test_other_results_are_not(self):
        cases = {'another product': (self.run_of(8, 1), 'other', self.image(), {}),
                 'a failed image job': (self.run_of(8, 1), 'same', self.image('failure', 'failure'), {}),
                 'a job that reused a result itself': (self.run_of(8, 1), 'same', self.image(step='skipped'), {}),
                 'an old run': (self.run_of(8, 49), 'same', self.image(), {}),
                 'an upgrade from another release': (self.run_of(8, 1, reuse.TITLE + ' (upgrade from v1.0.25)'), 'same', self.image(), {}),
                 'a run from before the last release': (self.run_of(8, 2), 'same', self.image(), {'since': NOW - timedelta(hours=1)})}
        for name, (run, tree, jobs, options) in cases.items():
            with self.subTest(name):
                self.assertIsNone(self.find([run], {'c8': tree}, {8: jobs}, **options))

    def test_the_workflow_has_the_job_and_step_it_looks_for(self):
        image = WORKFLOW.split('\n  image:\n', 1)[1]
        self.assertIn(f'- name: {reuse.STEP}\n        if: ${{{{ steps.reuse.outputs.run == \'\' }}}}', image)
        self.assertIn('run: python3 -I -B scripts/image-reuse find', image)

    def test_an_unreachable_github_never_stops_the_job(self):
        with mock.patch.object(reuse, 'previous_release_time', side_effect=OSError('no network')), \
                mock.patch.dict('os.environ', {'FROM': ''}), contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(reuse.main(['find']), 0)
        self.assertIn('the job does its work', out.getvalue())


class CheckGroupTests(unittest.TestCase):
    @staticmethod
    def checks(*extra, without=()):
        vms = {name for names in vm_test.vm_tests().values() for name in names}
        names = sorted((vms | {'omasnap', 'folio', 'system', *extra}) - set(without))
        return {name: {'drv': f'/nix/store/{name}.drv', 'driver': f'/nix/store/{name}-driver.drv' if name in vms else None}
                for name in names}, vms

    def test_every_check_is_built_and_every_vm_test_runs(self):
        checks, vms = self.checks('a-new-check')
        chosen = groups.groups(checks)
        built = {path for part in chosen.values() for path in part}
        self.assertEqual({name for name, check in checks.items() if check['drv'] not in built}, groups.SOURCE_JOB)
        self.assertEqual(chosen['ALONE'], ['/nix/store/shell-startup.drv'])
        # The machines are built before the tests that run them.
        self.assertEqual({path for path in chosen['PACKAGES'] if path.endswith('-driver.drv')},
                         {f'/nix/store/{name}-driver.drv' for name in vms - groups.ALONE})
        self.assertEqual(sorted(chosen['VMS']), sorted(f'/nix/store/{name}.drv' for name in vms - groups.ALONE))
        self.assertEqual(chosen['VMS'][:2], ['/nix/store/settings-audit.drv', '/nix/store/settings-audit-2.drv'])

    def test_a_check_the_flake_lost_is_an_error(self):
        for name in ('folio', 'boot'):
            with self.subTest(name), self.assertRaisesRegex(ValueError, name):
                groups.groups(self.checks(without=[name])[0])

    def run_vms(self, outcomes):
        """Runs the script's main with a nix that gives each test its next outcome; the order it saw and the exit code."""
        order = []

        def start(command, **_):
            name = command[-1]
            order.append(name)
            return mock.Mock(stdout=[f'{name}> output\n'], wait=mock.Mock(return_value=outcomes[name].pop(0)))
        with mock.patch.object(run_vms.subprocess, 'Popen', side_effect=start), \
                mock.patch.object(run_vms.sys, 'argv', ['run-vm-checks', '--jobs', '1', *outcomes]), \
                contextlib.redirect_stdout(io.StringIO()) as out:
            return run_vms.main(), order, out.getvalue()

    def test_vm_tests_run_in_order_and_a_failed_one_once_more_at_the_end(self):
        code, order, out = self.run_vms({'long': [1, 0], 'short': [0]})
        self.assertEqual((code, order), (0, ['long', 'short', 'long']))
        self.assertIn('::warning title=Checks retried::These failed and run once more: long', out)
        code, order, out = self.run_vms({'long': [1, 1], 'short': [0]})
        self.assertEqual(code, 1)
        self.assertIn('run-vm-checks: failed: long', out)

    def test_the_source_job_builds_what_the_checks_job_leaves_out(self):
        source = WORKFLOW.split('\n  source:\n', 1)[1].split('\n  checks:\n', 1)[0]
        built = set(re.findall(r'\.#checks\.x86_64-linux\.([\w-]+)', source))
        self.assertEqual(built, groups.SOURCE_JOB)

    def test_the_checks_job_evaluates_the_flake_once(self):
        checks = WORKFLOW.split('\n  checks:\n', 1)[1].split('\n  image:\n', 1)[0]
        self.assertNotIn('nix flake check', checks)
        self.assertNotIn('steps.flake', checks)
        self.assertIn('id: choose', checks)
        self.assertIn('python3 -I -B scripts/ci-eval-checks --output "$RUNNER_TEMP/checks.json"', checks)
        self.assertIn('python3 -I -B scripts/ci-check-groups "$RUNNER_TEMP/checks.json" >> "$GITHUB_ENV"', checks)
        self.assertEqual(checks.count("steps.choose.outcome == 'success'"), 3)


def nix_usable():
    if not shutil.which('nix'):
        return False
    try:
        return subprocess.run([*eval_checks.NIX, 'eval', '--expr', '1'],
                              capture_output=True, text=True, timeout=30).returncode == 0
    except (OSError, subprocess.SubprocessError):
        return False


class EvalChecksTests(unittest.TestCase):
    VALID_FLAKE = """\
{
  outputs = { self }: let
    mkDrv = name: extra: (derivation {
      inherit name;
      system = "x86_64-linux";
      builder = "/bin/sh";
      args = [ "-c" "echo ok > $out" ];
    }) // extra;
    driverDrv = mkDrv "vm-check-driver" { };
  in {
    checks.x86_64-linux = {
      plain = mkDrv "plain-check" { };
      vm-like = mkDrv "vm-check" { driver = driverDrv; };
    };
    packages.x86_64-linux = {
      default = mkDrv "pkg-default" { };
    };
    devShells.x86_64-linux = {
      default = mkDrv "dev-shell" { };
    };
    nixosConfigurations.demo = {
      config.system.build.toplevel = mkDrv "nixos-demo" { };
    };
    nixosModules = {
      attr = { };
      func = { ... }: { };
      file = ./mod.nix;
    };
    templates.default = {
      path = ./tpl;
      description = "Demo template";
    };
  };
}
"""

    def test_locked_flake_url_covers_clean_path_and_dirty_trees(self):
        nar = 'sha256-abc+123/xyz='
        quoted = 'sha256-abc%2B123%2Fxyz%3D'
        clean = {'url': 'git+file:///repo?ref=refs/heads/main&rev=1234',
                 'locked': {'type': 'git', 'rev': '1234', 'narHash': nar}}
        self.assertEqual(eval_checks.locked_flake_url(clean),
                         f'git+file:///repo?ref=refs/heads/main&rev=1234&narHash={quoted}')

        shallow = {'url': 'git+file:///repo?rev=1234&shallow=1',
                   'locked': {'type': 'git', 'rev': '1234', 'shallow': True, 'narHash': nar}}
        self.assertEqual(eval_checks.locked_flake_url(shallow),
                         f'git+file:///repo?rev=1234&shallow=1&narHash={quoted}')

        path_ref = {'url': f'path:/tmp/f?lastModified=1&narHash={quoted}',
                    'locked': {'type': 'path', 'narHash': nar}}
        self.assertEqual(eval_checks.locked_flake_url(path_ref), path_ref['url'])

        dirty = {'url': 'git+file:///repo', 'dirtyRevision': '1234-dirty',
                 'path': '/nix/store/aaa-source', 'lastModified': 42,
                 'locked': {'type': 'git', 'dirtyRev': '1234-dirty', 'narHash': nar}}
        self.assertEqual(eval_checks.locked_flake_url(dirty),
                         f'path:/nix/store/aaa-source?lastModified=42&narHash={quoted}')

    def make_flake(self, nix_text, git=False, dirty=False):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-eval-checks-')
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        (root / 'mod.nix').write_text('{ }\n')
        (root / 'tpl').mkdir()
        (root / 'tpl' / 'file.txt').write_text('hello\n')
        (root / 'flake.nix').write_text(nix_text)
        if git:
            subprocess.run(['git', 'init', '-q', '-b', 'main', str(root)], check=True)
            subprocess.run(['git', '-C', str(root), 'config', 'user.name', 'Test'], check=True)
            subprocess.run(['git', '-C', str(root), 'config', 'user.email', 't@example.invalid'], check=True)
            subprocess.run(['git', '-C', str(root), 'add', '.'], check=True)
            subprocess.run(['git', '-C', str(root), 'commit', '-q', '-m', 'init'], check=True)
            if dirty:
                (root / 'tpl' / 'file.txt').write_text('dirty\n')
            return root, str(root)
        return root, f'path:{root}'

    @unittest.skipUnless(nix_usable(), 'nix is unavailable')
    def test_valid_flake_matches_direct_nix_eval_clean_and_dirty(self):
        for label, kwargs in (('path', {}), ('clean-git', {'git': True}), ('dirty-git', {'git': True, 'dirty': True})):
            with self.subTest(label):
                root, ref = self.make_flake(self.VALID_FLAKE, **kwargs)
                output = root / 'checks.json'
                result = subprocess.run(
                    ['python3', '-I', '-B', str(ROOT / 'scripts/ci-eval-checks'),
                     '--flake', ref, '--output', str(output), '--no-eval-cache'],
                    capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
                got = json.loads(output.read_text())
                expected_run = subprocess.run(
                    [*eval_checks.NIX, 'eval', '--json', '--no-eval-cache', f'{ref}#checks.x86_64-linux',
                     '--apply', 'builtins.mapAttrs (_: check: { drv = check.drvPath; driver = check.driver.drvPath or null; })'],
                    capture_output=True, text=True, check=True)
                expected = json.loads(expected_run.stdout)
                self.assertEqual(got, expected)
                self.assertIsNone(got['plain']['driver'])
                self.assertIsNotNone(got['vm-like']['driver'])

    @unittest.skipUnless(nix_usable(), 'nix is unavailable')
    def test_invalid_flake_outputs_fail_evaluation(self):
        cases = {
            'broken-package': ('packages.x86_64-linux.broken = builtins.throw "pkg boom";', 'pkg boom'),
            'non-drv-package': ('packages.x86_64-linux.bad = "not-a-drv";', 'packages.x86_64-linux.bad: expected a derivation'),
            'broken-devshell': ('devShells.x86_64-linux.default = builtins.throw "shell boom";', 'shell boom'),
            'broken-check': ('checks.x86_64-linux.broken = builtins.throw "check boom";', 'check boom'),
            'broken-nixos-config': ('nixosConfigurations.bad.config.system.build.toplevel = builtins.throw "cfg boom";', 'cfg boom'),
            'bad-nixos-module': ('nixosModules.bad = 42;', 'nixosModules.bad: expected an attribute set, function or path'),
            'missing-template-path': ('templates.bad = { path = "/nonexistent/cybexos-template"; description = "x"; };', 'templates.bad: path does not exist'),
            'unknown-top-level-output': ('unexpectedOutput = { };', 'unexpected top-level flake outputs: unexpectedOutput'),
            'impure-reference': ('packages.x86_64-linux.impure = mkDrv (builtins.readFile /etc/hostname);', 'pure evaluation mode'),
        }
        for name, (snippet, expected_error) in cases.items():
            with self.subTest(name):
                flake = (
                    '{ outputs = { self }: let mkDrv = n: derivation { name = n; system = "x86_64-linux"; '
                    'builder = "/bin/sh"; args = [ "-c" "echo > $out" ]; }; in {\n'
                    '  checks.x86_64-linux.ok = mkDrv "ok";\n'
                    f'  {snippet}\n'
                    '}; }\n'
                )
                _, ref = self.make_flake(flake)
                result = subprocess.run(
                    ['python3', '-I', '-B', str(ROOT / 'scripts/ci-eval-checks'),
                     '--flake', ref, '--no-eval-cache'],
                    capture_output=True, text=True)
                self.assertNotEqual(result.returncode, 0, f'{name} unexpectedly succeeded: {result.stdout}')
                self.assertIn(expected_error, result.stderr)


class FollowerTests(unittest.TestCase):
    STEP = {'name': 'Build the VM tests', 'status': 'completed', 'conclusion': 'failure',
            'started_at': '2026-12-22T10:29:00Z', 'completed_at': '2026-12-22T10:41:00Z'}

    def follow(self, status, step, **options):
        job = {'id': 5, 'name': 'checks', 'html_url': 'job/5', 'steps': [step]}
        answers = {'actions/runs/7': {'status': status, 'conclusion': 'failure' if status == 'completed' else None, 'html_url': 'run/7'},
                   'actions/runs/7/jobs?per_page=100': {'jobs': [job]}}
        log = ('2026-12-22T10:28:59.1Z before\n2026-12-22T10:30:00.1Z \x1b[31mdictation failed\x1b[0m\n'
               '2026-12-22T10:41:00.9Z last line\n2026-12-22T10:41:30.1Z after\n')
        with mock.patch.object(watch, 'api', answers.get), mock.patch.object(watch, 'baseline', return_value={}), \
                mock.patch.object(watch.subprocess, 'run', return_value=subprocess.CompletedProcess([], 0, log, '')), \
                contextlib.redirect_stdout(io.StringIO()) as out:
            return watch.follow(7, every=0, **options), out.getvalue()

    def test_the_first_failed_step_ends_the_wait_with_its_log(self):
        code, out = self.follow('in_progress', self.STEP)
        self.assertEqual(code, 1)
        self.assertIn('    dictation failed\n    last line\n', out)
        self.assertNotIn('before', out)
        self.assertNotIn('after', out)
        self.assertIn('the rest of the run goes on', out)

    def test_a_round_that_reused_results_does_not_make_the_next_one_look_stuck(self):
        def jobs(minutes):
            step = {'name': 'Build and install', 'started_at': '2026-12-22T10:00:00Z', 'completed_at': f'2026-12-22T10:{minutes:02}:00Z'}
            return {'jobs': [{'name': 'image', 'steps': [step]}]}
        answers = {'actions/workflows/nixos.yml/runs?status=success&per_page=5': {'workflow_runs': [{'id': 9}, {'id': 8}, {'id': 7}, {'id': 6}]},
                   'actions/runs/8/jobs?per_page=100': jobs(0), 'actions/runs/7/jobs?per_page=100': jobs(28),
                   'actions/runs/6/jobs?per_page=100': jobs(25)}
        with mock.patch.object(watch, 'api', answers.__getitem__):
            self.assertEqual(watch.baseline(9), {('image', 'Build and install'): 28 * 60})

    def test_steps_that_have_not_started_are_not_listed(self):
        for status in ('queued', 'pending'):
            _, out = self.follow('completed', {'name': 'Later step', 'status': status, 'conclusion': None})
            self.assertNotIn('Later step', out)

    def test_a_finished_run_shows_its_failures_too(self):
        code, out = self.follow('completed', self.STEP, to_the_end=True)
        self.assertEqual(code, 1)
        self.assertIn('checks: Build the VM tests failed', out)

    def test_a_cache_that_could_not_be_saved_is_no_failure(self):
        self.assertEqual(watch.failed_steps([{'name': 'checks', 'steps': [dict(self.STEP, name=watch.SAVE)]}]), [])
        self.assertIn(f'- name: {watch.SAVE}\n', WORKFLOW)


class IdleCheckTests(unittest.TestCase):
    def start(self, runs=(), minutes=60, branches=('main',), ahead=1):
        head = {'sha': 'head', 'commit': {'tree': {'sha': 'tree'}, 'committer': {
            'date': (NOW - timedelta(minutes=minutes)).strftime('%Y-%m-%dT%H:%M:%SZ')}}}

        def api(path):
            if path.startswith('actions/'):
                return {'workflow_runs': list(runs)}
            if path.startswith('compare/'):
                return {'ahead_by': ahead}
            return [{'name': name} for name in branches] if path.startswith('branches?') else {'commit': head}
        with mock.patch.object(idle, 'api', api), mock.patch.object(idle, 'gh') as gh, \
                contextlib.redirect_stdout(io.StringIO()):
            idle.start(NOW)
        return [call.args[call.args.index('--ref') + 1] for call in gh.call_args_list if '-f' in call.args and 'idle=true' in call.args]

    @staticmethod
    def run_of(status='completed', conclusion='success', sha='old', tree='old', title=idle.TITLE):
        return {'status': status, 'conclusion': conclusion, 'head_sha': sha, 'head_commit': {'tree_id': tree},
                'display_title': title, 'html_url': 'run'}

    def test_an_unchecked_quiet_main_is_checked(self):
        self.assertEqual(self.start(), ['main'])
        self.assertEqual(self.start([self.run_of()]), ['main'])

    def test_a_check_a_release_cancelled_starts_again(self):
        self.assertEqual(self.start([self.run_of(conclusion='cancelled', sha='head')]), ['main'])

    def test_nothing_starts_without_need_or_beside_another_check(self):
        for name, options in {'checked': {'runs': [self.run_of(conclusion='failure', sha='head')]},
                              'the same files passed': {'runs': [self.run_of(tree='tree')]},
                              'just landed': {'minutes': 10},
                              'a release is checked': {'runs': [self.run_of('in_progress', None)]}}.items():
            with self.subTest(name):
                self.assertEqual(self.start(**options), [])

    def test_an_update_branch_waits_for_main_and_a_merged_one_needs_nothing(self):
        checked = [self.run_of(tree='tree', sha='head', conclusion='cancelled')]
        self.assertEqual(self.start(checked, branches=('main', 'vendor-update')), ['main'])
        self.assertEqual(self.start(checked, minutes=10, branches=('main', 'vendor-update')), ['vendor-update'])
        self.assertEqual(self.start(checked, minutes=10, branches=('main', 'vendor-update'), ahead=0), [])

    def test_background_runs_use_the_patient_lane(self):
        for lane in ('source', 'checks', 'image'):
            self.assertIn(f"runs-on: [self-hosted, linux, x64, \"${{{{ inputs.idle && 'cybexos-idle' || 'cybexos-{lane}' }}}}\"]", WORKFLOW)
        for name in ('nixpkgs-update.yml', 'vendor-updates.yml'):
            text = (ROOT / '.github/workflows' / name).read_text()
            for line in text.splitlines():
                if 'gh workflow run nixos.yml' in line:
                    self.assertTrue(line.rstrip().endswith('-f idle=true'), line)

    def test_a_failed_check_of_main_opens_the_issue_and_a_passed_one_closes_it(self):
        for conclusion, action in (('failure', 'open'), ('success', 'close'), ('cancelled', None)):
            run = dict(self.run_of(conclusion=conclusion, sha='f' * 40), head_branch='main', id=7)
            answers = lambda path, run=run: (run if path == 'actions/runs/7' else {'workflow_runs': []} if 'workflows' in path else
                                             {'jobs': [{'name': 'checks', 'html_url': 'job/5', 'steps': [
                                                 {'name': 'Build the VM tests', 'conclusion': 'failure'}]}]})
            bodies = []

            def record(command, check):
                if '--body-file' in command:
                    bodies.append(Path(command[command.index('--body-file') + 1]).read_text())
            with self.subTest(conclusion), mock.patch.object(idle, 'api', answers), \
                    mock.patch.object(idle.subprocess, 'run', side_effect=record) as ran, contextlib.redirect_stdout(io.StringIO()):
                idle.report('7')
                self.assertEqual([call.args[0][4] for call in ran.call_args_list], [action] if action else [])
                if action == 'open':
                    self.assertIn('- checks: Build the VM tests (job/5)', bodies[0])


if __name__ == '__main__':
    unittest.main()
