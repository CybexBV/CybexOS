"""Tests for the native C cybexos-apps v4 fast-path, Python cache parity, and cybexos-webapp CLI fast-path."""
import importlib.machinery
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[2]
FAST_SRC = ROOT / 'desktop/bin-src/cybexos-apps-fast.c'
APPS_PY = ROOT / 'assets/scripts/cybexos-apps'
WEBAPP_PY = ROOT / 'assets/scripts/cybexos-webapp'


def _load_apps_module():
    loader = importlib.machinery.SourceFileLoader('cybexos_apps_mod', str(APPS_PY))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


try:
    _load_apps_module().libraries()
    HAS_GIO = True
except ImportError:
    HAS_GIO = False


class CybexosAppsFastWrapperTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cc = os.environ.get('CC') or shutil.which('cc') or shutil.which('gcc')
        if not cc:
            raise unittest.SkipTest('No C compiler available')
        cls.tmpdir = tempfile.TemporaryDirectory(prefix='cybexos-apps-fast-test-')
        root = Path(cls.tmpdir.name)
        cls.fallback = root / 'fallback.sh'
        sh_bin = shutil.which('sh') or '/bin/sh'
        cls.fallback.write_text(f'#!{sh_bin}\nprintf "FALLBACK:%s\\n" "$*"\n')
        cls.fallback.chmod(0o755)
        cls.echo_bin = shutil.which('echo') or '/bin/echo'
        cls.binary = root / 'cybexos-apps'
        res = subprocess.run(
            [cc, '-O2', '-Wall', '-Wextra', '-Werror',
             f'-DCYBEXOS_APPS_PY="{cls.fallback}"',
             str(FAST_SRC), '-o', str(cls.binary)],
            capture_output=True, text=True, check=False,
        )
        if res.returncode != 0:
            raise AssertionError(f'Failed to compile cybexos-apps-fast.c: {res.stderr}')

    @classmethod
    def tearDownClass(cls):
        if hasattr(cls, 'tmpdir'):
            cls.tmpdir.cleanup()

    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory(prefix='cybexos-apps-case-')
        self.addCleanup(self.scratch.cleanup)
        self.home = Path(self.scratch.name)
        self.cache_dir = self.home / 'cache' / 'cybexos'
        self.cache_dir.mkdir(parents=True)
        self.cache_file = self.cache_dir / 'apps-fast-v1'
        self.app_dir = self.home / 'apps'
        self.app_dir.mkdir()
        (self.app_dir / 'kitty.desktop').write_text('[Desktop Entry]\nName=Kitty\n')
        self.watched = self.home / 'watched.json'
        self.watched.write_text('{}')
        self.missing = self.home / 'missing.list'
        self.log_file = self.home / 'launched.json'
        self.recorder = self.home / 'record.py'
        self.recorder.write_text(
            f'#!{sys.executable}\n'
            'import json, os, sys\n'
            'info = {\n'
            '    "argv": sys.argv[1:],\n'
            '    "sid": os.getsid(0),\n'
            '    "pid": os.getpid(),\n'
            '    "fds": [os.readlink(f"/proc/self/fd/{i}") for i in (0, 1, 2)],\n'
            '}\n'
            'with open(os.environ["RECORD_LOG"], "w", encoding="utf-8") as f:\n'
            '    json.dump(info, f)\n'
        )
        self.recorder.chmod(0o755)
        self.env = {
            'PATH': os.environ.get('PATH', '/usr/bin:/bin'),
            'HOME': str(self.home),
            'XDG_CACHE_HOME': str(self.home / 'cache'),
            'XDG_CURRENT_DESKTOP': 'Hyprland',
            'LANG': 'en_US.UTF-8',
            'RECORD_LOG': str(self.log_file),
        }

    def _write_cache(self, data: bytes, mode: int = 0o600):
        self.cache_file.write_bytes(data)
        self.cache_file.chmod(mode)

    @staticmethod
    def _encode_slot(tag, args):
        out = f'{tag}\t{len(args)}\n'
        for arg in args:
            ab = arg.encode('utf-8')
            out += f'ARG\t{len(ab)}\n{arg}\n'
        return out

    def _valid_cache_bytes(
        self,
        *,
        has_pending=0,
        extra_meta=(),
        extra_body=(),
        include_roles=True,
        browser_args=None,
        browser_priv_args=None,
        files_args=None,
        password_args=None,
        webapp_prefix_args=None,
    ):
        st = self.watched.stat()
        sec, nsec = divmod(st.st_mtime_ns, 1_000_000_000)
        status_payload = '{"ok":"status"}\n'
        defaults_payload = '{"terminal":"kitty.desktop"}\n'
        term_args = [self.echo_bin, 'FAST_TERM']
        lines = [
            'CYBEXOS_APPS_FAST_V4',
            'ENV\tXDG_CURRENT_DESKTOP\tHyprland',
            'ENV\tLANG\ten_US.UTF-8',
            f'STAT\t{st.st_ino}\t{sec}\t{nsec}\t{st.st_size}\t{self.watched}',
            f'MISS\t{self.missing}',
            f'REAL\t{os.path.realpath(self.app_dir)}\t{self.app_dir}',
            f'DCOUNT\t1\t{self.app_dir}',
            f'HAS_PENDING\t{has_pending}',
            *extra_meta,
            'END_META',
            f'STATUS\t{len(status_payload)}',
        ]
        body = '\n'.join(lines) + '\n' + status_payload
        body += f'DEFAULTS\t{len(defaults_payload)}\n' + defaults_payload
        body += self._encode_slot('TERM_ARGC', term_args)
        if include_roles:
            body += self._encode_slot('BROWSER_ARGC', browser_args or [str(self.recorder), 'BROWSER'])
            body += self._encode_slot('BROWSER_PRIV_ARGC', browser_priv_args or [str(self.recorder), 'BROWSER_PRIV'])
            body += self._encode_slot('FILES_ARGC', files_args or [str(self.recorder), 'FILES'])
            body += self._encode_slot('PASSWORD_ARGC', password_args or [str(self.recorder), 'PASSWORD'])
            body += self._encode_slot('WEBAPP_PREFIX_ARGC', webapp_prefix_args or [str(self.recorder), 'WEBAPP'])
        for chunk in extra_body:
            body += chunk
        return body.encode('utf-8')

    def _run(self, *args, env_overrides=None):
        env = dict(self.env)
        if env_overrides:
            env.update(env_overrides)
        return subprocess.run([str(self.binary), *args], env=env, capture_output=True, text=True, timeout=10)

    def _wait_record(self):
        deadline = time.monotonic() + 5.0
        while time.monotonic() < deadline:
            if self.log_file.exists():
                text = self.log_file.read_text(encoding='utf-8')
                if text:
                    return json.loads(text)
            time.sleep(0.01)
        self.fail('Detached child never wrote record log')

    def test_valid_cache_serves_all_v4_actions_with_detached_gui_semantics(self):
        self._write_cache(self._valid_cache_bytes())
        r_status = self._run('status')
        self.assertEqual((r_status.returncode, r_status.stdout), (0, '{"ok":"status"}\n'))
        r_defaults = self._run('effective-defaults')
        self.assertEqual((r_defaults.returncode, r_defaults.stdout), (0, '{"terminal":"kitty.desktop"}\n'))
        for args in (('terminal',), ('terminal', '--')):
            r_term = self._run(*args)
            self.assertEqual((r_term.returncode, r_term.stdout.strip()), (0, 'FAST_TERM'))

        # GUI actions run detached (setsid + /dev/null on fds 0/1/2) and parent exits 0 cleanly.
        for cmd, expected_argv in (
            (('browser',), ['BROWSER']),
            (('browser', '--private'), ['BROWSER_PRIV']),
            (('files',), ['FILES']),
            (('password',), ['PASSWORD']),
            (('webapp', 'https://app.slack.com/'), ['WEBAPP', '--app=https://app.slack.com/']),
            (('webapp', 'http://192.168.1.20:8123/ui?a=1#x'), ['WEBAPP', '--app=http://192.168.1.20:8123/ui?a=1#x']),
        ):
            self.log_file.unlink(missing_ok=True)
            res = self._run(*cmd)
            self.assertEqual((res.returncode, res.stdout, res.stderr), (0, '', ''), cmd)
            rec = self._wait_record()
            self.assertEqual(rec['argv'], expected_argv, cmd)
            self.assertEqual(rec['sid'], rec['pid'], f'{cmd} must call setsid()')
            self.assertEqual(rec['fds'], ['/dev/null', '/dev/null', '/dev/null'], f'{cmd} must detach stdio')

        # Unhandled arguments bypass the fast path and reach Python.
        for args in (
            ('set', 'browser', 'firefox.desktop'),
            ('browser', 'https://example.org/'),
            ('browser', '--private', 'https://example.org/'),
            ('files', '/tmp'),
            ('terminal', '--', 'true'),
        ):
            res = self._run(*args)
            self.assertEqual((res.returncode, res.stdout.strip()), (0, 'FALLBACK:' + ' '.join(args)))

    def test_detached_long_running_gui_does_not_hold_caller_pipes(self):
        sleeper = self.home / 'stay.py'
        pid_file = self.home / 'stay.pid'
        sleeper.write_text(
            f'#!{sys.executable}\n'
            'import os, time\n'
            f'open({str(pid_file)!r}, "w").write(str(os.getpid()))\n'
            'time.sleep(30)\n'
        )
        sleeper.chmod(0o755)
        self._write_cache(self._valid_cache_bytes(files_args=[str(sleeper)]))
        t0 = time.monotonic()
        res = self._run('files')
        elapsed = time.monotonic() - t0
        self.assertEqual((res.returncode, res.stdout), (0, ''))
        self.assertLess(elapsed, 3.0, 'detached GUI app must not keep caller stdout pipe open')
        deadline = time.monotonic() + 3.0
        while not pid_file.exists() and time.monotonic() < deadline:
            time.sleep(0.01)
        if pid_file.exists():
            try:
                os.kill(int(pid_file.read_text()), 9)
            except OSError:
                pass

    def test_detached_exec_failure_falls_back_to_python(self):
        self._write_cache(self._valid_cache_bytes(browser_args=['/nonexistent-cybexos-browser-bin']))
        res = self._run('browser')
        self.assertEqual((res.returncode, res.stdout.strip()), (0, 'FALLBACK:browser'))

    def test_webapp_url_strict_validation_rejects_unsafe_urls_to_python(self):
        self._write_cache(self._valid_cache_bytes())
        bad_urls = (
            'ftp://example.com/',
            'javascript:alert(1)',
            'file:///etc/passwd',
            'http://',
            'https://',
            'https://exa mple.com/',
            'https://example.com/\nfoo',
            'https://example.com/\tfoo',
            'https://example.com/\x7f',
            'https://example.com/' + 'a' * 2040,
            'https://example.com/\u00a0',
            '--allow-file-access-from-files',
        )
        for bad in bad_urls:
            res = self._run('webapp', bad)
            self.assertEqual((res.returncode, res.stdout.rstrip('\n')), (0, f'FALLBACK:webapp {bad}'), repr(bad))

    def test_rejects_writable_mode_symlink_v3_header_overflow_and_duplicates(self):
        # Group-writable and world-writable cache files are refused.
        for bad_mode in (0o620, 0o602, 0o666):
            self._write_cache(self._valid_cache_bytes(), mode=bad_mode)
            self.assertEqual(self._run('status').stdout.strip(), 'FALLBACK:status', oct(bad_mode))
            self.assertEqual(self._run('browser').stdout.strip(), 'FALLBACK:browser', oct(bad_mode))

        # Symlinked cache file is refused via O_NOFOLLOW.
        self.cache_file.unlink()
        target = self.home / 'real-cache'
        target.write_bytes(self._valid_cache_bytes())
        target.chmod(0o600)
        self.cache_file.symlink_to(target)
        self.assertEqual(self._run('status').stdout.strip(), 'FALLBACK:status')
        self.cache_file.unlink()

        # Old V3 header is refused cleanly.
        self._write_cache(self._valid_cache_bytes().replace(b'CYBEXOS_APPS_FAST_V4', b'CYBEXOS_APPS_FAST_V3', 1))
        self.assertEqual(self._run('status').stdout.strip(), 'FALLBACK:status')

        # Regression: ARG\tUINT64_MAX must not wrap alen + 1 to 0.
        payload = (
            b'CYBEXOS_APPS_FAST_V4\n'
            b'HAS_PENDING\t0\nEND_META\n'
            b'TERM_ARGC\t1\n'
            b'ARG\t18446744073709551615\n'
        )
        self._write_cache(payload)
        self.assertEqual(self._run('terminal').stdout.strip(), 'FALLBACK:terminal')

        # Embedded NUL byte in ARG is refused.
        self._write_cache(
            b'CYBEXOS_APPS_FAST_V4\nHAS_PENDING\t0\nEND_META\nBROWSER_ARGC\t1\nARG\t3\na\x00b\n'
        )
        self.assertEqual(self._run('browser').stdout.strip(), 'FALLBACK:browser')

        # Duplicate role ARGC / STATUS blocks fail closed cleanly without leaking.
        for extra in (
            'TERM_ARGC\t1\nARG\t2\nhi\n',
            'BROWSER_ARGC\t1\nARG\t2\nhi\n',
            'STATUS\t2\n{}\n',
        ):
            self._write_cache(self._valid_cache_bytes(extra_body=(extra,)))
            self.assertEqual(self._run('terminal').stdout.strip(), 'FALLBACK:terminal', extra)

        # INT64_MIN in STAT parses cleanly without UB and fails stat match.
        self._write_cache(
            self._valid_cache_bytes(extra_meta=(f'STAT\t1\t-9223372036854775808\t0\t0\t{self.watched}',))
        )
        self.assertEqual(self._run('status').stdout.strip(), 'FALLBACK:status')

    def test_invalidations_fall_back_cleanly(self):
        self._write_cache(b'BAD_HEADER\n')
        self.assertEqual(self._run('status').stdout.strip(), 'FALLBACK:status')

        # HAS_PENDING=1 skips fast status.
        self._write_cache(self._valid_cache_bytes(has_pending=1))
        self.assertEqual(self._run('status').stdout.strip(), 'FALLBACK:status')

        # Valid cache invalidated by ENV (LANG), STAT, MISS, DCOUNT, REAL.
        self._write_cache(self._valid_cache_bytes())
        self.assertEqual(self._run('status', env_overrides={'LANG': 'nl_NL.UTF-8'}).stdout.strip(), 'FALLBACK:status')

        self.watched.write_text('{"changed":true}')
        self.assertEqual(self._run('browser').stdout.strip(), 'FALLBACK:browser')

        self._write_cache(self._valid_cache_bytes())
        self.missing.write_text('created')
        self.assertEqual(self._run('files').stdout.strip(), 'FALLBACK:files')
        self.missing.unlink()

        self._write_cache(self._valid_cache_bytes())
        (self.app_dir / 'extra.desktop').write_text('[Desktop Entry]\nName=Extra\n')
        self.assertEqual(self._run('status').stdout.strip(), 'FALLBACK:status')

    def test_python_fingerprint_tracks_lang_and_xdg_empty_parity(self):
        mod = _load_apps_module()
        base_env = {
            'HOME': str(self.home),
            'XDG_CONFIG_HOME': str(self.home / 'cfg'),
            'XDG_DATA_HOME': str(self.home / 'data'),
            'XDG_CURRENT_DESKTOP': 'Hyprland',
            'LANG': 'en_US.UTF-8',
        }
        old_env = dict(os.environ)
        try:
            os.environ.clear()
            os.environ.update(base_env)
            fp_unset = mod.environment_fingerprint()
            os.environ['XDG_CONFIG_DIRS'] = ''
            os.environ['XDG_DATA_DIRS'] = ''
            fp_empty = mod.environment_fingerprint()
            self.assertEqual(fp_unset, fp_empty, 'unset and empty XDG_*_DIRS must match XDG spec and C fast path')
            os.environ['LANG'] = 'nl_NL.UTF-8'
            fp_lang = mod.environment_fingerprint()
            self.assertNotEqual(fp_unset, fp_lang, 'language change must invalidate cached app labels')
        finally:
            os.environ.clear()
            os.environ.update(old_env)


@unittest.skipUnless(HAS_GIO and shutil.which('xdg-terminal-exec'), 'GIO and xdg-terminal-exec are provided by nix develop')
class CybexosAppsFastEndToEndParityTests(unittest.TestCase):
    """End-to-end differential tests between real Python cybexos-apps and compiled C fast-path."""

    @classmethod
    def setUpClass(cls):
        cc = os.environ.get('CC') or shutil.which('cc') or shutil.which('gcc')
        if not cc:
            raise unittest.SkipTest('No C compiler available')
        cls.tmpdir = tempfile.TemporaryDirectory(prefix='cybexos-apps-e2e-')
        root = Path(cls.tmpdir.name)
        cls.py_wrapper = root / 'cybexos-apps.py'
        txt = APPS_PY.read_text(encoding='utf-8')
        lines = txt.splitlines(keepends=True)
        lines[0] = f'#!{sys.executable} -SB\n'
        cls.py_wrapper.write_text(''.join(lines), encoding='utf-8')
        cls.py_wrapper.chmod(0o755)
        # Sentinel fallback wrapper records when Python ran vs when C served directly!
        cls.sentinel_wrapper = root / 'sentinel.sh'
        sh_bin = shutil.which('sh') or '/bin/sh'
        cls.sentinel_wrapper.write_text(
            f'#!{sh_bin}\n'
            'if [ -n "${PY_FALLBACK_LOG:-}" ]; then printf "%s\\n" "$*" >> "$PY_FALLBACK_LOG"; fi\n'
            f'exec "{cls.py_wrapper}" "$@"\n'
        )
        cls.sentinel_wrapper.chmod(0o755)
        cls.binary = root / 'cybexos-apps'
        res = subprocess.run(
            [cc, '-O2', '-Wall', '-Wextra', '-Werror',
             f'-DCYBEXOS_APPS_PY="{cls.sentinel_wrapper}"',
             str(FAST_SRC), '-o', str(cls.binary)],
            capture_output=True, text=True, check=False,
        )
        if res.returncode != 0:
            raise AssertionError(f'Failed to compile cybexos-apps-fast.c: {res.stderr}')

    @classmethod
    def tearDownClass(cls):
        if hasattr(cls, 'tmpdir'):
            cls.tmpdir.cleanup()

    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory(prefix='cybexos-apps-e2e-case-')
        self.addCleanup(self.scratch.cleanup)
        self.base = Path(self.scratch.name)
        self.data_home = self.base / 'data'
        self.sys_data = self.base / 'sys_data'
        (self.data_home / 'applications').mkdir(parents=True)
        (self.sys_data / 'applications').mkdir(parents=True)
        self.cfg_home = self.base / 'config'
        self.cfg_home.mkdir()
        self.cache_home = self.base / 'cache'
        self.cache_home.mkdir()
        self.app_log = self.base / 'app.json'
        self.py_log = self.base / 'py_fallbacks.log'
        self.capture = self.base / 'capture'
        self.capture.write_text(
            f'#!{sys.executable}\n'
            'import json, os, sys\n'
            'from pathlib import Path\n'
            'log = Path(os.environ["APP_LOG"])\n'
            'log.with_suffix(".part").write_text(json.dumps(sys.argv[1:]))\n'
            'log.with_suffix(".part").replace(log)\n'
        )
        self.capture.chmod(0o755)
        self.env = os.environ | {
            'HOME': str(self.base),
            'XDG_CONFIG_HOME': str(self.cfg_home),
            'XDG_CONFIG_DIRS': str(self.base / 'empty-cfg'),
            'XDG_DATA_HOME': str(self.data_home),
            'XDG_DATA_DIRS': str(self.sys_data),
            'XDG_CACHE_HOME': str(self.cache_home),
            'XDG_CURRENT_DESKTOP': 'Hyprland',
            'DBUS_SESSION_BUS_ADDRESS': 'unix:path=/nonexistent-cybexos-test-bus',
            'APP_LOG': str(self.app_log),
            'PY_FALLBACK_LOG': str(self.py_log),
        }

    def _run_c(self, *args):
        res = subprocess.run([str(self.binary), *args], env=self.env, capture_output=True, text=True, timeout=20)
        self.assertEqual(res.returncode, 0, res.stderr)
        return res

    def _wait_app(self):
        deadline = time.monotonic() + 5.0
        while time.monotonic() < deadline:
            if self.app_log.exists():
                return json.loads(self.app_log.read_text())
            time.sleep(0.01)
        self.fail('App did not run')

    def _py_calls(self):
        if not self.py_log.exists():
            return []
        return [line for line in self.py_log.read_text().splitlines() if line]

    def test_status_warms_all_roles_including_chosen_terminal_and_flatpak_symlink_stat(self):
        # Simulate Flatpak-exported browser in system XDG_DATA_DIRS behind a symlink.
        fp_real_dir = self.base / 'flatpak_app'
        fp_real_dir.mkdir()
        fp_target = fp_real_dir / 'chromium.desktop'
        fp_target.write_text(
            '[Desktop Entry]\nType=Application\nName=Chromium\n'
            f'Exec={self.capture} --browser %U\n'
            'MimeType=x-scheme-handler/http;x-scheme-handler/https;text/html;\n'
            'Actions=new-private-window;\n\n'
            '[Desktop Action new-private-window]\nName=Incognito\n'
            f'Exec={self.capture} --incognito\n'
        )
        (self.sys_data / 'applications' / 'chromium-browser.desktop').symlink_to(fp_target)
        (self.data_home / 'applications' / 'folio.desktop').write_text(
            '[Desktop Entry]\nType=Application\nName=Folio\n'
            f'Exec={self.capture} --files %U\n'
            'MimeType=inode/directory;\nCategories=System;FileManager;\n'
        )
        (self.data_home / 'applications' / 'alacritty.desktop').write_text(
            '[Desktop Entry]\nType=Application\nName=Alacritty\n'
            f'Exec={self.capture} --alacritty\n'
            'Categories=System;TerminalEmulator;\nX-TerminalArgExec=-e\n'
        )
        (self.data_home / 'applications' / '1password.desktop').write_text(
            '[Desktop Entry]\nType=Application\nName=1Password\n'
            f'Exec={self.capture} --1pw %U\n'
        )
        subprocess.run(['update-desktop-database', str(self.sys_data / 'applications')], check=True, env=self.env)
        subprocess.run(['update-desktop-database', str(self.data_home / 'applications')], check=True, env=self.env)

        # User explicitly chooses every role (including terminal!).
        self._run_c('set', 'browser', 'chromium-browser.desktop')
        self._run_c('set', 'files', 'folio.desktop')
        self._run_c('set', 'terminal', 'alacritty.desktop')
        self._run_c('set', 'password', '1password.desktop')

        # Clear cache so cold status runs Python and warms the v4 fast cache for ALL roles.
        (self.cache_home / 'cybexos' / 'apps-fast-v1').unlink(missing_ok=True)
        (self.cache_home / 'cybexos' / 'apps-cache-v2.json').unlink(missing_ok=True)
        self.py_log.unlink(missing_ok=True)
        self._run_c('status')
        self.assertEqual(self._py_calls(), ['status'])

        # Every single hotkey now runs via pure C fast-path with ZERO Python invocations!
        self.py_log.unlink(missing_ok=True)
        for cmd, expected in (
            (('terminal',), ['--alacritty']),
            (('terminal', '--'), ['--alacritty']),
            (('terminal', '--', 'printf', '$(touch nope)', '', 'a b'), ['--alacritty', '-e', 'printf', '$(touch nope)', '', 'a b']),
            (('browser', 'https://example.org/a?b=1&c=2#d'), ['--browser', 'https://example.org/a?b=1&c=2#d']),
            (('files', str(self.base / 'a b;ç')), ['--files', str(self.base / 'a b;ç')]),
            (('browser',), ['--browser']),
            (('browser', '--private'), ['--incognito']),
            (('files',), ['--files']),
            (('password',), ['--1pw']),
            (('webapp', 'https://app.slack.com/'), ['--browser', '--app=https://app.slack.com/']),
        ):
            self.app_log.unlink(missing_ok=True)
            if len(cmd) > 1 and cmd[0] in ('files', 'browser', 'terminal'):
                subprocess.run([self.py_wrapper, *cmd], env=self.env, check=True, timeout=10)
                self.assertEqual(self._wait_app(), expected, cmd)
                self.app_log.unlink()
            self._run_c(*cmd)
            self.assertEqual(self._wait_app(), expected, cmd)
        self.assertEqual(self._py_calls(), [], 'all roles must hit the C fast-path without invoking Python')

        # Non-ASCII addresses retain Python's URI handling.
        self.py_log.unlink(missing_ok=True)
        self.app_log.unlink(missing_ok=True)
        self._run_c('browser', 'https://example.org/ü')
        self.assertEqual(self._py_calls(), ['browser https://example.org/ü'])
        self.assertEqual(self._wait_app(), ['--browser', 'https://example.org/ü'])
        self.py_log.unlink(missing_ok=True)

        # Updating the Flatpak target behind the symlink WITHOUT modifying sys_data/applications dir
        # must invalidate BOTH C's per-role STAT and Python's apps-cache-v2.json so Python
        # rebuilds both caches and the NEXT launch hits C with the updated Exec.
        fp_target.write_text(
            '[Desktop Entry]\nType=Application\nName=Chromium\n'
            f'Exec={self.capture} --browser-v2 %U\n'
            'MimeType=x-scheme-handler/http;x-scheme-handler/https;text/html;\n'
        )
        self.app_log.unlink(missing_ok=True)
        self._run_c('browser', 'https://example.org/')
        self.assertEqual(self._wait_app(), ['--browser-v2', 'https://example.org/'])
        self.assertEqual(self._py_calls(), ['browser https://example.org/'], 'symlink target update must invalidate C cache')

        # Second call must now hit C fast path (no split-brain leaving apps-fast-v1 stale).
        self.app_log.unlink(missing_ok=True)
        self.py_log.unlink(missing_ok=True)
        self._run_c('browser')
        self.assertEqual(self._wait_app(), ['--browser-v2'])
        self.assertEqual(self._py_calls(), [], 'Python must refresh apps-fast-v1 after role_file_sigs mismatch')

    def test_malformed_mimeapps_does_not_block_launching_apps(self):
        (self.data_home / 'applications' / 'good-files.desktop').write_text(
            '[Desktop Entry]\nType=Application\nName=Good Files\n'
            f'Exec={self.capture} --files-ok\n'
            'MimeType=inode/directory;\nCategories=System;FileManager;\n'
        )
        subprocess.run(['update-desktop-database', str(self.data_home / 'applications')], check=True, env=self.env)
        # Corrupt user mimeapps.list causes configparser.Error inside declared_choices_map();
        # cache warming must swallow it so the app still launches.
        (self.cfg_home / 'mimeapps.list').write_text('not-a-valid-ini-section\n[[broken')
        self.app_log.unlink(missing_ok=True)
        self._run_c('files')
        self.assertEqual(self._wait_app(), ['--files-ok'])

    def test_complex_desktop_entries_are_never_cached_for_direct_exec(self):
        for idx, (extra, exec_line) in enumerate((
            ('DBusActivatable=true\n', f'{self.capture} --dbus %U'),
            ('Terminal=true\n', f'{self.capture} --term %U'),
            (f'Path={self.base}\n', f'{self.capture} --path %U'),
            ('', f'{self.capture} --icon %i'),
            ('', f'{self.capture} --url=%u'),
        )):
            fname = f'complex-{idx}.desktop'
            (self.data_home / 'applications' / fname).write_text(
                f'[Desktop Entry]\nType=Application\nName=Complex {idx}\n'
                f'Exec={exec_line}\n'
                'MimeType=inode/directory;\nCategories=System;FileManager;\n'
                + extra
            )
            subprocess.run(['update-desktop-database', str(self.data_home / 'applications')], check=True, env=self.env)
            self._run_c('set', 'files', fname)
            self._run_c('status')
            fast_raw = (self.cache_home / 'cybexos' / 'apps-fast-v1').read_bytes()
            self.assertNotIn(b'FILES_ARGC\t', fast_raw, f'must not cache {fname}: {extra!r} / {exec_line!r}')

    def test_unavailable_saved_choice_and_pending_choice_never_emit_role_argv(self):
        (self.data_home / 'applications' / 'good-files.desktop').write_text(
            '[Desktop Entry]\nType=Application\nName=Good Files\n'
            f'Exec={self.capture} --good\n'
            'MimeType=inode/directory;\nCategories=System;FileManager;\n'
        )
        (self.data_home / 'applications' / 'removed-files.desktop').write_text(
            '[Desktop Entry]\nType=Application\nName=Removed Files\n'
            f'Exec={self.capture} --removed\n'
            'MimeType=inode/directory;\nCategories=System;FileManager;\n'
        )
        subprocess.run(['update-desktop-database', str(self.data_home / 'applications')], check=True, env=self.env)
        self._run_c('set', 'files', 'removed-files.desktop')
        (self.data_home / 'applications' / 'removed-files.desktop').unlink()
        self._run_c('status')
        fast_raw = (self.cache_home / 'cybexos' / 'apps-fast-v1').read_bytes()
        self.assertNotIn(b'FILES_ARGC\t', fast_raw, 'warn_fallback role must stay in Python')

        # Pending choice for a role also skips emitting that role's fast argv.
        self._run_c('set', 'files', 'good-files.desktop')
        self._run_c('set', 'files', 'pending-files.desktop', '--when-installed')
        self._run_c('files')
        fast_raw = (self.cache_home / 'cybexos' / 'apps-fast-v1').read_bytes()
        self.assertNotIn(b'FILES_ARGC\t', fast_raw, 'pending role must stay in Python')

        # Non-Chromium browser emits BROWSER_ARGC but never WEBAPP_PREFIX_ARGC.
        (self.data_home / 'applications' / 'firefox.desktop').write_text(
            '[Desktop Entry]\nType=Application\nName=Firefox\n'
            f'Exec={self.capture} --firefox %U\n'
            'MimeType=x-scheme-handler/http;x-scheme-handler/https;text/html;\n'
        )
        subprocess.run(['update-desktop-database', str(self.data_home / 'applications')], check=True, env=self.env)
        self._run_c('cancel', 'files')
        self._run_c('set', 'browser', 'firefox.desktop')
        self._run_c('status')
        fast_raw = (self.cache_home / 'cybexos' / 'apps-fast-v1').read_bytes()
        self.assertIn(b'BROWSER_ARGC\t', fast_raw)
        self.assertNotIn(b'WEBAPP_PREFIX_ARGC\t', fast_raw, 'non-Chromium browser must not emit WEBAPP_PREFIX_ARGC')

    def test_webapp_cli_fast_path_and_refresh_fallback(self):
        # Put a stub cybexos-apps on PATH to capture exact argv passed by cybexos-webapp CLI.
        bin_dir = self.base / 'bin'
        bin_dir.mkdir()
        webapp_log = self.base / 'webapp_called.json'
        stub_apps = bin_dir / 'cybexos-apps'
        stub_apps.write_text(
            f'#!{sys.executable}\n'
            'import json, os, sys\n'
            'from pathlib import Path\n'
            'log = Path(os.environ["WEBAPP_LOG"])\n'
            'log.with_suffix(".part").write_text(json.dumps(sys.argv[1:]))\n'
            'log.with_suffix(".part").replace(log)\n'
        )
        stub_apps.chmod(0o755)
        wdir = self.data_home / 'cybexos' / 'webapps' / 'slack'
        wdir.mkdir(parents=True)
        (self.data_home / 'applications' / 'cybexos-webapp-slack.desktop').write_text(
            '[Desktop Entry]\nType=Application\nName=Slack\nExec=cybexos-webapp launch slack\n'
        )
        (wdir / 'app.json').write_text(json.dumps({
            'version': 1, 'id': 'slack', 'name': 'Slack',
            'url': 'https://app.slack.com', 'iconSource': 'favicon', 'iconAttempt': int(time.time()),
        }))
        wenv = self.env | {'PATH': f'{bin_dir}:{self.env["PATH"]}', 'WEBAPP_LOG': str(webapp_log)}
        res = subprocess.run([sys.executable, '-I', str(WEBAPP_PY), 'launch', 'slack'],
                             env=wenv, capture_output=True, text=True, timeout=10)
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertEqual(json.loads(webapp_log.read_text()), ['webapp', 'https://app.slack.com/'])

        # IPv4 http:// address falls through cleanly to full validate_url() and still launches.
        webapp_log.unlink()
        (wdir / 'app.json').write_text(json.dumps({
            'version': 1, 'id': 'slack', 'name': 'Local',
            'url': 'http://192.168.1.20:8123/lovelace', 'iconSource': 'monogram', 'iconAttempt': 0,
        }))
        res2 = subprocess.run([sys.executable, '-I', str(WEBAPP_PY), 'launch', 'slack'],
                              env=wenv, capture_output=True, text=True, timeout=10)
        self.assertEqual(res2.returncode, 0, res2.stderr)
        deadline = time.monotonic() + 3.0
        while not webapp_log.exists() and time.monotonic() < deadline:
            time.sleep(0.01)
        self.assertEqual(json.loads(webapp_log.read_text()), ['webapp', 'http://192.168.1.20:8123/lovelace'])

        # Invalid URLs (javascript:, double trailing dot) fail cleanly via validate_url.
        for bad_url in ('javascript:alert(1)', 'https://example.com..'):
            webapp_log.unlink(missing_ok=True)
            (wdir / 'app.json').write_text(json.dumps({
                'version': 1, 'id': 'slack', 'name': 'Bad',
                'url': bad_url, 'iconSource': 'favicon', 'iconAttempt': int(time.time()),
            }))
            res3 = subprocess.run([sys.executable, '-I', str(WEBAPP_PY), 'launch', 'slack'],
                                  env=wenv, capture_output=True, text=True, timeout=10)
            self.assertEqual(res3.returncode, 1, bad_url)
            self.assertFalse(webapp_log.exists(), bad_url)

        # Trailing empty '?' falls back to validate_url() which strips it cleanly.
        webapp_log.unlink(missing_ok=True)
        (wdir / 'app.json').write_text(json.dumps({
            'version': 1, 'id': 'slack', 'name': 'Query',
            'url': 'https://example.com/a?', 'iconSource': 'favicon', 'iconAttempt': int(time.time()),
        }))
        res4 = subprocess.run([sys.executable, '-I', str(WEBAPP_PY), 'launch', 'slack'],
                              env=wenv, capture_output=True, text=True, timeout=10)
        self.assertEqual(res4.returncode, 0, res4.stderr)
        deadline = time.monotonic() + 3.0
        while not webapp_log.exists() and time.monotonic() < deadline:
            time.sleep(0.01)
        self.assertEqual(json.loads(webapp_log.read_text()), ['webapp', 'https://example.com/a'])


if __name__ == '__main__':
    unittest.main()
