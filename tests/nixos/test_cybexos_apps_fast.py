"""Tests for the native C cybexos-apps cache fast-path and Python fingerprint parity."""
import importlib.machinery
import importlib.util
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
FAST_SRC = ROOT / 'desktop/bin-src/cybexos-apps-fast.c'
APPS_PY = ROOT / 'assets/scripts/cybexos-apps'


def _load_apps_module():
    loader = importlib.machinery.SourceFileLoader('cybexos_apps_mod', str(APPS_PY))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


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
        self.env = {
            'PATH': os.environ.get('PATH', '/usr/bin:/bin'),
            'HOME': str(self.home),
            'XDG_CACHE_HOME': str(self.home / 'cache'),
            'XDG_CURRENT_DESKTOP': 'Hyprland',
            'LANG': 'en_US.UTF-8',
        }

    def _valid_cache_bytes(self, *, has_pending=0, has_term_choice=0, extra_meta=(), extra_body=()):
        st = self.watched.stat()
        sec, nsec = divmod(st.st_mtime_ns, 1_000_000_000)
        status_payload = '{"ok":"status"}\n'
        defaults_payload = '{"terminal":"kitty.desktop"}\n'
        term_args = [self.echo_bin, 'FAST_TERM']
        lines = [
            'CYBEXOS_APPS_FAST_V1',
            'ENV\tXDG_CURRENT_DESKTOP\tHyprland',
            'ENV\tLANG\ten_US.UTF-8',
            f'STAT\t{st.st_ino}\t{sec}\t{nsec}\t{st.st_size}\t{self.watched}',
            f'MISS\t{self.missing}',
            f'REAL\t{os.path.realpath(self.app_dir)}\t{self.app_dir}',
            f'DCOUNT\t1\t{self.app_dir}',
            f'HAS_PENDING\t{has_pending}',
            f'HAS_TERM_CHOICE\t{has_term_choice}',
            *extra_meta,
            'END_META',
            f'STATUS\t{len(status_payload)}',
        ]
        body = '\n'.join(lines) + '\n' + status_payload
        body += f'DEFAULTS\t{len(defaults_payload)}\n' + defaults_payload
        body += f'TERM_ARGC\t{len(term_args)}\n'
        for arg in term_args:
            body += f'ARG\t{len(arg)}\n{arg}\n'
        for chunk in extra_body:
            body += chunk
        return body.encode('utf-8')

    def _run(self, *args, env_overrides=None):
        env = dict(self.env)
        if env_overrides:
            env.update(env_overrides)
        return subprocess.run([str(self.binary), *args], env=env, capture_output=True, text=True, timeout=10)

    def test_valid_cache_serves_status_defaults_and_terminal_without_fallback(self):
        self.cache_file.write_bytes(self._valid_cache_bytes())
        r_status = self._run('status')
        self.assertEqual((r_status.returncode, r_status.stdout), (0, '{"ok":"status"}\n'))
        r_defaults = self._run('effective-defaults')
        self.assertEqual((r_defaults.returncode, r_defaults.stdout), (0, '{"terminal":"kitty.desktop"}\n'))
        for args in (('terminal',), ('terminal', '--')):
            r_term = self._run(*args)
            self.assertEqual((r_term.returncode, r_term.stdout.strip()), (0, 'FAST_TERM'))
        # Unrelated actions bypass the fast path and reach Python.
        r_other = self._run('set', 'browser', 'firefox.desktop')
        self.assertEqual((r_other.returncode, r_other.stdout.strip()), (0, 'FALLBACK:set browser firefox.desktop'))

    def test_rejects_uint64_max_arg_overflow_and_duplicate_term_argc(self):
        # Regression: ARG\tUINT64_MAX previously wrapped alen + 1 to 0.
        payload = (
            b'CYBEXOS_APPS_FAST_V1\n'
            b'HAS_PENDING\t0\nHAS_TERM_CHOICE\t0\nEND_META\n'
            b'TERM_ARGC\t1\n'
            b'ARG\t18446744073709551615\n'
        )
        self.cache_file.write_bytes(payload)
        res = self._run('terminal')
        self.assertEqual(res.returncode, 0)
        self.assertEqual(res.stdout.strip(), 'FALLBACK:terminal')

        # Duplicate TERM_ARGC block must fail closed cleanly without leaking.
        self.cache_file.write_bytes(self._valid_cache_bytes(extra_body=('TERM_ARGC\t1\nARG\t2\nhi\n',)))
        res = self._run('terminal')
        self.assertEqual((res.returncode, res.stdout.strip()), (0, 'FALLBACK:terminal'))

        # INT64_MIN in STAT parses cleanly without UB and fails stat match.
        self.cache_file.write_bytes(
            self._valid_cache_bytes(extra_meta=(f'STAT\t1\t-9223372036854775808\t0\t0\t{self.watched}',))
        )
        res = self._run('status')
        self.assertEqual((res.returncode, res.stdout.strip()), (0, 'FALLBACK:status'))

    def test_invalidations_and_symlink_fall_back_cleanly(self):
        # Symlinked cache file is refused via O_NOFOLLOW.
        target = self.home / 'real-cache'
        target.write_bytes(self._valid_cache_bytes())
        self.cache_file.symlink_to(target)
        self.assertEqual(self._run('status').stdout.strip(), 'FALLBACK:status')
        self.cache_file.unlink()

        # Corrupt header.
        self.cache_file.write_bytes(b'BAD_HEADER\n')
        self.assertEqual(self._run('status').stdout.strip(), 'FALLBACK:status')

        # HAS_PENDING=1 skips fast status; HAS_TERM_CHOICE=1 skips fast terminal.
        self.cache_file.write_bytes(self._valid_cache_bytes(has_pending=1))
        self.assertEqual(self._run('status').stdout.strip(), 'FALLBACK:status')
        self.cache_file.write_bytes(self._valid_cache_bytes(has_term_choice=1))
        self.assertEqual(self._run('terminal').stdout.strip(), 'FALLBACK:terminal')

        # Valid cache invalidated by ENV (LANG), STAT, MISS, DCOUNT, REAL.
        self.cache_file.write_bytes(self._valid_cache_bytes())
        self.assertEqual(self._run('status', env_overrides={'LANG': 'nl_NL.UTF-8'}).stdout.strip(), 'FALLBACK:status')

        self.watched.write_text('{"changed":true}')
        self.assertEqual(self._run('status').stdout.strip(), 'FALLBACK:status')

        self.cache_file.write_bytes(self._valid_cache_bytes())
        self.missing.write_text('created')
        self.assertEqual(self._run('status').stdout.strip(), 'FALLBACK:status')
        self.missing.unlink()

        self.cache_file.write_bytes(self._valid_cache_bytes())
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


if __name__ == '__main__':
    unittest.main()
