"""The feature lists and catalogue rules both installer front ends share."""
import importlib.machinery
import importlib.util
import json
from pathlib import Path
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'lifecycle'))
from cybexos import install_features
from cybexos.common import Failure


def load(name, path):
    loader = importlib.machinery.SourceFileLoader(name, str(ROOT / path))
    module = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
    loader.exec_module(module)
    return module


installer = load('cybexos_installer_features_install', 'installer/cybexos-install')
daemon = load('cybexos_installer_features_daemon', 'installer/cybexos-installerd')

GOOD_APP = {'id': 'good', 'attribute': 'kdePackages.good'}
GOOD_PROFILE = {'id': 'mine', 'apps': ['good'], 'features': {'developer': True}}


class FeatureListTests(unittest.TestCase):
    def test_both_front_ends_use_the_shared_lists(self):
        for front_end in (installer, daemon):
            self.assertIs(front_end.FEATURES, install_features.FEATURES)
            self.assertIs(front_end.UNFREE_FEATURES, install_features.UNFREE_FEATURES)
        self.assertIs(daemon.SYSTEM_FEATURES, install_features.SYSTEM_FEATURES)
        # The terminal asks about proprietary applications on its own question.
        self.assertEqual([key for key, _ in installer.SYSTEM_FEATURES],
                         [key for key, _, _ in install_features.SYSTEM_FEATURES if key != 'proprietary'])

    def test_both_front_ends_use_one_keyboard_table(self):
        self.assertIs(daemon.LAYOUTS, install_features.LAYOUTS)
        # Each listed console keymap suggests a desktop layout that uses it, whose
        # name differs for most of them (sv-latin1 is XKB's se).
        for layout, _, console in install_features.LAYOUTS:
            suggested = install_features.desktop_layout(console)
            self.assertIn((suggested, console), [(key, keymap) for key, _, keymap in install_features.LAYOUTS])
        self.assertEqual(install_features.desktop_layout('sv-latin1'), 'se')
        self.assertEqual(install_features.desktop_layout('de-latin1'), 'de', 'Austrian uses it too, German comes first')
        self.assertEqual(install_features.desktop_layout('dvorak-uk'), 'dvorak-uk', 'an unlisted keymap keeps its name')

    def test_lists_name_only_plan_features(self):
        features = set(install_features.FEATURES)
        self.assertEqual(len(features), len(install_features.FEATURES))
        self.assertLessEqual({key for key, _, _ in install_features.SYSTEM_FEATURES}, features)
        self.assertLessEqual(set(install_features.UNFREE_FEATURES), features)
        # Flathub follows its module default; neither installer sets it.
        self.assertNotIn('flathub', features)

    def test_bases_are_nixos_by_default_and_arch_by_choice(self):
        self.assertEqual(install_features.BASE_KEYS, ('nixos', 'arch'))
        self.assertEqual(install_features.DEFAULT_BASE, 'nixos')
        self.assertIs(installer.BASE_KEYS, install_features.BASE_KEYS)
        self.assertIs(daemon.BASES, install_features.BASES)
        self.assertEqual(dict((key, text) for key, _, text in install_features.BASES), {
            'nixos': 'Software versions are tested together and stay consistent between releases. Choose this if you prefer fewer changes.',
            'arch': 'Get newer software and drivers sooner. Frequent changes can mean occasional issues after an update.'})
        self.assertEqual(install_features.base(None), 'nixos')
        self.assertEqual(install_features.base('arch'), 'arch')
        for value in ('Arch', 'debian', '', 1, ['arch']):
            with self.subTest(value=value), self.assertRaisesRegex(Failure, 'NixOS or Arch Linux'):
                install_features.base(value)

    def test_arch_software_is_a_list_of_distinct_stable_app_ids(self):
        self.assertEqual(install_features.app_ids(['zed', 'bruno']), ['bruno', 'zed'])
        self.assertEqual(install_features.app_ids([]), [])
        for value in (None, 'zed', ['zed', 'zed'], ['Zed'], ['../zed'], [1], ['zed'] + [f'app-{n}' for n in range(512)]):
            with self.subTest(value=value), self.assertRaisesRegex(Failure, 'up to 512 distinct apps'):
                install_features.app_ids(value)


class CatalogueTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-install-features-')
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)

    def write(self, value):
        (self.root / 'catalogue.json').write_text(value if isinstance(value, str) else json.dumps(value))

    def test_the_release_catalogue_is_well_formed(self):
        catalogue = install_features.software_catalogue(ROOT / 'desktop/software', strict=True)
        raw = json.loads((ROOT / 'desktop/software/catalogue.json').read_text())
        self.assertEqual(catalogue, raw)

    def test_a_missing_or_corrupt_catalogue_is_always_rejected(self):
        for value in (None, '{', '{"apps": [], "apps": []}', [], {'apps': []}, {'profiles': []},
                      {'apps': {}, 'profiles': []}, {'apps': [], 'profiles': None}):
            if value is not None:
                self.write(value)
            for strict in (True, False):
                with self.subTest(value=value, strict=strict), \
                        self.assertRaisesRegex(Failure, 'missing its software catalogue'):
                    install_features.software_catalogue(self.root, strict=strict)

    def test_malformed_entries_are_rejected_when_strict_and_left_out_otherwise(self):
        apps = [{'id': 'Bad Id', 'attribute': 'x'}, {'id': '../escape', 'attribute': 'x'},
                {'id': 'evil', 'attribute': 'pkgs.${x}'}, {'id': 'long', 'attribute': 'a' * 201},
                {'id': 'none', 'attribute': None}, {'attribute': 'x'}, 'app']
        profiles = [{'id': 'Bad Id'}, {'id': 'text', 'apps': 'good'}, {'id': 'nested', 'apps': [['good']]},
                    {'id': 'flags', 'features': ['developer']}, {'apps': ['good']}, 'profile']
        for app in apps:
            self.write({'apps': [GOOD_APP, app], 'profiles': [GOOD_PROFILE]})
            with self.subTest(app=app):
                self.assertEqual(install_features.software_catalogue(self.root, strict=False)['apps'], [GOOD_APP])
                with self.assertRaisesRegex(Failure, 'software catalogue'):
                    install_features.software_catalogue(self.root, strict=True)
        for profile in profiles:
            self.write({'apps': [GOOD_APP], 'profiles': [profile, GOOD_PROFILE]})
            with self.subTest(profile=profile):
                self.assertEqual(install_features.software_catalogue(self.root, strict=False)['profiles'], [GOOD_PROFILE])
                with self.assertRaisesRegex(Failure, 'software catalogue'):
                    install_features.software_catalogue(self.root, strict=True)

    def test_arch_needs_only_an_id_and_a_valid_package_name(self):
        for app in ({'id': 'zed'}, {'id': 'zed', 'arch': 'zed'}, {'id': 'gimp', 'attribute': 'gimp', 'arch': 'gimp'},
                    {'id': 'ghostty', 'arch': 'lib32-vulkan-radeon'}, {'id': 'docker', 'arch': 'docker-compose@2'}):
            with self.subTest(app=app):
                self.assertTrue(install_features.valid_app(app, base='arch'))
        for app in ({'id': 'Zed'}, {'id': 'zed', 'arch': 'Zed'}, {'id': 'zed', 'arch': '-zed'}, {'id': 'zed', 'arch': 'zed; rm'},
                    {'id': 'zed', 'arch': ''}, {'id': 'zed', 'arch': 'a' * 129}, {'id': 'zed', 'arch': ['zed']}, {'arch': 'zed'}):
            with self.subTest(app=app):
                self.assertFalse(install_features.valid_app(app, base='arch'))
        # NixOS still needs the attribute path; an Arch name alone is not enough.
        self.assertFalse(install_features.valid_app({'id': 'zed', 'arch': 'zed'}))
        self.write({'apps': [{'id': 'zed', 'arch': 'zed'}, GOOD_APP], 'profiles': [GOOD_PROFILE]})
        self.assertEqual(len(install_features.software_catalogue(self.root, base='arch')['apps']), 2)
        with self.assertRaisesRegex(Failure, 'software catalogue'):
            install_features.software_catalogue(self.root)
        self.assertEqual(install_features.software_catalogue(self.root, strict=False)['apps'], [GOOD_APP])

    def test_the_release_catalogue_is_well_formed_for_arch_too(self):
        catalogue = install_features.software_catalogue(ROOT / 'desktop/software', strict=True, base='arch')
        self.assertEqual(catalogue, json.loads((ROOT / 'desktop/software/catalogue.json').read_text()))

    def test_well_formed_entries_keep_their_fields(self):
        app = {**GOOD_APP, 'name': 'Good', 'free': False, 'downloadBytes': 5}
        # Profiles may leave out apps and features; unknown apps are references, not malformed.
        profiles = [{'id': 'empty'}, {**GOOD_PROFILE, 'apps': ['good', 'gone'], 'default': True}]
        self.write({'schema': 1, 'apps': [app], 'profiles': profiles})
        for strict in (True, False):
            self.assertEqual(install_features.software_catalogue(self.root, strict=strict),
                             {'schema': 1, 'apps': [app], 'profiles': profiles})


if __name__ == '__main__':
    unittest.main()
