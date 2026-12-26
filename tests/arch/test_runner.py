"""Regression tests for the test runner and font configuration."""
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]


class RunnerFontsAndFastTestTests(unittest.TestCase):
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
