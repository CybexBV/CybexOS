"""Recorded failure signatures from the snapshot check in #22."""
import contextlib
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'release'))
import maintenance
from maintenance import Evidence, checked_build
import vendor_review as review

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

    def test_driver_report_links_the_change_that_added_this_kernel(self):
        evidence = Evidence()
        evidence.observe("nvidia-kernel-modules> drm.c:2: error: implicit declaration of drm_atomic_helper_plane_reset")
        evidence.observe(failed('nvidia-kernel-modules-580.196.07-7.4'))
        previous, candidate, change = 'a' * 40, 'b' * 40, 'c' * 40
        old = {'7.3': {'version': '7.3.10'}}
        commits = [{'sha': change}]
        diff = {'sha': change, 'files': [{'filename': maintenance.KERNELS, 'patch': '+        "version": "7.4",'}]}
        with patch.object(maintenance, 'public_json', side_effect=[old, commits, diff]) as get:
            self.assertIn('NixOS/nixpkgs/commit/' + change, str(evidence.report(previous, candidate)))
            self.assertIn(previous, get.call_args_list[0].args[0])
            self.assertIn(candidate, get.call_args_list[1].args[0])
        diff['files'][0]['patch'] = '-        "version": "7.4",'
        with patch.object(maintenance, 'public_json', side_effect=[old, commits, diff]):
            self.assertNotIn('/commit/', str(evidence.report(previous, candidate)))
        with patch.object(maintenance, 'public_json', return_value={'7.4': {'version': '7.4'}}) as get:
            self.assertNotIn('/commit/', str(evidence.report(previous, candidate)))
            self.assertEqual(get.call_count, 1)
        with patch.object(maintenance, 'public_json', side_effect=TimeoutError):
            self.assertEqual(evidence.report(previous, candidate), evidence.report())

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


# Keep the layout that triggered the repair even after the proposed patch lands.
MONOLITH = """substituteInPlace tests/folio_tests.cpp --replace-fail old new
substituteInPlace tests/folio_tests.cpp --replace-quiet /bin/cp /new/cp
substituteInPlace tests/folio_tests.cpp --replace-fail slow faster
# Run the suite directly: ctest hides its output.
./folio_tests
"""


class VendorReview(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.tree = self.root / 'upstream'
        (self.tree / 'tests').mkdir(parents=True)
        (self.tree / 'CMakeLists.txt').write_text('\n'.join(
            f'folio_add_test(NAME test_{name} SOURCES tests/test_{name}.cpp)' for name in review.SUITES))
        for name, body in (
            ('media', '/bin/cp /bin/true /bin/false'),
            ('plugins', r'{{"localsend", "#!/bin/sh\n"}} QStringList({"localsend", "--headless", "send"})'),
            ('fileops', 'i < 20000; ++i)\n            write(big.filePath'),
        ):
            (self.tree / f'tests/test_{name}.cpp').write_text(body)
        self.repo = self.root / 'checkout'
        (self.repo / 'nix/packages').mkdir(parents=True)
        self.destination = self.root / 'review'
        self.sha = 'b' * 40
        self.digest = 'sha256-' + 'A' * 43 + '='

    def fake_fetch(self, *args, **kwargs):
        if args[:2] == ('git', 'ls-remote'):
            return self.sha + '\t' + args[-1]
        if args[0] == 'nix':
            self.assertTrue(args[-1].endswith(self.sha))
            self.assertEqual('--unpack' in args, '/folio/' in args[-1])
            return json.dumps({'storePath': str(self.tree), 'hash': self.digest})
        return subprocess.check_output(args, text=True).removesuffix('\n')

    def test_split_suites_and_immutable_pin_make_an_applicable_patch_only_after_checks(self):
        for name in review.APPS:
            path = Path(f'nix/packages/{name}.nix')
            original = (ROOT / path).read_text()
            destination = self.destination / name
            destination.parent.mkdir(exist_ok=True)
            with contextlib.chdir(self.repo), patch.object(review, 'output', self.fake_fetch), \
                    patch.object(review, 'folio_split', return_value='https://github.com/omacom/folio/commit/' + self.sha), \
                    contextlib.redirect_stdout(io.StringIO()):
                path.write_text(original)
                subprocess.run(['git', 'init', '-q'], check=True)
                subprocess.run(['git', 'add', '.'], check=True)
                subprocess.run(['git', '-c', 'user.name=Test', '-c', 'user.email=test@example.invalid',
                                'commit', '-qm', 'Fixture'], check=True)
                with patch.object(review, 'verify', side_effect=subprocess.CalledProcessError(1, 'driver')):
                    with self.assertRaises(subprocess.CalledProcessError):
                        review.review(name, '1.2.3', self.root, destination)
                self.assertEqual(path.read_text(), original)
                self.assertFalse(destination.exists())
                with patch.object(review, 'verify') as verify:
                    review.review(name, '1.2.3', self.root, destination)
                    verify.assert_called_once_with(name, self.root)
                self.assertEqual(path.read_text(), original)
                subprocess.run(['git', 'apply', str(destination / f'{name}.patch')], check=True)
                updated = path.read_text()
                self.assertIn(self.sha, updated)
                self.assertIn(self.digest, updated)
                if name == 'folio':
                    self.assertIn('omacom/folio/commit/' + self.sha, (destination / 'review.md').read_text())
                    self.assertIn('ctest --output-on-failure --no-tests=error', updated)
                    self.assertIn('install -Dm755 -t "$TMPDIR/commands" ${coreutils}/bin/{env,true}', updated)
                    self.assertIn('export PATH="$TMPDIR/commands:$PATH"', updated)
                    self.assertNotIn('src/plugins.cpp', updated)
                    self.assertNotIn('tests/folio_tests.cpp', updated)
                    self.assertEqual(original.count('--replace-fail'), updated.count('--replace-fail'))
                path.write_text(original)

    def test_only_link_the_commit_that_replaced_the_monolith_with_all_the_test_files(self):
        files = [{'filename': 'tests/folio_tests.cpp', 'status': 'removed'}]
        files.extend({'filename': f'tests/test_{name}.cpp', 'status': 'added'} for name in review.SUITES)
        responses = [[{'sha': self.sha}], {'sha': self.sha, 'files': files}]
        with patch.object(maintenance, 'public_json', side_effect=responses):
            self.assertEqual(review.folio_split('a' * 40), 'https://github.com/omacom/folio/commit/' + self.sha)
        files.pop()
        with patch.object(maintenance, 'public_json', side_effect=responses):
            self.assertIsNone(review.folio_split('a' * 40))

    def test_unrecognised_layout_missing_patch_target_and_unsafe_version_stop_review(self):
        recipe = MONOLITH
        adapted, notes = review.adapt_folio(recipe, self.tree)
        self.assertEqual(len(notes), 4)
        self.assertEqual(sum('Matched the patch' in note for note in notes), 3)
        self.assertIn('private copies', notes[-1])
        self.assertIn('tests/test_fileops.cpp', adapted)
        with self.assertRaises(ValueError):
            review.prepare('folio', '1.2.3";', recipe)
        (self.tree / 'tests/test_plugins.cpp').write_text('upstream removed LocalSend')
        with self.assertRaisesRegex(ValueError, 'patch target'):
            review.adapt_folio(recipe, self.tree)
        (self.tree / 'CMakeLists.txt').write_text('')
        with self.assertRaisesRegex(ValueError, 'layout'):
            review.adapt_folio(recipe, self.tree)
