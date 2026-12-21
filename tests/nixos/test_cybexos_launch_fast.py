"""Tests for the native C sd-bus `cybexos-launch` launcher (`desktop/bin-src/cybexos-launch.c`)."""
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest

ROOT = Path(__file__).resolve().parents[2]
LAUNCH_SRC = ROOT / 'desktop/bin-src/cybexos-launch.c'


def _systemd_pkg_flags():
    pkg_config = shutil.which('pkg-config')
    if not pkg_config:
        return None
    res = subprocess.run([pkg_config, '--cflags', '--libs', 'libsystemd'],
                         capture_output=True, text=True, check=False)
    if res.returncode != 0:
        return None
    return res.stdout.split()


def _live_systemd_runtime():
    rt = os.environ.get('XDG_RUNTIME_DIR') or f'/run/user/{os.getuid()}'
    sock = Path(rt) / 'systemd' / 'private'
    return rt if sock.is_socket() else None


class CybexosLaunchNativeTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cc = os.environ.get('CC') or shutil.which('cc') or shutil.which('gcc')
        flags = _systemd_pkg_flags()
        if not cc or not flags:
            raise unittest.SkipTest('No C compiler or libsystemd pkg-config available')
        cls.tmpdir = tempfile.TemporaryDirectory(prefix='cybexos-launch-test-')
        cls.binary = Path(cls.tmpdir.name) / 'cybexos-launch'
        res = subprocess.run(
            [cc, '-O2', '-Wall', '-Wextra', '-Werror', str(LAUNCH_SRC), *flags, '-o', str(cls.binary)],
            capture_output=True, text=True, check=False,
        )
        if res.returncode != 0:
            raise AssertionError(f'Failed to compile cybexos-launch.c: {res.stderr}')

    @classmethod
    def tearDownClass(cls):
        if hasattr(cls, 'tmpdir'):
            cls.tmpdir.cleanup()

    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory(prefix='cybexos-launch-case-')
        self.addCleanup(self.scratch.cleanup)
        self.base = Path(self.scratch.name)

    def test_usage_errors_return_2(self):
        for args in ((), ('--',)):
            res = subprocess.run([str(self.binary), *args], capture_output=True, text=True, timeout=10)
            self.assertEqual(res.returncode, 2, args)
            self.assertIn('usage: cybexos-launch COMMAND [ARG...]', res.stderr)

    def test_fallback_when_no_systemd_socket_preserves_argv_and_exit_code(self):
        env = os.environ | {'XDG_RUNTIME_DIR': str(self.base / 'no-systemd')}
        res = subprocess.run(
            [str(self.binary), '--', sys.executable, '-c',
             'import json, sys; print(json.dumps(sys.argv[1:]))', 'a; b', '$HOME', '', '--flag'],
            env=env, capture_output=True, text=True, timeout=10,
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertEqual(res.stderr, '')
        self.assertEqual(json.loads(res.stdout), ['a; b', '$HOME', '', '--flag'])

        # Non-socket file at systemd/private also falls back silently.
        sd_dir = self.base / 'fake-file' / 'systemd'
        sd_dir.mkdir(parents=True)
        (sd_dir / 'private').write_text('not a socket')
        res2 = subprocess.run(
            [str(self.binary), sys.executable, '-c', 'import sys; sys.exit(7)'],
            env=os.environ | {'XDG_RUNTIME_DIR': str(self.base / 'fake-file')},
            capture_output=True, text=True, timeout=10,
        )
        self.assertEqual(res2.returncode, 7)
        self.assertEqual(res2.stderr, '')

    def test_fallback_when_systemd_socket_refuses_connection(self):
        rt = self.base / 'dead-rt'
        sd_dir = rt / 'systemd'
        sd_dir.mkdir(parents=True)
        sock_path = sd_dir / 'private'
        srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        srv.bind(str(sock_path))
        srv.listen(4)
        stop = threading.Event()

        def close_immediately():
            srv.settimeout(0.05)
            while not stop.is_set():
                try:
                    conn, _ = srv.accept()
                    conn.close()
                except TimeoutError:
                    continue
                except OSError:
                    break

        t = threading.Thread(target=close_immediately, daemon=True)
        t.start()
        try:
            res = subprocess.run(
                [str(self.binary), '--', sys.executable, '-c', 'print("FALLBACK_OK")'],
                env=os.environ | {'XDG_RUNTIME_DIR': str(rt)},
                capture_output=True, text=True, timeout=10,
            )
        finally:
            stop.set()
            srv.close()
            t.join(timeout=2)
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertEqual(res.stdout.strip(), 'FALLBACK_OK')
        self.assertRegex(res.stderr, r'cybexos-launch: no scope for .*; starting it in the caller\'s')

    def test_missing_command_exits_127(self):
        env = os.environ | {'XDG_RUNTIME_DIR': str(self.base / 'no-systemd')}
        res = subprocess.run([str(self.binary), '--', '/nonexistent-cybexos-launch-bin'],
                             env=env, capture_output=True, text=True, timeout=10)
        self.assertEqual(res.returncode, 127)
        self.assertIn('/nonexistent-cybexos-launch-bin', res.stderr)

    def test_real_systemd_scope_zero_fork_race_no_fd_leak_and_non_blocking(self):
        rt = _live_systemd_runtime()
        if not rt:
            self.skipTest('No live user systemd private socket')
        env = os.environ | {'XDG_RUNTIME_DIR': rt}

        # 1. Fork-race & FD-leak verification: child immediately forks grandchild;
        #    BOTH must be inside the exact same /app.slice/app-cybexos-*.scope,
        #    and no systemd socket FD may be leaked into the child.
        out_file = self.base / 'scope_check.json'
        probe = self.base / 'my app+1!@#$%^&*()_with_a_very_long_name_exceeding_48_characters_total.py'
        probe.write_text(
            f'#!{sys.executable}\n'
            'import json, os, sys\n'
            'pid = os.fork()\n'
            'if pid == 0:\n'
            '    cg = open("/proc/self/cgroup").read().strip()\n'
            '    open(sys.argv[1] + ".gc", "w").write(cg)\n'
            '    os._exit(0)\n'
            'os.waitpid(pid, 0)\n'
            'cg = open("/proc/self/cgroup").read().strip()\n'
            'fds = {}\n'
            'for fd in os.listdir("/proc/self/fd"):\n'
            '    try: fds[fd] = os.readlink(f"/proc/self/fd/{fd}")\n'
            '    except OSError: pass\n'
            'open(sys.argv[1], "w").write(json.dumps({"cgroup": cg, "fds": fds, "argv": sys.argv[2:]}))\n'
        )
        probe.chmod(0o755)

        res = subprocess.run(
            [str(self.binary), '--', str(probe), str(out_file), 'a b', '$HOME', ''],
            env=env, capture_output=True, text=True, timeout=10,
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertEqual(res.stderr, '')

        gc_file = Path(str(out_file) + '.gc')
        deadline = time.monotonic() + 5.0
        while time.monotonic() < deadline and not (out_file.exists() and gc_file.exists()):
            time.sleep(0.01)
        self.assertTrue(out_file.exists() and gc_file.exists(), 'probe did not finish')

        data = json.loads(out_file.read_text())
        gc_cgroup = gc_file.read_text()
        child_cgroup = data['cgroup']
        self.assertEqual(data['argv'], ['a b', '$HOME', ''])
        # Stem sanitized to <=48 [A-Za-z0-9_.] chars + 6-char random [A-Za-z0-9] suffix.
        self.assertRegex(
            child_cgroup,
            r'/app\.slice/app-cybexos-[A-Za-z0-9_.]{1,48}-[A-Za-z0-9]{6}\.scope$',
        )
        # Grandchild forked on line 1 must NEVER escape app.slice!
        self.assertEqual(gc_cgroup, child_cgroup, 'early grandchild escaped app.slice scope!')
        # Zero leaked systemd socket FDs!
        for fd_num, target in data['fds'].items():
            self.assertNotIn('socket:', target, f'leaked socket fd {fd_num} -> {target}')
            self.assertNotIn('systemd', target, f'leaked systemd fd {fd_num} -> {target}')

        # 2. Second launch must receive a different random suffix (non-predictable getrandom).
        out2 = self.base / 'scope_check2.json'
        res2 = subprocess.run([str(self.binary), '--', str(probe), str(out2)],
                              env=env, capture_output=True, text=True, timeout=10)
        self.assertEqual(res2.returncode, 0, res2.stderr)
        deadline = time.monotonic() + 5.0
        while time.monotonic() < deadline and not out2.exists():
            time.sleep(0.01)
        data2 = json.loads(out2.read_text())
        self.assertNotEqual(data2['cgroup'], child_cgroup)

        # 3. Non-blocking caller semantics: launching a 30s sleeper returns immediately.
        pid_file = self.base / 'sleeper.pid'
        t0 = time.monotonic()
        proc = subprocess.Popen(
            [str(self.binary), '--', 'sh', '-c', f'echo $$ > "{pid_file}"; exec sleep 30'],
            env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        rc = proc.wait(timeout=5.0)
        elapsed = time.monotonic() - t0
        self.assertEqual(rc, 0)
        self.assertLess(elapsed, 3.0, 'cybexos-launch must not block until GUI app exits')
        deadline = time.monotonic() + 5.0
        while time.monotonic() < deadline and not (pid_file.exists() and pid_file.read_text().strip()):
            time.sleep(0.01)
        bg_pid = int(pid_file.read_text().strip())
        try:
            bg_cg = Path(f'/proc/{bg_pid}/cgroup').read_text().strip()
            self.assertRegex(bg_cg, r'/app\.slice/app-cybexos-sh-[A-Za-z0-9]{6}\.scope$')
        finally:
            try:
                os.kill(bg_pid, 9)
            except OSError:
                pass

        # 4. Missing command with live systemd returns 127 cleanly.
        res4 = subprocess.run([str(self.binary), '--', '/nonexistent-cybexos-live-bin'],
                              env=env, capture_output=True, text=True, timeout=10)
        self.assertEqual(res4.returncode, 127)
        self.assertIn('/nonexistent-cybexos-live-bin', res4.stderr)


if __name__ == '__main__':
    unittest.main()
