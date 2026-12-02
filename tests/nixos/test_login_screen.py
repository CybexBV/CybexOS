"""The login screen's theme (desktop/sddm) against what SDDM and the system give it.

`checks.x86_64-linux.login-screen` loads it in SDDM's own greeter and
nix/tests/parity.nix checks that the system chooses it; these are the cheap
checks every change runs.
"""
import configparser
import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
THEME = ROOT / 'desktop/sddm'
MAIN = (THEME / 'Main.qml').read_text()


def dutch_map():
    block = re.search(r'readonly property var dutch: \(\{(.*?)\}\)', MAIN, re.S).group(1)
    return dict(re.findall(r'"((?:[^"\\]|\\.)*)": "((?:[^"\\]|\\.)*)"', block))


class LoginScreenThemeTest(unittest.TestCase):
    def test_metadata_asks_for_the_qt6_greeter(self):
        # SDDM starts sddm-greeter-qt6 only for QtVersion=6; Nixpkgs' SDDM has no Qt 5 greeter.
        metadata = configparser.ConfigParser(interpolation=None)
        metadata.optionxform = str
        metadata.read(THEME / 'metadata.desktop')
        theme = metadata['SddmGreeterTheme']
        self.assertEqual(theme['QtVersion'], '6')
        self.assertEqual(theme['MainScript'], 'Main.qml')
        self.assertTrue((THEME / theme['ConfigFile']).is_file())

    def test_logins_start_the_cybex_os_session(self):
        config = configparser.ConfigParser(interpolation=None)
        config.read(THEME / 'theme.conf')
        session = config['General']['session']
        self.assertIn(f'share/wayland-sessions/{session}', (ROOT / 'nix/modules/desktop.nix').read_text())
        self.assertIn('model.file === root.sessionFile', MAIN)

    def test_every_text_has_its_dutch_and_matches_the_shell(self):
        dutch = dutch_map()
        shown = set(re.findall(r'root\.tr\("((?:[^"\\]|\\.)*)"\)', MAIN))
        self.assertTrue(shown)
        self.assertEqual(shown, set(dutch), 'every tr() text has a Dutch entry, and every entry is used')
        # The same words as the shell where it says the same thing.
        shell = (ROOT / 'desktop/quickshell/Common/i18n/nl.js').read_text()
        catalog = dict(re.findall(r'^\s*"((?:[^"\\]|\\.)*)": "((?:[^"\\]|\\.)*)",?$', shell, re.M))
        for english, translation in dutch.items():
            if english in catalog:
                with self.subTest(text=english):
                    self.assertEqual(translation, catalog[english])

    def test_it_imports_only_what_the_greeter_has(self):
        # qtdeclarative comes with the greeter; the SVG wordmark needs qtsvg,
        # which the package hands the greeter (nix/packages/sddm-theme.nix).
        imports = re.findall(r'^import (\S+)', MAIN, re.M)
        self.assertEqual(imports, ['QtQuick', 'QtQuick.Shapes'])
        self.assertIn('source: "logo.svg"', MAIN)
        package = (ROOT / 'nix/packages/sddm-theme.nix').read_text()
        self.assertIn('kdePackages.qtsvg', package)
        self.assertIn('assets/brand/logo/svg/cybexos-logo-on-dark.svg "$theme/logo.svg"', package)
        self.assertNotIn('mockState', MAIN + (THEME / 'theme.conf').read_text())

    def test_the_preview_sets_only_what_the_theme_declares(self):
        declared = set(re.findall(r'^    (?:readonly )?property \S+ (\w+)', MAIN, re.M))
        preview = (ROOT / 'nix/tests/login-screen-preview.qml').read_text()
        body = preview.split('Main {', 1)[1]
        assigned = set(re.findall(r'^    (\w+):', body, re.M)) - {'Component'}
        self.assertTrue(assigned)
        self.assertLessEqual(assigned, declared)
        self.assertIn('login-screen-preview.qml', (ROOT / 'nix/tests/login-screen.nix').read_text())

    def test_vm_test_runs_for_a_changed_theme(self):
        # splash-handoff is the only VM test that logs in through the login screen.
        steps = {step['name']: step for step in json.loads((ROOT / '.fast-test.json').read_text())['steps']}
        self.assertIn('desktop/sddm/**', steps['vm-tests']['when'])


if __name__ == '__main__':
    unittest.main()
