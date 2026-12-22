"""Compilation, differential parity, and security tests for the Wave 2 native C helpers:

- desktop/bin-src/cybexos-webapp-fast.c
- desktop/bin-src/cybexos-processes.c
- desktop/bin-src/cybexos-file-preview.c
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[2]
WEBAPP_FAST_SRC = ROOT / 'desktop/bin-src/cybexos-webapp-fast.c'
PROCESSES_SRC = ROOT / 'desktop/bin-src/cybexos-processes.c'
FILE_PREVIEW_SRC = ROOT / 'desktop/bin-src/cybexos-file-preview.c'

WEBAPP_PY = ROOT / 'assets/scripts/cybexos-webapp'
PROCESSES_SH = ROOT / 'desktop/quickshell/scripts/processes'
FILE_PREVIEW_PY = ROOT / 'desktop/quickshell/scripts/file-preview.py'


def _find_cc() -> str | None:
    return os.environ.get('CC') or shutil.which('cc') or shutil.which('gcc')


def _compile_strict(cc: str, src: Path, out: Path, extra_flags: tuple[str, ...] = ()) -> None:
    cmd = [cc, '-O2', '-Wall', '-Wextra', '-Werror', *extra_flags, str(src), '-o', str(out)]
    res = subprocess.run(cmd, capture_output=True, text=True, check=False)
    if res.returncode != 0:
        raise AssertionError(f'Failed to compile {src.name}:\n{res.stderr}')
    if res.stderr.strip():
        raise AssertionError(f'Unexpected compiler warnings for {src.name}:\n{res.stderr}')


class CybexosWebappFastTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cc = _find_cc()
        if not cc:
            raise unittest.SkipTest('No C compiler available')
        cls.tmpdir = tempfile.TemporaryDirectory(prefix='cybexos-webapp-fast-test-')
        root = Path(cls.tmpdir.name)
        cls.fallback = root / 'fallback.py'
        cls.fallback.write_text(
            f'#!{sys.executable}\n'
            'import json, sys\n'
            'print("FALLBACK:" + json.dumps(sys.argv[1:]))\n'
        )
        cls.fallback.chmod(0o755)
        cls.binary = root / 'cybexos-webapp'
        _compile_strict(
            cc,
            WEBAPP_FAST_SRC,
            cls.binary,
            (f'-DCYBEXOS_WEBAPP_PY="{cls.fallback}"',),
        )
        cls.binary_real_py = root / 'cybexos-webapp-real-py'
        _compile_strict(
            cc,
            WEBAPP_FAST_SRC,
            cls.binary_real_py,
            (f'-DCYBEXOS_WEBAPP_PY="{WEBAPP_PY}"',),
        )

    @classmethod
    def tearDownClass(cls):
        if hasattr(cls, 'tmpdir'):
            cls.tmpdir.cleanup()

    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory(prefix='cybexos-webapp-case-')
        self.addCleanup(self.scratch.cleanup)
        self.home = Path(self.scratch.name) / 'home'
        self.data_home = self.home / '.local' / 'share'
        self.apps_dir = self.data_home / 'applications'
        self.webapps_dir = self.data_home / 'cybexos' / 'webapps'
        self.apps_dir.mkdir(parents=True)
        self.webapps_dir.mkdir(parents=True)

        self.bin_dir = Path(self.scratch.name) / 'bin'
        self.bin_dir.mkdir()
        self.apps_log = Path(self.scratch.name) / 'apps_called.json'
        stub_apps = self.bin_dir / 'cybexos-apps'
        stub_apps.write_text(
            f'#!{sys.executable}\n'
            'import json, os, sys\n'
            'from pathlib import Path\n'
            'log = Path(os.environ["APPS_LOG"])\n'
            'log.with_suffix(".part").write_text(json.dumps(sys.argv[1:]))\n'
            'log.with_suffix(".part").replace(log)\n'
        )
        stub_apps.chmod(0o755)

        self.env = {
            'HOME': str(self.home),
            'PATH': f'{self.bin_dir}:{os.environ.get("PATH", "/usr/bin:/bin")}',
            'APPS_LOG': str(self.apps_log),
        }

    def _install_fixture(self, ident: str, record: dict | bytes, *, create_desktop: bool = True,
                         mode: int = 0o644) -> Path:
        if create_desktop:
            (self.apps_dir / f'cybexos-webapp-{ident}.desktop').write_text(
                f'[Desktop Entry]\nType=Application\nName={ident}\n'
                f'Exec=cybexos-webapp launch {ident}\n'
                f'X-CybexOS-WebApp={ident}\n'
            )
        app_dir = self.webapps_dir / ident
        app_dir.mkdir(parents=True, exist_ok=True)
        app_json = app_dir / 'app.json'
        if isinstance(record, bytes):
            app_json.write_bytes(record)
        else:
            app_json.write_text(json.dumps(record, indent=2, ensure_ascii=False) + '\n',
                                encoding='utf-8')
        app_json.chmod(mode)
        return app_json

    def _run(self, *args: str, env_overrides: dict[str, str] | None = None,
             binary: Path | None = None) -> subprocess.CompletedProcess[str]:
        env = dict(self.env)
        if env_overrides:
            for k, v in env_overrides.items():
                if v is None:
                    env.pop(k, None)
                else:
                    env[k] = v
        return subprocess.run(
            [str(binary or self.binary), *args],
            env=env, capture_output=True, text=True, timeout=10,
        )

    def test_fast_launch_matches_python_canonical_urls(self):
        cases = (
            ('slack', 'https://app.slack.com/', 'https://app.slack.com/'),
            ('noslash', 'https://app.slack.com', 'https://app.slack.com/'),
            ('query', 'https://app.slack.com?team=1&x=2', 'https://app.slack.com/?team=1&x=2'),
            ('frag', 'https://app.slack.com#inbox', 'https://app.slack.com/#inbox'),
            ('path', 'https://photos.google.com/u/0/albums?a=1#top',
             'https://photos.google.com/u/0/albums?a=1#top'),
            ('ipv4-http', 'http://192.168.1.20:8123/lovelace', 'http://192.168.1.20:8123/lovelace'),
            ('ipv4-noslash', 'http://10.0.0.1', 'http://10.0.0.1/'),
            ('num-sub', 'https://123.example.com:8443/app', 'https://123.example.com:8443/app'),
        )
        for ident, raw_url, expected_url in cases:
            self.apps_log.unlink(missing_ok=True)
            self._install_fixture(ident, {
                'version': 1,
                'id': ident,
                'name': f'Café "{ident}" \\ test',
                'url': raw_url,
                'default': False,
                'icon': 'icon.png',
                'iconSource': 'favicon',
                'iconAttempt': int(time.time()),
                'extra': {'nested': [1, True, False, None, 'ok']},
            })
            # Native fast path must NOT fall back to fallback.py.
            res = self._run('launch', ident)
            self.assertEqual((res.returncode, res.stdout, res.stderr), (0, '', ''), ident)
            c_argv = json.loads(self.apps_log.read_text())
            self.assertEqual(c_argv, ['webapp', expected_url], ident)

            # Compare directly against authoritative Python cybexos-webapp.
            self.apps_log.unlink()
            py_res = subprocess.run(
                [sys.executable, '-I', str(WEBAPP_PY), 'launch', ident],
                env=self.env, capture_output=True, text=True, timeout=10,
            )
            self.assertEqual(py_res.returncode, 0, py_res.stderr)
            deadline = time.monotonic() + 3.0
            while not self.apps_log.exists() and time.monotonic() < deadline:
                time.sleep(0.01)
            py_argv = json.loads(self.apps_log.read_text())
            self.assertEqual(c_argv, py_argv, f'parity mismatch for {ident}')

    def test_xdg_data_home_override_works(self):
        custom_xdg = Path(self.scratch.name) / 'custom-xdg'
        (custom_xdg / 'applications').mkdir(parents=True)
        wdir = custom_xdg / 'cybexos' / 'webapps' / 'x'
        wdir.mkdir(parents=True)
        (custom_xdg / 'applications' / 'cybexos-webapp-x.desktop').write_text('[Desktop Entry]\n')
        (wdir / 'app.json').write_text(json.dumps({
            'version': 1, 'id': 'x', 'url': 'https://x.com/', 'iconSource': 'favicon',
        }))
        res = self._run('launch', 'x', env_overrides={'XDG_DATA_HOME': str(custom_xdg)})
        self.assertEqual((res.returncode, res.stdout), (0, ''))
        self.assertEqual(json.loads(self.apps_log.read_text()), ['webapp', 'https://x.com/'])

    def test_non_launch_and_invalid_ids_fall_back_to_python(self):
        for args in (
            (),
            ('list',),
            ('list', '--json'),
            ('seed',),
            ('refresh', 'slack'),
            ('launch',),
            ('launch', 'slack', '--extra'),
            ('launch', ''),
            ('launch', '../etc'),
            ('launch', 'UPPER'),
            ('launch', '-dash'),
            ('launch', 'a' * 41),
            ('launch', 'bad_id'),
        ):
            res = self._run(*args)
            self.assertEqual(res.returncode, 0, args)
            self.assertEqual(res.stdout.strip(), 'FALLBACK:' + json.dumps(list(args)), args)

    def test_security_permissions_symlinks_json_and_refresh_fallbacks(self):
        base_rec = {
            'version': 1, 'id': 'slack', 'name': 'Slack',
            'url': 'https://app.slack.com/', 'iconSource': 'favicon', 'iconAttempt': 123,
        }

        # Missing desktop file falls back so Python can seed defaults or notify.
        self._install_fixture('slack', base_rec, create_desktop=False)
        self.assertEqual(self._run('launch', 'slack').stdout.strip(),
                         'FALLBACK:["launch", "slack"]')

        # Monogram iconSource falls back so 24h background icon refresh runs.
        self._install_fixture('slack', {**base_rec, 'iconSource': 'monogram', 'iconAttempt': 0})
        self.assertEqual(self._run('launch', 'slack').stdout.strip(),
                         'FALLBACK:["launch", "slack"]')

        # Group-writable and world-writable app.json refused.
        for bad_mode in (0o620, 0o602, 0o664, 0o666):
            self._install_fixture('slack', base_rec, mode=bad_mode)
            self.assertEqual(self._run('launch', 'slack').stdout.strip(),
                             'FALLBACK:["launch", "slack"]', oct(bad_mode))

        # Symlinked app.json refused via O_NOFOLLOW.
        app_json = self._install_fixture('slack', base_rec)
        real_target = self.home / 'real.json'
        real_target.write_text(json.dumps(base_rec))
        real_target.chmod(0o600)
        app_json.unlink()
        app_json.symlink_to(real_target)
        self.assertEqual(self._run('launch', 'slack').stdout.strip(),
                         'FALLBACK:["launch", "slack"]')
        app_json.unlink()

        # Symlinked app directory refused via O_DIRECTORY | O_NOFOLLOW.
        real_dir = self.home / 'real-app-dir'
        real_dir.mkdir()
        (real_dir / 'app.json').write_text(json.dumps(base_rec))
        (real_dir / 'app.json').chmod(0o600)
        shutil.rmtree(self.webapps_dir / 'slack')
        (self.webapps_dir / 'slack').symlink_to(real_dir)
        self.assertEqual(self._run('launch', 'slack').stdout.strip(),
                         'FALLBACK:["launch", "slack"]')
        (self.webapps_dir / 'slack').unlink()

        # Oversized (>65536 bytes) app.json refused.
        self._install_fixture('slack', b'{"version":1,"id":"slack","iconSource":"favicon",'
                              b'"url":"https://app.slack.com/","pad":"' + b'x' * 70000 + b'"}')
        self.assertEqual(self._run('launch', 'slack').stdout.strip(),
                         'FALLBACK:["launch", "slack"]')

        # Malformed / tricky JSON records all fall back cleanly.
        bad_payloads = (
            b'',
            b'[]',
            b'{"version":1,"id":"slack","iconSource":"favicon","url":"https://a.com/",}',
            b'{"version":1,"id":"slack","iconSource":"favicon","url":"https://a.com/"} trailing',
            b'{"version":2,"id":"slack","iconSource":"favicon","url":"https://a.com/"}',
            b'{"version":1.0,"id":"slack","iconSource":"favicon","url":"https://a.com/"}',
            b'{"version":"1","id":"slack","iconSource":"favicon","url":"https://a.com/"}',
            b'{"id":"slack","iconSource":"favicon","url":"https://a.com/"}',
            b'{"version":1,"id":"other","iconSource":"favicon","url":"https://a.com/"}',
            b'{"version":1,"id":"slack","iconSource":"favicon","url":"https:\\/\\/a.com\\/"}',
            b'{"version":1,"id":"slack","iconSource":"favicon","url":"https://a.com/","url":"https://b.com/"}',
            b'{"version":1,"id":"slack","id":"slack","iconSource":"favicon","url":"https://a.com/"}',
            b'{"version":1,"id":"slack","iconSource":"favicon","url":"https://a.com/","name":"\xff"}',
            b'{"version":1,"id":"slack","iconSource":"favicon","url":"https://a.com/","name":"a\x00b"}',
        )
        for payload in bad_payloads:
            self._install_fixture('slack', payload)
            self.assertEqual(self._run('launch', 'slack').stdout.strip(),
                             'FALLBACK:["launch", "slack"]', repr(payload[:80]))

    def test_ambiguous_or_unsafe_urls_fall_back_to_python(self):
        urls = (
            'ftp://example.com/',
            'javascript:alert(1)',
            'file:///etc/passwd',
            'HTTPS://example.com/',
            'https://Example.com/',
            'https://user:pass@example.com/',
            'https://[::1]:8443/',
            'https://bücher.example/',
            'https://xn--bcher-kva.example/',
            'https://example.com./',
            'https://.example.com/',
            'https://a..b.com/',
            'https://-bad.example/',
            'https://bad-.example/',
            'https://exa mple.com/',
            'https://example.com:0/',
            'https://example.com:080/',
            'https://example.com:65536/',
            'https://example.com:abc/',
            'http://999.999.999.999/',
            'http://127.1/',
            'http://192.168.01.1/',
            'https://example.com/?',
            'https://example.com/#',
            'https://example.com/?#frag',
            'https://example.com/' + 'a' * 2040,
            '--allow-file-access-from-files',
        )
        for bad_url in urls:
            self._install_fixture('slack', {
                'version': 1, 'id': 'slack', 'name': 'Slack',
                'url': bad_url, 'iconSource': 'favicon',
            })
            self.assertEqual(self._run('launch', 'slack').stdout.strip(),
                             'FALLBACK:["launch", "slack"]', repr(bad_url))

    def test_missing_cybexos_apps_on_path_falls_back_to_python(self):
        self._install_fixture('slack', {
            'version': 1, 'id': 'slack', 'name': 'Slack',
            'url': 'https://app.slack.com/', 'iconSource': 'favicon',
        })
        res = self._run('launch', 'slack', env_overrides={'PATH': '/nonexistent-dir'})
        self.assertEqual(res.returncode, 0)
        self.assertEqual(res.stdout.strip(), 'FALLBACK:["launch", "slack"]')


class CybexosProcessesTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cc = _find_cc()
        if not cc:
            raise unittest.SkipTest('No C compiler available')
        if not Path('/proc/self/stat').exists():
            raise unittest.SkipTest('No /proc available')
        cls.tmpdir = tempfile.TemporaryDirectory(prefix='cybexos-processes-test-')
        cls.binary = Path(cls.tmpdir.name) / 'cybexos-processes'
        _compile_strict(cc, PROCESSES_SRC, cls.binary)

    @classmethod
    def tearDownClass(cls):
        if hasattr(cls, 'tmpdir'):
            cls.tmpdir.cleanup()

    @staticmethod
    def _parse_lines(output: str) -> tuple[str, dict[int, tuple[str, str]]]:
        lines = output.splitlines()
        assert lines, 'empty output'
        header = lines[0]
        by_pid: dict[int, tuple[str, str]] = {}
        for line in lines[1:]:
            own, rest = line.split(' ', 1)
            assert own in ('0', '1'), f'bad own marker: {line!r}'
            pid = int(rest.split(' ', 1)[0])
            by_pid[pid] = (own, rest)
        return header, by_pid

    @staticmethod
    def _cleanup_proc(proc: subprocess.Popen[str]) -> None:
        try:
            proc.kill()
        except OSError:
            pass
        try:
            proc.wait(timeout=5)
        except OSError:
            pass
        for stream in (proc.stdout, proc.stderr):
            if stream is not None:
                stream.close()

    def test_list_matches_bash_helper_and_process_list_helpers(self):
        # Spawn a child with spaces and parentheses in its /proc/<pid>/comm name.
        child = subprocess.Popen(
            [sys.executable, '-c',
             'import time\n'
             'try:\n'
             '    open("/proc/self/comm", "w").write("a ) 2 (b)")\n'
             'except OSError:\n'
             '    pass\n'
             'print("READY", flush=True)\n'
             'time.sleep(30)\n'],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        )
        self.addCleanup(self._cleanup_proc, child)
        self.assertEqual(child.stdout.readline().strip(), 'READY')

        c_res = subprocess.run([str(self.binary), 'list'], capture_output=True, text=True,
                               timeout=10)
        sh_res = subprocess.run(['bash', str(PROCESSES_SH), 'list'], capture_output=True,
                                text=True, timeout=10)
        c_again = subprocess.run([str(self.binary), 'list'], capture_output=True, text=True,
                                 timeout=10)
        self.assertEqual(c_res.returncode, 0, c_res.stderr)
        self.assertEqual(sh_res.returncode, 0, sh_res.stderr)
        self.assertEqual(c_again.returncode, 0, c_again.stderr)

        c_hdr, c_procs = self._parse_lines(c_res.stdout)
        sh_hdr, sh_procs = self._parse_lines(sh_res.stdout)
        _, c_after = self._parse_lines(c_again.stdout)
        self.assertTrue(c_hdr.startswith('cpu '))
        self.assertTrue(sh_hdr.startswith('cpu '))

        # Neither output may contain kthreadd (pid 2) or ppid == 2 kernel threads.
        for label, procs in (('c', c_procs), ('bash', sh_procs)):
            self.assertNotIn(2, procs, label)
            for pid, (_own, stat_line) in procs.items():
                after = stat_line.rsplit(')', 1)[1].strip().split()
                self.assertNotEqual(after[1], '2', f'{label} leaked kthreadd child pid={pid}')

        # Our own PID and our weirdly-named child must appear as owned=1 in both.
        for pid in (os.getpid(), child.pid):
            self.assertIn(pid, c_procs)
            self.assertIn(pid, sh_procs)
            self.assertEqual(c_procs[pid][0], '1')
            self.assertEqual(sh_procs[pid][0], '1')

        # Common PIDs between the two snapshots must agree on ownership flag. A
        # process that exits meanwhile belongs to root for a moment, so only
        # those the same before and after the bash snapshot are compared.
        def identity(procs, pid):
            own, stat_line = procs[pid]
            return own, stat_line.rsplit(')', 1)[1].split()[19]  # start time
        common = {pid for pid in set(c_procs) & set(sh_procs) & set(c_after)
                  if identity(c_procs, pid) == identity(c_after, pid)}
        self.assertLessEqual({os.getpid(), child.pid}, common)
        for pid in common:
            self.assertEqual(c_procs[pid][0], sh_procs[pid][0], f'ownership mismatch for {pid}')

        # Verify ProcessListHelpers.js parses the C output cleanly in Node.
        node = shutil.which('node')
        if node:
            js_check = (
                'const fs = require("node:fs");'
                'const { load } = require("./tests/quickshell/shell.cjs");'
                'const P = load("ProcessListHelpers.js");'
                'const text = fs.readFileSync(0, "utf8");'
                'const snap = P.parseSnapshot(text);'
                'console.log(JSON.stringify({'
                '  total: snap.total,'
                '  hasSelf: snap.processes.some(p => p.pid === Number(process.argv[1]) && p.own),'
                '  hasChild: snap.processes.some(p => p.pid === Number(process.argv[2]) && p.own),'
                '  anyKernel: snap.processes.some(p => p.kernel)'
                '}));'
            )
            n_res = subprocess.run(
                [node, '-e', js_check, str(os.getpid()), str(child.pid)],
                cwd=ROOT, input=c_res.stdout, capture_output=True, text=True, timeout=10,
            )
            self.assertEqual(n_res.returncode, 0, n_res.stderr)
            parsed = json.loads(n_res.stdout)
            self.assertGreater(parsed['total'], 0)
            self.assertTrue(parsed['hasSelf'])
            self.assertTrue(parsed['hasChild'])
            self.assertFalse(parsed['anyKernel'])

    def test_signal_validation_pid_reuse_guard_and_delivery(self):
        # Bad args / usage -> exit 2 (parity with scripts/processes).
        for bad_args in (
            (),
            ('bogus',),
            ('list', 'extra'),
            ('signal',),
            ('signal', 'abc', '1', 'TERM'),
            ('signal', '0', '1', 'TERM'),
            ('signal', '-5', '1', 'TERM'),
            ('signal', '1', 'abc', 'TERM'),
            ('signal', '1', '-1', 'TERM'),
            ('signal', '1', '1', 'HUP'),
            ('signal', '1', '1', '9'),
            ('signal', '1', '1', 'TERM', 'extra'),
        ):
            c_res = subprocess.run([str(self.binary), *bad_args], capture_output=True, text=True,
                                   timeout=10)
            self.assertEqual(c_res.returncode, 2, bad_args)

        # Missing PID and overflowing PID -> exit 3 (never wraps to negative pid_t!).
        for missing_pid in ('999999999', '99999999999999999999'):
            res = subprocess.run([str(self.binary), 'signal', missing_pid, '1', 'TERM'],
                                 capture_output=True, text=True, timeout=10)
            self.assertEqual(res.returncode, 3, missing_pid)

        # Live child with spaces & parentheses in comm: wrong start -> 3, right start -> TERM.
        child = subprocess.Popen(
            [sys.executable, '-c',
             'import time\n'
             'try:\n'
             '    open("/proc/self/comm", "w").write("x ) (y)")\n'
             'except OSError:\n'
             '    pass\n'
             'print("READY", flush=True)\n'
             'time.sleep(30)\n'],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        )
        self.addCleanup(self._cleanup_proc, child)
        self.assertEqual(child.stdout.readline().strip(), 'READY')

        stat_text = Path(f'/proc/{child.pid}/stat').read_text()
        start_time = stat_text.rsplit(')', 1)[1].strip().split()[19]

        wrong = subprocess.run(
            [str(self.binary), 'signal', str(child.pid), str(int(start_time) + 1), 'TERM'],
            capture_output=True, text=True, timeout=10,
        )
        self.assertEqual(wrong.returncode, 3)
        self.assertIsNone(child.poll(), 'child must not be killed when start time differs')

        ok = subprocess.run(
            [str(self.binary), 'signal', str(child.pid), start_time, 'TERM'],
            capture_output=True, text=True, timeout=10,
        )
        self.assertEqual(ok.returncode, 0, ok.stderr)
        self.assertEqual(child.wait(timeout=5), -signal.SIGTERM)

        # Child ignoring SIGTERM -> KILL terminates it.
        stubborn = subprocess.Popen(
            [sys.executable, '-c',
             'import signal, time\n'
             'signal.signal(signal.SIGTERM, signal.SIG_IGN)\n'
             'print("READY", flush=True)\n'
             'time.sleep(30)\n'],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        )
        self.addCleanup(self._cleanup_proc, stubborn)
        self.assertEqual(stubborn.stdout.readline().strip(), 'READY')
        s_start = Path(f'/proc/{stubborn.pid}/stat').read_text().rsplit(')', 1)[1].strip().split()[19]
        res_kill = subprocess.run(
            [str(self.binary), 'signal', str(stubborn.pid), s_start, 'KILL'],
            capture_output=True, text=True, timeout=10,
        )
        self.assertEqual(res_kill.returncode, 0, res_kill.stderr)
        self.assertEqual(stubborn.wait(timeout=5), -signal.SIGKILL)

        # Non-root signalling PID 1 with valid start time fails with exit 1 and error text.
        if os.geteuid() != 0 and Path('/proc/1/stat').exists():
            p1_start = Path('/proc/1/stat').read_text().rsplit(')', 1)[1].strip().split()[19]
            res_perm = subprocess.run(
                [str(self.binary), 'signal', '1', p1_start, 'TERM'],
                capture_output=True, text=True, timeout=10,
            )
            self.assertEqual(res_perm.returncode, 1)
            self.assertIn('kill:', res_perm.stderr)


class CybexosFilePreviewTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cc = _find_cc()
        if not cc:
            raise unittest.SkipTest('No C compiler available')
        cls.tmpdir = tempfile.TemporaryDirectory(prefix='cybexos-file-preview-test-')
        cls.binary = Path(cls.tmpdir.name) / 'cybexos-file-preview'
        _compile_strict(cc, FILE_PREVIEW_SRC, cls.binary)

    @classmethod
    def tearDownClass(cls):
        if hasattr(cls, 'tmpdir'):
            cls.tmpdir.cleanup()

    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory(prefix='cybexos-preview-case-')
        self.addCleanup(self.scratch.cleanup)
        self.root = Path(self.scratch.name)

    def _run_both(self, arg: str | None, *, env: dict[str, str] | None = None,
                  cwd: Path | None = None) -> tuple[dict, dict]:
        run_env = os.environ | (env or {})
        c_cmd = [str(self.binary)] if arg is None else [str(self.binary), arg]
        py_cmd = ([sys.executable, '-B', str(FILE_PREVIEW_PY)]
                  if arg is None else [sys.executable, '-B', str(FILE_PREVIEW_PY), arg])
        c_res = subprocess.run(c_cmd, env=run_env, cwd=cwd, capture_output=True, text=True,
                               timeout=10)
        py_res = subprocess.run(py_cmd, env=run_env, cwd=cwd, capture_output=True, text=True,
                                timeout=10)
        self.assertEqual(c_res.returncode, 0, c_res.stderr)
        self.assertEqual(py_res.returncode, 0, py_res.stderr)
        return json.loads(c_res.stdout), json.loads(py_res.stdout)

    def _run_c(self, arg: str | None, *, env: dict[str, str] | None = None) -> dict:
        run_env = os.environ | (env or {})
        c_cmd = [str(self.binary)] if arg is None else [str(self.binary), arg]
        c_res = subprocess.run(c_cmd, env=run_env, capture_output=True, text=True, timeout=5)
        self.assertEqual(c_res.returncode, 0, c_res.stderr)
        return json.loads(c_res.stdout)

    def test_missing_tilde_and_path_normalization_parity(self):
        for arg in (None, '', str(self.root / 'does-not-exist')):
            c_out, py_out = self._run_both(arg)
            self.assertEqual(c_out, {'kind': 'missing'})
            self.assertEqual(c_out, py_out)

        # Dangling symlink -> missing.
        dangling = self.root / 'dangling.txt'
        dangling.symlink_to(self.root / 'nonexistent-target')
        c_out, py_out = self._run_both(str(dangling))
        self.assertEqual(c_out, {'kind': 'missing'})
        self.assertEqual(c_out, py_out)

        # Tilde expansion + normalized slashes + relative path + root dir.
        home = self.root / 'home'
        home.mkdir()
        note = home / 'hello.txt'
        note.write_text('hi there\n', encoding='utf-8')
        for arg in ('~/hello.txt', '~', f'{home}//./hello.txt', f'{home}/'):
            c_out, py_out = self._run_both(arg, env={'HOME': str(home)})
            self.assertEqual(c_out, py_out, arg)

        c_rel, py_rel = self._run_both('hello.txt', cwd=home)
        self.assertEqual(c_rel, py_rel)

        c_root, py_root = self._run_both('/')
        self.assertEqual(c_root, py_root)

    def test_directory_preview_sorting_cap_and_edge_cases(self):
        # Empty dir.
        empty_dir = self.root / 'empty'
        empty_dir.mkdir()
        c_out, py_out = self._run_both(str(empty_dir))
        self.assertEqual(c_out, py_out)
        self.assertEqual(c_out['entries'], [])

        # 20 entries including dotfiles, spaces, quotes, and Unicode.
        d = self.root / 'many'
        d.mkdir()
        names = [
            '.hidden', 'alpha.txt', 'Alpha.txt', 'beta "quote"', 'café.txt',
            'delta\\slash', 'echo', 'foxtrot', 'golf', 'hotel',
            'india', 'juliet', 'kilo', 'lima', 'mike', 'november',
            'oscar', 'papa', 'quebec', 'zulu',
        ]
        for n in names:
            (d / n).write_text('x')
        c_out, py_out = self._run_both(str(d))
        self.assertEqual(c_out, py_out)
        self.assertEqual(len(c_out['entries']), 12)
        self.assertEqual(c_out['entries'], sorted(names)[:12])

        # Bounded scan on >4096 entries returns at most 12 sorted entries quickly.
        huge = self.root / 'huge'
        huge.mkdir()
        for i in range(4200):
            (huge / f'f{i:04d}').touch()
        c_huge = self._run_c(str(huge))
        self.assertEqual(c_huge['kind'], 'dir')
        self.assertEqual(len(c_huge['entries']), 12)
        self.assertEqual(c_huge['entries'], sorted(c_huge['entries']))

        # Unreadable dir returns empty entries list instead of crashing.
        if os.geteuid() != 0:
            locked = self.root / 'locked'
            locked.mkdir()
            (locked / 'secret').write_text('x')
            locked.chmod(0o000)
            self.addCleanup(lambda: locked.chmod(0o700))
            c_lock, py_lock = self._run_both(str(locked))
            self.assertEqual(c_lock, py_lock)
            self.assertEqual(c_lock['entries'], [])

    def test_text_utf8_truncation_and_json_escaping_parity(self):
        # Short text with all JSON escapes and control chars.
        special = self.root / 'special.txt'
        special.write_bytes('line1 "q" \\ \t\r\n\x07\x08\x0c\x1f café 🚀'.encode())
        c_out, py_out = self._run_both(str(special))
        self.assertEqual(c_out, py_out)
        self.assertEqual(c_out['kind'], 'text')
        self.assertFalse(c_out['truncated'])

        # Truncated UTF-8 file where a 3-byte char (€ = E2 82 AC) and 4-byte char
        # (😀 = F0 9F 98 80) are split right at the 4096-byte boundary.
        for pad, multi in (
            (4094, b'\xe2\x82\xac'),      # 2 of 3 bytes fit -> 1 U+FFFD
            (4095, b'\xe2\x82\xac'),      # 1 of 3 bytes fits -> 1 U+FFFD
            (4093, b'\xf0\x9f\x98\x80'),  # 3 of 4 bytes fit -> 1 U+FFFD
            (4094, b'\xf0\x9f\x98\x80'),  # 2 of 4 bytes fit -> 1 U+FFFD
        ):
            f = self.root / f'split_{pad}_{len(multi)}.md'
            f.write_bytes(b'a' * pad + multi + b'tail')
            c_out, py_out = self._run_both(str(f))
            self.assertEqual(c_out, py_out, f'boundary mismatch pad={pad} len={len(multi)}')
            self.assertTrue(c_out['truncated'])

        # Invalid UTF-8 sequences must match Python decode('utf-8', errors='replace').
        bad_utf8 = self.root / 'bad_utf8.txt'
        bad_utf8.write_bytes(
            b'ok '
            b'\x80\xbf'               # lone continuations
            b'\xc0\xaf'               # overlong 2-byte
            b'\xe0\x80\xaf'           # overlong 3-byte
            b'\xed\xa0\x80'           # UTF-16 surrogate
            b'\xf0\x80\x80\xaf'       # overlong 4-byte
            b'\xf4\x90\x80\x80'       # > U+10FFFF
            b'\xe2\x9cA'              # valid 2-byte prefix + ASCII -> single U+FFFD + 'A'
            b'\xf0\x9f\x98B'          # valid 3-byte prefix + ASCII -> single U+FFFD + 'B'
            b'\xf5\xff end'
        )
        c_out, py_out = self._run_both(str(bad_utf8))
        self.assertEqual(c_out, py_out)

        # Edge-case filenames & suffix rules + human_size units.
        for fname, size_bytes in (
            ('.bashrc', 0),
            ('..txt', 512),
            ('foo.', 1023),
            ('noext', 1024),
            ('custom.qzx', 1536),
            ('UPPER.JSON', 1048576),
        ):
            f = self.root / fname
            f.write_bytes(b'x' * size_bytes)
            c_out, py_out = self._run_both(str(f))
            self.assertEqual(c_out, py_out, fname)

    def test_binary_and_image_preview_parity(self):
        # Binary with embedded NUL byte.
        bin_file = self.root / 'data.bin'
        bin_file.write_bytes(b'ELF\x00\x01\x02')
        c_out, py_out = self._run_both(str(bin_file))
        self.assertEqual(c_out, py_out)
        self.assertEqual(c_out['kind'], 'binary')

        # Unreadable regular file -> binary.
        if os.geteuid() != 0:
            secret = self.root / 'secret.txt'
            secret.write_text('top secret')
            secret.chmod(0o000)
            self.addCleanup(lambda: secret.chmod(0o600))
            c_sec, py_sec = self._run_both(str(secret))
            self.assertEqual(c_sec, py_sec)
            self.assertEqual(c_sec['kind'], 'binary')

        # Images (including spaces, #, %, ?, UTF-8, uppercase ext, symlink).
        img_dir = self.root / 'dir #1 %20 café'
        img_dir.mkdir()
        for fname in ('pic 1.png', 'photo?.JPG', 'vec.svg', 'anim.webp'):
            img = img_dir / fname
            img.write_bytes(b'\x89PNG\r\n\x1a\nfake')
            c_out, py_out = self._run_both(str(img))
            self.assertEqual(c_out, py_out, fname)
            self.assertEqual(c_out['kind'], 'image')
            self.assertEqual(c_out['url'], img.resolve().as_uri())

        link = self.root / 'link.png'
        link.symlink_to(img_dir / 'pic 1.png')
        c_link, py_link = self._run_both(str(link))
        self.assertEqual(c_link, py_link)

    def test_special_files_never_block_and_return_binary(self):
        # FIFO with no writer: MUST NOT block on open()/read()!
        for name in ('pipe.txt', 'pipe.png'):
            fifo = self.root / name
            os.mkfifo(fifo)
            t0 = time.monotonic()
            out = self._run_c(str(fifo))
            elapsed = time.monotonic() - t0
            self.assertLess(elapsed, 2.0, f'FIFO {name} blocked!')
            self.assertEqual(out['kind'], 'binary', name)
            self.assertEqual(out['name'], name)

        # UNIX domain socket on filesystem -> binary immediately.
        sock_path = self.root / 'ipc.sock'
        srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.addCleanup(srv.close)
        srv.bind(str(sock_path))
        out_sock = self._run_c(str(sock_path))
        self.assertEqual(out_sock['kind'], 'binary')

        # Character device (/dev/null) -> binary immediately without reading.
        if Path('/dev/null').exists():
            out_dev = self._run_c('/dev/null')
            self.assertEqual(out_dev['kind'], 'binary')

    def test_mime_table_covers_common_extensions(self):
        expected = {
            'a.txt': 'text/plain',
            'a.md': 'text/markdown',
            'a.json': 'application/json',
            'a.js': 'text/javascript',
            'a.cjs': 'text/javascript',
            'a.mjs': 'text/javascript',
            'a.ts': 'text/typescript',
            'a.py': 'text/x-python',
            'a.c': 'text/plain',
            'a.h': 'text/plain',
            'a.cpp': 'text/x-c++src',
            'a.rs': 'text/x-rust',
            'a.go': 'text/x-go',
            'a.sh': 'application/x-sh',
            'a.html': 'text/html',
            'a.css': 'text/css',
            'a.xml': 'text/xml',
            'a.yaml': 'application/yaml',
            'a.yml': 'application/yaml',
            'a.toml': 'application/toml',
            'a.nix': 'text/x-nix',
            'a.lua': 'text/x-lua',
            'a.qml': 'text/x-qml',
            'a.pdf': 'application/pdf',
            'a.zip': 'application/zip',
            'a.tar': 'application/x-tar',
            'a.gz': 'application/gzip',
            'a.xz': 'application/x-xz',
            'a.zst': 'application/zstd',
            'a.mp3': 'audio/mpeg',
            'a.flac': 'audio/x-flac',
            'a.ogg': 'audio/ogg',
            'a.wav': 'audio/x-wav',
            'a.mp4': 'video/mp4',
            'a.mkv': 'video/x-matroska',
            'a.webm': 'video/webm',
            'a.png': 'image/png',
            'a.jpg': 'image/jpeg',
            'a.jpeg': 'image/jpeg',
            'a.webp': 'image/webp',
            'a.gif': 'image/gif',
            'a.bmp': 'image/bmp',
            'a.svg': 'image/svg+xml',
            'a.csv': 'text/csv',
            'a.conf': 'text/plain',
            'a.ini': 'text/plain',
            'a.log': 'text/plain',
            'a.qzx': 'QZX',
            'plainfile': 'File',
            'foo.': 'File',
        }
        for fname, mime in expected.items():
            f = self.root / fname
            f.write_text('hello\n')
            out = self._run_c(str(f))
            self.assertEqual(out['mime'], mime, fname)


if __name__ == '__main__':
    unittest.main()
