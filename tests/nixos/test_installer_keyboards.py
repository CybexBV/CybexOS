"""Every keyboard the installer offers types the same password on its screen and at disk unlock.

The screen uses the XKB layout (libxkbcommon and xkeyboard-config), the unlock
prompt the console keymap (kbd). Both come from the pinned Nixpkgs through the
dev shell; Arch Linux ships the same keymaps under the same names.
"""
import ctypes
import os
from pathlib import Path
import re
import subprocess
import sys
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'lifecycle'))
from cybexos import install_features
from cybexos.install_features import LAYOUTS, NOT_LATIN, desktop_layouts, split_layout

KBD, XKB, XKBCOMMON = (os.environ.get('CYBEXOS_TEST_' + name) for name in ('KBD', 'XKB', 'XKBCOMMON'))
LEVELS = {'plain': (), 'shift': (42,), 'altgr': (100,)}
# The typing keys, without the keypad and the function keys.
KEYS = [*range(2, 14), *range(16, 28), *range(30, 42), *range(43, 54), 86, 89, 124]
# Characters kbd has nowhere, or only on another key, for these layouts: what
# is left after choosing the closest keymap of kbd's. Never letters or digits.
# US International types ' and ` with their dead key and a space on both sides.
KNOWN = {'us:intl': "'`", 'nl': '~', 'de': '~', 'at': '~', 'br': '~', 'fr': '`~', 'no': '$', 'it': '@[]{}~', 'be': '[\\{', 'ch': ']}', 'ch:fr': ']}',
         'is': '^|', 'ee': '`|', 'lv': '`', 'hu': '<', 'hr': '`~', 'cz': '#$&\'*;<>@\\^`{|}~', 'sk': '#$&\')*;<>@\\^`{|}~'}


class Names(ctypes.Structure):
    _fields_ = [(name, ctypes.c_char_p) for name in ('rules', 'model', 'layout', 'variant', 'options')]


def xkb_types(layout, variant):
    """What each key types: {(level, keycode): character or 'dead'}, or None when XKB lacks the layout."""
    library = ctypes.CDLL(XKBCOMMON)
    for name in ('xkb_context_new', 'xkb_keymap_new_from_names', 'xkb_state_new'):
        getattr(library, name).restype = ctypes.c_void_p
    context = ctypes.c_void_p(library.xkb_context_new(1))  # no default include path
    library.xkb_context_include_path_append(context, (XKB + '/share/X11/xkb').encode())
    names = Names(b'evdev', b'pc105', layout.encode(), variant.encode(), b'')
    keymap = library.xkb_keymap_new_from_names(context, ctypes.byref(names), 0)
    if not keymap:
        return None
    types = {}
    for level, held in LEVELS.items():
        state = ctypes.c_void_p(library.xkb_state_new(ctypes.c_void_p(keymap)))
        for key in held:
            library.xkb_state_update_key(state, key + 8, 1)
        for key in KEYS:
            symbol = library.xkb_state_key_get_one_sym(state, key + 8)
            character = library.xkb_keysym_to_utf32(symbol)
            types[level, key] = 'dead' if 0xfe50 <= symbol <= 0xfe93 else chr(character) if character >= 32 else ''
    return types


def console_types(keymap):
    """The same for a console keymap, from kbd's own compiler; None when kbd has no such keymap."""
    result = subprocess.run([KBD + '/bin/loadkeys', '--mktable', '--unicode', keymap], capture_output=True, text=True)
    if result.returncode:
        return None
    types = {}
    for level in LEVELS:
        table = re.search(rf'\b{level}_map\[NR_KEYS\] = {{(.*?)}}', result.stdout, re.S)
        values = [int(value, 16) for value in re.findall('0x[0-9a-f]+', table[1])] if table else []
        for key in KEYS:
            value = values[key] if key < len(values) else 0xf200
            kind, low = (value >> 8) - 0xf0, value & 0xff
            types[level, key] = (chr(value) if value < 0xf000 else chr(low) if kind in (0, 11) and low >= 32
                                 else 'dead' if kind == 4 else '')
    return types


@unittest.skipUnless(KBD and XKB and XKBCOMMON, 'needs the dev shell (CYBEXOS_TEST_KBD, _XKB and _XKBCOMMON)')
class PinnedKeyboardTests(unittest.TestCase):
    def test_every_layout_and_keymap_exists_and_types_the_same_password(self):
        for key, name, console in LAYOUTS:
            with self.subTest(keyboard=name):
                layout, variant = split_layout(key)
                self.assertIsNotNone(xkb_types(layout, variant), f'XKB has no {key}')
                # The installer types with the first of the desktop's layouts.
                screen, unlock = xkb_types(*desktop_layouts(layout, variant)[0]), console_types(console)
                self.assertIsNotNone(unlock, f'kbd has no {console}')
                wrong = set()
                for character in map(chr, range(33, 127)):
                    # Where a person finds it: without a modifier first, and on
                    # the extra key of a European keyboard last.
                    keys = sorted((spot for spot, typed in screen.items() if typed == character),
                                  key=lambda spot: (list(LEVELS).index(spot[0]), spot[1] == 86))
                    if keys and unlock[keys[0]] != character:
                        wrong.add(character)
                self.assertFalse({c for c in wrong if c.isalnum()}, 'letters and digits must be the same')
                self.assertEqual(''.join(sorted(wrong)), KNOWN.get(key, ''))


class KeyboardTableTests(unittest.TestCase):
    def test_entries_are_distinct_and_fit_the_draft(self):
        keys = [key for key, _, _ in LAYOUTS]
        self.assertEqual(len(keys), len(set(keys)))
        self.assertEqual(len({name for _, name, _ in LAYOUTS}), len(LAYOUTS))
        self.assertLessEqual({'us', 'us:intl', 'us:altgr-intl', 'be', 'ch', 'ch:fr', 'at', 'ca', 'br', 'hu', 'ro', 'sk', 'si', 'hr', 'tr',
                              'gr', 'ua', 'is', 'ie', 'ee', 'lv', 'lt:us', 'jp', 'us:dvorak', 'us:colemak'}, set(keys))
        self.assertLessEqual(max(map(len, keys)), 16)
        # SDDM's Weston, input.json and machine.json take each part as a token.
        self.assertTrue(all(re.fullmatch('[a-z]+(:[a-z-]+)?', key) for key in keys))

    def test_a_layout_without_latin_letters_comes_second(self):
        for key in NOT_LATIN:
            self.assertEqual(desktop_layouts(key), [('us', ''), (key, '')])
            self.assertEqual(next(console for name, _, console in LAYOUTS if name == key), 'us')
        self.assertEqual(install_features.input_preferences('gr'), {'v': 1, 'keyboard': {
            'layouts': [{'layout': 'us'}, {'layout': 'gr'}], 'shortcut': 'grp:alt_shift_toggle'}})
        self.assertEqual(install_features.xkb_settings('gr'), {'layout': 'us,gr', 'options': 'grp:alt_shift_toggle'})

    def test_a_variant_goes_along_and_a_plain_layout_is_as_before(self):
        self.assertEqual(split_layout('us:intl'), ('us', 'intl'))
        self.assertEqual(split_layout('nl'), ('nl', ''))
        self.assertEqual(install_features.input_preferences('us', 'intl'),
                         {'v': 1, 'keyboard': {'layouts': [{'layout': 'us', 'variant': 'intl'}]}})
        self.assertEqual(install_features.input_preferences('nl'), {'v': 1, 'keyboard': {'layouts': [{'layout': 'nl'}]}})
        self.assertEqual(install_features.xkb_settings('us', 'intl'), {'layout': 'us', 'variant': 'intl'})
        self.assertEqual(install_features.xkb_settings('nl'), {'layout': 'nl'})
        # The desktop's own reader accepts every file the installer writes.
        sys.path.insert(0, str(ROOT / 'desktop/quickshell/scripts'))
        import system_settings_input
        for key, _, _ in LAYOUTS:
            system_settings_input.validate(install_features.input_preferences(*split_layout(key)))


if __name__ == '__main__':
    unittest.main()
