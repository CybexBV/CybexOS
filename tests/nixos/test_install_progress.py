"""The installer's package count: what has arrived in the new system, never a guess."""
from pathlib import Path
import sys
import tempfile
import threading
import unittest
from unittest.mock import Mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'lifecycle'))
from cybexos.install_progress import PacmanCount, StoreCount, Watch, pacman_label, store_label


def path(letter, name):
    return '/nix/store/' + letter * 32 + '-' + name


class StoreCountTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(); self.addCleanup(directory.cleanup)
        self.store = Path(directory.name) / 'nix/store'
        self.count = StoreCount(directory.name)

    def test_counts_expected_paths_that_are_complete(self):
        firefox, openssl, unit = path('a', 'firefox-161.0'), path('b', 'openssl-3.5.4-bin'), path('c', 'unit-sddm.service')
        self.count.expect([firefox, openssl])
        self.assertEqual(self.count.scan(), (0, 2, ''), 'the store does not exist yet')
        self.store.mkdir(parents=True)
        # Derivations and paths nobody announced are not packages of the count.
        (self.store / Path(path('d', 'firefox-161.0.drv')).name).touch()
        (self.store / Path(firefox).name).mkdir()
        lock = self.store / (Path(firefox).name + '.lock')
        lock.touch()
        self.assertEqual(self.count.scan(), (0, 2, 'firefox-161.0'), 'a locked path is still being written')
        lock.unlink()
        self.assertEqual(self.count.scan(), (1, 2, 'firefox-161.0'))
        self.count.expect([unit, firefox])
        (self.store / Path(openssl).name).mkdir()
        self.assertEqual(self.count.scan(), (2, 3, 'openssl-3.5.4'))
        # An interrupted download that starts over is the same path.
        self.assertEqual(self.count.scan(), (2, 3, 'openssl-3.5.4'))

    def test_labels_are_what_a_person_knows(self):
        self.assertEqual(store_label(Path(path('a', 'gtk+3-3.24.51-dev')).name), 'gtk+3-3.24.51')
        self.assertEqual(store_label('.links'), '')
        self.assertEqual(pacman_label('firefox-161.0-1-x86_64.pkg.tar.zst'), 'firefox-161.0')
        self.assertEqual(pacman_label('ca-certificates-20260101-1-any.pkg.tar.zst'), 'ca-certificates-20260101')
        self.assertEqual(pacman_label('ffmpeg-2:8.1-3'), 'ffmpeg-8.1')


class PacmanCountTests(unittest.TestCase):
    def test_a_package_counts_when_downloaded_and_again_when_installed(self):
        with tempfile.TemporaryDirectory() as directory:
            count = PacmanCount(directory, '/usr/lib/sysimage/pacman')
            cache, local = Path(directory, 'var/cache/pacman/pkg'), Path(directory, 'usr/lib/sysimage/pacman/local')
            cache.mkdir(parents=True), local.mkdir(parents=True)
            self.assertEqual(count.scan(), (0, 0, ''), 'nothing is known before pacman counts its packages')
            count.feed(b':: Synchronizing...\nPack')
            count.feed(b'ages (2) zlib-1.3.2-1  linux-6.18.2.arch1-1\n')
            fetching = cache / 'download-Ab12'
            fetching.mkdir()
            (fetching / 'linux-6.18.2.arch1-1-x86_64.pkg.tar.zst.part').touch()
            (fetching / 'a52dec-0.8.0-3-x86_64.pkg.tar.zst.sig.part').touch()
            self.assertEqual(count.scan(), (0, 4, 'linux-6.18.2.arch1'))
            (fetching / 'linux-6.18.2.arch1-1-x86_64.pkg.tar.zst.part').rename(fetching / 'linux-6.18.2.arch1-1-x86_64.pkg.tar.zst')
            (fetching / 'linux-6.18.2.arch1-1-x86_64.pkg.tar.zst.sig').touch()
            self.assertEqual(count.scan()[:2], (1, 4))
            # pacman moves the files out of its folder: none counts twice, none drops out.
            (fetching / 'linux-6.18.2.arch1-1-x86_64.pkg.tar.zst').unlink()
            self.assertEqual(count.scan()[:2], (1, 4))
            for name in ('linux-6.18.2.arch1-1', 'zlib-1.3.2-1'):
                (cache / f'{name}-x86_64.pkg.tar.zst').touch()
            (local / 'ALPM_DB_VERSION').write_text('9\n')
            (local / 'zlib-1.3.2-1').mkdir()
            self.assertEqual(count.scan()[:2], (2, 4), 'zlib is still being unpacked')
            (local / 'zlib-1.3.2-1/desc').touch()
            self.assertEqual(count.scan(), (3, 4, 'zlib-1.3.2'))
            # The same transaction again after a lost connection.
            count.feed(b'Packages (2) zlib-1.3.2-1  linux-6.18.2.arch1-1\n')
            (local / 'linux-6.18.2.arch1-1').mkdir(), (local / 'linux-6.18.2.arch1-1/desc').touch()
            self.assertEqual(count.scan(), (4, 4, 'linux-6.18.2.arch1'))


class WatchTests(unittest.TestCase):
    def test_reports_changes_that_never_go_down_or_past_the_total(self):
        count = Mock()
        count.scan.side_effect = [(0, 0, ''), (1, 3, 'a'), (1, 3, 'a'), (0, 2, 'b'), (9, 3, 'c'), (3, 5, 'd')]
        report = Mock()
        watch = Watch(count, report)
        for _ in range(6):
            watch.look()
        self.assertEqual([call.args for call in report.call_args_list],
                         [(1, 3, 'a'), (1, 3, 'b'), (3, 3, 'c'), (3, 5, 'd')])

    def test_a_failing_counter_never_reaches_the_installation(self):
        for count, report in ((Mock(scan=Mock(side_effect=OSError('gone'))), Mock()),
                              (Mock(scan=Mock(return_value=(1, 2, ''))), Mock(side_effect=RuntimeError('screen')))):
            with Watch(count, report, interval=0.01):
                pass
        stopped = threading.active_count()
        with Watch(Mock(scan=Mock(return_value=(1, 2, ''))), Mock(), interval=0.01), self.assertRaises(ValueError):
            raise ValueError('the installation')
        self.assertEqual(threading.active_count(), stopped)


if __name__ == '__main__':
    unittest.main()
