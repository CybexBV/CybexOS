"""Caching of the locked Nix binary and devShell environment in tests/fast-test-container."""
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / 'tests/fast-test-container'


def _write_executable(path: Path, body: str) -> None:
    path.write_text(body)
    path.chmod(path.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)


class FastTestContainerCacheTests(unittest.TestCase):
    def _make_fixture(self, tmp: Path, *, fail_print_dev_env: bool = False):
        repo = tmp / 'repo'
        repo.mkdir()
        (repo / 'flake.nix').write_text('{ outputs = _: {}; }\n')
        (repo / 'flake.lock').write_text('{"nodes": {}}\n')

        cache_dir = tmp / 'cache'
        log_file = tmp / 'nix.log'
        locked_store = tmp / 'locked-nix'
        locked_bin = locked_store / 'bin'
        locked_bin.mkdir(parents=True)
        host_bin = tmp / 'host-bin'
        host_bin.mkdir()

        # The locked Nix binary handles print-dev-env; the host Nix handles `nix build`.
        print_dev_env_body = (
            'echo "simulated print-dev-env failure" >&2; exit 1'
            if fail_print_dev_env
            else """cat <<'DEVENV'
unset shellHook
PATH=${PATH:-}
nix_saved_PATH="$PATH"
declare -a fakeArray=('one' 'two')
CYBEXOS_TEST_MARKER='from-cached-dev-env'
export CYBEXOS_TEST_MARKER
QT_QPA_PLATFORM='offscreen'
export QT_QPA_PLATFORM
PATH="$PATH${nix_saved_PATH:+:$nix_saved_PATH}"
export NIX_BUILD_TOP="$(mktemp -d -t nix-shell.XXXXXX)"
export TMP="$NIX_BUILD_TOP"
export TMPDIR="$NIX_BUILD_TOP"
export TEMP="$NIX_BUILD_TOP"
export TEMPDIR="$NIX_BUILD_TOP"
eval "${shellHook:-}"
DEVENV"""
        )

        _write_executable(
            locked_bin / 'nix',
            f"""#!/bin/sh
set -eu
printf 'locked %s\\n' "$*" >> {json.dumps(str(log_file))}
case " $* " in
  *" print-dev-env "*)
    {print_dev_env_body}
    ;;
  *)
    echo "unexpected locked nix args: $*" >&2
    exit 99
    ;;
esac
""",
        )

        _write_executable(
            host_bin / 'nix',
            f"""#!/bin/sh
set -eu
printf 'host %s\\n' "$*" >> {json.dumps(str(log_file))}
case " $* " in
  *" build "*)
    mkdir -p {json.dumps(str(locked_bin))}
    printf '%s\\n' {json.dumps(str(locked_store))}
    ;;
  *)
    echo "unexpected host nix args: $*" >&2
    exit 98
    ;;
esac
""",
        )

        env = {
            'PATH': f'{host_bin}:{os.environ.get("PATH", "/usr/bin:/bin")}',
            'HOME': str(tmp),
            'TMPDIR': str(tmp),
            'WHOMBAT_CHECK': '1',
            'CYBEXOS_FAST_TEST_CACHE': str(cache_dir),
        }
        return repo, cache_dir, log_file, locked_store, env

    def _run_container(self, repo: Path, env: dict[str, str], *args: str):
        return subprocess.run(
            [str(SCRIPT), *args],
            cwd=repo,
            env=env,
            text=True,
            capture_output=True,
            check=False,
        )

    def test_caches_nix_binary_and_dev_env_across_steps(self):
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td)
            repo, cache_dir, log_file, locked_store, env = self._make_fixture(tmp)

            probe = (
                'import json, os, shutil, sys; '
                'print(json.dumps({"marker": os.environ.get("CYBEXOS_TEST_MARKER"), '
                '"qt": os.environ.get("QT_QPA_PLATFORM"), '
                '"nix": shutil.which("nix"), '
                '"tmpdir": os.environ.get("TMPDIR"), '
                '"cwd": os.getcwd(), '
                '"argv": sys.argv[1:]}))'
            )

            first = self._run_container(
                repo, env, 'python3', '-c', probe, 'arg with spaces', '--flag=1'
            )
            self.assertEqual(first.returncode, 0, first.stderr)
            out1 = json.loads(first.stdout)
            self.assertEqual(out1['marker'], 'from-cached-dev-env')
            self.assertEqual(out1['qt'], 'offscreen')
            self.assertEqual(out1['nix'], str(locked_store / 'bin/nix'))
            self.assertEqual(out1['cwd'], str(repo))
            self.assertEqual(out1['argv'], ['arg with spaces', '--flag=1'])
            self.assertTrue(Path(out1['tmpdir']).is_dir())

            calls_after_first = log_file.read_text().splitlines()
            self.assertEqual(len(calls_after_first), 2)
            self.assertTrue(calls_after_first[0].startswith('host '))
            self.assertIn('nixpkgs#nix^out', calls_after_first[0])
            self.assertTrue(calls_after_first[1].startswith('locked '))
            self.assertIn('print-dev-env', calls_after_first[1])

            # Second invocation in the same container must hit both caches without invoking nix.
            second = self._run_container(repo, env, 'python3', '-c', probe, 'second step')
            self.assertEqual(second.returncode, 0, second.stderr)
            out2 = json.loads(second.stdout)
            self.assertEqual(out2['marker'], 'from-cached-dev-env')
            self.assertEqual(out2['qt'], 'offscreen')
            self.assertEqual(out2['nix'], str(locked_store / 'bin/nix'))
            self.assertEqual(out2['argv'], ['second step'])
            self.assertNotEqual(out2['tmpdir'], out1['tmpdir'])
            self.assertTrue(Path(out2['tmpdir']).is_dir())

            calls_after_second = log_file.read_text().splitlines()
            self.assertEqual(calls_after_second, calls_after_first)
            self.assertEqual(len(list(cache_dir.glob('nix-path.*'))), 1)
            self.assertEqual(len(list(cache_dir.glob('dev-env.*'))), 1)
            self.assertEqual(list(cache_dir.glob('*.tmp.*')), [])

    def test_invalidates_cache_when_flake_or_lock_changes(self):
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td)
            repo, cache_dir, log_file, _locked_store, env = self._make_fixture(tmp)

            res1 = self._run_container(repo, env, 'true')
            self.assertEqual(res1.returncode, 0, res1.stderr)
            self.assertEqual(len(log_file.read_text().splitlines()), 2)

            (repo / 'flake.nix').write_text('{ outputs = _: { changed = true; }; }\n')
            res2 = self._run_container(repo, env, 'true')
            self.assertEqual(res2.returncode, 0, res2.stderr)
            self.assertEqual(len(log_file.read_text().splitlines()), 4)

            (repo / 'flake.lock').write_text('{"nodes": {"nixpkgs": {}}}\n')
            res3 = self._run_container(repo, env, 'true')
            self.assertEqual(res3.returncode, 0, res3.stderr)
            self.assertEqual(len(log_file.read_text().splitlines()), 6)
            self.assertEqual(len(list(cache_dir.glob('dev-env.*'))), 3)

    def test_rebuilds_nix_path_when_cached_binary_is_gone(self):
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td)
            repo, cache_dir, log_file, locked_store, env = self._make_fixture(tmp)

            res1 = self._run_container(repo, env, 'true')
            self.assertEqual(res1.returncode, 0, res1.stderr)
            self.assertEqual(len(log_file.read_text().splitlines()), 2)

            # Simulate a stale nix-path cache pointing at a removed store path.
            nix_cache = next(cache_dir.glob('nix-path.*'))
            nix_cache.write_text(f'{tmp / "missing-store-path"}\n')

            res2 = self._run_container(repo, env, 'true')
            self.assertEqual(res2.returncode, 0, res2.stderr)
            calls = log_file.read_text().splitlines()
            # Re-resolved nix build, but dev-env cache remained valid.
            self.assertEqual(len(calls), 3)
            self.assertTrue(calls[2].startswith('host '))
            self.assertEqual(nix_cache.read_text().strip(), str(locked_store))

    def test_cleans_up_temp_file_on_print_dev_env_failure(self):
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td)
            repo, cache_dir, _log_file, _locked_store, env = self._make_fixture(
                tmp, fail_print_dev_env=True
            )

            res = self._run_container(repo, env, 'true')
            self.assertNotEqual(res.returncode, 0)
            self.assertIn('simulated print-dev-env failure', res.stderr)
            self.assertEqual(list(cache_dir.glob('dev-env.*')), [])
            self.assertEqual(list(cache_dir.glob('*.tmp.*')), [])

    def test_devshell_only_reads_flake_and_nixpkgs(self):
        flake = (ROOT / 'flake.nix').read_text()
        block = flake.split('      devShells = each', 1)[1].split('      templates.default =', 1)[0]
        # Caching dev-env by flake.lock + flake.nix assumes devShells.default reads no other repo files.
        self.assertIsNone(re.search(r'(?<!\.)\./', block))
        self.assertNotIn('self.', block)


if __name__ == '__main__':
    unittest.main()
