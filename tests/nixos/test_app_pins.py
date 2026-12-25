"""Machine-managed upstream app pin discovery, verification, staging and fallback."""
import base64
from email.utils import formatdate
import hashlib
import json
from pathlib import Path
import shutil
import tempfile
import threading
import time
from types import SimpleNamespace
import unittest
from unittest.mock import patch

import test_lifecycle as lifecycle
from cybexos import app_pins, automatic, cli, cli_format, closure
from cybexos.common import CommandFailure, Failure, atomic, locked
from cybexos.engine import NotBuilt
from test_tools import Key

CHROME_DIGEST = 'ab' * 32
BRAVE_DIGEST = '12' * 32
CLAUDE_BINARY = 'cd' * 32
CLAUDE_PACKED = 'ef' * 32
FOLIO_SHA = '4' * 40
FOLIO_SRI = 'sha256-' + base64.b64encode(b'\x11' * 32).decode()
CLAUDE_BASE = 'https://downloads.claude.ai/claude-code-releases'


def sri(hex_digest):
    return 'sha256-' + base64.b64encode(bytes.fromhex(hex_digest)).decode()


def software_manifest(packages):
    return {
        'schema': 1,
        'selected': [],
        'packages': [
            {'name': name, 'version': ver, 'path': '/nix/store/' + 'a' * 32 + f'-{name}-{ver}',
             'description': '', 'attributes': [], 'origins': ['cybexos'], 'managedElsewhere': True}
            | ({'pin': name} if name in app_pins.FROM_NIXPKGS else {})
            for name, ver in packages.items()
        ],
    }


def claude_manifest(ver, binary, checksum):
    return json.dumps({
        'version': ver,
        'buildDate': '2026-12-08T00:00:00Z',
        'platforms': {'linux-x64': {'binary': binary, 'checksum': checksum, 'size': 1}},
    }).encode()


def chrome(ver, digest=CHROME_DIGEST):
    return {'version': ver, 'hash': sri(digest), 'url':
            f'https://dl.google.com/linux/chrome/deb/pool/main/g/google-chrome-stable/google-chrome-stable_{ver}-1_amd64.deb'}


def brave(ver, digest=BRAVE_DIGEST):
    return {'version': ver, 'hash': sri(digest), 'url':
            f'https://github.com/brave/brave-browser/releases/download/v{ver}/brave-origin_{ver}_amd64.deb'}


class FakeFetcher:
    def __init__(self):
        self.tags = {}
        self.urls = {}
        self.errors = {}
        self.seen = app_pins.SignedDates()

    def latest_tag(self, repository, *, max_age=None):
        del max_age
        if repository in self.errors:
            raise self.errors[repository]
        if repository not in self.tags:
            raise Failure(f'not recorded: {repository}')
        return self.tags[repository]

    def get(self, url, *, limit=2 * 1024 * 1024, accept='*/*', max_age=None):
        del limit, accept, max_age
        app_pins.https(url)
        if url in self.errors:
            raise self.errors[url]
        if url not in self.urls:
            raise Failure(f'not recorded: {url}')
        return self.urls[url]

    def text(self, url, *, max_age=None):
        return self.get(url, max_age=max_age).decode()


class AppPinVerificationTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-app-pins-')
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.software = self.root / 'software.json'
        self.state = self.root / 'state'
        self.state.mkdir()
        self.fetcher = FakeFetcher()

    def test_discover_only_checks_installed_apps_and_skips_current(self):
        atomic(self.software, software_manifest({'folio': '0.7.5', 'brave-origin': '1.99.55', 'codex': '0.172.0'}))
        self.fetcher.tags['omacom/folio'] = 'v0.8.0'
        self.fetcher.tags['brave/brave-browser'] = 'v1.99.55'
        result = app_pins.discover(self.root / 'cache', self.software, state=self.state, fetcher=self.fetcher)
        self.assertEqual(result['state'], 'available')
        self.assertEqual(result['available'], 'folio=0.8.0')
        self.assertEqual(result['updates'], [
            {'name': 'folio', 'title': 'Files', 'installed': '0.7.5', 'available': '0.8.0', 'tag': 'v0.8.0'},
        ])

    def test_one_unreachable_app_does_not_block_other_apps(self):
        atomic(self.software, software_manifest({'folio': '0.7.5', 'omasnap': '1.25.0', 'omawrite': '0.4.0'}))
        self.fetcher.errors['omacom/folio'] = Failure('App release endpoint unreachable.')
        self.fetcher.tags['omacom/omasnap'] = 'v1.27.0'
        self.fetcher.tags['omacom/omawrite'] = 'v0.5.0'
        result = app_pins.discover(self.root / 'cache', self.software, state=self.state, fetcher=self.fetcher)
        self.assertEqual(result['state'], 'available')
        self.assertEqual(result['available'], 'omasnap=1.27.0,omawrite=0.5.0')
        self.assertIn('folio', result['errors'])

    def test_ardia_nightly_follows_its_feed_and_the_stable_releases_in_between(self):
        newer = app_pins.newer
        self.assertTrue(newer('0.2.53', '0.2.53-nightly.9'))
        self.assertFalse(newer('0.2.53-nightly.9', '0.2.53'))
        self.assertTrue(newer('0.2.53-nightly.10', '0.2.53-nightly.9'))
        self.assertTrue(newer('0.2.54-nightly.1', '0.2.53'))
        base = 'https://github.com/ardia-browser/ardia/releases/download'
        def sums(ver):
            return f'{base}/v{ver}/Ardia-{ver}-linux-x64.tar.xz.sha256'
        item = '<sparkle:shortVersionString>{}</sparkle:shortVersionString>'
        self.fetcher.urls[app_pins.Ardia.feed] = ''.join(map(item.format, (
            '0.2.52', '0.2.53-nightly.9', '0.2.53-nightly.10', '0.2.53-nightly.11', '9.9.9-rc.1'))).encode()
        # nightly.11 is listed, but its Linux download is not there yet.
        self.fetcher.urls[sums('0.2.53-nightly.10')] = f'{BRAVE_DIGEST}  Ardia-0.2.53-nightly.10-linux-x64.tar.xz\n'.encode()
        self.fetcher.tags['ardia-browser/ardia'] = 'v0.2.52'
        atomic(self.software, software_manifest({'ardia-nightly': '0.2.53-nightly.9'}))
        found = app_pins.discover(self.root / 'cache', self.software, state=self.state, fetcher=self.fetcher)
        self.assertEqual(found['available'], 'ardia-nightly=0.2.53-nightly.10')
        pins, failed = app_pins.resolve_updates(self.root / 'cache', self.software, None, state=self.state, fetcher=self.fetcher)
        self.assertEqual((pins, failed), ({'ardia-nightly': {
            'version': '0.2.53-nightly.10', 'hash': sri(BRAVE_DIGEST),
            'url': f'{base}/v0.2.53-nightly.10/Ardia-0.2.53-nightly.10-linux-x64.tar.xz'}}, {}))
        self.assertEqual(app_pins.prune_pins(pins, {'ardia-nightly': '0.2.53'}), {}, 'the release it led to is newer')
        with self.assertRaisesRegex(Failure, 'Invalid version'):
            app_pins.validate_pin('ardia', pins['ardia-nightly'])
        # Stable never sees the nightlies.
        atomic(self.software, software_manifest({'ardia': '0.2.52'}))
        self.assertEqual(app_pins.discover(self.root / 'cache', self.software, state=self.state, fetcher=self.fetcher)['state'], 'current')
        self.fetcher.urls[sums('0.2.53-nightly.10')] = b'<html>'
        with self.assertRaisesRegex(Failure, 'checksum file is invalid'):
            app_pins.APPS['ardia-nightly'].resolve({'version': '0.2.53-nightly.10'}, self.fetcher, None)

    def test_codex_and_brave_verify_vendor_checksum_files(self):
        codex = app_pins.TOOLS['codex']
        sums_url = 'https://github.com/openai/codex/releases/download/rust-v0.175.0/codex-package_SHA256SUMS'
        self.fetcher.urls[sums_url] = f'{CHROME_DIGEST}  codex-package-x86_64-unknown-linux-musl.tar.gz\n'.encode()
        archive = 'https://github.com/openai/codex/releases/download/rust-v0.175.0/codex-package-x86_64-unknown-linux-musl.tar.gz'
        with self.assertRaisesRegex(Failure, 'not recorded'):  # The checksum alone is not enough.
            codex.resolve({'version': '0.175.0', 'tag': 'rust-v0.175.0'}, self.fetcher, None)
        self.fetcher.urls[archive + '.sigstore'] = b'signed'
        with patch('cybexos.sigstore.verify') as verify:
            pin = codex.resolve({'version': '0.175.0', 'tag': 'rust-v0.175.0'}, self.fetcher, None)
        verify.assert_called_once_with(b'signed', CHROME_DIGEST, 'https://github.com/openai/codex/.github/workflows/'
                                                                 'rust-release.yml@refs/tags/rust-v0.175.0')
        self.assertEqual(pin, {
            'version': '0.175.0',
            'url': 'https://github.com/openai/codex/releases/download/rust-v0.175.0/codex-package-x86_64-unknown-linux-musl.tar.gz',
            'sha256': CHROME_DIGEST,
        })
        self.fetcher.urls[sums_url] = b'not-a-digest  codex-package-x86_64-unknown-linux-musl.tar.gz\n'
        with self.assertRaisesRegex(Failure, 'no valid entry'):
            codex.resolve({'version': '0.175.0', 'tag': 'rust-v0.175.0'}, self.fetcher, None)

        brave = app_pins.APPS['brave-origin']
        bsums_url = 'https://github.com/brave/brave-browser/releases/download/v1.101.0/brave-origin_1.101.0_amd64.deb.sha256'
        self.fetcher.urls[bsums_url] = f'{BRAVE_DIGEST}  brave-origin_1.101.0_amd64.deb\n'.encode()
        bpin = brave.resolve({'version': '1.101.0', 'tag': 'v1.101.0'}, self.fetcher, None)
        self.assertEqual(bpin, {
            'version': '1.101.0',
            'url': 'https://github.com/brave/brave-browser/releases/download/v1.101.0/brave-origin_1.101.0_amd64.deb',
            'hash': sri(BRAVE_DIGEST),
        })
        self.fetcher.urls[bsums_url] = f'{BRAVE_DIGEST}  wrong-file.deb\n'.encode()
        with self.assertRaisesRegex(Failure, 'checksum file is invalid'):
            brave.resolve({'version': '1.101.0', 'tag': 'v1.101.0'}, self.fetcher, None)

    def test_claude_code_requires_valid_openpgp_signatures(self):
        claude = app_pins.TOOLS['claude-code']
        binary = claude_manifest('2.1.340', 'claude', CLAUDE_BINARY)
        packed = claude_manifest('2.1.340', 'claude.zst', CLAUDE_PACKED)
        self.fetcher.urls.update({
            claude.key: b'key',
            f'{CLAUDE_BASE}/2.1.340/manifest.json': binary,
            f'{CLAUDE_BASE}/2.1.340/manifest.json.sig': b'sig-bin',
            f'{CLAUDE_BASE}/2.1.340/manifest.zst.json': packed,
            f'{CLAUDE_BASE}/2.1.340/manifest.zst.json.sig': b'sig-packed',
        })
        with patch.object(app_pins, 'signed', return_value=True):
            entries = claude.signed_entries('2.1.340', self.fetcher)
        self.assertEqual([(entry['binary'], entry['checksum']) for entry in entries],
                         [('claude', CLAUDE_BINARY), ('claude.zst', CLAUDE_PACKED)])
        with patch.object(app_pins, 'signed', return_value=False):
            with self.assertRaisesRegex(Failure, 'not signed'):
                claude.signed_entries('2.1.340', self.fetcher)

    def test_github_source_resolves_peeled_annotated_tag_via_git_ls_remote(self):
        folio = app_pins.APPS['folio']
        tag_sha = '3' * 40
        calls = []

        def fake_run(*args, **kwargs):
            del kwargs
            calls.append(args)
            if args[:2] == ('git', 'ls-remote'):
                return f'{tag_sha}\trefs/tags/v0.8.0\n{FOLIO_SHA}\trefs/tags/v0.8.0^{{}}\n'
            return json.dumps({'hash': FOLIO_SRI, 'storePath': '/nix/store/' + 'b' * 32 + '-folio'})

        pin = folio.resolve({'version': '0.8.0', 'tag': 'v0.8.0'}, self.fetcher, fake_run)
        self.assertEqual(pin, {
            'version': '0.8.0',
            'url': f'https://codeload.github.com/omacom/folio/tar.gz/{FOLIO_SHA}',
            'hash': FOLIO_SRI,
        })
        self.assertEqual(calls[0][:3], ('git', 'ls-remote', 'https://github.com/omacom/folio.git'))
        self.assertEqual(calls[1][:4], ('nix', 'store', 'prefetch-file', '--json'))

    def test_ensure_config_wires_existing_machine_flake_and_refuses_custom(self):
        cfg = self.root / 'nixos'
        cfg.mkdir()
        (cfg / 'flake.nix').write_text('modules = [ cybexos.nixosModules.default ./settings.nix ./local ];\n')
        app_pins.write_pins(cfg, {'folio': {'version': '0.8.0', 'url': f'https://codeload.github.com/omacom/folio/tar.gz/{FOLIO_SHA}', 'hash': FOLIO_SRI}})
        self.assertIn('./settings.nix ./app-pins.nix', (cfg / 'flake.nix').read_text())
        self.assertTrue((cfg / 'app-pins.nix').exists())
        self.assertEqual(app_pins.read_pins(cfg)['folio']['version'], '0.8.0')
        # Pruning drops entries <= release default.
        self.assertEqual(app_pins.prune_pins(app_pins.read_pins(cfg), {'folio': '0.8.0'}), {})
        # Custom flake without ./settings.nix is left untouched.
        custom = self.root / 'custom'
        custom.mkdir()
        original = 'modules = [ cybexos.nixosModules.default ./my-custom.nix ];\n'
        (custom / 'flake.nix').write_text(original)
        with self.assertRaisesRegex(Failure, 'app-pins.nix'):
            app_pins.ensure_config(custom)
        self.assertEqual((custom / 'flake.nix').read_text(), original)

    def test_failed_pins_are_skipped_until_newer_version_or_release_changes(self):
        atomic(self.software, software_manifest({'folio': '0.7.5'}))
        self.fetcher.tags['omacom/folio'] = 'v0.8.0'
        app_pins.remember_failure(self.state, 'folio', '0.8.0', 'patch failed', release_version='1.0.61')
        skipped = app_pins.discover(self.root / 'cache', self.software, state=self.state, release_version='1.0.61', fetcher=self.fetcher)
        self.assertEqual(skipped['state'], 'current')
        self.assertEqual(skipped['skipped'][0]['version'], '0.8.0')
        # A newer Cybex OS release retries the same upstream version.
        retried = app_pins.discover(self.root / 'cache', self.software, state=self.state, release_version='1.0.62', fetcher=self.fetcher)
        self.assertEqual(retried['state'], 'available')
        # Or a newer upstream version retries on the same Cybex OS release.
        self.fetcher.tags['omacom/folio'] = 'v0.8.1'
        newer = app_pins.discover(self.root / 'cache', self.software, state=self.state, release_version='1.0.61', fetcher=self.fetcher)
        self.assertEqual(newer['state'], 'available')
        self.assertEqual(newer['available'], 'folio=0.8.1')


@unittest.skipUnless(shutil.which('gpg'), 'gpg is not installed')
class SignedPackageListTests(unittest.TestCase):
    """Google Chrome and 1Password: key, signed list, its date, index, package."""
    NOW = 1_800_000_000

    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-apt-')
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.key = Key('Vendor')
        self.fetcher = FakeFetcher()
        self.fetcher.seen = app_pins.SignedDates(self.root, record=True)
        for name in app_pins.FROM_NIXPKGS:
            self.enterContext(patch.object(app_pins.APPS[name], 'fingerprint', self.key.fingerprint))
        self.enterContext(patch.object(app_pins.time, 'time', lambda: self.NOW))

    def publish(self, name='google-chrome', ver='159.0.8154.112-1', *, date=NOW, key=None, index=None, listed=None,
                extra='', message=None, **changes):
        app = app_pins.APPS[name]
        fields = {'Package': app.package, 'Version': ver, 'Architecture': 'amd64', 'Filename': app.filename.format(ver),
                  'SHA256': CHROME_DIGEST} | changes
        other = 'Package: google-chrome-beta\nVersion: 999.0.0.0-1\nArchitecture: amd64\nFilename: beta.deb\nSHA256: 00\n\n'
        body = (other + ''.join(f'{field}: {value}\n' for field, value in fields.items()) if index is None else index).encode()
        text = (f'Origin: Vendor\nDate: {formatdate(date, usegmt=True)}\n{extra}MD5Sum:\n {"0" * 32} 1 {app.index}\nSHA256:\n '
                + (listed or f'{hashlib.sha256(body).hexdigest()} {len(body)} {app.index}') + '\n').encode()
        self.fetcher.urls |= {app.key: self.key.public, f'{app.base}/dists/stable/{app.index}': body,
                              f'{app.base}/dists/stable/InRelease': (message or (key or self.key).clear)(text)}
        return app

    def resolve(self, app):
        info = app.latest(self.fetcher)
        return app_pins.validate_pin(app.name, app.resolve(info, self.fetcher, None))

    def test_the_signed_package_is_pinned_with_its_own_checksum(self):
        self.assertEqual(self.resolve(self.publish()), chrome('159.0.8154.112'))
        self.assertEqual(self.resolve(self.publish('1password', '8.12.50')), {
            'version': '8.12.50', 'hash': sri(CHROME_DIGEST),
            'url': 'https://downloads.1password.com/linux/debian/amd64/pool/main/1/1password/1password-8.12.50.amd64.deb'})

    def test_everything_unsigned_or_unexpected_is_refused(self):
        self.enterContext(patch.object(app_pins, 'read', app_pins.read))
        app = app_pins.CHROME
        cases = {
            'not signed by its pinned release key': [
                {'key': Key('Somebody')}, {'message': lambda text: text},
                {'message': lambda text: self.key.clear(text).replace(b'Origin: Vendor', b'Origin: Forger')},
                {'message': lambda text: self.key.clear(text) + self.key.clear(text)}],
            'differs from its signed list': [{'listed': f'{"0" * 64} 5 {app.index}'}],
            'names no package index': [{'listed': f'{"0" * 64} 5 main/other/Packages'}, {'listed': f'zz 5 {app.index}'}],
            'does not list google-chrome-stable': [{'index': 'Package: other\n'}, {'Architecture': 'arm64'}],
            'Unexpected Google Chrome version': [{'ver': '159.0.8154.112'}, {'ver': '159.0-1'}, {'ver': '../../x-1'}],
            'package file': [{'Filename': 'pool/main/g/google-chrome-stable/../../evil.deb'}, {'Filename': 'https://example.com/x.deb'}],
            'Invalid SHA-256 digest': [{'SHA256': 'no'}, {'SHA256': 'ab' * 20}],
            'out of date': [{'date': self.NOW - 31 * 24 * 3600},
                            {'extra': f'Valid-Until: {formatdate(self.NOW - 60, usegmt=True)}\n'}],
            'no valid date': [{'date': self.NOW + 2 * 24 * 3600}],
            'repeats Date': [{'extra': f'Date: {formatdate(self.NOW, usegmt=True)}\n'}],
            'no valid Valid-Until': [{'extra': 'Valid-Until: whenever\n'}],
        }
        for reason, variants in cases.items():
            for changes in variants:
                with self.subTest(reason=reason, changes=str(changes)[:80]):
                    self.publish(**changes)
                    with self.assertRaisesRegex(Failure, reason):
                        self.resolve(app)
        # Text around the signed part is never read.
        self.publish(message=lambda text: b'SHA256:\n forged 1 main/binary-amd64/Packages\n' + self.key.clear(text))
        self.assertEqual(self.resolve(app)['version'], '159.0.8154.112')

    def test_a_replayed_list_is_refused_and_the_newest_seen_is_remembered(self):
        app = self.publish('1password', '8.12.50', date=self.NOW - 1000)
        self.assertEqual(app.latest(self.fetcher)['version'], '8.12.50')
        self.publish('1password', '8.12.46', date=self.NOW - 5000)
        with self.assertRaisesRegex(Failure, 'older than one already used'):
            app.latest(self.fetcher)
        self.publish('1password', '8.12.50', date=self.NOW - 1000)
        self.assertEqual(app.latest(self.fetcher)['version'], '8.12.50')
        # 1Password signs again only with a release, which can be weeks apart.
        (self.root / app_pins.SIGNED_DATES).unlink()
        self.publish('1password', '8.12.50', date=self.NOW - 100 * 24 * 3600)
        self.assertEqual(app.latest(self.fetcher)['version'], '8.12.50')

    def test_only_an_update_moves_the_newest_date_and_every_check_reads_it(self):
        atomic(self.root / 'software.json', software_manifest({'1password': '8.12.46'}))
        accepted = []

        def fetcher(cache, max_age=0, seen=None):
            self.fetcher.seen = seen
            accepted.append(seen.record)
            return self.fetcher

        self.enterContext(patch.object(app_pins, 'PinFetcher', fetcher))
        arguments = (self.root / 'cache', self.root / 'software.json')
        self.publish('1password', '8.12.50', date=self.NOW - 1000)
        # What the desktop saw is not kept, so it can neither replay nor block.
        self.assertEqual(app_pins.discover(*arguments, state=self.root)['available'], '1password=8.12.50')
        self.assertFalse((self.root / app_pins.SIGNED_DATES).exists())
        pins, failed = app_pins.resolve_updates(*arguments, None, state=self.root)
        self.assertEqual((sorted(pins), failed, accepted), (['1password'], {}, [False, True]))
        self.assertEqual(json.loads((self.root / app_pins.SIGNED_DATES).read_text()), {'1password': self.NOW - 1000})
        # An older one is then refused by both, from any cache.
        self.publish('1password', '8.12.48', date=self.NOW - 2000)
        self.assertIn('older than one already used', app_pins.discover(*arguments, state=self.root)['error'])
        self.assertEqual(app_pins.resolve_updates(*arguments, None, state=self.root), ({}, {}))
        # Two updates at once can't both write it, and a damaged one stops them.
        self.publish('1password', '8.12.50', date=self.NOW)
        with locked(self.root / 'signed-lists.lock'):
            self.assertEqual(app_pins.resolve_updates(*arguments, None, state=self.root), ({}, {}))
        (self.root / app_pins.SIGNED_DATES).write_text('{"1password": "x"}')
        self.assertEqual(app_pins.resolve_updates(*arguments, None, state=self.root), ({}, {}))

    def test_two_signed_lists_read_at_once_both_count(self):
        atomic(self.root / 'software.json', software_manifest({'1password': '8.12.46', 'google-chrome': '158.0.1.1'}))
        both, slow = threading.Barrier(2, timeout=5), app_pins.SignedDates._dates

        def dates(seen):
            time.sleep(.05)
            return slow(seen)

        original = self.fetcher.get

        def get(url, **options):
            if url.endswith('InRelease') and options.get('max_age') is None:
                both.wait()
            return original(url, **options)

        self.publish('1password', '8.12.50')
        self.publish()
        with patch.object(app_pins.SignedDates, '_dates', dates), patch.object(self.fetcher, 'get', get):
            pins, failed = app_pins.resolve_updates(self.root, self.root / 'software.json', None, fetcher=self.fetcher)
        self.assertEqual((sorted(pins), failed), (['1password', 'google-chrome'], {}))

    def test_a_malformed_list_stays_that_apps_own_fault(self):
        atomic(self.root / 'software.json', software_manifest({'1password': '8.12.46', 'brave-origin': '1.99.55', 'folio': '0.7.5'}))
        self.fetcher.tags = {'brave/brave-browser': 'v1.99.60', 'omacom/folio': 'v0.8.0'}
        sums = brave('1.99.60')['url'] + '.sha256'
        for body in (b'\xff\xfe', b'', None):
            with self.subTest(body=body):
                self.fetcher.urls = {sums: b'\xff\xfe not text'}
                self.publish('1password', index='Package: 1password\nArchitecture: amd64\nVersion: \u0660\n')
                with patch.object(app_pins, 'clearsigned', return_value=b'SHA256:\n \n\nDate: ' + (body or b'0')):
                    found = app_pins.discover(self.root, self.root / 'software.json', fetcher=self.fetcher)
                    self.assertEqual(found['available'], 'brave-origin=1.99.60,folio=0.8.0')
                    pins, failed = app_pins.resolve_updates(self.root, self.root / 'software.json', lambda *a, **k: (
                        f'{FOLIO_SHA}\trefs/tags/v0.8.0' if a[0] == 'git' else json.dumps({'hash': FOLIO_SRI})), fetcher=self.fetcher)
                self.assertEqual((sorted(pins), sorted(failed)), (['folio'], ['brave-origin']))
        # Nor does a damaged note in the cache stop anything for good.
        cache = app_pins.PinFetcher(self.root / 'pages')
        for note in ('x', '[]'):
            for page in (self.root / 'pages').glob('*'):
                page.unlink()
            name = hashlib.sha256(b'*/* https://github.com/x').hexdigest()
            (self.root / 'pages' / (name + '.json')).write_text(note)
            response = SimpleNamespace(read=lambda _: b'\xff', headers={}, url='')
            with patch.object(app_pins, 'open_trusted') as opened:
                opened.return_value.__enter__.return_value = response
                self.assertEqual(cache.get('https://github.com/x'), b'\xff')
                with self.assertRaisesRegex(Failure, 'not text'):
                    cache.text('https://github.com/x', max_age=0)

    def test_an_expired_or_revoked_key_no_longer_counts(self):
        app = self.publish()
        for status in ('EXPKEYSIG', 'REVKEYSIG', 'EXPSIG'):
            lines = f'[GNUPG:] {status} 0 x\n[GNUPG:] VALIDSIG {self.key.fingerprint} 2027 1 0 4 0 1 8 01 {self.key.fingerprint}\n'
            with self.subTest(status=status), patch('subprocess.run', return_value=SimpleNamespace(returncode=0, stdout=lines)), \
                    patch.object(Path, 'write_bytes'), self.assertRaisesRegex(Failure, 'not signed'):
                app.latest(self.fetcher)

    def test_a_list_published_between_the_two_downloads_is_asked_for_again(self):
        app = self.publish()
        url = f'{app.base}/dists/stable/{app.index}'
        fresh, asked = self.fetcher.urls[url], []

        def get(address, *, max_age=None, **_):
            asked.append((address, max_age))
            return b'yesterday' if address == url and max_age != 0 else self.fetcher.urls[address]

        with patch.object(self.fetcher, 'get', get):
            self.assertEqual(app.latest(self.fetcher)['version'], '159.0.8154.112')
        self.assertEqual(asked[-1], (url, 0))
        self.assertNotEqual(fresh, b'yesterday')

    def test_only_the_copy_cybex_os_installs_is_followed(self):
        manifest = software_manifest({'google-chrome': '158.0.1.1', '1password': '8.12.46'})
        path = self.root / 'software.json'
        atomic(path, manifest)
        self.assertEqual(app_pins.installed_apps(path), {'google-chrome': '158.0.1.1', '1password': '8.12.46'})
        for package in manifest['packages']:
            del package['pin']  # a personal module's own pkgs.google-chrome
        atomic(path, manifest)
        self.assertEqual(app_pins.installed_apps(path), {})
        # Ardia from its maker's flake has the name of Cybex OS's own.
        for origins, found in ((['personal'], {}), (['software'], {'ardia': '0.2.52'}), (['personal', 'software'], {'ardia': '0.2.52'})):
            atomic(path, {'schema': 1, 'packages': [{'name': 'ardia', 'version': '0.2.52', 'origins': origins}]})
            self.assertEqual(app_pins.installed_apps(path), found)


class AutomaticAppTests(unittest.TestCase):
    def setUp(self):
        lifecycle.EngineTests.setUp(self)
        self.diff = 'google-chrome: 158.0.1.1 → 159.0.1.1, 1.5 MiB\nbrave-origin: 1.99.55 → 1.99.60, 83.2 KiB\n'
        self.old = {'google-chrome': '158.0.1.1', 'brave-origin': '1.99.55'}
        self.new = {'google-chrome': '159.0.1.1', 'brave-origin': '1.99.60'}
        self.pins = {'google-chrome': chrome('159.0.1.1'), 'brave-origin': brave('1.99.60')}
        for directory in (self.working, self.engine.state / 'deployed'):
            (directory / 'flake.nix').write_text('modules = [ ./settings.nix ./app-pins.nix ];')
            app_pins.write_pins(directory, {})
        self.engine.run = lambda *args, **kwargs: self.run_command(*args, **kwargs)
        self.enterContext(patch('cybexos.activation.boot_path', return_value=['same boot']))
        self.resolve = self.enterContext(patch.object(app_pins, 'resolve_updates', return_value=(self.pins, {})))
        self.firmware = self.enterContext(patch('cybexos.engine.firmware.discover'))

    def run_command(self, *args, **kwargs):
        if args[:3] == ('nix', 'store', 'diff-closures'):
            return self.diff
        if args[0] == 'cat' and args[1].endswith('/software.json'):
            return json.dumps(software_manifest(self.new if args[1].startswith(lifecycle.NEW_SYSTEM) else self.old))
        if args[0] == 'cat' and args[1].endswith('/components.json'):
            return json.dumps({'schema': 1, 'components': {'kernel': '6.12.58'}})
        return self.runner(*args, **kwargs)

    def update(self, *, background=True, consent=True, alike=True):
        # The two systems of this test exist in name only (test_closure.py).
        if alike:
            self.compared = self.enterContext(patch('cybexos.closure.only_apps'))
        state = self.engine.state
        if consent:
            automatic.choose(state, 'apps', True)
        with patch('cybexos.cli.subprocess.run'):
            if background:
                discovery = {'upstream': {}, 'cybexos': {},
                             'apps': {'state': 'available', 'available': 'brave-origin=1.99.60,google-chrome=159.0.1.1'}}
                request = automatic.prepare(self.engine, cli.enqueue_update, lambda: cli.update_status(state, self.working),
                                            lifecycle.config_digest, discover=lambda: discovery, is_metered=lambda: False)
            else:
                request = cli.enqueue_update(state, 'stage', ['apps'])
        cli.run_update(self.engine, request['requestId'])
        self.firmware.assert_not_called()
        return cli.update_status(state, self.working)

    def test_background_request_installs_verified_apps_through_activation_and_health(self):
        status = self.update()
        self.assertEqual(status['state'], 'done')
        self.assertEqual(status['request']['state'], 'done')
        self.assertIsNone(status['restartRecommended'])
        self.assertEqual(app_pins.read_pins(self.working), self.pins)
        self.assertGreater(self.resolve.call_args.kwargs['max_age'], 0)
        for mode in ('system', 'desktop'):
            self.assertIn((lifecycle.NEW_SYSTEM + '/sw/bin/cybexos-health', mode), self.runner.calls)
        self.assertFalse(self.engine.pending_path.exists())
        self.assertEqual(self.compared.call_args.args[2:], (lifecycle.NEW_SYSTEM, {
            'google-chrome': {'before': '158.0.1.1', 'after': '159.0.1.1', 'names': {'google-chrome'}},
            'brave-origin': {'before': '1.99.55', 'after': '1.99.60', 'names': {'brave-origin'}}}))

    def test_systems_that_cannot_be_compared_wait_whatever_the_summary_says(self):
        for summary in ('', 'nothing it knows', self.diff):
            with self.subTest(summary=summary):
                self.diff = summary
                self.assertEqual(self.update(alike=False)['state'], 'ready')
                record = next((self.engine.state / 'transactions').glob('*/build.log'))
                self.assertIn('waits for its review', record.read_text())
                self.engine.discard(cli.update_status(self.engine.state, self.working)['transaction'])
                (self.engine.state / automatic.LAST_RUN).unlink()

    def test_apps_without_their_makers_word_wait_for_a_click(self):
        self.diff = 'folio: 0.7.5 → 0.8.0\n'
        self.old, self.new = {'folio': '0.7.5'}, {'folio': '0.8.0'}
        folio = {'version': '0.8.0', 'url': f'https://codeload.github.com/omacom/folio/tar.gz/{FOLIO_SHA}', 'hash': FOLIO_SRI}
        self.resolve.return_value = ({'folio': folio}, {})
        self.assertEqual(self.update()['state'], 'ready')
        self.assertEqual(app_pins.VOUCHED, app_pins.APPS.keys() - {'folio', 'omasnap', 'omawrite'})

    def test_an_app_without_it_does_not_hold_the_others_back(self):
        folio = {'version': '0.8.0', 'url': f'https://codeload.github.com/omacom/folio/tar.gz/{FOLIO_SHA}', 'hash': FOLIO_SRI}
        self.resolve.return_value = (self.pins | {'folio': folio}, {})
        self.assertEqual(self.update()['state'], 'done')
        self.assertEqual(sorted(app_pins.read_pins(self.working)), ['brave-origin', 'google-chrome'])

    def test_existing_preparation_policy_does_not_authorize_installs(self):
        atomic(self.engine.state / automatic.POLICY, {'prepare': True, 'confirm': True})
        self.assertEqual(self.update(consent=False)['state'], 'ready')

    def test_manual_stage_stays_ready_even_with_consent(self):
        self.assertEqual(self.update(background=False)['state'], 'ready')
        self.assertEqual(self.resolve.call_args.kwargs['max_age'], 0)

    def test_the_wrapper_around_an_app_is_part_of_it(self):
        self.diff = '1password: 8.12.46 → 8.12.50\n1password-wayland: 8.12.46 → 8.12.50\n'
        self.old, self.new = {'1password': '8.12.46'}, {'1password': '8.12.50'}
        self.pins = {'1password': {'version': '8.12.50', 'hash': sri(CHROME_DIGEST), 'url': 'https://downloads.1password.com/linux/'
                                   'debian/amd64/pool/main/1/1password/1password-8.12.50.amd64.deb'}}
        self.resolve.return_value = (self.pins, {})
        self.assertEqual(self.update()['state'], 'done')

    def test_unapplied_personal_edits_require_review(self):
        (self.working / 'local/personal.nix').write_text('# unreviewed\n{}')
        self.assertEqual(self.update()['state'], 'ready')

    def test_an_extra_package_in_the_built_system_requires_review(self):
        self.new['folio'] = '0.8.7'
        self.assertEqual(self.update()['state'], 'ready')

    def test_background_component_changes_require_review(self):
        with patch('cybexos.closure.only_apps', side_effect=closure.Unlike('The update changes more than its apps')):
            self.assertEqual(self.update(alike=False)['state'], 'ready')

    def test_consent_revoked_during_preparation_keeps_the_review(self):
        def revoke(*args, **kwargs):
            automatic.choose(self.engine.state, 'apps', False)
            return self.pins, {}
        self.resolve.side_effect = revoke
        self.assertEqual(self.update()['state'], 'ready')

    def test_boot_changes_require_review(self):
        with patch.object(self.engine, 'boot_unchanged', return_value=False):
            self.assertEqual(self.update()['state'], 'ready')

    def test_desktop_restart_requires_review(self):
        with patch.object(self.engine, 'session_restarts', return_value=[{'id': 'desktop', 'when': 'apply'}]):
            self.assertEqual(self.update()['state'], 'ready')


class AppPinStagingAndFallbackTests(unittest.TestCase):
    setUp = lifecycle.EngineTests.setUp

    def _stage_with_pins(self, resolved, build_fail_for=None, scope='apps'):
        atomic(self.working / 'app-pins.json', {'schema': 1, 'pins': {}}, 0o644)
        atomic(self.working / 'app-pins.nix', app_pins.APP_PINS_NIX.encode(), 0o644)
        flake = self.working / 'flake.nix'
        flake.write_text('inputs.cybexos.url = "github:CybexBV/CybexOS/' + 'b' * 40 + '";\nmodules = [ ./settings.nix ./app-pins.nix ];\n')
        orig_run = self.engine.run
        last_cfg = [None]

        def wrapped_run(*args, **kwargs):
            for arg in args:
                if isinstance(arg, str) and arg.startswith('path:') and '#nixosConfigurations.' in arg:
                    last_cfg[0] = Path(arg.split('#', 1)[0].removeprefix('path:'))
            if args[:2] == ('nix', 'build') and '--dry-run' not in args and build_fail_for:
                cfg_dir = last_cfg[0]
                pins = app_pins.read_pins(cfg_dir)
                for name in build_fail_for:
                    if name in pins:
                        ver = pins[name]['version']
                        drv = f'/nix/store/{"c" * 32}-{name}-{ver}.drv'
                        raise CommandFailure(
                            f"error: builder for '{drv}' failed with exit code 1",
                            returncode=1,
                            output=f"error: builder for '{drv}' failed with exit code 1\n",
                        )
            return orig_run(*args, **kwargs)

        self.engine.run = wrapped_run
        with patch.object(app_pins, 'resolve_updates', return_value=(dict(resolved), {})):
            return self.engine.stage(scope)

    def test_desktop_rollback_pauses_only_the_rejected_combination_after_dismissal(self):
        record = self._stage_with_pins({'brave-origin': brave('1.99.60')})
        original = self.runner

        def run(*args, **kwargs):
            if args == (lifecycle.NEW_SYSTEM + '/sw/bin/cybexos-health', 'desktop'):
                raise CommandFailure(args[0], 1, 'private journal output')
            return original(*args, **kwargs)

        self.engine.run = run
        with self.assertRaisesRegex(Failure, 'desktop check failed'):
            self.engine.apply(record['id'], record['reviewToken'])
        status = lifecycle.read(self.engine.status_path)
        self.assertEqual(status['state'], 'rolled-back')
        self.assertIn(record['id'], status['error'])
        self.assertNotIn('private journal', status['error'])
        self.engine.discard(record['id'])
        atomic(self.engine.software, software_manifest({'brave-origin': '1.99.55'}))
        fetcher = FakeFetcher()
        fetcher.tags['brave/brave-browser'] = 'v1.99.60'
        with patch.object(app_pins, 'PinFetcher', return_value=fetcher):
            check = self.engine.check_apps()
            self.assertEqual(check['state'], 'rolled-back')
            self.assertIn(record['id'], cli_format.format_update_check({'apps': check}))
            self.assertEqual(automatic.target('cfg', {'upstream': {}, 'cybexos': {}, 'apps': check})[0], '')
            fetcher.tags['brave/brave-browser'] = 'v1.99.61'
            self.assertEqual(self.engine.check_apps()['state'], 'available')
            fetcher.tags['brave/brave-browser'] = 'v1.99.60'
            (self.working / 'local/personal.nix').write_text('# changed\n{}')
            self.assertEqual(self.engine.check_apps()['state'], 'available')

    def test_apps_scope_stages_without_mutating_flake_lock(self):
        before_lock = (self.working / 'flake.lock').read_text()
        pins = {
            'folio': {'version': '0.8.0', 'url': f'https://codeload.github.com/omacom/folio/tar.gz/{FOLIO_SHA}', 'hash': FOLIO_SRI},
            'brave-origin': brave('1.99.60'),
        }
        record = self._stage_with_pins(pins)
        self.assertEqual(record['scope'], 'apps')
        self.assertEqual(record['appUpdates'], 'brave-origin=1.99.60,folio=0.8.0')
        self.assertEqual(record['skippedApps'], [])
        tx_cfg = self.engine.tx(record['id']) / 'config'
        self.assertEqual((tx_cfg / 'flake.lock').read_text(), before_lock)
        self.assertEqual(sorted(app_pins.read_pins(tx_cfg)), ['brave-origin', 'folio'])
        # Single NixOS evaluation: dry-run and build reuse the evaluated .drv^out.
        evals = [c for c in self.runner.calls if c[:2] == ('nix', 'eval')]
        dry_runs = [c for c in self.runner.calls if c[:2] == ('nix', 'build') and '--dry-run' in c]
        builds = [c for c in self.runner.calls if c[:2] == ('nix', 'build') and '--dry-run' not in c]
        self.assertEqual(len(evals), 1)
        self.assertTrue(any(a.endswith('.drv^out') for a in dry_runs[-1]), dry_runs[-1])
        self.assertTrue(any(a.endswith('.drv^out') for a in builds[-1]), builds[-1])
        self.assertFalse(any(a.startswith('path:') for a in dry_runs[-1]), dry_runs[-1])
        self.assertFalse(any(a.startswith('path:') for a in builds[-1]), builds[-1])

    def test_pins_from_before_accounts_kept_their_own_tools_are_dropped(self):
        atomic(self.working / 'app-pins.json', {'schema': 1, 'pins': {}}, 0o644)
        old = {'codex': {'version': '0.175.0', 'url': 'https://github.com/x', 'hash': 'x'}, 'claude-code': 'anything',
               'omasnap': {'version': '9.0.0', 'url': 'https://codeload.github.com/x', 'hash': FOLIO_SRI}}
        original = self.engine._prepare_app_pins

        def with_old_pins(config, *arguments):
            atomic(config / 'app-pins.json', {'schema': 1, 'pins': old}, 0o644)
            self.assertTrue(app_pins.retired(config))
            self.assertEqual(sorted(app_pins.read_pins(config)), ['omasnap'])
            return original(config, *arguments)

        with patch.object(self.engine, '_prepare_app_pins', with_old_pins):
            record = self._stage_with_pins({'brave-origin': brave('1.99.60')})
        staged = json.loads((self.engine.tx(record['id']) / 'config/app-pins.json').read_text())
        self.assertEqual(sorted(staged['pins']), ['brave-origin', 'omasnap'])
        # Without anything newer to pin they go as well, with the update that comes.
        with patch.object(self.engine, '_prepare_app_pins', with_old_pins):
            record = self._stage_with_pins({}, scope='cybexos')
        staged = json.loads((self.engine.tx(record['id']) / 'config/app-pins.json').read_text())
        self.assertEqual(sorted(staged['pins']), ['omasnap'])

    def test_apps_scope_already_current_returns_idle_without_error_state(self):
        record = self._stage_with_pins({})
        self.assertIsNone(record)
        status = lifecycle.read(self.engine.status_path)
        self.assertEqual(status['state'], 'idle')
        self.assertEqual(status['error'], '')
        self.assertIn('already up to date', status['phase'])

    def test_apps_scope_skips_state_version_probe(self):
        lock_2611 = lifecycle.lock()
        lock_2611['nodes']['nixpkgs']['original']['ref'] = 'nixos-26.11'
        atomic(self.working / 'flake.lock', lock_2611)
        (self.working / 'machine.nix').write_text('{ system.stateVersion = "26.05"; }\n')
        pins = {'brave-origin': brave('1.99.60')}
        self._stage_with_pins(pins)
        raw_evals = [c for c in self.runner.calls if c[:3] == ('nix', 'eval', '--raw')]
        self.assertEqual(raw_evals, [])

    def test_per_app_fallback_drops_only_broken_app_and_succeeds_with_rest(self):
        pins = {
            'folio': {'version': '0.8.0', 'url': f'https://codeload.github.com/omacom/folio/tar.gz/{FOLIO_SHA}', 'hash': FOLIO_SRI},
            'brave-origin': brave('1.99.60'),
        }
        record = self._stage_with_pins(pins, build_fail_for={'folio'})
        self.assertEqual(record['appUpdates'], 'brave-origin=1.99.60')
        self.assertEqual([item['name'] for item in record['skippedApps']], ['folio'])
        tx_cfg = self.engine.tx(record['id']) / 'config'
        self.assertEqual(sorted(app_pins.read_pins(tx_cfg)), ['brave-origin'])
        # Failed Folio version is remembered in state.
        failed = app_pins.failed_pins(self.engine.state)
        self.assertEqual(failed['folio']['version'], '0.8.0')

    def test_a_download_that_fails_drops_its_app_alone(self):
        # Named after its file, not after the app: google-chrome-stable_….deb.
        for wrong, remembered in ((False, {}), (True, {'google-chrome'})):
            with self.subTest(wrong=wrong):
                pin = chrome('159.0.8154.112')
                drv = f'/nix/store/{"c" * 32}-{pin["url"].rsplit("/", 1)[-1]}.drv'
                output = f"error: builder for '{drv}' failed with exit code 1" if not wrong else (
                    f"error: hash mismatch in fixed-output derivation '{drv}':")
                original = self.engine._build_candidate_system

                def build(kind, scope, config, *arguments, output=output, original=original, **options):
                    if 'google-chrome' in app_pins.read_pins(config):
                        raise CommandFailure('nix', 1, output)
                    return original(kind, scope, config, *arguments, **options)

                with patch.object(self.engine, '_build_candidate_system', build):
                    record = self._stage_with_pins({'google-chrome': pin, 'brave-origin': brave('1.99.60')})
                self.assertEqual(record['appUpdates'], 'brave-origin=1.99.60')
                self.assertEqual([item['name'] for item in record['skippedApps']], ['google-chrome'])
                # The network's fault is tried again; other content is not.
                self.assertEqual(set(app_pins.failed_pins(self.engine.state)), set(remembered))
        for name, pin, path in (('ardia', {'version': '0.2.53', 'url': 'https://github.com/x/Ardia-0.2.53-linux-x64.tar.xz'}, 'Ardia-0.2.53-linux-x64.tar.xz'),
                                ('1password', {'version': '8.12.50', 'url': 'https://x/1password-8.12.50.amd64.deb'}, '1password-8.12.50.amd64.deb'),
                                ('folio', {'version': '0.8.0', 'url': 'https://x/tar.gz/abc'}, 'folio-0.8.0.tar.gz')):
            self.assertEqual(app_pins.match_failed_derivations([f'/nix/store/{"c" * 32}-{path}.drv'], {name: pin}), [name])
            self.assertTrue(app_pins.is_download(f'/nix/store/{"c" * 32}-{path}.drv', name, pin))

    def test_all_apps_failing_holds_cleanly_as_not_built(self):
        pins = {'folio': {'version': '0.8.0', 'url': f'https://codeload.github.com/omacom/folio/tar.gz/{FOLIO_SHA}', 'hash': FOLIO_SRI}}
        with self.assertRaises(NotBuilt) as ctx:
            self._stage_with_pins(pins, build_fail_for={'folio'})
        self.assertEqual(ctx.exception.names, ['folio-0.8.0'])
        self.assertEqual(app_pins.failed_pins(self.engine.state)['folio']['version'], '0.8.0')

    def test_automatic_target_and_cli_support_apps_scope(self):
        discovery = {
            'upstream': {'state': 'current'},
            'cybexos': {'state': 'current'},
            'apps': {'state': 'available', 'available': 'folio=0.8.0',
                     'updates': [{'name': 'folio', 'title': 'Files', 'installed': '0.7.5', 'available': '0.8.0'}]},
            'firmware': {'state': 'current', 'devices': []},
        }
        scope, identity = automatic.target('cfg', discovery)
        self.assertEqual(scope, 'apps')
        self.assertTrue(identity)
        cli.update_arguments('stage', ['apps'])
        rendered = cli_format.format_update_check(discovery)
        self.assertIn('Files 0.7.5 → 0.8.0', rendered)

    def test_pin_fetcher_loads_urllib_submodules_in_fresh_process(self):
        import os
        import subprocess
        import sys
        # Fresh interpreter without pre-importing urllib.request/urllib.error:
        # reproduces the bug where top-level `import urllib.parse` shadowed
        # lazy loading of urllib.request and urllib.error.
        script = (
            'import sys, tempfile\n'
            'from pathlib import Path\n'
            'from unittest.mock import patch\n'
            'from cybexos import app_pins\n'
            'assert "urllib.request" not in sys.modules\n'
            'assert "urllib.error" not in sys.modules\n'
            'with tempfile.TemporaryDirectory() as tmp:\n'
            '    fetcher = app_pins.PinFetcher(Path(tmp))\n'
            '    class FakeResp:\n'
            '        url = "https://github.com/omacom/folio/releases/tag/v0.9.0"\n'
            '        headers = {"Location": "https://github.com/omacom/folio/releases/tag/v0.9.0", "ETag": "e1"}\n'
            '        def __enter__(self): return self\n'
            '        def __exit__(self, *a): return False\n'
            '        def read(self, n=-1): return b"ok"\n'
            '    class FakeOpener:\n'
            '        def open(self, req, timeout=30): return FakeResp()\n'
            '    import urllib.request as _ur\n'
            '    with patch.object(_ur, "build_opener", return_value=FakeOpener()):\n'
            '        assert fetcher.latest_tag("omacom/folio") == "v0.9.0"\n'
            '    with patch.object(app_pins, "open_trusted", return_value=FakeResp()):\n'
            '        assert fetcher.get("https://github.com/omacom/folio/releases/tag/v0.9.0") == b"ok"\n'
            'print("PASS")\n'
        )
        # Also verify PinFetcher.latest_tag & get load urllib.request BEFORE any
        # caller imports urllib.request at all (expecting Failure on stubbed socket, never AttributeError).
        script_unimported = (
            'import sys, tempfile, socket\n'
            'from pathlib import Path\n'
            'from unittest.mock import patch\n'
            'from cybexos import app_pins\n'
            'from cybexos.common import Failure\n'
            'assert "urllib.request" not in sys.modules\n'
            'assert "urllib.error" not in sys.modules\n'
            'with tempfile.TemporaryDirectory() as tmp:\n'
            '    fetcher = app_pins.PinFetcher(Path(tmp))\n'
            '    with patch.object(socket, "create_connection", side_effect=OSError("offline")):\n'
            '        for fn in (lambda: fetcher.latest_tag("omacom/folio"),\n'
            '                   lambda: fetcher.get("https://github.com/omacom/folio/releases/latest")):\n'
            '            try:\n'
            '                fn()\n'
            '                raise AssertionError("expected Failure")\n'
            '            except Failure:\n'
            '                pass\n'
            'print("PASS_UNIMPORTED")\n'
        )
        env = {**os.environ, 'PYTHONPATH': str(Path(__file__).resolve().parents[2] / 'lifecycle')}
        for code, marker in ((script, 'PASS'), (script_unimported, 'PASS_UNIMPORTED')):
            res = subprocess.run([sys.executable, '-B', '-c', code], env=env, capture_output=True, text=True, timeout=15)
            self.assertEqual(res.returncode, 0, f'stderr={res.stderr}')
            self.assertIn(marker, res.stdout)


if __name__ == '__main__':
    unittest.main()
