"""Every text the installer shows has a Dutch translation (installer/kiosk/lang)."""
from pathlib import Path
import re
import runpy
import sys
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'lifecycle'))
from cybexos.install_features import LAYOUTS
TEXTS = runpy.run_path(str(ROOT / 'installer/kiosk/lang/texts.py'))


class InstallerLanguageTests(unittest.TestCase):
    def test_every_text_has_a_dutch_translation_with_the_same_gaps(self):
        used, dutch = TEXTS['texts'](), TEXTS['catalogue']()
        self.assertGreater(len(used), 300, 'the source was not read')
        self.assertEqual([text for text in used if not dutch.get(text)], [])
        self.assertEqual([text for text in dutch if text.count('{}') != dutch[text].count('{}')], [])

    def test_the_catalogue_has_nothing_the_installer_no_longer_says(self):
        used, dutch, service = TEXTS['texts'](), TEXTS['catalogue'](), TEXTS['service']()
        self.assertEqual([text for text in dutch if text not in used and text not in service and not TEXTS['country'](text)], [])

    def test_keyboards_and_countries_are_named_in_dutch(self):
        dutch = TEXTS['catalogue']()
        # Dvorak and Colemak are called the same in every language.
        self.assertEqual([name for _, name, _ in LAYOUTS if not dutch.get(name) and name not in ('Dvorak', 'Colemak')], [])
        self.assertEqual((dutch['country-NL'], dutch['country-DE']), ('Nederland', 'Duitsland'))

    def test_every_step_and_refusal_of_the_worker_reads_in_dutch(self):
        worker = (ROOT / 'installer/cybexos-install').read_text()
        screens = (ROOT / 'installer/kiosk/src/ui/screens.rs').read_text()
        steps = re.findall(r"""\bstep\((?:"([^"]+)"|'([^']+)')\)""", worker)
        steps = {''.join(parts) for parts in steps}
        self.assertEqual(steps, {
            'Copying prebuilt packages from the installation medium…', 'Building and downloading packages',
            'Setting up the boot loader…', 'Writing everything to the disk…',
        })
        for step in steps:
            self.assertIn(f'"{step}" => text!(', screens, 'the screen has no name for this step')
        dutch = TEXTS['catalogue']()
        # The disk's own checks, as the screen receives them (disk_guard), with the medium's minimum size.
        guard = worker[worker.index('def disk_guard('):worker.index('def software_directory')]
        refusals = [text.replace('{minimum}', '64') for text in re.findall(r"coded\('disk', f?'([^']+)'\)", guard)]
        self.assertGreater(len(refusals), 4)
        self.assertEqual([text for text in refusals if not dutch.get(text)], [])


if __name__ == '__main__':
    unittest.main()
