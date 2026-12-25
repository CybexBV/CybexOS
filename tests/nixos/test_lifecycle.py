"""Source regression fixtures. These are not installation qualification."""
import copy
import re
import contextlib
import hashlib
import http.server
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile
import threading
import unittest
import urllib.error
import urllib.request
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'lifecycle'))
from cybexos.common import CommandFailure, Failure, Runner, atomic, locked, read, syncdir
from cybexos import inputs, trust
from cybexos.engine import Engine, NotPrebuilt, config_digest, configuration_paths, copy_config
from cybexos.health import (USER_UNIT, baseline, preexisting_arguments, reported, system_services,
                            user_services)

REV_OLD, REV_NEW = '1' * 40, '2' * 40
NAR_OLD, NAR_NEW = 'sha256-' + 'A' * 43 + '=', 'sha256-' + 'B' * 43 + '='
OLD_SYSTEM = '/nix/store/' + 'a' * 32 + '-nixos-system-old'
NEW_SYSTEM = '/nix/store/' + 'b' * 32 + '-nixos-system-new'


def lock():
    return {'version': 7, 'root': 'root', 'nodes': {
        'root': {'inputs': {'nixpkgs': 'nixpkgs', 'cybexos': 'cybexos', 'personal': 'personal'}},
        'nixpkgs': {'original': {'type':'github','owner':'NixOS','repo':'nixpkgs','ref':'nixos-unstable'},
                    'locked': {'type':'github','owner':'NixOS','repo':'nixpkgs','rev':REV_OLD,'narHash':NAR_OLD,
                               'lastModified':1000}},
        'cybexos': {'inputs': {'nixpkgs':['nixpkgs'], 'lanzaboote':'lanzaboote'},
                   'original':{'type':'github','owner':'CybexHQ','repo':'CybexOS','rev':REV_OLD},
                   'locked':{'type':'github','owner':'CybexHQ','repo':'CybexOS','rev':REV_OLD,'narHash':NAR_OLD}},
        'lanzaboote': {'inputs':{'nixpkgs':['nixpkgs']},'locked':{'type':'github','repo':'lanzaboote','rev':REV_OLD}},
        'personal': {'inputs':{'nixpkgs':['nixpkgs']},'locked':{'type':'github','repo':'personal','rev':REV_OLD}}
    }}


STORE_SOURCE = '/nix/store/' + 'e' * 32 + '-source'
# The Nixpkgs revision a release was checked with (its own flake.lock).
PIN_NEW = {'rev': REV_NEW, 'narHash': NAR_NEW, 'lastModified': 2000, 'ref': 'nixos-unstable'}


def release_lock(pinned=PIN_NEW):
    """A release source's own flake.lock, pinning `pinned`."""
    return {'version': 7, 'root': 'root', 'nodes': {
        'root': {'inputs': {'nixpkgs': 'nixpkgs'}},
        'nixpkgs': {'original': {'type': 'github', 'owner': 'NixOS', 'repo': 'nixpkgs', 'ref': pinned['ref']},
                    'locked': {'type': 'github', 'owner': 'NixOS', 'repo': 'nixpkgs', 'rev': pinned['rev'],
                               'narHash': pinned['narHash'], 'lastModified': pinned['lastModified']}}}}
COMPATIBILITY = {'schema': 1, 'configurationApi': 1, 'pluginApi': 1, 'minUpdater': 1,
                 'architectures': ['x86_64-linux'], 'nixos': ['unstable']}
INSTALLED = {'version': '1.0.0', 'architecture': 'x86_64-linux', 'nixos': 'unstable'}


def release():
    return {'version': '1.1.0', 'revision': REV_NEW, 'notes': 'A qualified release'}


def make_ed25519_keypair(directory):
    """Generate a throwaway Ed25519 signing keypair for unit tests."""
    priv, pub = Path(directory) / 'test-ed25519.key', Path(directory) / 'test-ed25519.pub'
    subprocess.run(['openssl', 'genpkey', '-algorithm', 'ED25519', '-out', str(priv)], check=True, capture_output=True)
    subprocess.run(['openssl', 'pkey', '-in', str(priv), '-pubout', '-out', str(pub)], check=True, capture_output=True)
    return priv, pub.read_text()


def channel_manifest(channel, entries, *, key_id='test-1', private_key=None):
    """A signed channel manifest for `entries`: list of dicts or (ver, prerelease, rev, notes) tuples."""
    releases = []
    for item in entries:
        if isinstance(item, dict):
            releases.append(item)
        else:
            ver, prerelease, rev, notes = item
            releases.append({'version': ver, 'prerelease': prerelease, 'revision': rev, 'notes': notes})
    payload = {'schema': 1, 'channel': channel, 'releases': releases}
    return trust.sign_manifest(payload, key_id, private_key)


class ConfigurationIdentityTests(unittest.TestCase):
    def test_interrupted_copy_does_not_publish_a_partial_configuration(self):
        with tempfile.TemporaryDirectory() as directory:
            source, target = Path(directory) / 'source', Path(directory) / 'copy'
            (source / 'local').mkdir(parents=True)
            (source / 'local/personal.nix').write_text('personal declaration')
            (source / 'local/service').write_text('#!/bin/sh\nexit 0\n')
            (source / 'local/service').chmod(0o755)
            original = shutil.copyfile

            def interrupted(src, dst, **kwargs):
                original(src, dst, **kwargs)
                raise OSError('interrupted configuration copy')

            with patch('cybexos.config_tree.shutil.copyfile', side_effect=interrupted):
                with self.assertRaisesRegex(shutil.Error, 'interrupted configuration copy'):
                    copy_config(source, target)
            self.assertFalse(target.exists(), 'A partial copy must never look like a retained configuration')
            self.assertEqual(set(Path(directory).iterdir()), {source}, 'Failed staging copies are removed')
            copy_config(source, target)
            self.assertEqual(config_digest(source), config_digest(target))

    def test_configuration_identity_prunes_git_before_reading_its_tree(self):
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / 'source'
            (source / 'local/.git/objects').mkdir(parents=True)
            (source / '.git/objects').mkdir(parents=True)
            (source / 'local/personal.nix').write_text('{}\n')
            (source / 'local/service').write_bytes(b'#!/bin/sh\nexit 0\n')
            (source / 'local/service').chmod(0o755)
            (source / 'empty').mkdir()
            (source / 'payload').write_bytes(b'A' * (2 * 1024 * 1024 + 7))
            scanned = []
            scandir = os.scandir
            def inspect(path):
                scanned.append(Path(path))
                if '.git' in Path(path).relative_to(source).parts:
                    self.fail('Git bookkeeping must not be traversed')
                return scandir(path)
            with patch('os.scandir', side_effect=inspect):
                self.assertEqual(config_digest(source),
                                 '676492bad4dc0de6f8bc01eaa892092a40c6891c64438e0b37e1a72d51c969ed')
            self.assertEqual(set(scanned), {source, source / 'local', source / 'empty'})
            self.assertEqual({str(p.relative_to(source)) for p in configuration_paths(source)},
                             {'local', 'local/personal.nix', 'local/service', 'empty', 'payload'})
            target = Path(directory) / 'staged'
            copy_config(source, target)
            self.assertEqual(config_digest(target), config_digest(source))
            self.assertFalse((target / '.git').exists())
            self.assertFalse((target / 'local/.git').exists())

    def test_pruned_traversal_still_rejects_links_and_special_files(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / 'source'
            source.mkdir()
            external = root / 'external'
            external.mkdir()
            link = source / 'personal'
            link.symlink_to(external, target_is_directory=True)
            for kind in ('link', 'fifo'):
                if kind == 'fifo':
                    link.unlink()
                    os.mkfifo(link)
                with self.subTest(kind=kind):
                    with self.assertRaisesRegex(Failure, 'link or special file'):
                        config_digest(source)
                    with self.assertRaisesRegex(Failure, 'link or special file'):
                        copy_config(source, root / 'staged')

    def test_growth_and_truncation_during_hashing_refuse_an_identity(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            personal = root / 'personal.nix'
            original = b'personal configuration\n' * 8
            fstat = os.fstat
            for change, updated in (('growth', original + b'more configuration\n'),
                                    ('truncation', original[:12])):
                with self.subTest(change=change):
                    personal.write_bytes(original)
                    def edit_after_size_is_observed(descriptor):
                        metadata = fstat(descriptor)
                        # Change the real open file synchronously after its
                        # size is recorded, avoiding scheduling-dependent races.
                        personal.write_bytes(updated)
                        return metadata
                    with patch('cybexos.config_tree.os.fstat', side_effect=edit_after_size_is_observed):
                        with self.assertRaisesRegex(Failure, 'configuration changed'):
                            config_digest(root)
                    self.assertEqual(personal.read_bytes(), updated)

    def test_unreadable_personal_directory_refuses_partial_identity_and_copy(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            source = root / 'source'
            personal = source / 'local'
            personal.mkdir(parents=True)
            (personal / 'module.nix').write_text('{}\n')
            failure = PermissionError(13, 'Permission denied', str(personal))
            scandir = os.scandir
            def inaccessible(path):
                if Path(path) == personal:
                    raise failure
                return scandir(path)
            with patch('os.scandir', side_effect=inaccessible):
                with self.assertRaises(PermissionError) as raised:
                    config_digest(source)
                self.assertIs(raised.exception, failure)
                with self.assertRaises(PermissionError):
                    copy_config(source, root / 'staged')
            self.assertFalse((root / 'staged').exists())


class TrustTests(unittest.TestCase):
    """Signed release discovery: Ed25519 channel manifests on download.cybex.net."""
    CHANNELS = 'https://download.cybex.net/cybexos/channels'

    @classmethod
    def setUpClass(cls):
        signer = tempfile.TemporaryDirectory()
        cls.addClassCleanup(signer.cleanup)
        cls.priv, cls.pub = make_ed25519_keypair(signer.name)
        cls.priv.chmod(0o400)

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name)
        self.keys = {'test-1': self.pub}

    def fetch(self, bodies):
        """Serves signed channel manifest bytes mapped by channel name or full URL."""
        channels = self.CHANNELS
        mapping = {}
        for key, data in bodies.items():
            url = key if key.startswith('https://') else f'{channels}/{key}.json'
            mapping[url] = data

        class Fetch:
            requests = []
            def get(inner, url, limit=None, accept='application/json', max_age=None):
                inner.requests.append((url, accept))
                if url in mapping:
                    return mapping[url]
                raise AssertionError('Unexpected request ' + url)
        return Fetch()

    def signed(self, channel, entries, *, key_id='test-1', priv=None):
        return channel_manifest(channel, entries, key_id=key_id, private_key=priv or self.priv)

    def test_newest_published_release_per_channel(self):
        stable_body = self.signed('stable', [
            ('1.1.0', False, REV_NEW, 'Notes for v1.1.0'),
            ('1.0.0', False, REV_OLD, 'Notes for v1.0.0'),
        ])
        beta_body = self.signed('beta', [
            ('1.2.0-beta.1', True, REV_OLD, 'Notes for v1.2.0-beta.1'),
            ('1.1.0', False, REV_NEW, 'Notes for v1.1.0'),
            ('1.1.0-rc.2', False, REV_OLD, 'Notes for v1.1.0-rc.2'),
            ('1.0.0', False, REV_OLD, 'Notes for v1.0.0'),
        ])
        fetch = self.fetch({'stable': stable_body, 'beta': beta_body})
        self.assertEqual(
            trust.discover(fetch, 'stable', '1.0.0', keys=self.keys),
            {'version': '1.1.0', 'revision': REV_NEW, 'notes': 'Notes for v1.1.0', 'releases': ['1.1.0']},
        )
        self.assertEqual(trust.discover(fetch, 'beta', '1.0.0', keys=self.keys)['version'], '1.2.0-beta.1')
        self.assertEqual(trust.discover(fetch, 'beta', '1.0.0', keys=self.keys)['revision'], REV_OLD)
        # Prereleases in a stable manifest are ignored defensively.
        mixed = self.signed('stable', [
            ('1.4.0', True, REV_NEW, 'Beta'),
            ('1.1.0', False, REV_OLD, 'Stable'),
        ])
        self.assertEqual(trust.discover(self.fetch({'stable': mixed}), 'stable', '1.0.0', keys=self.keys)['version'], '1.1.0')
        with self.assertRaises(Failure):
            trust.discover(fetch, 'nightly', '1.0.0', keys=self.keys)

    def test_signed_manifest_carries_source_identity_and_nixpkgs_pin(self):
        src_url = f'https://download.cybex.net/cybexos/src/{REV_NEW}.tar.gz'
        body = self.signed('stable', [{
            'version': '1.1.0',
            'revision': REV_NEW,
            'prerelease': False,
            'notes': 'Signed with source',
            'sourceUrl': src_url,
            'narHash': NAR_NEW,
            'lastModified': 2000,
            'nixpkgs': PIN_NEW,
        }])
        found = trust.discover(self.fetch({'stable': body}), 'stable', '1.0.0', keys=self.keys)
        self.assertEqual(found['sourceUrl'], src_url)
        self.assertEqual(found['narHash'], NAR_NEW)
        self.assertEqual(found['lastModified'], 2000)
        self.assertEqual(found['nixpkgs'], PIN_NEW)

    def test_signature_tampering_wrong_key_and_channel_swap_are_rejected(self):
        body = self.signed('beta', [('1.1.0', True, REV_NEW, 'Beta')])
        # Channel swap: beta manifest served at stable URL is rejected.
        with self.assertRaisesRegex(Failure, 'channel manifest'):
            trust.discover(self.fetch({'stable': body}), 'stable', '1.0.0', keys=self.keys)
        # Tampered payload byte is rejected.
        env = json.loads(body)
        env['payload'] = env['payload'].replace('1.1.0', '9.9.9')
        with self.assertRaisesRegex(Failure, 'signature is invalid'):
            trust.discover(self.fetch({'beta': json.dumps(env).encode()}), 'beta', '1.0.0', keys=self.keys)
        # Signed by an untrusted key is rejected.
        other_dir = self.base / 'other'; other_dir.mkdir()
        other_priv, _ = make_ed25519_keypair(other_dir)
        forged = self.signed('beta', [('1.1.0', True, REV_NEW, 'Forged')], priv=other_priv)
        with self.assertRaisesRegex(Failure, 'signature is invalid'):
            trust.discover(self.fetch({'beta': forged}), 'beta', '1.0.0', keys=self.keys)
        # Unknown keyId is rejected.
        unknown = self.signed('beta', [('1.1.0', True, REV_NEW, 'Unknown')], key_id='unknown-key')
        with self.assertRaisesRegex(Failure, 'unknown key'):
            trust.discover(self.fetch({'beta': unknown}), 'beta', '1.0.0', keys=self.keys)
        # Untrusted sourceUrl or mismatched sourceUrl revision is rejected.
        for bad_url in (
            f'https://evil.example/cybexos/src/{REV_NEW}.tar.gz',
            f'https://download.cybex.net/cybexos/src/{REV_OLD}.tar.gz',
        ):
            bad = self.signed('stable', [{'version': '1.1.0', 'revision': REV_NEW, 'prerelease': False,
                                          'notes': '', 'sourceUrl': bad_url}])
            with self.subTest(bad_url=bad_url), self.assertRaises(Failure):
                trust.discover(self.fetch({'stable': bad}), 'stable', '1.0.0', keys=self.keys)

    def test_one_update_brings_the_notes_of_every_skipped_release(self):
        entries = [
            ('1.0.4', True, REV_NEW, '# Cybex OS 1.0.4\n\nNewest change.\n'),
            ('1.0.3', False, REV_NEW, '# Cybex OS 1.0.3\n\nStable change.'),
            ('1.0.2', True, REV_OLD, 'Unheaded beta change.'),
            ('1.0.1', False, REV_OLD, '# Cybex OS 1.0.1\n\nInstalled already.'),
            ('1.0.0', False, REV_OLD, 'Older.'),
        ]
        fetch = self.fetch({
            'beta': self.signed('beta', entries),
            'stable': self.signed('stable', [e for e in entries if not e[1]]),
        })
        result = trust.discover(fetch, 'beta', '1.0.1', keys=self.keys)
        self.assertEqual((result['version'], result['releases']), ('1.0.4', ['1.0.4', '1.0.3', '1.0.2']))
        self.assertEqual(result['notes'], '# Cybex OS 1.0.4\n\nThis update also includes Cybex OS 1.0.2 and 1.0.3.\n\n'
                         'Newest change.\n\n## From Cybex OS 1.0.3\n\nStable change.\n\n'
                         '## From Cybex OS 1.0.2\n\nUnheaded beta change.\n')
        # Stable leaves beta releases out; a single release keeps its own notes.
        stable = trust.discover(fetch, 'stable', '1.0.1', keys=self.keys)
        self.assertEqual((stable['version'], stable['releases'], stable['notes']),
                         ('1.0.3', ['1.0.3'], '# Cybex OS 1.0.3\n\nStable change.'))
        self.assertEqual(trust.discover(fetch, 'stable', '1.0.0', keys=self.keys)['notes'].splitlines()[2],
                         'This update also includes Cybex OS 1.0.1.')
        # A promoted release carries its betas' notes for stable; beta lists those
        # betas itself, so each appears once, and an installed one not at all.
        promoted_entries = [
            ('1.0.6', True, REV_NEW, '# Cybex OS 1.0.6\n\nAfter promotion.'),
            ('1.0.5', False, REV_NEW, '# Cybex OS 1.0.5\n\nThis stable release also includes 1.0.2, 1.0.4, published on '
                                      'the beta channel since Cybex OS 1.0.3.\n\nPromoted change.\n\n'
                                      '## From Cybex OS 1.0.4\n\nNewest change.\n\n## From Cybex OS 1.0.2\n\nOld.'),
            ('1.0.4', True, REV_OLD, '# Cybex OS 1.0.4\n\nNewest change.\n'),
        ]
        promoted = self.fetch({
            'beta': self.signed('beta', promoted_entries),
            'stable': self.signed('stable', [e for e in promoted_entries if not e[1]]),
        })
        self.assertEqual(trust.discover(promoted, 'beta', '1.0.4', keys=self.keys)['notes'],
                         '# Cybex OS 1.0.6\n\nThis update also includes Cybex OS 1.0.5.\n\n'
                         'After promotion.\n\n## From Cybex OS 1.0.5\n\nPromoted change.\n')
        self.assertIn('## From Cybex OS 1.0.2', trust.discover(promoted, 'stable', '1.0.3', keys=self.keys)['notes'])
        # Nothing to install: the newest release's notes, no included releases.
        current = trust.discover(fetch, 'beta', '1.0.4', keys=self.keys)
        self.assertEqual((current['releases'], current['notes']), ([], '# Cybex OS 1.0.4\n\nNewest change.\n'))
        # The oldest sections give way when the whole would exceed the limit.
        with patch('cybexos.trust.NOTES_LIMIT', 140):
            short = trust.discover(fetch, 'beta', '1.0.1', keys=self.keys)
        self.assertIn('## From Cybex OS 1.0.3', short['notes'])
        self.assertNotIn('1.0.2\n\nUnheaded', short['notes'])
        self.assertLessEqual(len(short['notes']), 141)

    def test_nothing_published_and_unavailable_manifest(self):
        with self.assertRaises(trust.NoPublishedRelease):
            trust.discover(self.fetch({'stable': self.signed('stable', [])}), 'stable', '1.0.0', keys=self.keys)
        with self.assertRaises(trust.NoPublishedRelease):
            trust.discover(self.fetch({'stable': self.signed('stable', [('1.1.0-beta.1', True, REV_NEW, '')])}),
                           'stable', '1.0.0', keys=self.keys)
        class Missing:
            def get(self, url, limit=None, accept=None):
                raise trust.EndpointNotFound('gone')
        with self.assertRaisesRegex(Failure, 'channel is unavailable'):
            trust.discover(Missing(), 'stable', '1.0.0', keys=self.keys)
        for body in (b'{}', b'[]', b'{"schema":1,"keyId":"test-1","signature":"bad","payload":"{}"}'):
            with self.subTest(body=body), self.assertRaises(Failure):
                trust.discover(self.fetch({'stable': body}), 'stable', '1.0.0', keys=self.keys)

    def test_downgrade_and_inexact_revisions_rejected(self):
        # Never a downgrade: a machine ahead of its channel waits for its next release.
        body = self.signed('stable', [('1.0.0', False, REV_OLD, 'Old')])
        with self.assertRaisesRegex(trust.AheadOfChannel, 'next stable release after 1.1.0'):
            trust.discover(self.fetch({'stable': body}), 'stable', '1.1.0', keys=self.keys)
        self.assertEqual(trust.discover(self.fetch({'stable': body}), 'stable', '1.0.0', keys=self.keys)['version'], '1.0.0')
        for answer in ('main', 'a' * 39, 'A' * 40, ''):
            bad = self.signed('stable', [('1.1.0', False, answer, 'Bad')])
            with self.subTest(answer=answer), self.assertRaisesRegex(Failure, 'exact Git commit'):
                trust.discover(self.fetch({'stable': bad}), 'stable', '1.0.0', keys=self.keys)

    def test_only_download_cybex_net_is_contacted(self):
        for url in ('https://example.com/releases', 'http://download.cybex.net/cybexos/channels/stable.json',
                    'https://api.github.com/repos/CybexBV/CybexOS/releases',
                    'https://user:token@download.cybex.net/cybexos/channels/stable.json'):
            with self.subTest(url=url), self.assertRaises(Failure):
                trust.Fetcher(self.base / 'cache').get(url)
        redirected = Mock(); redirected.url = 'https://example.com/channels/stable.json'
        redirected.__enter__ = Mock(return_value=redirected); redirected.__exit__ = Mock(return_value=False)
        with patch('cybexos.trust.urllib.request.urlopen', return_value=redirected), \
                self.assertRaisesRegex(Failure, 'outside the trusted update endpoints'):
            trust.Fetcher(self.base / 'cache').get(self.CHANNELS + '/stable.json')

    def test_interrupted_chunked_metadata_retains_cache_and_independent_upstream_result(self):
        class Interrupted(http.server.BaseHTTPRequestHandler):
            protocol_version = 'HTTP/1.1'
            def do_GET(self):
                self.send_response(200)
                self.send_header('Transfer-Encoding', 'chunked')
                self.send_header('Connection', 'close')
                self.end_headers()
                self.wfile.write(b'10\r\nshort')
                self.wfile.flush()
                self.close_connection = True
            def log_message(self, *args):
                pass
        endpoint = self.CHANNELS + '/stable.json'
        requests = []
        real_urlopen = urllib.request.urlopen
        with http.server.ThreadingHTTPServer(('127.0.0.1', 0), Interrupted) as server:
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            def transport(request, timeout=30):
                self.assertEqual(request.full_url, endpoint)
                requests.append(request.full_url)
                response = real_urlopen('http://127.0.0.1:' + str(server.server_port), timeout=timeout)
                # Adapt only the test transport. The production endpoint
                # checks, response reader and cache publication stay intact.
                response.url = request.full_url
                return response
            try:
                fetcher = trust.Fetcher(self.base / 'cache')
                cached = fetcher.cache / hashlib.sha256(('application/json ' + endpoint).encode()).hexdigest()
                atomic(cached, b'previous complete cached metadata')
                with patch('cybexos.trust.urllib.request.urlopen', side_effect=transport):
                    with self.assertRaisesRegex(Failure, 'endpoint unreachable'):
                        fetcher.get(endpoint)
                    self.assertEqual(cached.read_bytes(), b'previous complete cached metadata')
                    working = self.base / 'configuration'; working.mkdir()
                    atomic(working / 'flake.lock', lock())
                    release_file = self.base / 'release.json'
                    atomic(release_file, {'version': '1.0.0', 'architecture': 'x86_64-linux', 'nixos': 'unstable',
                                          'nixpkgs': PIN_NEW})
                    policy = self.base / 'policy.json'; atomic(policy, {'channel': 'stable'})
                    engine = Engine(self.base / 'state', working, FakeRunner(), release_file, policy)
                    atomic(engine.state / 'update-packages.json', {'packages': 'release'})
                    result = engine.check()
                self.assertEqual(result['upstream']['state'], 'available')
                self.assertEqual(result['cybexos']['state'], 'unavailable')
                self.assertIn('endpoint unreachable', result['cybexos']['error'])
                self.assertEqual(len(requests), 2, 'Exercise actual interrupted HTTP reads twice')
            finally:
                server.shutdown()
                thread.join(timeout=5)

    def test_fetcher_uses_etag_and_check_max_age_with_single_request(self):
        url = self.CHANNELS + '/stable.json'
        body = self.signed('stable', [('1.1.0', False, REV_NEW, 'Signed release')])
        sent, answers, clock = [], {}, [1_800_000_000.0]

        class Response(io.BytesIO):
            def __init__(self, url, data, headers):
                super().__init__(data)
                self.url, self.headers = url, headers

        def transport(request, timeout=30):
            sent.append((request.full_url, request.get_header('If-none-match')))
            status, data, headers = answers[request.full_url]
            if status != 200:
                raise urllib.error.HTTPError(request.full_url, status, 'status', headers, None)
            return Response(request.full_url, data, headers)

        answers[url] = (200, body, {'ETag': '"one"'})
        with patch('cybexos.trust.urllib.request.urlopen', side_effect=transport), \
                patch('cybexos.trust.time.time', side_effect=lambda: clock[0]):
            desktop = trust.Fetcher(self.base / 'cache', trust.CHECK_MAX_AGE)
            found = trust.discover(desktop, 'stable', '1.0.0', keys=self.keys)
            self.assertEqual((found['version'], found['revision']), ('1.1.0', REV_NEW))
            clock[0] += trust.CHECK_MAX_AGE - 60
            found2 = trust.discover(desktop, 'stable', '1.0.0', keys=self.keys)
            self.assertEqual(found2['version'], '1.1.0')
            self.assertEqual(len(sent), 1, 'a recent manifest is reused without asking')
            # A check someone asked for revalidates with If-None-Match and reuses on 304.
            answers[url] = (304, b'', {})
            found3 = trust.discover(trust.Fetcher(self.base / 'cache'), 'stable', '1.0.0', keys=self.keys)
            self.assertEqual(found3['version'], '1.1.0')
            self.assertEqual(sent[1], (url, '"one"'))
            # Inside the refreshed window, background checks again make 0 requests.
            clock[0] += trust.CHECK_MAX_AGE - 60
            self.assertEqual(trust.discover(desktop, 'stable', '1.0.0', keys=self.keys)['version'], '1.1.0')
            self.assertEqual(len(sent), 2)

    def test_release_source_declares_its_version_and_requirements(self):
        trust.validate_source('1.1.0\n', COMPATIBILITY, release(), INSTALLED)
        with self.assertRaisesRegex(Failure, 'VERSION'):
            trust.validate_source('1.1.1\n', COMPATIBILITY, release(), INSTALLED)
        for field, value in [('minUpdater', 2), ('configurationApi', 2), ('pluginApi', 2), ('schema', 2),
                             ('architectures', ['aarch64-linux']), ('nixos', ['26.05']), ('nixos', []),
                             ('minUpdater', '1'), ('architectures', 'x86_64-linux')]:
            with self.subTest(field=field, value=value), self.assertRaises(Failure):
                trust.validate_source('1.1.0', COMPATIBILITY | {field: value}, release(), INSTALLED)
        incomplete = dict(COMPATIBILITY); incomplete.pop('pluginApi')
        for declaration in (incomplete, COMPATIBILITY | {'extra': 1}, None):
            with self.subTest(declaration=declaration), self.assertRaises(Failure):
                trust.validate_source('1.1.0', declaration, release(), INSTALLED)

    def test_repository_compatibility_declaration_is_valid(self):
        trust.validate_source((ROOT / 'VERSION').read_text(), read(ROOT / 'release/compatibility.json'),
                              {'version': (ROOT / 'VERSION').read_text().strip()}, INSTALLED)


class InputTests(unittest.TestCase):
    def test_canonical_release_repository_and_locked_identity(self):
        inputs.validate_machine(lock())
        for part in ('original', 'locked'):
            for field, value in (('owner', 'another-publisher'), ('repo', 'Cybex OS')):
                data = lock()
                data['nodes']['cybexos'][part][field] = value
                with self.subTest(part=part, field=field), self.assertRaises(Failure):
                    inputs.validate_machine(data)

    def test_independent_scopes_and_vendor_dependencies(self):
        for scope in ('upstream','cybexos','both','local'):
            old=lock();new=copy.deepcopy(old)
            if scope in ('upstream','both'):new['nodes']['nixpkgs']['locked']['rev']=REV_NEW
            if scope in ('cybexos','both'):
                new['nodes']['cybexos']['locked']['rev']=REV_NEW
                new['nodes']['cybexos']['original']['rev']=REV_NEW
                new['nodes']['lanzaboote']['locked']['rev']=REV_NEW
            inputs.validate_delta(old,new,scope)
            new['nodes']['personal']['locked']['rev']=REV_NEW
            with self.subTest(scope=scope),self.assertRaises(Failure): inputs.validate_delta(old,new,scope)

    def test_a_release_may_drop_a_vendor_dependency(self):
        # Releases after 2026-11-28 have no Lanzaboote; machines locked with it
        # take the smaller Cybex OS graph, but only through a Cybex OS update.
        for scope, accepted in (('cybexos', True), ('both', True), ('upstream', False), ('local', False)):
            old=lock();new=copy.deepcopy(old)
            del new['nodes']['lanzaboote'];del new['nodes']['cybexos']['inputs']['lanzaboote']
            new['nodes']['cybexos']['locked']['rev']=REV_NEW
            new['nodes']['cybexos']['original']['rev']=REV_NEW
            with self.subTest(scope=scope):
                if accepted:
                    inputs.validate_delta(old,new,scope)
                else:
                    with self.assertRaises(Failure):inputs.validate_delta(old,new,scope)

    def test_duplicate_stale_upstream_and_other_branch(self):
        inputs.validate_machine(lock())
        data=lock();data['nodes']['extra']=copy.deepcopy(data['nodes']['nixpkgs'])
        with self.assertRaises(Failure):inputs.validate_machine(data)
        # nixos-unstable or a stable branch from 26.11 on; older ones lack
        # what Cybex OS needs, and other forks are another OS base.
        for ref, valid in (('nixos-26.11', True), ('nixos-27.05', True), ('nixos-26.05', False),
                           ('nixos-26.12', False), ('master', False), ('nixpkgs-unstable', False)):
            data=lock();data['nodes']['nixpkgs']['original']['ref']=ref
            with self.subTest(ref=ref):
                if valid: inputs.validate_machine(data)
                else:
                    with self.assertRaises(Failure):inputs.validate_machine(data)
        data=lock();data['nodes']['cybexos']['inputs']['nixpkgs']='nixpkgs'
        with self.assertRaises(Failure):inputs.validate_machine(data)

    def test_upstream_does_not_move_vendor_or_personal_graphs(self):
        data=lock();new=copy.deepcopy(data);new['nodes']['cybexos']['locked']['rev']=REV_NEW
        with self.assertRaises(Failure):inputs.validate_delta(data,new,'upstream')

    def test_vendor_moving_ref_and_changed_revision_refused(self):
        for mutate in ('branch', 'mismatch'):
            data = lock()
            if mutate == 'branch':
                data['nodes']['cybexos']['original'].pop('rev')
                data['nodes']['cybexos']['original']['ref'] = 'main'
            else:
                data['nodes']['cybexos']['locked']['rev'] = REV_NEW
            with self.subTest(mutate=mutate), self.assertRaises(Failure):
                inputs.validate_machine(data)


class FakeRunner:
    """Command-boundary fixture; deliberately not called end-to-end evidence."""
    log=None
    def __init__(self):self.calls=[];self.fail=None;self.pinned=PIN_NEW;self.relock=False
    def __call__(self,*args,**kwargs):
        args=tuple(map(str,args));self.calls.append(args)
        if self.fail and self.fail(args):raise Failure('injected command failure')
        if args[:3]==('nix','flake','update'):
            scope=args[3];config=Path(args[args.index('--flake')+1].removeprefix('path:'))
            data=read(config/'flake.lock')
            data['nodes'][scope]['locked'].update({'rev':REV_NEW,'narHash':NAR_NEW})
            if scope == 'cybexos':
                data['nodes'][scope]['original']['rev'] = REV_NEW
                # Nix locks the owner the flake names, as a real update does.
                named = re.search(r'github:([^/"]+)/CybexOS/', (config/'flake.nix').read_text())
                if named:
                    for part in ('locked', 'original'):
                        data['nodes'][scope][part]['owner'] = named[1]
                # As Nix does when the flake names Nixpkgs otherwise than the lock.
                if self.relock:
                    data['nodes']['nixpkgs']['locked'].update(rev='9' * 40, lastModified=9000)
            atomic(config/'flake.lock',data)
        if args[:3]==('nix','flake','archive'):
            return json.dumps({'path':'/nix/store/'+'c'*32+'-config','inputs':{'nixpkgs':{'path':'/nix/store/'+'d'*32+'-source','inputs':{}}}})
        if args[:3]==('nix','flake','prefetch') or args[:3]==('nix','store','prefetch-file'):
            return json.dumps({'hash': NAR_NEW, 'storePath': STORE_SOURCE})
        # The selected release's own declarations in its downloaded source.
        if args[:2] == ('cat', STORE_SOURCE + '/VERSION'):
            return '1.1.0\n'
        if args[:2] == ('cat', STORE_SOURCE + '/release/compatibility.json'):
            return json.dumps(COMPATIBILITY)
        if args[:2] == ('cat', STORE_SOURCE + '/flake.lock'):
            return json.dumps(release_lock(self.pinned))
        # The prebuilt check: a candidate whose plan holds only the system itself.
        if args[:3]==('nix','eval','--raw') and any(a.endswith('.toplevel.drvPath') for a in args):
            return '/nix/store/'+'a'*32+'-nixos-system-cybexos.drv'
        if args[:3]==('nix','eval','--json') and any('cybexosDeclaredBuilds' in a for a in args):
            return json.dumps({'root':'/nix/store/'+'a'*32+'-nixos-system-cybexos.drv','expected':[],'vendor':[],'declared':[]})
        if args[:2]==('nix','build') and '--dry-run' in args:
            return 'this derivation will be built:\n  /nix/store/'+'a'*32+'-nixos-system-cybexos.drv\n'
        if args[:3]==('nix','derivation','show'):
            return json.dumps({path: {'outputs': {'out': {}}, 'inputDrvs': {}, 'env': {'preferLocalBuild': '1'}} for path in args[3:]})
        if args[:2]==('nix','build'):return json.dumps([{'outputs':{'out':NEW_SYSTEM}}])
        if args[:3]==('nix','store','diff-closures'):return 'hello: 1 → 2\n'
        if args[0] == 'cat' and args[1].endswith('/etc/cybexos/software.json'):
            newer = args[1].startswith(NEW_SYSTEM)
            return json.dumps({'schema': 1, 'packages': [
                {'name': 'hello', 'version': '2' if newer else '1',
                 'path': '/nix/store/' + ('f' if newer else 'e') * 32 + '-hello',
                 'description': 'A friendly application'}]})
        if args[0] == 'cat' and args[1].endswith('/etc/cybexos/components.json'):
            newer = args[1].startswith(NEW_SYSTEM)
            return json.dumps({'schema': 1, 'components': {'kernel': '6.12.58' if newer else '6.12.55',
                                                           'nixos': '26.05.20261024.abcdef1'}})
        if args[:3]==('nix','flake','metadata'):return json.dumps({'locked':{'rev':REV_NEW}})
        if args[:2]==('systemctl','list-units'):
            if args != ('systemctl','list-units','--state=failed,auto-restart','--all','--output=json','--no-pager'):
                raise AssertionError('Unexpected systemctl list command: ' + repr(args))
            return '[]'
        return ''


class EngineTests(unittest.TestCase):
    def setUp(self):
        # Firmware's command boundary is exercised in test_update_firmware;
        # these fixtures isolate Nix source authentication and activation.
        device_firmware = patch('cybexos.engine.firmware.discover', return_value={'state': 'current', 'devices': []})
        device_firmware.start()
        self.addCleanup(device_firmware.stop)
        # So are NixOS package snapshots, in test_snapshots: an empty list here.
        listed = patch('cybexos.engine.snapshots.fetch', return_value={'snapshots': []})
        listed.start()
        self.addCleanup(listed.stop)
        # Asking a cache again about a missing package takes no time here.
        again = patch('cybexos.staging.ASK_AGAIN', (0, 0))
        again.start()
        self.addCleanup(again.stop)
        self.temp=tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup)
        base=Path(self.temp.name).resolve();self.base=base
        self.config=base/'config';self.config.mkdir()
        atomic(self.config/'flake.lock',lock())
        (self.config/'flake.nix').write_text('cybexos.url = "github:CybexHQ/CybexOS/'+REV_OLD+'";')
        (self.config/'local').mkdir();(self.config/'local/personal.nix').write_text('# packages, VPN, services sentinel\n{}')
        self.working=base/'nixos';self.working.symlink_to(self.config)
        self.system=base/'current-system';self.system.symlink_to(OLD_SYSTEM)
        self.booted=base/'booted-system';self.booted.symlink_to(OLD_SYSTEM)
        self.release=base/'release.json';atomic(self.release,{'version':'1.0.0','architecture':'x86_64-linux','nixos':'unstable',
                                                              'nixpkgs':PIN_NEW})
        self.policy=base/'update.json';atomic(self.policy,{'channel':'stable'})
        self.runner=FakeRunner()
        self.engine=Engine(base/'state',self.working,self.runner,self.release,self.policy,self.system,self.booted)
        copy_config(self.config,base/'deployed');(self.engine.state/'deployed').symlink_to(base/'deployed')
        self.engine.channel=lambda max_age=0:release()
        # The available release's flake.lock, as GitHub would serve it.
        self.engine.release_pin=lambda revision:PIN_NEW
        self.sentinel=config_digest(self.config)
        self.personal=base/'personal-data';self.personal.write_text('VPN key, widgets, preferences, plugin data and service database sentinel')

    def test_upstream_vendor_combined_and_local_staging(self):
        for scope in ('upstream','cybexos','both','local'):
            record=self.engine.stage(scope)
            self.assertEqual(config_digest(self.config),self.sentinel)
            new=read(self.engine.tx(record['id'])/'config/flake.lock')
            self.assertEqual(inputs.identity(new,'nixpkgs')['rev'],REV_NEW if scope in ('upstream','both') else REV_OLD)
            self.assertEqual(inputs.identity(new,'cybexos')['rev'],REV_NEW if scope in ('cybexos','both') else REV_OLD)
            self.assertEqual(inputs.identity(new,'personal')['rev'],REV_OLD)
            self.assertEqual(read(self.engine.status_path)['state'],'ready')
            # A machine installed from the repository's former name moves to
            # the current one with its next Cybex OS update, not before.
            flake=(self.engine.tx(record['id'])/'config/flake.nix').read_text()
            owner='CybexBV' if scope in ('cybexos','both') else 'CybexHQ'
            self.assertIn(f'github:{owner}/CybexOS/',flake)
            self.assertEqual(inputs.identity(new,'cybexos')['owner'],owner)

    def test_region_preview_preserves_working_and_other_preferences(self):
        atomic(self.config / 'desktop-settings.json', {'locale': 'en_US.UTF-8'})
        baseline = config_digest(self.working)
        original = self.engine.run
        def run(*args, **kwargs):
            if args == ('timedatectl', 'list-timezones', '--no-pager'):
                return 'UTC\nEurope/Amsterdam\n'
            if args == ('timedatectl', 'show', '--property=Timezone', '--value'):
                return 'UTC\n'
            if args[:3] == ('nix', 'eval', '--json'):
                return '"Europe/Amsterdam"'
            return original(*args, **kwargs)
        self.engine.run = run
        record = self.engine.stage('local', region={'changes': [{'field': 'timezone', 'value': 'Europe/Amsterdam', 'previous': 'UTC'}]})
        staged = read(self.engine.tx(record['id']) / 'config/desktop-settings.json')
        self.assertEqual(staged, {'locale': 'en_US.UTF-8', 'timezone': 'Europe/Amsterdam'})
        self.assertEqual(config_digest(self.working), baseline)
        with self.assertRaises(Failure):
            self.engine.stage('local', region={'changes': [{'field': 'timezone', 'value': 'Europe/Amsterdam', 'previous': 'wrong'}]})
        def overridden(*args, **kwargs):
            if args[:3] == ('nix', 'eval', '--json'):
                return '"UTC"'
            return run(*args, **kwargs)
        self.engine.run = overridden
        with self.assertRaisesRegex(Failure, 'stronger NixOS declaration'):
            self.engine.stage('local', region={'changes': [{'field': 'timezone', 'value': 'Europe/Amsterdam', 'previous': 'UTC'}]})
        self.assertEqual(read(self.engine.status_path)['state'], 'failed')
        self.assertEqual(config_digest(self.working), baseline)

    def test_timezone_and_locale_preview_as_one_generation(self):
        atomic(self.config / 'desktop-settings.json', {})
        baseline = config_digest(self.working)
        previous = ['LANG=en_US.UTF-8']
        original = self.engine.run
        evaluated = []
        def run(*args, **kwargs):
            if args == ('timedatectl', 'list-timezones', '--no-pager'):
                return 'UTC\nEurope/Berlin\n'
            if args == ('timedatectl', 'show', '--property=Timezone', '--value'):
                return 'UTC\n'
            if args == ('locale', '-a'):
                return 'en_US.utf8\nde_DE.utf8\n'
            if args[:3] == ('busctl', '--system', '--json=short'):
                return json.dumps({'type': 'as', 'data': previous})
            if args[:3] == ('nix', 'eval', '--json'):
                evaluated.append(str(args[-1]).rsplit('.', 2)[-2:])
                return '"Europe/Berlin"' if str(args[-1]).endswith('time.timeZone') else '"de_DE.UTF-8"'
            return original(*args, **kwargs)
        self.engine.run = run
        record = self.engine.stage('local', region={'changes': [
            {'field': 'timezone', 'value': 'Europe/Berlin', 'previous': 'UTC'},
            {'field': 'locale', 'value': 'de_DE.UTF-8', 'previous': previous}]})
        self.assertEqual(read(self.engine.tx(record['id']) / 'config/desktop-settings.json'),
                         {'timezone': 'Europe/Berlin', 'locale': 'de_DE.UTF-8'})
        self.assertEqual(record['changeKind'], 'region')
        self.assertEqual(len(evaluated), 2)
        self.assertEqual(config_digest(self.working), baseline)
        # One stale value refuses the whole preview; nothing is half-staged.
        with self.assertRaisesRegex(Failure, 'current regional setting changed'):
            self.engine.stage('local', region={'changes': [
                {'field': 'timezone', 'value': 'Europe/Berlin', 'previous': 'UTC'},
                {'field': 'locale', 'value': 'de_DE.UTF-8', 'previous': ['LANG=nl_NL.UTF-8']}]})
        for request in ({'field': 'timezone', 'value': 'UTC', 'previous': 'UTC'}, {'changes': []},
                        {'changes': [{'field': 'timezone', 'value': 'UTC', 'previous': 'UTC'}] * 2}):
            with self.subTest(request=request), self.assertRaisesRegex(Failure, 'Invalid regional'):
                self.engine.stage('local', region=request)
        self.assertEqual(config_digest(self.working), baseline)

    def test_locale_preview_matches_localed_normalization_and_rejects_stale_snapshot(self):
        from cybexos.configuration import region
        atomic(self.config / 'desktop-settings.json', {})
        previous = ['LANG=nl_NL.UTF-8']
        def run(*args):
            if args == ('locale', '-a'):
                return 'nl_NL.utf8\nen_GB.utf8\n'
            self.assertEqual(args, ('busctl', '--system', '--json=short', 'get-property',
                                   'org.freedesktop.locale1', '/org/freedesktop/locale1',
                                   'org.freedesktop.locale1', 'Locale'))
            return json.dumps({'type': 'as', 'data': previous})
        real_open = open
        def open_locale(path, *args, **kwargs):
            if str(path) == '/etc/locale.conf':
                return io.StringIO('LANG=nl_NL.UTF-8\nLC_TIME=nl_NL.UTF-8\n')
            return real_open(path, *args, **kwargs)
        request = {'changes': [{'field': 'locale', 'value': 'en_GB.UTF-8', 'previous': previous.copy()}]}
        with patch('builtins.open', side_effect=open_locale):
            region(self.config, request, run)
        self.assertEqual(read(self.config / 'desktop-settings.json'), {'locale': 'en_GB.UTF-8'})
        previous.append('LC_TIME=en_US.UTF-8')
        with self.assertRaisesRegex(Failure, 'current regional setting changed'):
            region(self.config, request, run)

    def test_nixos_service_warning_does_not_wedge_apply_or_rollback(self):
        original = self.engine.run
        def run(*args, **kwargs):
            if args[0].endswith('/bin/switch-to-configuration'):
                original.calls.append(tuple(args))
                raise CommandFailure(args[0], 4)
            return original(*args, **kwargs)
        run.log = None
        self.engine.run = run
        record = self.engine.stage('upstream')
        self.engine.apply(record['id'], record['reviewToken'])
        self.assertEqual(read(self.engine.status_path)['state'], 'awaiting-boot')
        self.assertIn((NEW_SYSTEM + '/sw/bin/cybexos-health', 'system'), original.calls)
        original.calls.clear()
        self.engine.rollback(record['id'])
        self.assertEqual(read(self.engine.status_path)['state'], 'rolled-back')
        self.assertFalse(self.engine.pending_path.exists())
        self.assertIn((OLD_SYSTEM + '/sw/bin/cybexos-health', 'system'), original.calls)
        disarm = original.calls.index(('cybexos-boot-trial', '--disarm'))
        install = original.calls.index((OLD_SYSTEM + '/bin/switch-to-configuration', 'boot'))
        self.assertLess(disarm, install)
        self.assertLess(install, original.calls.index(('cybexos-boot-trial', '--restore', OLD_SYSTEM)))

    def test_preexisting_failed_unit_is_tolerated_but_new_failures_are_rejected(self):
        for code in (0, 4):
            with self.subTest(code=code):
                original = self.runner
                switched = False
                def run(*args, **kwargs):
                    nonlocal switched
                    if args[:2] == ('systemctl', 'list-units'):
                        units = ['preexisting.service'] + (['personal-vpn.service'] if switched else [])
                        return json.dumps([{'unit': unit, 'sub': 'failed'} for unit in units])
                    if args == (NEW_SYSTEM + '/bin/switch-to-configuration', 'test'):
                        switched = True
                        if code:
                            raise CommandFailure(args[0], code, 'warning: the following units failed: personal-vpn.service')
                    return original(*args, **kwargs)
                run.log = None
                self.engine.run = run
                record = self.engine.stage('upstream')
                with self.assertRaisesRegex(Failure, 'personal-vpn.service'):
                    self.engine.apply(record['id'], record['reviewToken'])
                self.assertEqual(read(self.engine.status_path)['state'], 'rolled-back')
                self.assertFalse(self.engine.pending_path.exists())
                atomic(self.engine.tx(record['id']) / 'retry-authorized.json', {})

    DOWN = ['ipsec.service', 'personal.service']
    CAMERA = ['v4l2-relayd-ipu7.service', 'xps-ipu7-abi.service']
    SPEAKER = 'xps-speaker-tuning.service'

    def declared_health(self, inactive):
        """Required and reported (optional) units; `inactive` is what systemctl reports, live."""
        declaration = {'schema': 1, 'units': ['multi-user.target', 'NetworkManager.service', *self.DOWN],
                       'userUnits': ['hypridle.service', 'personal-agent.service'],
                       'reportedUnits': self.CAMERA, 'reportedUserUnits': [self.SPEAKER]}
        session = ['runuser', '-u', 'owner', '--']
        original = self.runner
        def systemctl(*args):
            if args[-1] in inactive:
                raise CommandFailure('systemctl', 3, 'inactive')
            return 'active\n'  # unstripped, like the real Runner
        def run(*args, **kwargs):
            if args[0].endswith('cybexos-health'):
                # The packaged command's own argument parsing and checks.
                original.calls.append(args)
                if args[1] == 'baseline':
                    # A running system from before the desktop probes: none are asked.
                    found = baseline(systemctl, declaration, [('owner', session)])
                    return json.dumps({key: found[key] for key in ('units', 'userUnits')})
                if args[1] == 'report':
                    return json.dumps(reported(systemctl, declaration, [('owner', session)]))
                if args[1] == 'system':
                    system_services(systemctl, declaration, preexisting_arguments(args[2:]))
                else:
                    user_services(session, systemctl, declaration, preexisting_arguments(args[2:], USER_UNIT))
                return ''
            if args[0].endswith('/bin/switch-to-configuration') and inactive:
                original.calls.append(args)
                raise CommandFailure(args[0], 4, 'warning: the following units failed: ' + sorted(inactive)[0])
            return original(*args, **kwargs)
        run.log = None
        self.engine.run = run

    def boot_candidate(self):
        self.engine.boot_id = lambda: 'different-boot'
        self.system.unlink(); self.system.symlink_to(NEW_SYSTEM)
        self.booted.unlink(); self.booted.symlink_to(NEW_SYSTEM)

    def test_already_failing_required_unit_does_not_block_deployment_or_trial_boot(self):
        # A required unit that was failing before this deployment, such as a
        # VPN daemon, must not reject the candidate, its trial boot or
        # confirmation: the deployment did not break it.
        self.declared_health(set(self.DOWN))
        record = self.engine.stage('upstream')
        self.engine.apply(record['id'], record['reviewToken'])
        status = read(self.engine.status_path)
        self.assertEqual(status['state'], 'awaiting-boot')
        self.assertEqual(status['preexistingHealth'], {'units': self.DOWN, 'userUnits': []})
        flags = tuple('--preexisting=' + unit for unit in self.DOWN)
        self.assertIn((NEW_SYSTEM + '/sw/bin/cybexos-health', 'system', *flags), self.runner.calls)
        self.assertEqual(read(self.engine.pending_path)['preexistingHealth'], {'units': self.DOWN, 'userUnits': []})
        self.boot_candidate()
        self.engine.recover()
        self.assertEqual(read(self.engine.status_path)['state'], 'awaiting-login')
        self.engine.confirm()
        self.assertEqual(read(self.engine.status_path)['state'], 'done')
        self.assertEqual(self.runner.calls.count(('cybexos-health', 'system', *flags)), 2)

    def test_required_unit_broken_by_the_deployment_still_blocks_and_rollback_completes(self):
        inactive = set()
        self.declared_health(inactive)
        original = self.engine.run
        def run(*args, **kwargs):
            if args == (NEW_SYSTEM + '/bin/switch-to-configuration', 'test'):
                inactive.add('ipsec.service')
            if args == (OLD_SYSTEM + '/bin/switch-to-configuration', 'test'):
                inactive.clear()
            return original(*args, **kwargs)
        run.log = None
        self.engine.run = run
        record = self.engine.stage('upstream')
        with self.assertRaisesRegex(Failure, 'ipsec.service is not active'):
            self.engine.apply(record['id'], record['reviewToken'])
        self.assertEqual(read(self.engine.status_path)['state'], 'rolled-back')
        self.assertEqual(read(self.engine.status_path)['preexistingHealth'], {'units': [], 'userUnits': []})
        self.assertFalse(self.engine.pending_path.exists())

    def test_already_failing_desktop_unit_does_not_block_deployment(self):
        self.declared_health({'personal-agent.service'})
        record = self.engine.stage('upstream')
        self.engine.apply(record['id'], record['reviewToken'])
        self.assertEqual(read(self.engine.status_path)['preexistingHealth'],
                         {'units': [], 'userUnits': ['personal-agent.service']})
        flag = '--preexisting=personal-agent.service'
        self.assertIn((NEW_SYSTEM + '/sw/bin/cybexos-health', 'system'), self.runner.calls)
        self.assertIn((NEW_SYSTEM + '/sw/bin/cybexos-health', 'desktop', flag), self.runner.calls)
        self.boot_candidate()
        self.engine.recover()
        self.engine.confirm()
        self.assertEqual(read(self.engine.status_path)['state'], 'done')
        self.assertIn(('cybexos-health', 'desktop-required', flag), self.runner.calls)

    def test_desktop_unit_broken_by_the_deployment_still_blocks(self):
        inactive = set()
        self.declared_health(inactive)
        original = self.engine.run
        def run(*args, **kwargs):
            if args == (NEW_SYSTEM + '/bin/switch-to-configuration', 'test'):
                inactive.add('hypridle.service')
            if args == (OLD_SYSTEM + '/bin/switch-to-configuration', 'test'):
                inactive.clear()
            return original(*args, **kwargs)
        run.log = None
        self.engine.run = run
        record = self.engine.stage('upstream')
        with self.assertRaisesRegex(Failure, 'hypridle.service is not active in the desktop session'):
            self.engine.apply(record['id'], record['reviewToken'])
        self.assertEqual(read(self.engine.status_path)['state'], 'rolled-back')
        self.assertFalse(self.engine.pending_path.exists())

    def test_reported_devices_never_block_or_roll_back_but_are_shown(self):
        # A camera whose kernel ABI guard fails, newly failing in this very
        # activation, and speaker tuning without its speakers: the update is
        # accepted and confirmed, and both are listed as health warnings.
        inactive = {*self.CAMERA, self.SPEAKER}
        self.declared_health(inactive)
        original = self.engine.run
        switched = False
        def run(*args, **kwargs):
            nonlocal switched
            if args == (NEW_SYSTEM + '/bin/switch-to-configuration', 'test'):
                switched = True
            if args[:2] == ('systemctl', 'list-units'):
                return json.dumps([{'unit': 'xps-ipu7-abi.service', 'sub': 'failed'}] if switched else [])
            return original(*args, **kwargs)
        run.log = None
        self.engine.run = run
        record = self.engine.stage('upstream')
        self.engine.apply(record['id'], record['reviewToken'])
        warnings = {'units': self.CAMERA, 'userUnits': [self.SPEAKER]}
        status = read(self.engine.status_path)
        self.assertEqual(status['state'], 'awaiting-boot')
        self.assertEqual(status['healthWarnings'], warnings)
        self.assertEqual(status['preexistingHealth'], {'units': [], 'userUnits': []})
        self.assertIn((NEW_SYSTEM + '/sw/bin/cybexos-health', 'desktop'), self.runner.calls)
        self.boot_candidate()
        self.engine.recover()
        self.engine.confirm()
        status = read(self.engine.status_path)
        self.assertEqual(status['state'], 'done')
        self.assertEqual(status['healthWarnings'], warnings)

    def test_failed_activation_restores_a_generation_that_already_lacked_a_unit(self):
        # Formerly a wedge: the previous generation's own health failed on a
        # unit that was already down, so restoration never completed and every
        # preview stayed blocked.
        self.declared_health(set(self.DOWN))
        record = self.engine.stage('upstream')
        original = self.engine.run
        def run(*args, **kwargs):
            if args == (NEW_SYSTEM + '/sw/bin/cybexos-health', 'desktop'):
                raise Failure('Hyprland configuration errors; inspect hyprctl configerrors')
            return original(*args, **kwargs)
        run.log = None
        self.engine.run = run
        with self.assertRaisesRegex(Failure, 'Hyprland configuration errors'):
            self.engine.apply(record['id'], record['reviewToken'])
        self.assertEqual(read(self.engine.status_path)['state'], 'rolled-back')
        self.assertFalse(self.engine.pending_path.exists())
        flags = tuple('--preexisting=' + unit for unit in self.DOWN)
        self.assertIn((OLD_SYSTEM + '/sw/bin/cybexos-health', 'system', *flags), self.runner.calls)

    def test_restoration_without_a_recorded_baseline_uses_the_running_system(self):
        # An explicit rollback, or a recovery journaled before baselines were
        # recorded, judges restoration against what the running system lacks.
        self.declared_health(set(self.DOWN))
        record = self.engine.stage('upstream')
        pending = read(self.engine.tx(record['id']) / 'deployment.json') | {'phase': 'recovery', 'preserveWorking': True}
        self.assertNotIn('preexistingHealth', pending)
        atomic(self.engine.pending_path, pending)
        self.engine.recover()
        self.assertEqual(read(self.engine.status_path)['state'], 'rolled-back')
        self.assertFalse(self.engine.pending_path.exists())

    def test_real_systemctl_accepts_snapshot_options(self):
        # Exercise the packaged option parser without accessing the host bus.
        # --help still rejects unknown options (such as systemctl --json).
        actual = Runner()
        def option_probe(*args):
            actual(*args, '--help')
            return '[]'
        self.engine.run = option_probe
        self.assertEqual(self.engine.failed_units(), set())

    def test_new_crash_loop_is_rejected_but_successful_restart_always_is_allowed(self):
        original = self.runner
        exit_status = '0'
        switched = False
        def run(*args, **kwargs):
            nonlocal switched
            if args[:2] == ('systemctl', 'list-units'):
                return json.dumps([{'unit': 'periodic.service', 'sub': 'auto-restart'}]
                                  if switched else [])
            if args[:2] == ('systemctl', 'show'):
                self.assertEqual(args, ('systemctl', 'show', '--property=ExecMainStatus', '--value', 'periodic.service'))
                return exit_status + '\n'
            if args == (NEW_SYSTEM + '/bin/switch-to-configuration', 'test'):
                switched = True
                raise CommandFailure(args[0], 4, 'warning: periodic.service is restarting')
            return original(*args, **kwargs)
        run.log = None
        self.engine.run = run
        record = self.engine.stage('upstream')
        self.engine.apply(record['id'], record['reviewToken'])
        self.assertEqual(read(self.engine.status_path)['state'], 'awaiting-boot')
        self.engine.rollback(record['id'])
        atomic(self.engine.tx(record['id']) / 'retry-authorized.json', {})
        switched = False
        exit_status = '1'
        record = self.engine.stage('upstream')
        with self.assertRaisesRegex(Failure, 'periodic.service'):
            self.engine.apply(record['id'], record['reviewToken'])
        self.assertEqual(read(self.engine.status_path)['state'], 'rolled-back')
        self.assertFalse(self.engine.pending_path.exists())

    def test_rollback_recreates_a_pruned_boot_entry_before_selecting_it(self):
        record = self.engine.stage('upstream')
        original = self.runner
        entry_exists = False
        def run(*args, **kwargs):
            nonlocal entry_exists
            if args == (OLD_SYSTEM + '/bin/switch-to-configuration', 'boot'):
                entry_exists = True
            if args == ('cybexos-boot-trial', '--restore', OLD_SYSTEM) and not entry_exists:
                raise Failure('No bootable GRUB entry')
            return original(*args, **kwargs)
        run.log = None
        self.engine.run = run
        self.engine.rollback(record['id'])
        self.assertTrue(entry_exists)
        self.assertEqual(read(self.engine.status_path)['state'], 'rolled-back')
        self.assertFalse(self.engine.pending_path.exists())
        self.assertLess(original.calls.index(('cybexos-boot-trial', '--disarm')),
                        original.calls.index((OLD_SYSTEM + '/bin/switch-to-configuration', 'boot')))

    def unlisted(self, listable=True):
        """The running system has no boot entry until one is installed, as after `nixos-rebuild test`."""
        original = self.runner
        listed = False
        def run(*args, **kwargs):
            nonlocal listed
            if args == (OLD_SYSTEM + '/bin/switch-to-configuration', 'boot'):
                listed = listable
            if args == ('cybexos-boot-trial', '--restore', OLD_SYSTEM) and not listed:
                original.calls.append(args)
                raise CommandFailure('cybexos-boot-trial', 1, json.dumps({
                    'error': 'No bootable GRUB entry for the retained system; check the ESP and retained generations'}))
            return original(*args, **kwargs)
        run.log = None
        self.engine.run = run
        return original

    def test_a_running_system_without_a_boot_entry_gets_one_before_an_update(self):
        # John's laptop, 2026-12-25: 1.0.90 never started, and was then refused as failed.
        record = self.engine.stage('upstream')
        original = self.unlisted()
        self.engine.apply(record['id'], record['reviewToken'])
        self.assertEqual(read(self.engine.status_path)['state'], 'awaiting-boot')
        self.assertIn(('nix-env', '--profile', '/nix/var/nix/profiles/system', '--set', OLD_SYSTEM), original.calls)
        entry = original.calls.index((OLD_SYSTEM + '/bin/switch-to-configuration', 'boot'))
        selected = original.calls.index(('cybexos-boot-trial', '--restore', OLD_SYSTEM), entry)
        self.assertLess(selected, original.calls.index((NEW_SYSTEM + '/bin/switch-to-configuration', 'test')))

    def test_a_boot_selection_error_is_not_a_missing_entry(self):
        record = self.engine.stage('upstream')
        original = self.runner
        def run(*args, **kwargs):
            if args == ('cybexos-boot-trial', '--restore', OLD_SYSTEM):
                self.engine.run = original
                raise CommandFailure('cybexos-boot-trial', 1, 'Unsafe GRUB entry identity')
            return original(*args, **kwargs)
        run.log = None
        self.engine.run = run
        with self.assertRaises(CommandFailure):
            self.engine.apply(record['id'], record['reviewToken'])
        self.assertNotIn((NEW_SYSTEM + '/bin/switch-to-configuration', 'test'), original.calls)
        self.assertTrue(read(self.engine.status_path)['notStarted'])

    def test_named_rollback_resumes_recovery_before_the_candidate_started(self):
        record = self.engine.stage('upstream')
        self.runner.fail = lambda args: args[:2] == ('cybexos-boot-trial', '--restore')
        with self.assertRaises(Failure):
            self.engine.apply(record['id'], record['reviewToken'])
        self.assertEqual(read(self.engine.status_path)['state'], 'recovery-failed')
        self.runner.fail = None
        (self.working / 'local/personal.nix').write_text('# edited during recovery')
        self.engine.rollback(record['id'])
        self.assertTrue(read(self.engine.status_path)['notStarted'])
        self.assertFalse((self.engine.tx(record['id']) / 'failed.json').exists())
        self.assertEqual((self.working / 'local/personal.nix').read_text(), '# edited during recovery')

    def test_an_update_that_never_started_is_not_held_against_it(self):
        record = self.engine.stage('upstream')
        original = self.runner
        broken = True
        def run(*args, **kwargs):
            if broken and args[:1] == ('cybexos-boot-trial',) and args[1] == '--restore':
                raise CommandFailure('cybexos-boot-trial', 1, 'The boot partition is full')
            return original(*args, **kwargs)
        run.log = None
        self.engine.run = run
        with self.assertRaises(Failure):
            self.engine.apply(record['id'], record['reviewToken'])
        # Restoring needs the same step; the resumed recovery still knows that nothing had started.
        self.assertEqual(read(self.engine.status_path)['state'], 'recovery-failed')
        broken = False
        self.engine.recover()
        status = read(self.engine.status_path)
        self.assertEqual((status['state'], status['notStarted']), ('failed', True))
        self.assertNotIn((NEW_SYSTEM + '/bin/switch-to-configuration', 'test'), original.calls)
        self.assertFalse(self.engine.pending_path.exists())
        tx = self.engine.tx(record['id'])
        self.assertFalse((tx / 'failed.json').exists())
        self.assertEqual(read(tx / 'outcome.json')['outcome'], 'failed')
        # The same system can simply be prepared and installed again.
        again = self.engine.stage('upstream')
        self.assertEqual(again['system'], record['system'])
        self.assertFalse(read(self.engine.status_path).get('notStarted'))

    def test_a_system_that_went_back_says_why_and_what_allows_it_again(self):
        record = self.engine.stage('upstream')
        self.runner.fail = lambda args: args == (NEW_SYSTEM + '/sw/bin/cybexos-health', 'system')
        with self.assertRaises(Failure):
            self.engine.apply(record['id'], record['reviewToken'])
        self.runner.fail = None
        with self.assertRaisesRegex(Failure, 'went back.*injected command failure.*retry-failed ' + record['id']):
            self.engine.stage('upstream')
        status = read(self.engine.status_path)
        self.assertEqual(status['state'], 'failed')
        self.assertEqual(status['wentBack']['id'], record['id'])
        self.assertIn('injected command failure', status['wentBack']['reason'])
        # Another preview that fails for another reason doesn't repeat it.
        self.runner.fail = lambda args: args[:2] == ('nix', 'build') and '--dry-run' not in args
        with self.assertRaises(Failure):
            self.engine.stage('upstream')
        self.assertIsNone(read(self.engine.status_path)['wentBack'])

    def test_rollback_disarms_before_personal_backup_can_fail(self):
        record = self.engine.stage('upstream')
        (self.config / 'result').symlink_to(NEW_SYSTEM)
        with self.assertRaisesRegex(Failure, 'link or special file'):
            self.engine.rollback(record['id'])
        self.assertIn(('cybexos-boot-trial', '--disarm'), self.runner.calls)
        self.assertNotIn((OLD_SYSTEM + '/bin/switch-to-configuration', 'boot'), self.runner.calls)
        self.assertEqual(read(self.engine.status_path)['state'], 'recovery-failed')
        (self.config / 'result').unlink()
        self.engine.rollback(record['id'])
        self.assertFalse(self.engine.pending_path.exists())

    def test_activation_warning_still_rejects_failed_required_health(self):
        original = self.engine.run
        def run(*args, **kwargs):
            if args[0].endswith('/bin/switch-to-configuration'):
                raise CommandFailure(args[0], 4)
            if args == (NEW_SYSTEM + '/sw/bin/cybexos-health', 'system'):
                raise Failure('required personal.service failed')
            return original(*args, **kwargs)
        run.log = None
        self.engine.run = run
        record = self.engine.stage('upstream')
        with self.assertRaisesRegex(Failure, 'required personal.service'):
            self.engine.apply(record['id'], record['reviewToken'])
        self.assertEqual(read(self.engine.status_path)['state'], 'rolled-back')
        self.assertFalse(self.engine.pending_path.exists())

    def test_real_runner_exposes_exit_codes_and_only_switch_warning_is_accepted(self):
        system = self.base / 'system'; (system / 'bin').mkdir(parents=True)
        command = system / 'bin/switch-to-configuration'
        command.write_text('#!' + sys.executable + '\nimport sys; sys.exit(int(sys.argv[1]))\n')
        command.chmod(0o700)
        self.engine.run = Runner()
        self.engine.switch(str(system), '4')
        for code in (1, 2, 3, 5):
            with self.subTest(code=code), self.assertRaises(CommandFailure) as raised:
                self.engine.switch(str(system), str(code))
            self.assertEqual(raised.exception.returncode, code)
        with self.assertRaises(CommandFailure):
            self.engine.run(str(command), '4')

    def test_real_runner_rejects_activation_script_errors_masked_by_exit_four(self):
        system = self.base / 'system'; (system / 'bin').mkdir(parents=True)
        command = system / 'bin/switch-to-configuration'
        command.write_text('#!' + sys.executable + '\nimport sys; print(sys.argv[1],file=sys.stderr); sys.exit(4)\n')
        command.chmod(0o700)
        self.engine.run = Runner()
        for message in ('Failed to run activate script', "Activation script snippet 'etc' failed (1)"):
            with self.subTest(message=message), self.assertRaises(CommandFailure) as raised:
                self.engine.switch(str(system), message)
            self.assertIn(message, raised.exception.output)
            self.assertNotIn(message, str(raised.exception), 'Public errors must not expose private command diagnostics')

    def test_masked_activation_error_restores_even_if_declared_health_would_pass(self):
        original = self.runner
        def run(*args, **kwargs):
            if args[:2] == ('systemctl', 'list-units'):
                return '[{"unit":"preexisting.service","sub":"failed"}]'
            if args == (NEW_SYSTEM + '/bin/switch-to-configuration', 'test'):
                raise CommandFailure(args[0], 4, 'warning: Failed to run activate script\nwarning: the following units failed: preexisting.service')
            return original(*args, **kwargs)
        run.log = None
        self.engine.run = run
        record = self.engine.stage('upstream')
        with self.assertRaises(CommandFailure):
            self.engine.apply(record['id'], record['reviewToken'])
        self.assertEqual(read(self.engine.status_path)['state'], 'rolled-back')
        self.assertFalse(self.engine.pending_path.exists())
        self.assertNotIn((NEW_SYSTEM + '/sw/bin/cybexos-health', 'system'), original.calls)

    def test_busy_boot_recovery_defers_to_the_lock_owner_without_failure(self):
        self.engine.status(state='building')
        with locked(self.engine.state / 'operation.lock'):
            self.engine.recover()
            self.assertEqual(read(self.engine.status_path)['state'], 'building')
            with self.assertRaises(Failure):
                self.engine.stage('upstream')
        self.engine.recover()
        self.assertEqual(read(self.engine.status_path)['state'], 'interrupted')

    def test_retry_request_authorizes_the_same_system_across_failed_transactions(self):
        import contextlib
        import io
        from cybexos import cli
        ids = ['1' * 32, '2' * 32, '3' * 32]
        for identifier, system in zip(ids, [NEW_SYSTEM, NEW_SYSTEM, OLD_SYSTEM]):
            tx = self.engine.tx(identifier)
            atomic(tx / 'deployment.json', {'id': identifier, 'system': system})
            atomic(tx / 'failed.json', {'reason': 'failed health'})
        output = io.StringIO()
        with patch.object(cli, 'Path', return_value=self.engine.state), patch.object(cli.os, 'geteuid', return_value=0), patch.object(sys, 'argv', ['request', 'retry-failed', ids[0]]), contextlib.redirect_stdout(output):
            cli.request()
        self.assertEqual(set(json.loads(output.getvalue())['sameSystemDeployments']), set(ids[:2]))
        for identifier in ids[:2]:
            self.assertTrue((self.engine.tx(identifier) / 'retry-authorized.json').is_file())
        self.assertFalse((self.engine.tx(ids[2]) / 'retry-authorized.json').exists())

    def test_failed_preview_does_not_consume_explicit_retry_authorization(self):
        record = self.engine.stage('upstream')
        self.runner.fail = lambda args: args == (NEW_SYSTEM + '/sw/bin/cybexos-health', 'system')
        with self.assertRaises(Failure):
            self.engine.apply(record['id'], record['reviewToken'])
        authorization = self.engine.tx(record['id']) / 'retry-authorized.json'
        atomic(authorization, {'authorizedAt': 1})
        self.runner.fail = lambda args: 'cybexos-desktop-check' in args[0]
        with self.assertRaises(Failure):
            self.engine.stage('upstream')
        self.assertTrue(authorization.exists())
        self.runner.fail = None
        self.engine.stage('upstream')
        self.assertFalse(authorization.exists())

    def test_preparing_again_replaces_a_prepared_update_only_once_ready(self):
        first = self.engine.stage('upstream')
        prepared = read(self.engine.status_path)
        self.assertEqual((prepared['releases'], prepared['replacement']), ([], None))
        # A failure leaves the prepared update installable and says why.
        self.runner.fail = lambda args: args[:2] == ('nix', 'build') and '--dry-run' not in args
        with self.assertRaises(Failure):
            self.engine.stage('both', request_id='e' * 32)
        kept = read(self.engine.status_path)
        self.assertEqual({key: kept[key] for key in ('state', 'transaction', 'reviewToken', 'scope', 'requestId')},
                         {key: prepared[key] for key in ('state', 'transaction', 'reviewToken', 'scope', 'requestId')})
        self.assertEqual({key: kept['replacement'][key] for key in ('scope', 'requestId', 'state', 'version')},
                         {'scope': 'both', 'requestId': 'e' * 32, 'state': 'failed', 'version': '1.1.0'})
        self.assertIn('injected command failure', kept['replacement']['error'])
        # A package hold is recorded as waiting rather than as a failure.
        self.runner.fail = None
        with patch.object(self.engine, 'require_prebuilt', side_effect=NotPrebuilt(['opencode-2.2.5'])):
            with self.assertRaises(NotPrebuilt):
                self.engine.stage('both')
        waiting = read(self.engine.status_path)
        self.assertEqual((waiting['state'], waiting['transaction'], waiting['replacement']['state'],
                          waiting['replacement']['notPrebuilt']), ('ready', first['id'], 'waiting', ['opencode-2.2.5']))
        self.engine.apply(first['id'], first['reviewToken'])
        self.assertEqual(read(self.engine.status_path)['transaction'], first['id'])

    def test_a_successful_preparation_replaces_the_prepared_update(self):
        first = self.engine.stage('upstream')
        self.engine.channel = lambda max_age=0: release() | {'notes': 'Combined', 'releases': ['1.1.0', '1.0.1']}
        second = self.engine.stage('both')
        status = read(self.engine.status_path)
        self.assertEqual((status['transaction'], status['scope'], status['replacement']), (second['id'], 'both', None))
        self.assertEqual((status['notes'], status['releases'], status['availableVersion']), ('Combined', ['1.1.0', '1.0.1'], '1.1.0'))
        with self.assertRaises(Failure):
            self.engine.apply(first['id'], first['reviewToken'])

    def test_an_interrupted_preparation_also_ends_the_prepared_update_it_replaced(self):
        # Shutdown kills the worker mid-build: no handler concludes either one.
        outcome = lambda tx: (read(tx / 'outcome.json') or {}).get('outcome')
        first = self.engine.stage('upstream')
        during = []
        def killed(args):
            if args[:2] == ('nix', 'build') and '--dry-run' not in args:
                during.append(read(self.engine.status_path))
                return True
            return False
        self.runner.fail = killed
        with self.assertRaises(Failure):
            self.engine.stage('both')
        self.runner.fail = None
        status = during[-1]
        self.assertEqual((status['state'], status['replaces']), ('building', first['id']))
        attempt = self.engine.tx(status['transaction'])
        # The state the killed worker left behind.
        (attempt / 'outcome.json').unlink()
        atomic(self.engine.status_path, status, 0o644)
        self.engine.recover()
        self.assertEqual(read(self.engine.status_path)['state'], 'interrupted')
        self.assertEqual(outcome(attempt), 'interrupted')
        self.assertEqual(outcome(self.engine.tx(first['id'])), 'superseded')
        # A replacement that finished names nothing it still replaces.
        third = self.engine.stage('upstream')
        self.engine.stage('both')
        self.assertIsNone(read(self.engine.status_path)['replaces'])
        self.assertEqual(outcome(self.engine.tx(third['id'])), 'superseded')

    def test_transactions_record_how_they_ended(self):
        # Storage cleanup releases an ended preview's roots after a few days.
        outcome = lambda record: (read(self.engine.tx(record['id']) / 'outcome.json') or {}).get('outcome')
        first = self.engine.stage('upstream')
        self.assertIsNone(outcome(first))
        # A failed attempt to prepare again ends; the prepared one stays.
        self.runner.fail = lambda args: args[:2] == ('nix', 'build') and '--dry-run' not in args
        with self.assertRaises(Failure):
            self.engine.stage('both')
        attempt = read(self.engine.status_path)['replacement']
        self.assertIsNone(outcome(first))
        failed = [tx for tx in (self.engine.state / 'transactions').iterdir() if tx.name != first['id']]
        self.assertEqual([read(tx / 'outcome.json')['outcome'] for tx in failed], ['failed'])
        self.assertEqual(attempt['state'], 'failed')
        self.runner.fail = None
        # A successful replacement supersedes it; a discard ends the new one.
        second = self.engine.stage('both')
        self.assertEqual(outcome(first), 'superseded')
        self.engine.discard(second['id'])
        self.assertEqual(outcome(second), 'discarded')
        # A personal preview over nothing prepared; an interruption ends it.
        third = self.engine.stage('local')
        self.engine.status(state='building')
        self.engine.recover()
        self.assertEqual(outcome(third), 'interrupted')
        self.engine.discard(third['id'])
        self.assertEqual(outcome(third), 'interrupted', 'The first ending stays')
        # A confirmed deployment follows recovery-point retention instead.
        fourth = self.engine.stage('upstream')
        atomic(self.engine.tx(fourth['id']) / 'good.json', {'at': 1})
        self.engine.stage('local')
        self.assertIsNone(outcome(fourth))

    def test_channel_unavailable_does_not_block_upstream(self):
        def fail(max_age=0):raise Failure('channel unreachable')
        self.engine.channel=fail
        self.engine.stage('upstream')
        self.assertEqual(read(self.engine.status_path)['state'],'ready')
        with self.assertRaises(Failure):self.engine.stage('both')
        result=self.engine.check()
        self.assertEqual(result['upstream']['state'],'available')
        self.assertEqual(result['cybexos']['state'],'unavailable')

    def test_unpublished_channel_has_no_error_and_never_blocks_upstream(self):
        self.engine.channel = lambda max_age=0: (_ for _ in ()).throw(trust.NoPublishedRelease('No release yet'))
        result = self.engine.check()
        self.assertEqual(result['cybexos'], {'state': 'unpublished', 'installed': '1.0.0', 'channel': 'stable'})
        self.assertEqual(result['upstream']['state'], 'available')
        record = self.engine.stage('upstream')
        self.assertEqual(read(self.engine.status_path)['state'], 'ready')
        selected = read(self.engine.tx(record['id']) / 'config/flake.lock')
        self.assertEqual(inputs.identity(selected, 'cybexos')['rev'], REV_OLD)
        self.assertEqual(inputs.identity(selected, 'personal')['rev'], REV_OLD)
        with self.assertRaises(trust.NoPublishedRelease):
            self.engine.stage('both')

    def test_only_the_desktops_own_check_reuses_recent_answers(self):
        asked = []
        self.engine.channel = lambda max_age=0: asked.append(max_age) or release() | {'version': '1.0.0'}
        self.engine.check(trust.CHECK_MAX_AGE)
        self.engine.check()
        self.assertEqual(asked, [trust.CHECK_MAX_AGE, 0])

    def test_check_offers_only_a_release_pinned_nixpkgs_and_never_the_channel_head(self):
        # No release to install: the installed release's revision, if newer.
        self.engine.channel = lambda max_age=0: release() | {'version': '1.0.0'}
        result = self.engine.check()
        self.assertEqual(result['upstream'], {
            'state': 'available', 'installed': REV_OLD, 'available': REV_NEW, 'release': '1.0.0',
            'detail': 'Cybex OS 1.0.0 was checked with these NixOS packages. '
                      'Prepare them to build and review the actual package changes.'})
        self.assertFalse([args for args in self.runner.calls if args[:3] == ('nix', 'flake', 'metadata')])
        # Never backwards: a machine already past the release's revision stays.
        data = lock(); data['nodes']['nixpkgs']['locked'].update(rev='3' * 40, lastModified=3000)
        atomic(self.config / 'flake.lock', data)
        self.assertEqual(self.engine.check()['upstream'],
                         {'state': 'current', 'installed': '3' * 40, 'available': '3' * 40})
        # A release that names no revision offers none.
        atomic(self.config / 'flake.lock', lock())
        atomic(self.release, read(self.release) | {'nixpkgs': None})
        self.assertEqual(self.engine.check()['upstream']['state'], 'current')

    def test_check_takes_the_available_release_pin_from_manifest_without_extra_fetches(self):
        manifest_pin = PIN_NEW | {'rev': '4' * 40, 'lastModified': 4000}
        self.engine.channel = lambda max_age=0: release() | {'nixpkgs': manifest_pin}
        self.engine.release_pin = lambda revision: self.fail('should not fetch archive when manifest carries nixpkgs')
        result = self.engine.check()
        self.assertEqual(result['cybexos']['state'], 'available')
        self.assertEqual((result['upstream']['state'], result['upstream']['available'], result['upstream']['release']),
                         ('available', '4' * 40, '1.1.0'))

    def test_check_falls_back_to_release_pin_when_manifest_omits_nixpkgs(self):
        pins = []
        def pinned(revision):
            pins.append(revision)
            return PIN_NEW | {'rev': '4' * 40, 'lastModified': 4000}
        self.engine.release_pin = pinned
        result = self.engine.check()
        self.assertEqual(pins, [REV_NEW])
        self.assertEqual(result['cybexos']['state'], 'available')
        self.assertEqual((result['upstream']['state'], result['upstream']['available'], result['upstream']['release']),
                         ('available', '4' * 40, '1.1.0'))
        # One the release can't name is unknown; the release itself is still offered.
        self.engine.release_pin = lambda revision: (_ for _ in ()).throw(Failure('Release endpoint unreachable'))
        result = self.engine.check()
        self.assertEqual(result['upstream']['state'], 'unreachable')
        self.assertIn('the Nixpkgs revision of Cybex OS 1.1.0 could not be read', result['upstream']['error'])
        self.assertNotIn('available', result['upstream'])
        self.assertEqual(result['cybexos']['state'], 'available')

    def test_release_pin_reads_the_release_flake_lock_from_the_source_archive(self):
        seen = []
        buf = io.BytesIO()
        with tarfile.open(fileobj=buf, mode='w:gz') as tar:
            raw = json.dumps(release_lock()).encode()
            info = tarfile.TarInfo(name=f'CybexOS-{REV_NEW}/flake.lock')
            info.size = len(raw)
            tar.addfile(info, io.BytesIO(raw))
        archive_bytes = buf.getvalue()
        def get(fetcher, url, limit=0, accept='', max_age=None):
            seen.append((url, accept, max_age))
            return archive_bytes
        with patch.object(trust.Fetcher, 'get', get):
            self.assertEqual(Engine.release_pin(self.engine, REV_NEW), PIN_NEW)
        # A commit's archive never changes: it is asked for once and kept.
        self.assertEqual(seen, [('https://download.cybex.net/cybexos/src/' + REV_NEW + '.tar.gz',
                                 'application/gzip', trust.FOREVER)])
        for broken in ({'rev': 'main'}, {'narHash': 'sha1-x'}, {'lastModified': 0}, {'ref': 'nixos-26.05'}):
            with self.subTest(broken=broken), self.assertRaises(Failure):
                inputs.pin(PIN_NEW | broken)
        other = release_lock(); other['nodes']['nixpkgs']['locked']['owner'] = 'someone'
        with self.assertRaises(Failure):
            inputs.pin(other)

    def test_r2_release_stages_from_download_cybex_net_without_nix_flake_update(self):
        src_url = f'https://download.cybex.net/cybexos/src/{REV_NEW}.tar.gz'
        self.engine.channel = lambda max_age=0: release() | {
            'sourceUrl': src_url, 'narHash': NAR_NEW, 'lastModified': 2000, 'nixpkgs': PIN_NEW,
        }
        record = self.engine.stage('both')
        calls = self.runner.calls
        self.assertTrue(any(
            args[:7] == ('nix', 'store', 'prefetch-file', '--unpack', '--name', 'source', '--json')
            and '--expected-hash' in args and NAR_NEW in args and src_url in args
            for args in calls
        ), calls)
        self.assertFalse(any(args[:3] == ('nix', 'flake', 'update') for args in calls), calls)
        staged_lock = read(self.engine.tx(record['id']) / 'config/flake.lock')
        self.assertEqual(inputs.identity(staged_lock, 'cybexos')['rev'], REV_NEW)
        self.assertEqual(inputs.identity(staged_lock, 'cybexos')['narHash'], NAR_NEW)
        self.assertEqual(inputs.identity(staged_lock, 'cybexos')['owner'], 'CybexBV')
        self.assertNotIn('lanzaboote', staged_lock['nodes'])
        self.assertIn('personal', staged_lock['nodes'])
        # A release archive whose narHash disagrees with the signed manifest is rejected.
        self.engine.channel = lambda max_age=0: release() | {
            'sourceUrl': src_url, 'narHash': NAR_OLD, 'lastModified': 2000, 'nixpkgs': PIN_NEW,
        }
        with self.assertRaisesRegex(Failure, 'signed content hash'):
            self.engine.stage('cybexos')

    def test_a_release_update_never_moves_nixpkgs_past_the_pin(self):
        # An edited nixpkgs.url makes Nix lock Nixpkgs again with the release:
        # the channel head after all. The update refuses it.
        self.runner.relock = True
        for scope in ('both', 'cybexos'):
            with self.subTest(scope=scope), self.assertRaises(Failure) as raised:
                self.engine.stage(scope)
            self.assertIn('also moved NixOS packages', str(raised.exception))
        self.assertEqual(config_digest(self.config), self.sentinel)

    def test_updates_move_nixpkgs_only_to_the_release_pin(self):
        # Releasing alone keeps the machine's Nixpkgs; with Nixpkgs, the
        # candidate's pin; Nixpkgs alone, the installed release's.
        self.runner.pinned = PIN_NEW | {'rev': '4' * 40, 'lastModified': 4000}
        for scope, expected in (('cybexos', REV_OLD), ('both', '4' * 40), ('upstream', REV_NEW)):
            with self.subTest(scope=scope):
                record = self.engine.stage(scope)
                staged = read(self.engine.tx(record['id']) / 'config/flake.lock')
                node = staged['nodes'][inputs.root_inputs(staged)['nixpkgs']]
                self.assertEqual(node['locked']['rev'], expected)
                if expected != REV_OLD:
                    self.assertEqual(node['locked']['lastModified'], 4000 if scope == 'both' else 2000)
        self.assertFalse([args for args in self.runner.calls if args[:4] == ('nix', 'flake', 'update', 'nixpkgs')])
        # Never backwards, even with a release.
        self.runner.pinned = PIN_NEW | {'rev': '5' * 40, 'lastModified': 500}
        record = self.engine.stage('both')
        staged = read(self.engine.tx(record['id']) / 'config/flake.lock')
        self.assertEqual(inputs.identity(staged, 'nixpkgs')['rev'], REV_OLD)

    def test_nixpkgs_moves_forward_or_to_another_branch_at_the_same_point(self):
        data = lock()  # nixos-unstable, REV_OLD, lastModified 1000
        same = {'rev': REV_OLD, 'narHash': NAR_OLD, 'lastModified': 1000}
        self.assertFalse(inputs.newer(same | {'ref': 'nixos-unstable'}, data))
        self.assertTrue(inputs.newer(PIN_NEW, data))
        self.assertFalse(inputs.newer(PIN_NEW | {'lastModified': 999}, data))
        # 26.11 branching off at the machine's own revision: only the branch moves.
        self.assertTrue(inputs.newer(same | {'ref': 'nixos-26.11'}, data))
        # A release on another branch moves there, whatever its commit date:
        # a stable branch's commits can be older than the machine's unstable.
        self.assertTrue(inputs.newer(PIN_NEW | {'ref': 'nixos-26.11', 'lastModified': 500}, data))
        self.assertTrue(inputs.newer(PIN_NEW | {'ref': 'nixos-26.11'}, data))
        # A lock without its date never moves: nothing proves the pin is later.
        undated = lock(); del undated['nodes']['nixpkgs']['locked']['lastModified']
        self.assertFalse(inputs.newer(PIN_NEW, undated))
        moved = inputs.take(lock(), same | {'ref': 'nixos-26.11'})
        self.assertEqual(moved['nodes']['nixpkgs']['original']['ref'], 'nixos-26.11')
        self.assertEqual(moved['nodes']['nixpkgs']['locked']['rev'], REV_OLD)

    def test_nixpkgs_branch_moves_only_forward(self):
        def on(ref):
            data = lock(); data['nodes']['nixpkgs']['original']['ref'] = ref
            return data
        # Much later commit dates never take a machine back to an earlier branch.
        later = PIN_NEW | {'lastModified': 10 ** 9}
        for installed, offered, moves in (
                ('nixos-unstable', 'nixos-26.11', True),
                # Off unstable only to a branch whose branch-off this updater
                # knows (inputs.BRANCH_OFF): 27.05's isn't recorded yet.
                ('nixos-unstable', 'nixos-27.05', False),
                ('nixos-26.11', 'nixos-27.05', True),
                ('nixos-27.05', 'nixos-27.11', True),
                ('nixos-26.11', 'nixos-unstable', False),
                ('nixos-27.05', 'nixos-unstable', False),
                ('nixos-27.05', 'nixos-26.11', False),
                ('nixos-27.11', 'nixos-27.05', False),
                # Never to or from a branch Cybex OS doesn't support.
                ('nixos-unstable', 'nixos-26.05', False),
                ('nixos-26.05', 'nixos-26.11', False)):
            with self.subTest(installed=installed, offered=offered):
                self.assertIs(inputs.newer(later | {'ref': offered}, on(installed)), moves)
                self.assertIs(inputs.newer(PIN_NEW | {'ref': offered, 'lastModified': 1}, on(installed)), moves)
        order = ['nixos-unstable', 'nixos-26.11', 'nixos-27.05', 'nixos-27.11', 'nixos-30.05']
        self.assertEqual(sorted(reversed(order), key=inputs.branch_order), order)
        for ref in ('nixos-26.05', 'nixos-26.12', 'nixpkgs-unstable', 'master', None):
            self.assertIsNone(inputs.branch_order(ref))
        self.assertEqual(inputs.release_name('nixos-unstable'), 'unstable')
        self.assertEqual(inputs.release_name('nixos-26.11'), '26.11')
        with self.assertRaises(Failure):
            inputs.release_name('nixos-26.05')

    def test_unstable_moves_to_a_stable_branch_only_from_a_revision_it_contains(self):
        cut = inputs.BRANCH_OFF['nixos-26.11']['lastModified']
        offered = PIN_NEW | {'ref': 'nixos-26.11', 'lastModified': cut + 86400}
        def dated(modified, ref='nixos-unstable'):
            data = lock(); data['nodes']['nixpkgs']['locked']['lastModified'] = modified
            data['nodes']['nixpkgs']['original']['ref'] = ref
            return data
        # At or before the branch-off, 26.11 holds the machine's revision.
        for modified in (1000, cut):
            with self.subTest(modified=modified):
                self.assertIsNone(inputs.held_back(offered, dated(modified)))
                self.assertTrue(inputs.newer(offered, dated(modified)))
        # Later, unstable can hold newer packages than 26.11: no move, with a reason.
        later = dated(cut + 1)
        self.assertFalse(inputs.newer(offered, later))
        self.assertIn('newer than where NixOS 26.11 branched off', inputs.held_back(offered, later))
        # A branch this updater has no branch-off for waits for one that does.
        unknown = PIN_NEW | {'ref': 'nixos-27.05', 'lastModified': cut * 2}
        self.assertFalse(inputs.newer(unknown, dated(1000)))
        self.assertIn('does not yet know where NixOS 27.05 branched off', inputs.held_back(unknown, dated(1000)))
        # Between stable branches, and along one branch, nothing is held.
        self.assertIsNone(inputs.held_back(unknown, dated(cut + 1, 'nixos-26.11')))
        self.assertTrue(inputs.newer(unknown, dated(cut + 1, 'nixos-26.11')))
        self.assertIsNone(inputs.held_back(PIN_NEW, later))
        # An undated lock is refused by newer() itself, not reported as held.
        undated = lock(); del undated['nodes']['nixpkgs']['locked']['lastModified']
        self.assertIsNone(inputs.held_back(offered, undated))
        self.assertFalse(inputs.newer(offered, undated))

    def test_check_says_why_unstable_packages_stay(self):
        cut = inputs.BRANCH_OFF['nixos-26.11']['lastModified']
        self.engine.channel = lambda max_age=0: release() | {'version': '1.0.0'}
        atomic(self.release, read(self.release) | {'nixpkgs': PIN_NEW | {'ref': 'nixos-26.11', 'lastModified': cut + 10}})
        data = lock(); data['nodes']['nixpkgs']['locked']['lastModified'] = cut + 1
        atomic(self.config / 'flake.lock', data)
        upstream = self.engine.check()['upstream']
        self.assertEqual((upstream['state'], upstream['available']), ('current', REV_OLD))
        self.assertIn('Cybex OS itself still updates', upstream['held'])
        atomic(self.config / 'flake.lock', lock())
        upstream = self.engine.check()['upstream']
        self.assertEqual((upstream['state'], upstream['available']), ('available', REV_NEW))
        self.assertNotIn('held', upstream)

    def test_a_release_on_an_earlier_nixos_branch_leaves_the_machine_where_it_is(self):
        data = lock(); data['nodes']['nixpkgs']['original']['ref'] = 'nixos-26.11'
        atomic(self.config / 'flake.lock', data)
        (self.config / 'flake.nix').write_text(
            'inputs = {\n  nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";\n'
            '  cybexos.url = "github:CybexHQ/CybexOS/' + REV_OLD + '";\n};\n')
        self.runner.pinned = PIN_NEW | {'ref': 'nixos-unstable', 'lastModified': 10 ** 9}
        # A release on nixos-unstable that still supports 26.11 machines.
        with patch.dict(COMPATIBILITY, {'nixos': ['unstable', '26.11']}):
            record = self.engine.stage('both')
        config = self.engine.tx(record['id']) / 'config'
        self.assertIn('nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";', (config / 'flake.nix').read_text())
        staged = read(config / 'flake.lock')
        node = staged['nodes'][inputs.root_inputs(staged)['nixpkgs']]
        self.assertEqual((node['original']['ref'], node['locked']['rev']), ('nixos-26.11', REV_OLD))

    def test_packages_alone_never_take_a_newer_release_s_nixpkgs(self):
        # The machine already runs its installed release's revision; a newer
        # release brings a newer one, which packages alone can't take.
        data = lock(); data['nodes']['nixpkgs']['locked'].update(rev=REV_NEW, narHash=NAR_NEW, lastModified=2000)
        atomic(self.config / 'flake.lock', data)
        working = config_digest(self.config)
        self.engine.release_pin = lambda revision: PIN_NEW | {'rev': '4' * 40, 'lastModified': 4000}
        with self.assertRaisesRegex(Failure, 'come with Cybex OS 1.1.0. Prepare them together'):
            self.engine.stage('upstream')
        self.assertEqual(config_digest(self.config), working)
        # With no newer release it prepares the same packages again, as the
        # installation qualification does.
        self.engine.channel = lambda max_age=0: release() | {'version': '1.0.0'}
        record = self.engine.stage('upstream')
        staged = read(self.engine.tx(record['id']) / 'config/flake.lock')
        self.assertEqual(inputs.identity(staged, 'nixpkgs')['rev'], REV_NEW)

    def test_the_nixpkgs_probe_puts_the_installed_branch_back(self):
        # A Nixpkgs incompatibility is told apart by evaluating with the
        # installed Nixpkgs; across a branch move the flake must name it too.
        config = self.base / 'probe-config'; config.mkdir()
        (config / 'flake.nix').write_text('inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";\n')
        Engine.nixpkgs_branch(config, 'nixos-unstable')
        self.assertEqual((config / 'flake.nix').read_text(),
                         'inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";\n')
        (config / 'flake.nix').write_text('# no literal input\n')
        with self.assertRaises(Failure):
            Engine.nixpkgs_branch(config, 'nixos-26.11')

    def test_a_release_on_another_nixos_branch_moves_the_machine_flake_with_it(self):
        (self.config / 'flake.nix').write_text(
            'inputs = {\n  nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";\n'
            '  cybexos.url = "github:CybexHQ/CybexOS/' + REV_OLD + '";\n};\n')
        self.runner.pinned = PIN_NEW | {'ref': 'nixos-26.11'}
        working = config_digest(self.config)
        record = self.engine.stage('both')
        config = self.engine.tx(record['id']) / 'config'
        self.assertIn('nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";', (config / 'flake.nix').read_text())
        staged = read(config / 'flake.lock')
        self.assertEqual(staged['nodes'][inputs.root_inputs(staged)['nixpkgs']]['original']['ref'], 'nixos-26.11')
        # Only the staged copy changes; the working configuration stays.
        self.assertEqual(config_digest(self.config), working)
        # A stable branch older than 26.11 is not a Cybex OS base.
        self.runner.pinned = PIN_NEW | {'ref': 'nixos-26.05'}
        with self.assertRaises(Failure):
            self.engine.stage('both')

    def state_version_runner(self, differs=False, fails=False):
        """The system's derivation as Nix would name it: it changes with
        machine.nix's stateVersion only when `differs` (a database, say)."""
        original = self.runner
        def run(*args, **kwargs):
            args = tuple(map(str, args))
            if args[:3] == ('nix', 'eval', '--raw') and any(a.endswith('.toplevel.drvPath') for a in args):
                if fails:
                    raise CommandFailure('nix', 1, 'error: undefined variable')
                config = Path(next(a for a in args if a.startswith('path:')).removeprefix('path:').split('#')[0])
                moved = '"26.11"' in (config / 'machine.nix').read_text()
                return '/nix/store/' + ('b' if differs and moved else 'a') * 32 + '-nixos-system-cybexos.drv'
            return original(*args, **kwargs)
        run.log = None
        return run

    def stage_on_26_11(self, machine):
        (self.config / 'flake.nix').write_text(
            'inputs = {\n  nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";\n'
            '  cybexos.url = "github:CybexHQ/CybexOS/' + REV_OLD + '";\n};\n')
        (self.config / 'machine.nix').write_text(machine)
        self.runner.pinned = PIN_NEW | {'ref': 'nixos-26.11'}
        working = config_digest(self.config)
        record = self.engine.stage('both')
        # Only the staged copy changes; the working configuration stays.
        self.assertEqual(config_digest(self.config), working)
        return record, (self.engine.tx(record['id']) / 'config/machine.nix').read_text()

    def test_a_machine_follows_the_stable_branch_state_version_when_nothing_changes(self):
        self.engine.run = self.state_version_runner()
        record, machine = self.stage_on_26_11('{ ... }: {\n  networking.hostName = "x";\n  system.stateVersion = "26.05";\n}\n')
        self.assertIn('system.stateVersion = "26.11";', machine)
        self.assertNotIn('26.05', machine)
        self.assertEqual(record['stateVersion'], {'from': '26.05', 'to': '26.11', 'moved': True})
        self.assertEqual(read(self.engine.status_path)['stateVersion'], record['stateVersion'])

    def test_a_machine_whose_system_depends_on_its_state_version_keeps_it(self):
        self.engine.run = self.state_version_runner(differs=True)
        record, machine = self.stage_on_26_11('{\n  services.postgresql.enable = true;\n  system.stateVersion = "26.05";\n}\n')
        self.assertIn('system.stateVersion = "26.05";', machine)
        self.assertFalse(record['stateVersion']['moved'])
        self.assertIn('database', record['stateVersion']['reason'])
        self.assertEqual(read(self.engine.status_path)['state'], 'ready')

    def test_state_version_stays_without_a_single_old_literal_or_off_the_stable_branch(self):
        self.engine.run = self.state_version_runner()
        for machine in ('{ system.stateVersion = "26.11"; }\n',
                        '{ system.stateVersion = lib.mkDefault "26.05"; }\n',
                        '{ system.stateVersion = "26.05"; }\n# system.stateVersion = "26.05";\n'):
            with self.subTest(machine=machine):
                record, staged = self.stage_on_26_11(machine)
                self.assertEqual(staged, machine)
                self.assertIsNone(record['stateVersion'])
        # On nixos-unstable nothing moves, and a release prepared alone keeps
        # the machine's branch.
        (self.config / 'machine.nix').write_text('{ system.stateVersion = "26.05"; }\n')
        self.runner.pinned = PIN_NEW
        for scope in ('both', 'cybexos'):
            record = self.engine.stage(scope)
            self.assertIn('"26.05"', (self.engine.tx(record['id']) / 'config/machine.nix').read_text())
            self.assertIsNone(record['stateVersion'])

    def test_state_version_is_left_alone_when_the_candidate_does_not_evaluate(self):
        self.engine.run = self.state_version_runner(fails=True)
        machine = '{ system.stateVersion = "26.05"; }\n'
        (self.config / 'machine.nix').write_text(machine)
        self.runner.pinned = PIN_NEW | {'ref': 'nixos-26.11'}
        config = self.base / 'follow'; copy_config(self.config, config)
        lock_26_11 = lock(); lock_26_11['nodes']['nixpkgs']['original']['ref'] = 'nixos-26.11'
        self.assertIsNone(self.engine.follow_state_version(config, lock_26_11))
        self.assertEqual((config / 'machine.nix').read_text(), machine)

    def test_evaluation_build_and_runtime_check_failure_preserve_working(self):
        for needle in ('build','cybexos-desktop-check','archive'):
            self.runner.fail=lambda args:needle in ' '.join(args)
            with self.subTest(boundary=needle),self.assertRaises(Failure):self.engine.stage('upstream')
            self.assertEqual(config_digest(self.config),self.sentinel)
            self.assertEqual(self.system.readlink(),Path(OLD_SYSTEM))
            self.assertFalse(self.engine.pending_path.exists())
            self.assertEqual(read(self.engine.status_path)['state'],'failed')

    def test_release_compatibility_follows_the_branch_the_machine_runs(self):
        # The machine's own lock names its branch, not release.json: a
        # release prepared alone keeps the machine's Nixpkgs.
        original = self.runner
        def declaring(branches):
            def run(*args, **kwargs):
                if tuple(map(str, args[:2])) == ('cat', STORE_SOURCE + '/release/compatibility.json'):
                    return json.dumps(COMPATIBILITY | {'nixos': branches})
                return original(*args, **kwargs)
            run.log = None
            return run
        atomic(self.release, read(self.release) | {'nixos': '26.11'})
        self.assertEqual(self.engine.installed_branch(), 'unstable')
        self.engine.run = declaring(['26.11'])
        with self.assertRaisesRegex(Failure, 'NixOS branch'):
            self.engine.stage('cybexos')
        data = lock(); data['nodes']['nixpkgs']['original']['ref'] = 'nixos-26.11'
        atomic(self.config / 'flake.lock', data)
        atomic(self.release, read(self.release) | {'nixos': 'unstable'})
        self.assertEqual(self.engine.installed_branch(), '26.11')
        record = self.engine.stage('cybexos')
        self.assertEqual(read(self.engine.status_path)['state'], 'ready', record)
        self.engine.run = declaring(['unstable'])
        with self.assertRaisesRegex(Failure, 'NixOS branch'):
            self.engine.stage('cybexos')

    def test_release_source_disagreements_are_rejected_before_build(self):
        # The tag, the release's own VERSION and compatibility declaration and
        # the content Nix locks must agree before anything is built.
        original = self.runner
        cases = {
            'version': lambda args: '1.2.0\n' if args[:2] == ('cat', STORE_SOURCE + '/VERSION') else None,
            'updater': lambda args: json.dumps(COMPATIBILITY | {'minUpdater': 2})
                       if args[:2] == ('cat', STORE_SOURCE + '/release/compatibility.json') else None,
            'content': lambda args: json.dumps({'hash': NAR_OLD, 'storePath': STORE_SOURCE})
                       if args[:3] == ('nix', 'flake', 'prefetch') else None,
            'no store path': lambda args: json.dumps({'hash': NAR_NEW}) if args[:3] == ('nix', 'flake', 'prefetch') else None,
        }
        for name, reply in cases.items():
            def run(*args, **kwargs):
                answer = reply(tuple(map(str, args)))
                if answer is not None:
                    original.calls.append(tuple(map(str, args)))
                    return answer
                return original(*args, **kwargs)
            run.log = None
            self.engine.run = run
            with self.subTest(case=name), self.assertRaises(Failure):
                self.engine.stage('cybexos')
            self.assertFalse(any(args[:2]==('nix','build') for args in self.runner.calls))

    def test_stale_review_and_personal_edits(self):
        record=self.engine.stage('upstream')
        with self.assertRaises(Failure):self.engine.apply(record['id'],'0'*64)
        (self.config/'local/new.nix').write_text('{}')
        with self.assertRaises(Failure):self.engine.apply(record['id'],record['reviewToken'])
        self.assertTrue((self.config/'local/new.nix').exists())

    def test_personal_executable_survives_staging_and_selection(self):
        script = self.config / 'local/personal-service'
        script.write_text('#!' + sys.executable + '\nprint("personal-service-preserved", end="")\n')
        script.chmod(0o751)
        baseline = config_digest(self.working)
        record = self.engine.stage('local')
        staged = self.engine.tx(record['id']) / 'config/local/personal-service'
        self.assertEqual(staged.stat().st_mode & 0o777, 0o755)
        self.assertEqual(config_digest(self.engine.tx(record['id']) / 'config'), baseline)
        self.engine.apply(record['id'], record['reviewToken'])
        selected = self.working / 'local/personal-service'
        self.assertEqual(subprocess.check_output([str(selected)], text=True), 'personal-service-preserved')
        self.assertEqual((self.working / 'local/personal.nix').stat().st_mode & 0o777, 0o644)

    def test_executable_bit_change_invalidates_review(self):
        script = self.config / 'local/personal-service'
        script.write_text('#!/bin/sh\nexit 0\n')
        script.chmod(0o644)
        record = self.engine.stage('local')
        script.chmod(0o755)
        with self.assertRaisesRegex(Failure, 'configuration changed after preparation'):
            self.engine.apply(record['id'], record['reviewToken'])
        self.assertFalse(self.engine.pending_path.exists())
        self.assertEqual(script.stat().st_mode & 0o777, 0o755)

    def test_post_preview_symlink_with_identical_bytes_is_rejected(self):
        original = (self.config / 'local/personal.nix').read_bytes()
        external = self.base / 'external-personal.nix'
        external.write_bytes(original)
        for reviewed_tree in ('working', 'staged'):
            record = self.engine.stage('local')
            root = self.working if reviewed_tree == 'working' else self.engine.tx(record['id']) / 'config'
            source = root / 'local/personal.nix'
            source.unlink()
            source.symlink_to(external)
            with self.subTest(tree=reviewed_tree), self.assertRaisesRegex(Failure, 'link or special file'):
                self.engine.apply(record['id'], record['reviewToken'])
            self.assertFalse(self.engine.pending_path.exists())
            self.assertTrue(source.is_symlink())
            self.assertEqual(external.read_bytes(), original)
            source.unlink()
            source.write_bytes(original)

    def git(self, directory, *arguments):
        return subprocess.check_output(['git', '--no-optional-locks', '-c', 'core.hooksPath=/dev/null',
                                        '-c', 'core.fsmonitor=false', '-C', str(directory), *arguments],
                                       env=os.environ | {'GIT_CONFIG_GLOBAL': '/dev/null', 'GIT_CONFIG_SYSTEM': '/dev/null'},
                                       text=True, stderr=subprocess.STDOUT).strip()

    def test_git_metadata_survives_selection_and_rollback_outside_archives(self):
        self.git(self.config, 'init', '--quiet')
        self.git(self.config, 'config', 'user.name', 'Cybex OS isolated regression')
        self.git(self.config, 'config', 'user.email', 'regression@invalid.example')
        self.git(self.config, 'add', '.')
        self.git(self.config, 'commit', '--quiet', '-m', 'Personal configuration')
        metadata = self.config / '.git'
        head = self.git(self.config, 'rev-parse', 'HEAD')
        hook_sentinel = self.base / 'hook-executed'
        hook = metadata / 'hooks/post-checkout'
        hook.write_text('#!/bin/sh\ntouch ' + str(hook_sentinel) + '\n')
        hook.chmod(0o755)
        self.assertEqual(config_digest(self.working), self.sentinel)
        record = self.engine.stage('upstream')
        self.assertFalse((self.engine.tx(record['id']) / 'config/.git').exists())
        self.assertFalse((self.engine.tx(record['id']) / 'previous-config/.git').exists())
        self.git(self.config, 'config', 'cybexos.note', 'Bookkeeping changed after preview')
        identity = {str(path.relative_to(metadata)): (path.read_bytes(), path.stat().st_mode)
                    for path in metadata.rglob('*') if path.is_file()}
        self.engine.apply(record['id'], record['reviewToken'])
        self.assertTrue((self.working / '.git').is_symlink())
        self.assertEqual((self.working / '.git').resolve(), metadata)
        self.assertEqual(self.git(self.working, 'rev-parse', 'HEAD'), head)
        self.assertIn('flake.lock', self.git(self.working, 'status', '--porcelain'))
        self.engine.rollback()
        self.assertEqual(self.git(self.working, 'rev-parse', 'HEAD'), head)
        self.assertEqual(self.git(self.working, 'status', '--porcelain'), '')
        self.assertFalse((self.engine.tx(record['id']) / 'personal-before-rollback/.git').exists())
        self.assertEqual({str(path.relative_to(metadata)): (path.read_bytes(), path.stat().st_mode)
                          for path in metadata.rglob('*') if path.is_file()}, identity)
        self.assertFalse(hook_sentinel.exists())

    def test_pointer_and_unmanaged_git_layouts_fail_before_activation(self):
        record = self.engine.stage('local')
        metadata = self.config / '.git'
        metadata.write_text('gitdir: /elsewhere/worktree')
        for layout in ('pointer', 'link'):
            if layout == 'link':
                metadata.unlink()
                metadata.symlink_to(self.base / 'unknown-metadata')
            with self.subTest(layout=layout), self.assertRaisesRegex(Failure, r'Git metadata directory|\.git symlink'):
                self.engine.apply(record['id'], record['reviewToken'])
            self.assertFalse(self.engine.pending_path.exists())
        metadata.unlink()
        metadata.mkdir()
        (metadata / 'config').write_text('[core]\nworktree = /elsewhere\n')
        with self.assertRaisesRegex(Failure, 'core.worktree'):
            self.engine.apply(record['id'], record['reviewToken'])
        (metadata / 'config').write_text('[include]\npath = /elsewhere/config\n')
        with self.assertRaisesRegex(Failure, 'included configuration'):
            self.engine.apply(record['id'], record['reviewToken'])
        (metadata / 'config').write_text('[core]\nbare = false\n')
        (metadata / 'commondir').write_text('../common')
        with self.assertRaisesRegex(Failure, 'Linked-worktree'):
            self.engine.apply(record['id'], record['reviewToken'])
        self.assertFalse(self.engine.pending_path.exists())
        self.assertFalse(any(args[-1:] == ('test',) for args in self.runner.calls))

    def test_rolling_back_another_deployment_keeps_the_pending_one(self):
        # Any retained deployment record can be named for a rollback.
        earlier = self.engine.stage('upstream')
        self.engine.discard(earlier['id'])
        record = self.engine.stage('upstream')
        self.engine.apply(record['id'], record['reviewToken'])
        pending = read(self.engine.pending_path)
        self.assertEqual(pending['id'], record['id'])
        calls = len(self.runner.calls)
        with self.assertRaisesRegex(Failure, 'Another deployment awaits'):
            self.engine.rollback(earlier['id'])
        self.assertEqual(read(self.engine.pending_path), pending)
        self.assertEqual(len(self.runner.calls), calls)
        # The pending deployment itself, by name or not, still rolls back.
        self.engine.rollback(record['id'])
        self.assertFalse(self.engine.pending_path.exists())
        self.assertTrue((self.engine.tx(record['id']) / 'failed.json').exists())

    def test_repeated_rollback_does_not_select_edited_previous_working_tree(self):
        record = self.engine.stage('upstream')
        self.engine.apply(record['id'], record['reviewToken'])
        self.engine.rollback()
        prior = self.working.resolve()
        (prior / 'local/personal.nix').write_text('# edited after first rollback')
        (prior / 'local/unapplied.nix').write_text('{}')
        self.engine.rollback(record['id'])
        self.assertNotEqual(self.working.resolve(), prior)
        self.assertEqual(config_digest(self.working), self.sentinel)
        self.assertEqual((prior / 'local/personal.nix').read_text(), '# edited after first rollback')
        self.assertTrue((prior / 'local/unapplied.nix').exists())

    def test_failed_activation_and_interruption_restore_config_and_system(self):
        record=self.engine.stage('upstream')
        self.runner.fail=lambda args:args==(NEW_SYSTEM+'/bin/switch-to-configuration','test')
        with self.assertRaises(Failure):self.engine.apply(record['id'],record['reviewToken'])
        self.assertEqual(read(self.engine.status_path)['state'],'rolled-back')
        self.assertFalse(self.engine.pending_path.exists())
        self.assertTrue((self.engine.tx(record['id'])/'personal-before-rollback/local/personal.nix').exists())
        self.assertEqual(config_digest(self.working),self.sentinel)
        self.assertIn('plugin data',self.personal.read_text())
        self.runner.fail=None
        atomic(self.engine.pending_path,record|{'phase':'activation','bootId':'old'})
        self.engine.recover()
        self.assertEqual(read(self.engine.status_path)['state'],'rolled-back')

    def test_failed_activation_and_failed_restoration_report_resumable_recovery(self):
        record = self.engine.stage('upstream')
        self.runner.fail = lambda args: args[-1:] == ('test',) and args[0].endswith('/bin/switch-to-configuration')
        with self.assertRaises(Failure):
            self.engine.apply(record['id'], record['reviewToken'])
        tx = self.engine.tx(record['id'])
        status = read(self.engine.status_path)
        self.assertEqual(status['state'], 'recovery-failed')
        self.assertEqual(read(self.engine.pending_path)['phase'], 'recovery')
        self.assertIn('Activation failed:', status['error'])
        self.assertIn('Restoration failed:', status['error'])
        self.assertIn('cybex update rollback ' + record['id'], status['recovery'])
        self.assertNotIn('previous generation restored', status['phase'])
        self.assertEqual(read(tx / 'activation-error.json')['error'], 'injected command failure')
        self.assertEqual(read(tx / 'recovery-error.json')['error'], 'injected command failure')
        self.assertEqual(config_digest(self.working), self.sentinel)
        with self.assertRaisesRegex(Failure, 'awaits recovery'):
            self.engine.stage('upstream')
        self.runner.fail = None
        self.engine.recover()
        self.assertEqual(read(self.engine.status_path)['state'], 'rolled-back')
        self.assertEqual(read(self.engine.status_path)['error'], 'injected command failure')
        self.assertFalse(self.engine.pending_path.exists())

    def test_new_worker_logs_activation_and_restoration_to_the_private_transaction(self):
        record = self.engine.stage('upstream')
        tx = self.engine.tx(record['id'])
        logged = []
        original = self.runner
        def run(*args, **kwargs):
            logged.append((tuple(args), getattr(run, 'log', None)))
            return original(*args, **kwargs)
        # Like the real systemd apply worker, use a new Runner without the
        # preceding stage worker's log state.
        self.engine.run = run
        self.engine.apply(record['id'], record['reviewToken'])
        self.engine.rollback()
        self.assertTrue(logged)
        self.assertTrue(all(log == tx / 'build.log' for _, log in logged))
        self.assertEqual(tx.stat().st_mode & 0o777, 0o700)

    def test_boot_trial_and_failed_boot_recovery(self):
        record=self.engine.stage('upstream')
        self.engine.apply(record['id'],record['reviewToken'])
        self.assertEqual(read(self.engine.status_path)['state'],'awaiting-boot')
        self.assertIn(('cybexos-boot-trial',NEW_SYSTEM,OLD_SYSTEM),self.runner.calls)
        self.engine.recover() # restarting the worker before reboot does not consume the trial
        self.assertEqual(read(self.engine.status_path)['state'],'awaiting-boot')
        self.engine.boot_id=lambda: 'different-boot'
        self.runner.calls.clear()
        self.engine.recover() # old system on a new boot means the trial did not boot
        self.assertEqual(read(self.engine.status_path)['state'],'rolled-back')
        self.assertIn(('cybexos-boot-trial','--restore',OLD_SYSTEM),self.runner.calls)
        # It already runs the previous generation: only its boot entry is
        # installed (`boot` stops there). `test` would re-execute the service
        # managers while automatic login starts the desktop.
        switches=[c for c in self.runner.calls if c[0].endswith('/bin/switch-to-configuration')]
        self.assertEqual(switches,[(OLD_SYSTEM+'/bin/switch-to-configuration','boot')])
        with self.assertRaises(Failure):self.engine.stage('upstream') # exact failed system quarantined

    def test_failed_trial_on_another_generation_switches_back_to_the_previous_one(self):
        record=self.engine.stage('upstream')
        self.engine.apply(record['id'],record['reviewToken'])
        self.engine.boot_id=lambda: 'different-boot'
        other='/nix/store/'+'c'*32+'-nixos-system-other'
        for link in (self.system,self.booted):
            link.unlink();link.symlink_to(other)
        self.engine.recover()
        self.assertEqual(read(self.engine.status_path)['state'],'rolled-back')
        self.assertIn((OLD_SYSTEM+'/bin/switch-to-configuration','test'),self.runner.calls)

    def test_safe_efi_default_is_set_before_installing_candidate_boot(self):
        record=self.engine.stage('upstream')
        self.engine.apply(record['id'],record['reviewToken'])
        guard=self.runner.calls.index(('cybexos-boot-trial','--restore',OLD_SYSTEM))
        install=self.runner.calls.index((NEW_SYSTEM+'/bin/switch-to-configuration','boot'))
        self.assertLess(guard,install)

    def test_confirmation_requires_candidate_boot_and_runtime(self):
        record=self.engine.stage('upstream')
        self.engine.apply(record['id'],record['reviewToken'])
        self.engine.boot_id=lambda: 'different-boot'
        self.system.unlink();self.system.symlink_to(NEW_SYSTEM)
        with self.assertRaises(Failure):self.engine.confirm() # switched userspace with previous boot
        self.booted.unlink();self.booted.symlink_to(NEW_SYSTEM)
        self.engine.confirm()
        self.assertEqual(read(self.engine.status_path)['state'],'done')
        self.assertFalse(self.engine.pending_path.exists())
        self.assertIn(('cybexos-boot-trial','--commit',NEW_SYSTEM),self.runner.calls)

    def prepare_confirmation(self):
        record = self.engine.stage('cybexos')
        self.engine.apply(record['id'], record['reviewToken'])
        self.engine.boot_id = lambda: 'different-boot'
        self.system.unlink(); self.system.symlink_to(NEW_SYSTEM)
        self.booted.unlink(); self.booted.symlink_to(NEW_SYSTEM)
        self.engine.recover()
        self.assertEqual(read(self.engine.status_path)['state'], 'awaiting-login')
        return record

    def assert_confirmation_completed(self, record):
        self.assertEqual(read(self.engine.status_path)['state'], 'done')
        self.assertFalse(self.engine.pending_path.exists())
        self.assertEqual((self.engine.state / 'deployed').resolve(), self.engine.tx(record['id']) / 'config')
        self.assertTrue((self.engine.tx(record['id']) / 'good.json').is_file())
        self.assertEqual(self.runner.calls.count(('cybexos-boot-trial', '--commit', NEW_SYSTEM)), 1)

    def test_interrupted_confirmation_completes_after_success_marker(self):
        record = self.prepare_confirmation()
        with patch.object(self.engine, 'finish_confirmation', side_effect=InterruptedError('power loss')):
            with self.assertRaises(InterruptedError):
                self.engine.confirm()
        self.assertTrue(self.engine.pending_path.exists())
        self.assertNotEqual((self.engine.state / 'deployed').resolve(), self.engine.tx(record['id']) / 'config')
        self.engine.recover()
        self.assert_confirmation_completed(record)
        self.assertEqual(self.runner.calls.count(('cybexos-health', 'desktop-required')), 1)

    def test_recovery_retries_an_interrupted_personal_backup_without_losing_edits(self):
        record = self.engine.stage('upstream')
        self.engine.apply(record['id'], record['reviewToken'])
        (self.working / 'local/personal.nix').write_text('edited before rollback')
        (self.working / 'local/new-module.nix').write_text('new personal service')
        original = shutil.copyfile

        def interrupted(src, dst, **kwargs):
            if Path(src).name == 'new-module.nix':
                raise OSError('interrupted personal backup')
            return original(src, dst, **kwargs)

        with patch('cybexos.config_tree.shutil.copyfile', side_effect=interrupted):
            with self.assertRaisesRegex(shutil.Error, 'interrupted personal backup'):
                self.engine.rollback(record['id'])
        self.assertEqual(read(self.engine.status_path)['state'], 'recovery-failed')
        self.engine.recover()
        backup = self.engine.tx(record['id']) / 'personal-before-rollback'
        self.assertEqual((backup / 'local/personal.nix').read_text(), 'edited before rollback')
        self.assertEqual((backup / 'local/new-module.nix').read_text(), 'new personal service')
        self.assertEqual(read(self.engine.status_path)['state'], 'rolled-back')
        self.assertFalse(self.engine.pending_path.exists())

    def test_confirmation_status_interruption_keeps_recoverable_pending_record(self):
        record = self.prepare_confirmation()
        original = self.engine.status
        def status(**values):
            if values.get('state') == 'done':
                raise InterruptedError('power loss before status publication')
            return original(**values)
        with patch.object(self.engine, 'status', side_effect=status):
            with self.assertRaises(InterruptedError):
                self.engine.confirm()
        self.assertTrue(self.engine.pending_path.exists(), 'Completion status must be durable before pending removal')
        self.assertEqual(read(self.engine.status_path)['state'], 'awaiting-login')
        self.engine.recover()
        self.assert_confirmation_completed(record)

    def test_confirmation_interruption_after_pending_removal_keeps_completed_status(self):
        record = self.prepare_confirmation()
        with patch('cybexos.engine.syncdir', side_effect=InterruptedError('power loss after pending removal')):
            with self.assertRaises(InterruptedError):
                self.engine.confirm()
        self.assertFalse(self.engine.pending_path.exists())
        self.assertEqual(read(self.engine.status_path)['state'], 'done')
        self.engine.recover()
        self.assert_confirmation_completed(record)

    def test_interrupted_explicit_rollback_of_good_deployment_is_not_reconfirmed(self):
        record = self.prepare_confirmation()
        self.engine.confirm()
        self.runner.fail = lambda args: args == ('cybexos-boot-trial', '--restore', OLD_SYSTEM)
        with self.assertRaises(Failure):
            self.engine.rollback(record['id'])
        self.assertEqual(read(self.engine.pending_path)['phase'], 'recovery')
        self.runner.fail = None
        self.engine.recover()
        self.assertEqual(read(self.engine.status_path)['state'], 'rolled-back')
        self.assertEqual(config_digest(self.working), self.sentinel)
        self.assertFalse(self.engine.pending_path.exists())

    def test_interrupted_rollback_remains_journaled_and_resumes(self):
        record=self.engine.stage('upstream')
        self.engine.apply(record['id'],record['reviewToken'])
        self.runner.fail=lambda args:args==('cybexos-boot-trial','--restore',OLD_SYSTEM)
        with self.assertRaises(Failure):self.engine.rollback()
        self.assertEqual(read(self.engine.pending_path)['phase'],'recovery')
        self.assertEqual(read(self.engine.status_path)['state'], 'recovery-failed')
        self.assertIn('Restoration failed:', read(self.engine.status_path)['error'])
        self.runner.fail=None
        self.engine.recover()
        self.assertEqual(read(self.engine.status_path)['state'],'rolled-back')
        self.assertFalse(self.engine.pending_path.exists())

    def test_rollback_status_interruption_keeps_pending_until_recovery_completes(self):
        record = self.engine.stage('upstream')
        self.engine.apply(record['id'], record['reviewToken'])
        original = self.engine.status
        def status(**values):
            if values.get('state') == 'rolled-back':
                raise InterruptedError('power loss before rollback status publication')
            return original(**values)
        with patch.object(self.engine, 'status', side_effect=status):
            with self.assertRaises(InterruptedError):
                self.engine.rollback()
        self.assertEqual(read(self.engine.pending_path)['phase'], 'recovery')
        self.engine.recover()
        self.assertEqual(read(self.engine.status_path)['state'], 'rolled-back')
        self.assertEqual(config_digest(self.working), self.sentinel)
        self.assertFalse(self.engine.pending_path.exists())

    def test_rollback_interruption_after_pending_removal_keeps_completed_status(self):
        record = self.engine.stage('upstream')
        self.engine.apply(record['id'], record['reviewToken'])
        def interrupt_syncdir(path):
            if Path(path) == self.engine.state:
                raise InterruptedError('power loss after rollback pending removal')
            return syncdir(path)
        with patch('cybexos.engine.syncdir', side_effect=interrupt_syncdir):
            with self.assertRaises(InterruptedError):
                self.engine.rollback()
        self.assertFalse(self.engine.pending_path.exists())
        self.assertEqual(read(self.engine.status_path)['state'], 'rolled-back')
        self.engine.recover()
        self.assertEqual(read(self.engine.status_path)['state'], 'rolled-back')
        self.assertEqual(config_digest(self.working), self.sentinel)

    def test_activation_failure_retains_working_unapplied_personal_changes(self):
        (self.config/'local/new-service.nix').write_text('{ services.example.enable = true; }')
        baseline=config_digest(self.working)
        record=self.engine.stage('local')
        self.runner.fail=lambda args:args==(NEW_SYSTEM+'/bin/switch-to-configuration','test')
        with self.assertRaises(Failure):self.engine.apply(record['id'],record['reviewToken'])
        self.assertEqual(config_digest(self.working),baseline)
        self.assertTrue((self.working/'local/new-service.nix').exists())

    def test_personal_edits_during_activation_remain_working(self):
        record=self.engine.stage('upstream')
        original=self.engine.run
        def run(*args,**kwargs):
            if args==(NEW_SYSTEM+'/sw/bin/cybexos-health','desktop'):
                (self.config/'local/during-activation.nix').write_text('{}')
            return original(*args,**kwargs)
        self.engine.run=run
        with self.assertRaises(Failure):self.engine.apply(record['id'],record['reviewToken'])
        self.assertTrue((self.working/'local/during-activation.nix').exists())

    def test_release_pinning_and_declarations_precede_input_evaluation(self):
        record = self.engine.stage('cybexos')
        calls = self.runner.calls
        prefetch = next(i for i, args in enumerate(calls)
                        if args[:5] == ('nix', 'flake', 'prefetch', '--json', 'github:CybexBV/CybexOS/' + REV_NEW))
        declared = calls.index(('cat', STORE_SOURCE + '/release/compatibility.json'))
        update = next(i for i, args in enumerate(calls) if args[:3] == ('nix', 'flake', 'update'))
        self.assertLess(prefetch, declared)
        self.assertLess(declared, update)
        self.assertEqual(read(self.engine.tx(record['id']) / 'release.json'),
                         release() | {'narHash': NAR_NEW, 'nixpkgs': PIN_NEW})
        self.runner.calls.clear()
        self.engine.channel=lambda max_age=0:(_ for _ in ()).throw(Failure('Release listing unavailable'))
        with self.assertRaises(Failure):self.engine.stage('cybexos')
        self.assertFalse(self.runner.calls)

    def test_serialization_and_secret_source_guard(self):
        with locked(self.engine.state/'operation.lock'):
            with self.assertRaises(Failure):self.engine.stage('upstream')
        (self.config/'secret').write_text('-----BEGIN PRIVATE KEY-----\nsensitive')
        with self.assertRaises(Failure):self.engine.stage('upstream')
        (self.config/'secret').unlink()
        (self.config/'key').symlink_to('/run/secret')
        with self.assertRaises(Failure):self.engine.stage('upstream')


class SourceTests(unittest.TestCase):
    def test_iso_and_entrypoints_use_shared_contract(self):
        for command in ('install','bootstrap'):
            self.assertIn('exec cybex install', (ROOT/command).read_text())
        flake=(ROOT/'flake.nix').read_text()
        self.assertIn('modules = [ module ./nix/modules/installer.nix',flake)
        self.assertIn('cybexos.nixosModules.default',(ROOT/'templates/machine/flake.nix').read_text())


class LiveLifecycleTests(unittest.TestCase):
    def test_desktop_authorization_uses_the_privileged_nixos_wrapper_with_a_hostile_path(self):
        from cybexos import cli
        commands = [
            ['update', 'stage', 'local', '--json'], ['update', 'history', '--json'],
            ['software', 'stage', '{}'], ['maintenance', 'preview'],
            ['config', 'region', 'timezone', 'UTC', '"UTC"'],
            ['update', 'stage', 'both', '--json'], ['update', 'confirm', '--json'],
            ['update', 'discard', '0123456789abcdef0123456789abcdef', '--json'],
            ['update', 'apply', '0123456789abcdef0123456789abcdef', 'f' * 64, '--json'],
            ['update', 'rollback', '--json'],
        ]
        routine = (['update', 'stage', 'both', '--json'], ['update', 'confirm', '--json'],
                   ['update', 'discard', '0123456789abcdef0123456789abcdef', '--json'])
        with tempfile.TemporaryDirectory() as temporary:
            for arguments in commands:
                with self.subTest(arguments=arguments), \
                     patch.object(cli, 'LIVE_MARKER', Path(temporary) / 'absent'), \
                     patch.dict(os.environ, {'PATH': '/nix/store/unprivileged/bin'}), \
                     patch.object(sys, 'argv', ['cybex', *arguments]), \
                     patch.object(cli.os, 'execv', side_effect=SystemExit(0)) as execute, \
                     self.assertRaises(SystemExit) as result:
                    cli.main()
                self.assertEqual(result.exception.code, 0)
                self.assertEqual(execute.call_args.args[0], '/run/wrappers/bin/pkexec')
                self.assertEqual(execute.call_args.args[1][0], '/run/wrappers/bin/pkexec')
                # Reading history and the update steps that install nothing
                # have helpers of their own, which the administrator at the
                # computer runs without a password. Installing still asks.
                helper = ('cybexos-update-records' if arguments[:2] == ['update', 'history']
                          else 'cybexos-update-routine' if arguments in routine else 'cybexos-request')
                self.assertEqual(execute.call_args.args[1][1], '/run/current-system/sw/bin/' + helper)

    def test_update_records_only_read_history_and_one_log(self):
        from cybexos import cli
        tx = '0123456789abcdef0123456789abcdef'
        with tempfile.TemporaryDirectory() as temporary:
            state = Path(temporary)
            (state / 'transactions' / tx).mkdir(parents=True)
            (state / 'transactions' / tx / 'deployment.json').write_text(json.dumps({'id': tx}))
            (state / 'transactions' / tx / 'build.log').write_text('private module diagnostics\n')
            (state / 'transactions' / tx / 'good.json').write_text('{}')

            def run(*arguments, uid=0):
                output = io.StringIO()
                with patch.object(cli, 'LIVE_MARKER', state / 'absent'), patch.object(cli.os, 'geteuid', return_value=uid), \
                     patch.object(sys, 'argv', ['cybexos-update-records', *arguments]), contextlib.redirect_stdout(output):
                    cli.records(state)
                return output.getvalue()

            history = json.loads(run('history'))
            self.assertEqual([(record['id'], record['good'], record['failed']) for record in history], [(tx, True, None)])
            self.assertIn('private module diagnostics', run('log', tx))
            for arguments in (('history', 'extra'), ('log', '../etc'), ('log', tx[:8]), ('stage', 'local'),
                              ('apply', tx, 'f' * 64), ('rollback',), ()):
                with self.subTest(arguments=arguments), self.assertRaises(Failure):
                    run(*arguments)
            with self.assertRaisesRegex(Failure, 'Administrator authentication'):
                run('history', uid=1000)

    def test_update_routine_only_prepares_keeps_and_discards(self):
        from cybexos import cli
        tx = '0123456789abcdef0123456789abcdef'
        with tempfile.TemporaryDirectory() as temporary:
            state = Path(temporary)

            def run(*arguments, uid=0):
                output = io.StringIO()
                with patch.object(cli, 'LIVE_MARKER', state / 'absent'), patch.object(cli.os, 'geteuid', return_value=uid), \
                     patch.object(sys, 'argv', ['cybexos-update-routine', *arguments]), \
                     patch.object(cli.subprocess, 'run') as start, contextlib.redirect_stdout(output):
                    cli.routine(state)
                return json.loads(output.getvalue()), start

            for arguments in (('stage', 'upstream'), ('stage', 'cybexos'), ('stage', 'both'), ('stage', 'firmware'),
                              ('confirm',), ('discard', tx)):
                with self.subTest(arguments=arguments):
                    accepted, start = run(*arguments)
                    self.assertTrue(accepted['accepted'])
                    start.assert_called_once_with(['systemctl', 'start', '--no-block', accepted['unit']], check=True)
                    request = json.loads((state / 'requests' / (accepted['requestId'] + '.json')).read_text())
                    self.assertEqual(request, {'action': arguments[0], 'arguments': list(arguments[1:])})
                    # The next request waits for this one to finish.
                    status = state / 'request-status' / (accepted['requestId'] + '.json')
                    status.write_text(json.dumps(json.loads(status.read_text()) | {'state': 'done'}))
            # Installing, restoring, configuration changes, policy and
            # anything malformed stay behind `cybexos-request` and its password.
            for arguments in (('apply', tx, 'f' * 64), ('rollback',), ('rollback', tx), ('retry-failed', tx),
                              ('stage', 'local'), ('stage', 'both', 'extra'), ('confirm', tx), ('discard',),
                              ('discard', '../etc'), ('channel', 'beta'), ('automatic', 'prepare', 'off'),
                              ('software', '{}'), ('history',), ()):
                with self.subTest(arguments=arguments), self.assertRaisesRegex(Failure, 'Invalid update request'):
                    run(*arguments)
            with self.assertRaisesRegex(Failure, 'Administrator authentication'):
                run('confirm', uid=1000)

    def test_the_change_request_boundary_no_longer_reads_records(self):
        from cybexos import cli
        with tempfile.TemporaryDirectory() as temporary:
            for arguments in (['history'], ['log', '0123456789abcdef0123456789abcdef']):
                with self.subTest(arguments=arguments), patch.object(cli, 'LIVE_MARKER', Path(temporary) / 'absent'), \
                     patch.object(cli.os, 'geteuid', return_value=0), patch.object(cli.subprocess, 'run') as start, \
                     patch.object(sys, 'argv', ['cybexos-request', *arguments]), \
                     self.assertRaisesRegex(Failure, 'Invalid lifecycle request'):
                    cli.request()
                start.assert_not_called()

    def test_live_check_and_status_are_read_only_and_explain_installation(self):
        from cybexos import cli
        with tempfile.TemporaryDirectory() as temporary:
            marker = Path(temporary) / 'installer'
            marker.touch()
            for action in ('check', 'status'):
                output = io.StringIO()
                with self.subTest(action=action, mode='json'), patch.object(cli, 'LIVE_MARKER', marker), \
                     patch.object(sys, 'argv', ['cybex', 'update', action, '--json']), \
                     patch.object(cli.Engine, 'check') as check, patch.object(cli.os, 'execv') as execute, \
                     contextlib.redirect_stdout(output):
                    cli.main()
                    state = json.loads(output.getvalue())
                    self.assertFalse(state['available'])
                    self.assertIn('after installation', state.get('reason', state.get('phase', '')))
                    check.assert_not_called()
                    execute.assert_not_called()
                human = io.StringIO()
                with self.subTest(action=action, mode='human'), patch.object(cli, 'LIVE_MARKER', marker), \
                     patch.object(sys, 'argv', ['cybex', 'update', action]), \
                     patch.object(cli.Engine, 'check') as check, patch.object(cli.os, 'execv') as execute, \
                     contextlib.redirect_stdout(human):
                    cli.main()
                    self.assertIn('after installation', human.getvalue())
                    check.assert_not_called()
                    execute.assert_not_called()

    def test_live_mutations_are_refused_at_cli_request_and_worker_boundaries(self):
        from cybexos import cli
        with tempfile.TemporaryDirectory() as temporary:
            marker = Path(temporary) / 'installer'
            marker.touch()
            for function, arguments in ((cli.main, ['cybex', 'update', 'stage', 'both']),
                                        (cli.request, ['request', 'stage', 'both']),
                                        (cli.admin, ['admin', 'stage', 'both'])):
                with self.subTest(function=function.__name__), patch.object(cli, 'LIVE_MARKER', marker), \
                     patch.object(cli.os, 'geteuid', return_value=0), patch.object(sys, 'argv', arguments), \
                     patch.object(cli.os, 'execv') as execute, patch.object(cli.subprocess, 'run') as run, \
                     self.assertRaisesRegex(Failure, 'after installation'):
                    function()
                execute.assert_not_called()
                run.assert_not_called()


if __name__=='__main__':unittest.main()
