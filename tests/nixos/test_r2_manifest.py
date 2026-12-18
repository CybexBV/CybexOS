"""Unit tests for release/r2_manifest.py: building, signing, verifying and S3 SigV4 signing."""
import datetime
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'lifecycle'))
sys.path.insert(0, str(ROOT / 'release'))

from cybexos import trust  # noqa: E402
from cybexos.common import Failure  # noqa: E402
import r2_manifest  # noqa: E402

NAR_ONE = 'sha256-' + 'A' * 43 + '='
NAR_TWO = 'sha256-' + 'B' * 43 + '='


@unittest.skipUnless(shutil.which('openssl') and shutil.which('git'), 'needs openssl and git')
class R2ManifestTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='cybexos-r2-test-')
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name)
        self.repo = self.base / 'repo'
        self.repo.mkdir()
        self.git('init', '--quiet', '--initial-branch=main')
        self.git('config', 'user.name', 'Test')
        self.git('config', 'user.email', 'test@example.invalid')
        self.priv, self.pub = self.base / 'signing.key', self.base / 'signing.pub'
        subprocess.run(['openssl', 'genpkey', '-algorithm', 'ED25519', '-out', str(self.priv)], check=True, capture_output=True)
        subprocess.run(['openssl', 'pkey', '-in', str(self.priv), '-pubout', '-out', str(self.pub)], check=True, capture_output=True)
        self.keys = {'test-key-1': self.pub.read_text()}

    def git(self, *args):
        return subprocess.run(['git', '-C', str(self.repo), *args], check=True, capture_output=True, text=True).stdout.strip()

    def commit_release(self, version, nixpkgs_rev):
        (self.repo / 'VERSION').write_text(version + '\n')
        lock = {
            'version': 7, 'root': 'root',
            'nodes': {
                'root': {'inputs': {'nixpkgs': 'nixpkgs'}},
                'nixpkgs': {
                    'original': {'type': 'github', 'owner': 'NixOS', 'repo': 'nixpkgs', 'ref': 'nixos-26.11'},
                    'locked': {'type': 'github', 'owner': 'NixOS', 'repo': 'nixpkgs',
                               'rev': nixpkgs_rev, 'narHash': NAR_ONE, 'lastModified': 1796208495},
                },
            },
        }
        (self.repo / 'flake.lock').write_text(json.dumps(lock))
        self.git('add', '.')
        self.git('commit', '--quiet', '-m', f'Release {version}')
        self.git('tag', '-a', 'v' + version, '-m', f'Cybex OS {version}')
        return self.git('rev-parse', 'HEAD')

    def test_build_sign_and_discover_round_trip(self):
        rev1 = self.commit_release('1.0.1', '1' * 40)
        rev2 = self.commit_release('1.0.2', '2' * 40)
        gh_releases = [
            {'tag_name': 'v1.0.2', 'draft': False, 'prerelease': True, 'published_at': '2026-12-09T10:00:00Z',
             'body': '# Cybex OS 1.0.2\n\nBeta change.\n'},
            {'tag_name': 'v1.0.1', 'draft': False, 'prerelease': False, 'published_at': '2026-12-08T10:00:00Z',
             'body': '# Cybex OS 1.0.1\n\nStable change.\n'},
            {'tag_name': 'v1.0.3', 'draft': True, 'prerelease': True, 'published_at': '', 'body': 'Draft'},
            {'tag_name': 'nightly', 'draft': False, 'prerelease': True, 'published_at': '', 'body': 'Ignored'},
        ]
        hashes = {rev1: NAR_ONE, rev2: NAR_TWO}
        manifests, archives = r2_manifest.build_channel_manifests(
            gh_releases, self.repo, archive_dir=self.base / 'archives',
            nar_hash_fn=lambda path: hashes[path.name.removesuffix('.tar.gz')],
        )
        self.assertEqual(set(archives), {rev1, rev2})
        self.assertEqual([r['version'] for r in manifests['beta']['releases']], ['1.0.2', '1.0.1'])
        self.assertEqual([r['version'] for r in manifests['stable']['releases']], ['1.0.1'])

        signed = r2_manifest.sign_and_verify_channels(
            manifests, key_id='test-key-1', private_key_path=self.priv, keys=self.keys,
        )

        class StaticFetch:
            def get(self, url, limit=0, accept=''):
                if url.endswith('/beta.json'):
                    return signed['beta']
                if url.endswith('/stable.json'):
                    return signed['stable']
                raise AssertionError(url)

        beta = trust.discover(StaticFetch(), 'beta', '1.0.0', keys=self.keys)
        self.assertEqual((beta['version'], beta['revision'], beta['narHash']), ('1.0.2', rev2, NAR_TWO))
        self.assertEqual(beta['sourceUrl'], f'https://download.cybex.net/cybexos/src/{rev2}.tar.gz')
        self.assertEqual(beta['nixpkgs']['rev'], '2' * 40)
        self.assertEqual(beta['releases'], ['1.0.2', '1.0.1'])

        stable = trust.discover(StaticFetch(), 'stable', '1.0.0', keys=self.keys)
        self.assertEqual((stable['version'], stable['revision'], stable['narHash']), ('1.0.1', rev1, NAR_ONE))
        self.assertEqual(stable['nixpkgs']['rev'], '1' * 40)

        # Wrong public key fails verification.
        with self.assertRaises(Failure):
            trust.verify_manifest(signed['stable'], 'stable', keys={'other': self.pub.read_text()})

    def test_load_r2_config_uses_default_jurisdiction_endpoint(self):
        env_path = self.base / 'credentials.env'
        env_path.write_text(
            'R2_ACCOUNT_ID=acc123\n'
            'R2_ACCESS_KEY_ID=key123\n'
            'R2_SECRET_ACCESS_KEY=secret123\n'
            'R2_ENDPOINT=https://acc123.eu.r2.cloudflarestorage.com\n'
        )
        cfg = r2_manifest.load_r2_config(credentials_path=env_path)
        self.assertEqual(cfg['endpoint'], 'https://acc123.r2.cloudflarestorage.com')
        self.assertEqual(cfg['bucket'], 'cybexos-downloads')

    def test_sigv4_headers_format(self):
        now = datetime.datetime(2026, 12, 9, 12, 0, 0, tzinfo=datetime.UTC)
        url, headers = r2_manifest._sigv4_headers(
            'PUT', 'https://acc123.r2.cloudflarestorage.com', 'cybexos-downloads',
            'cybexos/channels/stable.json', 'AKID', 'SECRET', r2_manifest.EMPTY_SHA256,
            extra_headers={'content-type': 'application/json', 'cache-control': 'public, max-age=60'},
            now=now,
        )
        self.assertEqual(url, 'https://acc123.r2.cloudflarestorage.com/cybexos-downloads/cybexos/channels/stable.json')
        self.assertIn('Credential=AKID/20261209/auto/s3/aws4_request', headers['Authorization'])
        self.assertIn('SignedHeaders=cache-control;content-type;host;x-amz-content-sha256;x-amz-date', headers['Authorization'])


def release(ver, prerelease=False, draft=False):
    return {'tag_name': 'v' + ver, 'prerelease': prerelease, 'draft': draft}


class WaitForReleasesTests(unittest.TestCase):
    """GitHub can list releases without one created seconds earlier (1.0.70 left the beta channel that way)."""

    def wait(self, listings, expected, timeout=30):
        reads, slept, now = [], [], [0.0]

        def read_listing():
            reads.append(1)
            return listings[min(len(reads), len(listings)) - 1]

        def sleep(seconds):
            slept.append(seconds)
            now[0] += seconds

        listing = r2_manifest.wait_for_releases(read_listing, expected, timeout=timeout, interval=10,
                                                sleep=sleep, clock=lambda: now[0], say=lambda _: None)
        return listing, len(reads), slept

    def test_channels_list_published_releases_and_stable_only_final_ones(self):
        channels = r2_manifest.channel_versions([
            release('1.0.70'), release('1.0.71', prerelease=True), release('1.0.72', draft=True),
            release('1.0.73-beta.1'), {'tag_name': 'nightly', 'draft': False, 'prerelease': True}])
        self.assertEqual(channels, {'beta': {'1.0.70', '1.0.71', '1.0.73-beta.1'}, 'stable': {'1.0.70'}})

    def test_a_listing_that_already_has_the_release_is_used_at_once(self):
        listing = [release('1.0.71', prerelease=True)]
        self.assertEqual(self.wait([listing], [('beta', '1.0.71')]), (listing, 1, []))

    def test_a_stale_listing_is_read_again_until_it_has_the_release(self):
        stale, fresh = [release('1.0.70', prerelease=True)], [release('1.0.71', prerelease=True)]
        listing, reads, slept = self.wait([stale, stale, fresh], [('beta', '1.0.71')])
        self.assertEqual((listing, reads, slept), (fresh, 3, [10, 10]))

    def test_a_promotion_waits_until_the_release_is_no_longer_a_prerelease(self):
        before, after = [release('1.0.71', prerelease=True)], [release('1.0.71')]
        listing, reads, _ = self.wait([before, after], [('stable', '1.0.71')])
        self.assertEqual((listing, reads), (after, 2))

    def test_a_release_that_never_appears_fails_without_a_listing(self):
        stale = [release('1.0.70', prerelease=True)]
        with self.assertRaises(Failure) as caught:
            self.wait([stale], [('beta', '1.0.71'), ('stable', '1.0.71')], timeout=25)
        self.assertIn('lacks 1.0.71 on beta, 1.0.71 on stable after 25 s; nothing was uploaded', str(caught.exception))


if __name__ == '__main__':
    unittest.main()
