"""Hermetic tests for Arch CI workflows, dual-base qualification scripts, release gate,
portable shell_fonts fallback, tests/run discovery, and .fast-test.json triggers.

No network, VM, or signing credentials required.
"""
from __future__ import annotations

import importlib.machinery
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import ssl
import subprocess
import sys
import tempfile
import textwrap
import unittest
from unittest.mock import MagicMock, patch
import urllib.request

ROOT = Path(__file__).resolve().parents[2]
WORKFLOWS = ROOT / '.github/workflows'


def _load_script(name: str, rel_path: str):
    loader = importlib.machinery.SourceFileLoader(name, str(ROOT / rel_path))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    assert spec is not None
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


class ArchWorkflowContractTests(unittest.TestCase):
    def test_arch_yml_isolated_read_only_and_zero_signing_credentials(self):
        text = (WORKFLOWS / 'arch.yml').read_text(encoding='utf-8')
        self.assertIn('name: Arch qualification', text)
        self.assertIn('workflow_dispatch:', text)
        self.assertNotRegex(text, r'(?m)^\s+push:')
        self.assertIn('contents: read', text)
        self.assertNotIn('contents: write', text)
        self.assertNotIn('actions: write', text)
        self.assertIn('arch-packages-and-checks:', text)
        self.assertIn('arch-vm-qualification:', text)
        self.assertIn('runs-on: [self-hosted, linux, x64, cybexos-isolated]', text)
        self.assertIn('tests/run', text)
        self.assertIn('arch/repo/build-repo', text)
        self.assertIn('tests/shell-checks', text)
        self.assertIn('arch/tests/test_transactional_vm.py', text)
        self.assertIn('--require-kvm', text)
        # Builder and qualification workflow must hold ZERO signing credentials.
        self.assertNotIn('secrets.', text)
        self.assertNotIn('publish-repo', text)
        self.assertNotIn('git push', text)
        self.assertNotIn('nixos.yml', text.split('jobs:', 1)[1])

    def test_full_build_transfers_the_unsigned_bundle_to_an_ephemeral_signer(self):
        text = (WORKFLOWS / 'arch.yml').read_text()
        title = next(line for line in text.splitlines() if line.startswith('run-name:'))
        for condition in ('inputs.packages', "inputs.case != 'both'", 'inputs.mirror_url'):
            self.assertIn(condition, title)
        self.assertIn("|| 'Arch qualification' }}", title)
        build, vm = text.split('  arch-vm-qualification:', 1)
        self.assertIn('NOPASSWD: /usr/bin/pacman', build)
        self.assertIn('--makepkg --syncdeps --local-source "$PWD" --exclude cybexos-keyring', build)
        self.assertIn('actions/upload-artifact@', build)
        self.assertIn('needs: arch-packages-and-checks', vm)
        self.assertIn('actions/download-artifact@', vm)
        self.assertEqual(text.count('name: arch-unsigned-${{ github.sha }}'), 2)
        for marker in ('--quick-generate-key', 'cybexos.gpg', 'create_test_repo', '/bundle:ro',
                       '--test-keys', '--repo-dir', '--channels-dir', '--tls'):
            self.assertIn(marker, vm)
        shell = build.split('Run shared QML', 1)[1].split('tests/shell-checks', 1)[0]
        for package in ('dbus', 'jq', 'sway', 'qt6-declarative', 'qt6-multimedia', 'qt6-websockets',
                        'qt6-5compat', 'qt6-svg', 'qt6-shadertools', 'python-gobject', 'python-pillow',
                        'python-dbus', 'python-websockets', 'nodejs', 'quickshell-cybexos'):
            self.assertIn(package, shell)

    def test_arch_rebuild_watch_yml_manual_unsigned_and_no_main_push(self):
        text = (WORKFLOWS / 'arch-rebuild-watch.yml').read_text(encoding='utf-8')
        self.assertIn('name: Arch rebuild watch', text)
        self.assertNotIn('schedule:', text)
        self.assertNotIn('cron:', text)
        self.assertIn('workflow_dispatch:', text)
        self.assertIn('contents: read', text)
        self.assertIn('issues: write', text)
        self.assertNotIn('contents: write', text)
        self.assertNotIn('actions: write', text)
        self.assertIn('arch/repo/soname-watch.py', text)
        self.assertIn('arch/repo/build-repo', text)
        self.assertIn('scripts/github-issue', text)
        # Never auto-signs with offline keys or pushes main.
        self.assertNotIn('secrets.', text)
        self.assertNotIn('git push', text)
        self.assertNotIn('gh workflow run', text)

    def test_daily_canary_passes_verified_baseline_and_only_reports_candidate_outcomes(self):
        text = (WORKFLOWS / 'arch-canary.yml').read_text()
        setup, trial = text.split('id: canary_test', 1)
        self.assertIn('actions/cache/restore@', setup)
        self.assertIn('url = prepare_canary_baseline(', setup)
        self.assertIn("channel = os.environ['CANARY_CHANNEL']", setup)
        self.assertIn('BASELINE_URL: ${{ steps.baseline.outputs.url }}', trial)
        self.assertIn('if: steps.publish.outputs.cleared ==', trial)
        self.assertIn('actions/cache/save@', trial)
        script = textwrap.dedent(trial.split('run: |', 1)[1].split('      - name:', 1)[0])
        self.assertNotIn('secrets.', script)
        fake_nix = """
        nix() {
            printf '%s\n' "$@"
            echo '{}' > "$STAGING/canary-evidence.json"
            return "$CODE"
        }
        """
        for baseline in ('', 'https://archive.archlinux.org/repos/2026/12/18'):
            for code in (0, 1, 2):
                with self.subTest(baseline=baseline, code=code), tempfile.TemporaryDirectory() as tmp:
                    output = Path(tmp) / 'outputs'
                    output.touch()
                    env = dict(os.environ, STAGING=tmp, IMAGE='test.iso', BASELINE_URL=baseline,
                               SNAPSHOT_URL='https://archive.archlinux.org/repos/2026/12/19',
                               CANARY_CHANNEL='beta', CODE=str(code), GITHUB_OUTPUT=str(output))
                    result = subprocess.run(['bash', '-c', fake_nix + script], env=env,
                                            capture_output=True, text=True)
                    self.assertEqual(result.returncode, code, result.stderr)
                    self.assertEqual(output.read_text().strip(), 'reported=true' if code < 2 else '')
                    args = result.stdout.splitlines()
                    self.assertEqual(args[args.index('--canary-channel') + 1], 'beta')
                    self.assertEqual(args[args.index('--canary-manifest') + 1], tmp + '/candidate.json')
                    for flag, value in (('--baseline-repo-dir', tmp + '/baseline/repo'),
                                        ('--baseline-snapshot-url', baseline)):
                        if baseline:
                            self.assertEqual(args[args.index(flag) + 1], value)
                        else:
                            self.assertNotIn(flag, args)

    def test_daily_canary_takes_the_newest_snapshot_arch_has_published(self):
        text = (WORKFLOWS / 'arch-canary.yml').read_text()
        step = text.split('id: snapshot', 1)[1].split('run: |', 1)[1].split('      - name:', 1)[0]
        stub = """
        date() { case "$*" in *today*) echo 2026/12/23;; *yesterday*) echo 2026/12/22;; esac; }
        curl() { for last; do :; done; echo "$last" >> "$RUNNER_TEMP/asked"
                 case " $PUBLISHED " in *" $(cut -d/ -f5-7 <<< "$last") "*) return 0;; esac; return 22; }
        """
        for published, chosen, given in (('2026/12/23 2026/12/22', '2026/12/23', ''), ('2026/12/22', '2026/12/22', ''),
                                         ('', None, ''), ('', '2026/12/19', '2026/12/19')):
            with self.subTest(published=published, given=given), tempfile.TemporaryDirectory() as tmp:
                output = Path(tmp) / 'outputs'
                output.touch()
                env = dict(PATH=os.environ['PATH'], RUNNER_TEMP=tmp, GITHUB_OUTPUT=str(output),
                           PUBLISHED=published, INPUT_DATE=given)
                result = subprocess.run(['bash', '-c', stub + textwrap.dedent(step)], env=env,
                                        capture_output=True, text=True)
                if chosen is None:
                    self.assertEqual(result.returncode, 1)
                    self.assertEqual(output.read_text(), '')
                    self.assertIn('no snapshot', result.stderr)
                    continue
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(output.read_text().splitlines(),
                                 [f'date={chosen}', f'url=https://archive.archlinux.org/repos/{chosen}'])
                if not given:
                    asked = (Path(tmp) / 'asked').read_text()
                    self.assertIn('{core/os/x86_64/core,extra/os/x86_64/extra}.db', asked)

    def test_canary_setup_exports_only_verified_generation_and_exits_two_on_failure(self):
        with patch.object(sys, 'path', [str(ROOT / 'lifecycle'), *sys.path]):
            from cybexos import trust
        text = (WORKFLOWS / 'arch-canary.yml').read_text()
        setup = text.split("<<'PY'", 1)[1].split('\n          PY\n', 1)[0]
        repo = 'https://download.cybex.net/arch/beta/gen/23/x86_64/'
        harness = MagicMock()
        harness.prepare_canary_baseline.return_value = 'previous'
        with (tempfile.TemporaryDirectory() as tmp, patch.dict(sys.modules, vm_harness=harness),
              patch.dict(os.environ, STAGING=tmp, RUNNER_TEMP=tmp, CANARY_CHANNEL='beta', SNAPSHOT_URL='target'),
              patch.object(trust, 'verify_arch_manifest', return_value={'repoUrl': repo}) as verify,
              patch('builtins.print') as output):
            (Path(tmp) / 'candidate.json').write_bytes(b'pinned candidate')
            exec(textwrap.dedent(setup), {})
            self.assertEqual(verify.call_args.args[0], b'pinned candidate')
            self.assertEqual(verify.call_args.kwargs['channel'], 'beta')
            output.assert_any_call('repo=' + repo)
            for step in (verify, harness.prepare_canary_baseline):
                output.reset_mock()
                step.side_effect = RuntimeError('unavailable')
                with self.assertRaises(SystemExit) as failure:
                    exec(textwrap.dedent(setup), {})
                self.assertEqual(failure.exception.code, 2)
                self.assertEqual(output.call_count, 1)
                self.assertIs(output.call_args.kwargs['file'], sys.stderr)

    def test_canary_signer_only_passes_generation_on_clear(self):
        text = (WORKFLOWS / 'arch-canary.yml').read_text()
        self.assertIn('TESTED_REPO_URL: ${{ steps.baseline.outputs.repo }}', text)
        function = text.split('id: publish', 1)[1].split('run: |', 1)[1].split('have_signer=false', 1)[0]
        repo = 'https://download.cybex.net/arch/beta/gen/23/x86_64/'
        with tempfile.TemporaryDirectory() as tmp:
            env = dict(os.environ, RUNNER_TEMP=tmp, CANARY_CHANNEL='beta', CANARY_SIGNING_KEY='fixture',
                       GITHUB_RUN_ID='1', SNAPSHOT_DATE='2026/12/19', TESTED_REPO_URL=repo,
                       SNAPSHOT_URL='https://archive.archlinux.org/repos/2026/12/19')
            for mode in ('clear', 'set'):
                script = 'python3() { printf "%s\\n" "$@" >&2; }\n' + textwrap.dedent(function)
                result = subprocess.run(['bash', '-c', script + '\nrun_publish_hold ' + mode],
                                        env=env, text=True, capture_output=True, check=True)
                args = result.stderr.splitlines()
                self.assertEqual(args[args.index('--mode') + 1], mode)
                if mode == 'clear':
                    self.assertEqual(args[args.index('--tested-repo-url') + 1], repo)
                else:
                    self.assertNotIn('--tested-repo-url', args)

    def test_canary_requires_upload_unless_explicitly_disabled(self):
        text = (WORKFLOWS / 'arch-canary.yml').read_text()
        self.assertIn('environment: arch-canary', text)
        setup, publish = text.split('id: publish', 1)
        self.assertNotIn('secrets.', setup)
        script = textwrap.dedent(publish.split('run: |', 1)[1].split('      - name:', 1)[0])
        stub = 'python3() { echo "$3" >> "$RUNNER_TEMP/calls"; }\n'
        credentials = ('CANARY_SIGNING_KEY', 'CYBEXOS_R2_ENDPOINT', 'R2_ACCESS_KEY_ID', 'R2_SECRET_ACCESS_KEY')
        for missing in (*credentials, None, 'dry-run'):
            with self.subTest(missing=missing), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                env = dict(PATH=os.environ['PATH'], RUNNER_TEMP=tmp, GITHUB_RUN_ID='1',
                           GITHUB_OUTPUT=str(root / 'output'), GITHUB_STEP_SUMMARY=str(root / 'summary'),
                           CANARY_CHANNEL='stable', VM_OUTCOME='success', SNAPSHOT_DATE='2026/12/20',
                           SNAPSHOT_URL='https://archive.archlinux.org/repos/2026/12/20',
                           TESTED_REPO_URL='https://download.cybex.net/arch/stable/gen/2/x86_64/',
                           APPLY_HOLD='false' if missing == 'dry-run' else 'true')
                env.update({k: '' if k == missing or missing == 'dry-run' else 'fixture' for k in credentials})
                result = subprocess.run(['bash', '-c', stub + script], cwd=ROOT, env=env,
                                        capture_output=True, text=True)
                if missing is None:
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual((root / 'calls').read_text().splitlines(),
                                     ['arch/repo/publish-repo', 'scripts/github-issue'])
                    self.assertEqual((root / 'output').read_text().strip(), 'cleared=true')
                else:
                    self.assertFalse((root / 'calls').exists())
                    self.assertFalse((root / 'output').exists())
                    if missing == 'dry-run':
                        self.assertEqual(result.returncode, 0, result.stderr)
                        self.assertIn('Upload disabled', (root / 'summary').read_text())
                    else:
                        self.assertEqual(result.returncode, 1)
                        self.assertIn('::error::', result.stdout)

    def test_arch_canary_yml_never_triggers_nixos_publishes_release_or_pushes_main(self):
        text = (WORKFLOWS / 'arch-canary.yml').read_text(encoding='utf-8')
        self.assertIn('name: Arch canary', text)
        self.assertIn('schedule:', text)
        self.assertIn('workflow_dispatch:', text)
        self.assertIn('contents: read', text)
        self.assertIn('issues: write', text)
        self.assertNotIn('contents: write', text)
        self.assertNotIn('actions: write', text)
        self.assertIn('arch/tests/test_transactional_vm.py', text)
        self.assertIn('--mode canary', text)
        self.assertIn('--require-kvm', text)
        self.assertIn('arch/repo/publish-repo', text)
        self.assertIn('default: both', text)
        self.assertIn('fail-fast: false', text)
        self.assertIn("""github.event_name == 'schedule' || inputs.channel == 'both') && '["beta","stable"]'""", text)
        self.assertIn('CANARY_CHANNEL: ${{ matrix.channel }}', text)
        self.assertIn('--label "arch-canary-$CANARY_CHANNEL"', text)
        self.assertEqual([p.name for p in WORKFLOWS.glob('arch*.yml') if 'schedule:' in p.read_text()],
                         ['arch-canary.yml'])
        setup, trial = text.split('id: canary_test', 1)
        self.assertIn('nix build .#iso', setup)
        self.assertNotIn('nix build', trial)
        self.assertIn("steps.canary_test.outcome == 'failure'", trial)
        self.assertIn("steps.canary_test.outcome == 'success'", trial)
        self.assertIn("steps.canary_test.outputs.reported == 'true'", trial)
        self.assertIn('if [ "$result" -le 1 ] && [ -s "$STAGING/canary-evidence.json" ]', trial)
        self.assertIn('test "$VM_OUTCOME" = failure', trial)
        self.assertIn('--key-id arch-canary-1', text)
        self.assertNotIn('cybexos-release-1', text)
        self.assertIn('--hold-only --mode set --hold-reason "$hold_reason")', text)
        self.assertIn(r'--hold-only --mode clear --tested-snapshot-url "$SNAPSHOT_URL/\$repo/os/\$arch"', text)
        self.assertEqual(text.count('--tested-snapshot-url'), 1)
        self.assertIn('scripts/github-issue', text)
        # Strictly decoupled from NixOS releases and main branch.
        self.assertNotIn('gh workflow run', text)
        self.assertNotIn('nixos.yml', text.split('jobs:', 1)[1])
        self.assertNotIn('release/publish', text)
        self.assertNotIn('gh release create', text)
        self.assertNotIn('git push', text)


class DualBaseQualificationCLITests(unittest.TestCase):
    def test_qualify_installations_cli_defaults_and_arch_proxy(self):
        qi = _load_script('qualify_installations_test', 'scripts/qualify-installations')
        parser = qi.build_parser()

        default_args = parser.parse_args(['/tmp/cybexos.iso'])
        self.assertEqual(default_args.base, 'nixos')
        self.assertIsNone(default_args.arch_repo_dir)
        self.assertIsNone(default_args.arch_channels_dir)
        self.assertIsNone(default_args.arch_test_keys)
        self.assertIsNone(default_args.arch_mirror_url)
        self.assertEqual(default_args.case, 'both')
        self.assertEqual(default_args.scenario, 'lifecycle')

        arch_args = parser.parse_args([
            '/tmp/cybexos.iso',
            '--base', 'arch',
            '--arch-repo-dir', '/tmp/repo',
            '--arch-channels-dir', '/tmp/channels',
            '--arch-test-keys', '/tmp/keys',
            '--arch-mirror-url', 'https://archive.archlinux.org/repos/2026/12/19',
            '--case', 'encrypted',
            '--scenario', 'install',
        ])
        self.assertEqual(arch_args.base, 'arch')
        self.assertEqual(arch_args.arch_repo_dir, Path('/tmp/repo'))
        self.assertEqual(arch_args.arch_channels_dir, Path('/tmp/channels'))
        self.assertEqual(arch_args.arch_test_keys, Path('/tmp/keys'))
        self.assertEqual(
            arch_args.arch_mirror_url, 'https://archive.archlinux.org/repos/2026/12/19',
        )

        both_args = parser.parse_args(['/tmp/cybexos.iso', '--base', 'both'])
        self.assertEqual(both_args.base, 'both')

        # NixOS plan stays 100% backwards-compatible (no unexpected 'base' key).
        nix_plan = qi.installation_plan(False, 'minimal')
        self.assertNotIn('base', nix_plan)
        arch_plan = qi.installation_plan(True, 'minimal', base='arch')
        self.assertEqual(arch_plan['base'], 'arch')
        self.assertTrue(arch_plan['encrypted'])

        # Proxy returns None when unconfigured, and serves local staging repo when configured.
        self.assertIsNone(qi.start_arch_repo_proxy())
        with tempfile.TemporaryDirectory(prefix='cybexos-qi-repo-') as tmp:
            repo_dir = Path(tmp)
            (repo_dir / 'cybexos.db').write_bytes(b'ARCH-REPO-DB')
            proxy = qi.start_arch_repo_proxy(repo_dir=repo_dir, channels_dir=repo_dir)
            self.assertIsNotNone(proxy)
            self.assertEqual(proxy.channels_dir, repo_dir.resolve())
            with proxy as srv:
                context = ssl.create_default_context(cafile=str(srv.ca_path))
                with urllib.request.urlopen(srv.host_url + '/repo/cybexos.db', timeout=5, context=context) as resp:
                    self.assertEqual(resp.read(), b'ARCH-REPO-DB')

    def test_qualify_upgrade_cli_defaults_and_arch_flags(self):
        qu = _load_script('qualify_upgrade_test', 'scripts/qualify-upgrade')
        parser = qu.build_parser()

        default_args = parser.parse_args(['run', '/tmp/prev.iso'])
        self.assertEqual(default_args.base, 'nixos')
        self.assertIsNone(default_args.arch_repo_dir)
        self.assertIsNone(default_args.arch_channels_dir)
        self.assertIsNone(default_args.arch_test_keys)
        self.assertIsNone(default_args.arch_mirror_url)
        self.assertEqual(default_args.to, 'HEAD')

        arch_args = parser.parse_args([
            'run', '/tmp/prev.iso',
            '--base', 'arch',
            '--arch-repo-dir', '/tmp/arch-staging',
            '--arch-channels-dir', '/tmp/channels',
            '--arch-test-keys', '/tmp/keys',
            '--arch-mirror-url', 'https://archive.archlinux.org/repos/2026/12/19',
        ])
        self.assertEqual(arch_args.base, 'arch')
        self.assertEqual(arch_args.arch_repo_dir, Path('/tmp/arch-staging'))
        self.assertEqual(arch_args.arch_channels_dir, Path('/tmp/channels'))
        self.assertEqual(arch_args.arch_test_keys, Path('/tmp/keys'))
        self.assertEqual(
            arch_args.arch_mirror_url, 'https://archive.archlinux.org/repos/2026/12/19',
        )

        both_args = parser.parse_args(['run', '/tmp/prev.iso', '--base', 'both'])
        self.assertEqual(both_args.base, 'both')

    def test_arch_vm_helpers_receive_the_proxy_and_keys_before_login(self):
        qi = _load_script('qualify_installations_test', 'scripts/qualify-installations')
        qu = _load_script('qualify_upgrade_test', 'scripts/qualify-upgrade')
        proxy, keys = MagicMock(), Path('/tmp/keys')
        for upgrade in (False, True):
            harness, transactional = MagicMock(), MagicMock()
            with (self.subTest(upgrade=upgrade),
                  patch.object(qi, '_load_arch_module', side_effect=[harness, transactional]),
                  patch.object(qi, 'start_arch_repo_proxy', return_value=proxy) as start):
                if upgrade:
                    qu.arch_upgrade(qi, Path('qa.iso'), Path('/tmp'), {}, repo_dir=Path('repo'),
                                    channels_dir=Path('channels'), test_keys=keys, mirror_url=None,
                                    memory_gib=8, cpus=4)
                    self.assertEqual(start.call_args.kwargs['channels_dir'], Path('channels'))
                else:
                    qi.qualify_arch(Path('qa.iso'), True, Path('/tmp'), repo_proxy=proxy, test_keys=keys)
                self.assertIs(harness.ArchVM.call_args.kwargs['test_server'], proxy)
                self.assertEqual(harness.ArchVM.call_args.kwargs['test_keys'], keys)
                install_args = transactional.install_arch_from_iso.call_args.kwargs
                self.assertIs(install_args['repo_server'], proxy)
                self.assertTrue(install_args['rolling'])
                self.assertTrue(install_args['encrypted'])


class ReleasePublishArchGateTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-publish-arch-')
        self.addCleanup(directory.cleanup)
        base = Path(directory.name)
        self.origin, self.work = base / 'origin.git', base / 'work'
        self.log, self.runs = base / 'gh.log', base / 'runs.log'
        self.git('init', '--quiet', '--bare', '--initial-branch=main', str(self.origin), cwd=base)
        self.git('init', '--quiet', '--initial-branch=main', str(self.work), cwd=base)
        for name, value in (
            ('user.name', 'Release Test'), ('user.email', 'release@example.invalid'),
        ):
            self.git('config', name, value)
        (self.work / 'release').mkdir()
        shutil.copy2(ROOT / 'release/publish', self.work / 'release/publish')
        shutil.copy2(ROOT / 'release/promote', self.work / 'release/promote')
        shutil.copytree(ROOT / 'lifecycle/cybexos', self.work / 'lifecycle/cybexos',
                        ignore=shutil.ignore_patterns('__pycache__'))
        shutil.copy2(ROOT / 'release/compatibility.json', self.work / 'release/compatibility.json')
        shutil.copy2(ROOT / 'flake.lock', self.work / 'flake.lock')
        (self.work / 'release/notes.md').write_text('# Cybex OS 1.0.1\n', encoding='utf-8')
        (self.work / 'VERSION').write_text('1.0.1\n', encoding='utf-8')
        self.git('add', '.')
        self.git('commit', '--quiet', '-m', 'Fixture')
        self.git('remote', 'add', 'origin', str(self.origin))
        self.git('push', '--quiet', 'origin', 'main')

        tools = base / 'bin'
        tools.mkdir()
        (tools / 'gh').write_text(
            '#!/bin/sh\n'
            'if [ "$1 $2" = "run list" ]; then\n'
            '  printf "%s\\n" "$*" >> "$GH_RUNS"\n'
            '  case "$*" in\n'
            '    *"--workflow arch.yml"*)\n'
            '      if [ -n "$GH_ARCH_RUNS" ]; then\n'
            '        while [ "$1" != --jq ]; do shift; done\n'
            '        echo "$GH_ARCH_RUNS" | jq "$2"\n'
            '      else echo "${GH_ARCH_PASSED-1}"; fi ;;\n'
            '    *) echo "${GH_NIXOS_PASSED-1}" ;;\n'
            '  esac\n'
            '  exit 0\n'
            'fi\n'
            'if [ "$1" = api ]; then echo "${GH_STATES:-[]}"; exit 0; fi\n'
            'printf "%s\\n" "$*" >> "$GH_LOG"\n',
            encoding='utf-8',
        )
        (tools / 'gh').chmod(0o755)
        self.env = os.environ | {
            'PATH': f'{tools}:{os.environ["PATH"]}',
            'GH_LOG': str(self.log),
            'GH_RUNS': str(self.runs),
            'CYBEXOS_RELEASE_REPO': 'CybexBV/CybexOS',
            'PYTHONDONTWRITEBYTECODE': '1',
            'CYBEXOS_SKIP_R2': '1',
        }

    def git(self, *args: str, cwd: Path | None = None) -> str:
        return subprocess.run(
            ['git', *args], cwd=cwd or self.work, check=True, capture_output=True, text=True,
        ).stdout

    def publish(self, *args: str, **extra_env: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [str(self.work / 'release/publish'), *args],
            cwd=self.work, env=self.env | extra_env, capture_output=True, text=True,
        )

    def test_without_require_arch_only_nixos_workflow_is_checked(self):
        result = self.publish('1.0.1', '--dry-run', GH_ARCH_PASSED='0')
        self.assertEqual(result.returncode, 0, result.stderr)
        runs_text = self.runs.read_text(encoding='utf-8')
        self.assertIn('--workflow nixos.yml', runs_text)
        self.assertNotIn('--workflow arch.yml', runs_text)

    def test_require_arch_gates_on_both_nixos_and_arch_workflows_for_exact_sha(self):
        revision = self.git('rev-parse', 'HEAD').strip()
        refused = self.publish('1.0.1', '--require-arch', GH_NIXOS_PASSED='1', GH_ARCH_PASSED='0')
        self.assertNotEqual(refused.returncode, 0)
        self.assertIn('the Arch check has not passed for ' + revision, refused.stderr)
        self.assertFalse(self.log.exists())
        self.assertEqual(self.git('ls-remote', '--tags', 'origin'), '')

        self.runs.unlink()
        passed = self.publish('1.0.1', '--require-arch', '--dry-run',
                              GH_NIXOS_PASSED='1', GH_ARCH_PASSED='1')
        self.assertEqual(passed.returncode, 0, passed.stderr)
        runs_text = self.runs.read_text(encoding='utf-8')
        self.assertIn(f'--workflow nixos.yml --commit {revision}', runs_text)
        self.assertIn(f'--workflow arch.yml --commit {revision}', runs_text)

    @unittest.skipUnless(shutil.which('jq'), 'jq is not installed')
    def test_partial_dispatch_cannot_publish_or_resume_an_existing_tag(self):
        partial = json.dumps([{'event': 'workflow_dispatch', 'displayTitle': f'Arch qualification ({case})'}
                              for case in ('partial packages', 'partial VM plain', 'partial VM encrypted')])
        for resume in (False, True):
            if resume:
                self.git('tag', 'v1.0.1')
                self.git('push', '--quiet', 'origin', 'v1.0.1')
            result = self.publish('1.0.1', '--require-arch', '--dry-run',
                                  GH_ARCH_RUNS=partial, GH_STATES='false')
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('the Arch check has not passed', result.stderr)

    @unittest.skipUnless(shutil.which('jq'), 'jq is not installed')
    def test_arch_qualification_jq_filter_counts_only_plain_workflow_dispatch(self):
        source = (ROOT / 'release/publish').read_text(encoding='utf-8')
        matches = re.findall(r'\[\.\[\] \| select\([^\n]+\] \| length', source)
        self.assertGreaterEqual(len(matches), 2)
        arch_query = matches[1]
        runs = [
            {'event': 'workflow_dispatch', 'displayTitle': 'Arch qualification (partial packages)'},
            {'event': 'workflow_dispatch', 'displayTitle': 'Arch qualification (partial VM encrypted)'},
            {'event': 'workflow_dispatch', 'displayTitle': 'Arch qualification (partial VM plain)'},
            {'event': 'workflow_dispatch', 'displayTitle': 'Arch qualification (custom mirror)'},
            {'event': 'pull_request', 'displayTitle': 'Arch qualification'},
            {'event': 'schedule', 'displayTitle': 'Arch qualification'},
            {'event': 'push', 'displayTitle': 'Arch qualification'},
            {'event': 'workflow_dispatch',
             'displayTitle': 'Arch qualification (mirror https://archive.archlinux.org)'},
        ]
        def count(items):
            return subprocess.run(
                ['jq', arch_query], input=json.dumps(items),
                capture_output=True, text=True, check=True,
            ).stdout.strip()

        self.assertEqual(count(runs), '0')
        self.assertEqual(
            count(runs + [{'event': 'workflow_dispatch', 'displayTitle': 'Arch qualification'}]),
            '1',
        )


class RunnerFontsAndFastTestTests(unittest.TestCase):
    def test_tests_run_discovers_arch_tests(self):
        text = (ROOT / 'tests/run').read_text(encoding='utf-8')
        self.assertIn('tests/arch/test_*.py', text)
        self.assertIn('unittest discover -s tests/arch', text)

    def test_fast_test_json_triggers_lint_and_regression_for_arch_paths(self):
        cfg = json.loads((ROOT / '.fast-test.json').read_text(encoding='utf-8'))
        steps = {step['name']: step for step in cfg['steps']}
        self.assertNotIn('when', steps['regression'])
        lint_when = steps['lint']['when']
        for pattern in ('arch/**', 'tests/arch/**', 'lifecycle/cybexos/backends/**'):
            self.assertIn(pattern, lint_when)

    def test_shell_fonts_supports_nix_and_arch_system_fontconfig_fallback(self):
        sys.path.insert(0, str(ROOT / 'tests'))
        import shell_fonts

        with tempfile.TemporaryDirectory(prefix='cybexos-fonts-test-') as tmp:
            base = Path(tmp)
            # 1. Explicit CYBEXOS_TEST_FONTS_ETC with NixOS-format fonts.conf.
            nix_etc = base / 'nix-etc-fonts'
            (nix_etc / 'conf.d').mkdir(parents=True)
            (nix_etc / 'fonts.conf').write_text(
                '<?xml version="1.0"?>\n<fontconfig>\n'
                '  <include ignore_missing="yes">/etc/fonts/conf.d</include>\n'
                '  <cachedir>/var/cache/fontconfig</cachedir>\n'
                '</fontconfig>\n',
                encoding='utf-8',
            )
            with patch.dict(os.environ, {'CYBEXOS_TEST_FONTS_ETC': str(nix_etc)}):
                self.assertEqual(shell_fonts.installed_fonts_etc(), nix_etc)
                out_dir = base / 'out-nix'
                out_dir.mkdir()
                env = shell_fonts.fontconfig(out_dir)
                rendered = Path(env['FONTCONFIG_FILE']).read_text(encoding='utf-8')
                self.assertIn(f'<include>{nix_etc}/conf.d</include>', rendered)
                self.assertIn(f'<cachedir>{out_dir / "fontconfig-cache"}</cachedir>', rendered)
                self.assertNotIn('/var/cache/fontconfig', rendered)

            # 2. System Arch-container fallback (no Nix on PATH, standard relative conf.d).
            sys_etc = base / 'sys-etc-fonts'
            sys_usr = base / 'sys-usr-fonts'
            (sys_etc / 'conf.d').mkdir(parents=True)
            sys_usr.mkdir(parents=True)
            (sys_etc / 'fonts.conf').write_text(
                '<?xml version="1.0"?>\n<fontconfig>\n'
                '  <include ignore_missing="yes">conf.d</include>\n'
                '  <cachedir>/var/cache/fontconfig</cachedir>\n'
                '</fontconfig>\n',
                encoding='utf-8',
            )
            clean_env = {k: v for k, v in os.environ.items() if k != 'CYBEXOS_TEST_FONTS_ETC'}
            with (
                patch.dict(os.environ, clean_env, clear=True),
                patch.object(shell_fonts.shutil, 'which', return_value=None),
                patch.object(shell_fonts, 'SYSTEM_FONTS_ETC', sys_etc),
                patch.object(shell_fonts, 'SYSTEM_FONTS_DIR', sys_usr),
            ):
                self.assertEqual(shell_fonts.installed_fonts_etc(), sys_etc)
                out_dir = base / 'out-arch'
                out_dir.mkdir()
                env = shell_fonts.fontconfig(out_dir)
                rendered = Path(env['FONTCONFIG_FILE']).read_text(encoding='utf-8')
                self.assertIn(f'<include ignore_missing="yes">{sys_etc}/conf.d</include>', rendered)
                self.assertIn(f'<dir>{sys_usr}</dir>', rendered)
                self.assertIn('50-cybexos-defaults.conf', rendered)
                self.assertIn(f'<cachedir>{out_dir / "fontconfig-cache"}</cachedir>', rendered)


if __name__ == '__main__':
    unittest.main()
