"""Recorded failure signatures from the snapshot check in #22."""
import contextlib
import io
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'release'))
from maintenance import Evidence, checked_build

FONT = 'iAWriterQuattroS-Italic.ttf'


def failed(package):
    return f"error: Cannot build '/nix/store/{'a' * 32}-{package}.drv'."


class Diagnosis(unittest.TestCase):
    def test_driver_api_change_and_not_compiler_suggestion(self):
        evidence = Evidence()
        evidence.observe("nvidia-kernel-modules> nvidia-drm-crtc.c:1930: error: implicit declaration of "
                         "function 'drm_atomic_helper_plane_reset'; did you mean 'drm_atomic_helper_page_flip'?")
        evidence.observe(failed('nvidia-kernel-modules-580.196.07-7.4'))
        text = ' '.join(evidence.report())
        self.assertIn('580.196.07-7.4', text)
        self.assertIn('drm_atomic_helper_plane_reset', text)
        self.assertFalse(evidence.transient())

    def test_only_a_corresponding_download_failure_allows_a_retry(self):
        evidence = Evidence()
        evidence.observe(f'{FONT}> curl: (22) The requested URL returned error: 503')
        evidence.observe(failed('other-package'))
        self.assertFalse(evidence.transient())
        evidence.observe('hash mismatch for https://example.invalid/untrusted')
        self.assertNotIn('untrusted', str(evidence.report()))
        self.assertIn('Content hash', str(evidence.report()))

    def test_retry_unchanged_build_once_then_respect_the_result(self):
        with tempfile.TemporaryDirectory() as work, contextlib.redirect_stdout(io.StringIO()):
            counter = Path(work) / 'attempts'
            for success in (True, False):
                counter.write_text('')
                command = [sys.executable, '-c', f"""
from pathlib import Path
counter = Path({str(counter)!r})
counter.write_text(counter.read_text() + 'x')
print("ibus> substituteStream() in derivation ibus: WARNING: '--replace' is deprecated")
print("{FONT}> curl: (22) The requested URL returned error: 503")
print("{failed(FONT)}")
raise SystemExit(0 if {success} and counter.read_text() == 'xx' else 1)
"""]
                notes = []
                if success:
                    checked_build(command, notes)
                else:
                    with self.assertRaises(subprocess.CalledProcessError):
                        checked_build(command, notes)
                self.assertIn('HTTP 503', str(notes))
                self.assertEqual(counter.read_text(), 'xx')
