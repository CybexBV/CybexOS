"""release/nixpkgs-snapshot: what a test run adds to the list machines read. No network, no Nix."""
import argparse
import importlib.machinery
import importlib.util
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import test_lifecycle as lifecycle
from test_snapshots import NOW, entry, record, rev, stamp
from cybexos import snapshots, trust
from cybexos.common import Failure

ROOT = Path(__file__).resolve().parents[2]
loader = importlib.machinery.SourceFileLoader('nixpkgs_snapshot', str(ROOT / 'release/nixpkgs-snapshot'))
tool = importlib.util.module_from_spec(importlib.util.spec_from_loader('nixpkgs_snapshot', loader))
loader.exec_module(tool)


def result(version, *failed, number=2, without=()):
    return {'version': version, 'rev': rev(number), 'failed': list(failed), 'without': list(without)}


class Merging(unittest.TestCase):
    def setUp(self):
        self.old = record(entry(1, NOW - 100), serial=7)
        found = entry(2, NOW)
        self.candidate = {name: found[name] for name in ('rev', 'narHash', 'lastModified', 'ref', 'release')}

    def merge(self, *results, old=None):
        return tool.merge(old or self.old, self.candidate, list(results), stamp(NOW))

    def test_comparison_starts_at_the_release_before_replacing_its_lock(self):
        with tempfile.TemporaryDirectory() as work, patch.object(tool.subprocess, 'run'):
            path = Path(work) / 'flake.lock'
            path.write_bytes((ROOT / 'flake.lock').read_bytes())
            expected = tool.inputs.pin(json.loads(path.read_text()))['rev']
            before = tool.source(Path(work), 'HEAD', self.candidate)
            self.assertEqual(before, expected)
            self.assertNotEqual(before, self.candidate['rev'])
            self.assertEqual(tool.inputs.pin(json.loads(path.read_text()))['rev'], self.candidate['rev'])

    def test_only_releases_that_passed_are_listed(self):
        new = self.merge(result('1.1.0'), result('1.0.9', 'Start the desktop'), result('main'))
        self.assertEqual(new['serial'], 8)
        self.assertEqual([(item['rev'], item['releases']) for item in new['snapshots']],
                         [(rev(2), ['1.1.0']), (rev(1), ['1.1.0'])])

    def test_nothing_that_passed_changes_nothing(self):
        self.assertIsNone(self.merge(result('1.1.0', 'Evaluate system'), result('main')))
        self.assertIsNone(self.merge(result('1.1.0', number=3)), 'a result of other packages')

    def test_a_later_release_joins_and_keeps_the_first_test_date(self):
        first = self.merge(result('1.0.9', without=['nvidia']))
        first['snapshots'][0]['testedAt'] = stamp(NOW - 50)
        again = self.merge(result('1.1.0'), old=first)['snapshots'][0]
        self.assertEqual((again['releases'], again['testedAt'], again['without']), (['1.0.9', '1.1.0'], stamp(NOW - 50), ['nvidia']))

    def test_a_withdrawn_snapshot_never_comes_back(self):
        self.assertIsNone(self.merge(result('1.1.0'), old=record(entry(2, NOW, yanked='Broken'))))

    def test_the_list_stays_short(self):
        old = record(*(entry(number, NOW - 1000 + number) for number in range(10, 10 + tool.KEEP)))
        new = self.merge(result('1.1.0'), old=old)['snapshots']
        self.assertEqual((len(new), new[0]['rev']), (tool.KEEP, rev(2)))
        self.assertNotIn(rev(10), [item['rev'] for item in new], 'the oldest leaves')


class Publishing(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.base = Path(temp.name)
        self.key, public = lifecycle.make_ed25519_keypair(self.base)
        self.options = argparse.Namespace(key=self.key, credentials=None)
        bucket = self.bucket = {}

        class Client:
            def __init__(self, config):
                pass

            def read_channel(self, name):
                return bucket.get(name, (None, None))

            def put_object(self, name, data, *, condition, **options):
                current = bucket.get(name, (None, None))[1]
                if condition != ({'if-match': current} if current else {'if-none-match': '*'}):
                    raise Failure('precondition failed')
                bucket[name] = (data, f'"{len(bucket)}-{hash(data)}"')
        for patched in (patch.object(tool, 'R2Client', Client), patch.object(tool, 'load_r2_config', lambda **options: {}),
                        patch.dict(trust.SNAPSHOT_KEYS, {trust.SNAPSHOT_KEY_ID: public})):
            patched.start()
            self.addCleanup(patched.stop)

    def listed(self):
        return snapshots.verify(self.bucket[tool.OBJECT][0], now=0)

    def publish(self, number):
        found = entry(number, NOW + number)
        candidate = self.base / 'candidate.json'
        candidate.write_text(json.dumps({name: found[name] for name in ('rev', 'narHash', 'lastModified', 'ref', 'release')}))
        (self.base / 'result.json').write_text(json.dumps(result('1.1.0', number=number)))
        tool.publish(argparse.Namespace(candidate=candidate, results=[self.base / 'result.json'], **vars(self.options)))

    def test_the_first_list_the_next_and_a_withdrawal(self):
        self.publish(1)
        self.publish(2)
        self.assertEqual([item['rev'] for item in self.listed()['snapshots']], [rev(2), rev(1)])
        tool.yank(argparse.Namespace(revision=rev(2)[:12], reason='Sound stops after suspend', **vars(self.options)))
        self.assertEqual(self.listed()['serial'], 3)
        self.assertEqual([item.get('yanked') for item in self.listed()['snapshots']], ['Sound stops after suspend', None])
        before = self.listed()
        tool.publish(argparse.Namespace(candidate=None, results=[], **vars(self.options)))
        self.assertEqual((self.listed()['serial'], self.listed()['snapshots']), (4, before['snapshots']), 'renewed as it was')
        for wrong in ('02', rev(9)):
            with self.subTest(wrong=wrong), self.assertRaises(Failure):
                tool.yank(argparse.Namespace(revision=wrong, reason='x', **vars(self.options)))

    def test_a_key_the_updater_does_not_know_publishes_nothing(self):
        other = self.base / 'other'
        other.mkdir()
        self.options.key = lifecycle.make_ed25519_keypair(other)[0]
        with self.assertRaisesRegex(Failure, 'signature is invalid'):
            self.publish(1)
        self.assertEqual(self.bucket, {})

    def test_the_next_release_pins_the_newest_that_works_everywhere(self):
        lock = self.base / 'flake.lock'
        value = lifecycle.release_lock(entry(1, NOW))
        lock.write_text(json.dumps(value))
        found = record(entry(2, NOW + 2), entry(3, NOW + 3, without=['nvidia']), entry(4, NOW + 4, yanked='Broken'),
                       entry(5, NOW + 5, ref='nixos-27.05'), entry(6, NOW + 6, needs='something new'))
        def refuse(item):
            raise Failure('NixOS did not publish this')
        with patch.object(tool, 'ROOT', self.base), patch.object(tool, 'listed', lambda: found):
            with patch.object(tool, 'confirmed', refuse), self.assertRaises(Failure):
                tool.pin(None)
            self.assertEqual(json.loads(lock.read_text()), value, 'an unconfirmed revision never reaches a release')
            with patch.object(tool, 'confirmed', lambda item: item):
                tool.pin(None)
        self.assertEqual(json.loads(lock.read_text())['nodes']['nixpkgs']['locked']['rev'], rev(2))


if __name__ == '__main__':
    unittest.main()
