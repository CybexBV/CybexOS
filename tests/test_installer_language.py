"""Every text the installer shows has a Dutch translation (installer/kiosk/lang)."""
from pathlib import Path
import runpy
import unittest

ROOT = Path(__file__).resolve().parents[1]
TEXTS = runpy.run_path(str(ROOT / 'installer/kiosk/lang/texts.py'))


class InstallerLanguageTests(unittest.TestCase):
    def test_every_text_has_a_dutch_translation_with_the_same_gaps(self):
        used, dutch = TEXTS['texts'](), TEXTS['catalogue']()
        self.assertGreater(len(used), 300, 'the source was not read')
        self.assertEqual([text for text in used if not dutch.get(text)], [])
        self.assertEqual([text for text in dutch if text.count('{}') != dutch[text].count('{}')], [])

    def test_the_catalogue_has_nothing_the_installer_no_longer_says(self):
        used, dutch = TEXTS['texts'](), TEXTS['catalogue']()
        service = ''.join((ROOT / path).read_text() for path in TEXTS['SERVICE_FILES'])
        self.assertEqual([text for text in dutch if text not in used and text not in service], [])


if __name__ == '__main__':
    unittest.main()
