"""The names the layout indicator gives the keyboard layouts."""
import importlib.util
from pathlib import Path
import sys
import unittest

SCRIPTS = Path(__file__).resolve().parents[2] / 'desktop/quickshell/scripts'
sys.path.insert(0, str(SCRIPTS))
spec = importlib.util.spec_from_file_location('keyboard_names', SCRIPTS / 'keyboard-names.py')
keyboard_names = importlib.util.module_from_spec(spec)
spec.loader.exec_module(keyboard_names)

CATALOG = [{'value': 'us', 'label': 'English (US)', 'variants': [
    {'value': '', 'label': 'Default'}, {'value': 'dvorak', 'label': 'English (Dvorak)'}]},
    {'value': 'nl', 'label': 'Dutch', 'variants': [{'value': '', 'label': 'Default'}]}]


class KeyboardNames(unittest.TestCase):
    def test_a_layout_and_a_variant_by_their_names_in_settings(self):
        self.assertEqual(keyboard_names.names(['us', 'us:dvorak', 'nl'], CATALOG),
                         {'us': 'English (US)', 'us:dvorak': 'English (Dvorak)', 'nl': 'Dutch'})

    def test_one_the_catalogue_does_not_know_keeps_the_compositors_name(self):
        self.assertEqual(keyboard_names.names(['zz', 'nl:odd'], CATALOG), {})


if __name__ == '__main__':
    unittest.main()
