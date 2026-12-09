"""Machine-managed upstream app pin discovery, verification, staging and fallback."""
import base64
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import test_lifecycle as lifecycle
from cybexos import app_pins, automatic, cli, cli_format
from cybexos.common import CommandFailure, Failure, atomic
from cybexos.engine import NotBuilt

CODEX_DIGEST = 'ab' * 32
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
            for name, ver in packages.items()
        ],
    }


def codex_release(ver, digest=CODEX_DIGEST, **flags):
    tag = f'rust-v{ver}'
    base = f'https://github.com/openai/codex/releases/download/{tag}/'
    asset = 'codex-package-x86_64-unknown-linux-musl.tar.gz'
    return {
        'tag_name': tag,
        'prerelease': False,
        'draft': False,
        'assets': [
            {'name': asset, 'digest': 'sha256:' + digest, 'browser_download_url': base + asset},
            {'name': 'codex-package_SHA256SUMS', 'digest': 'sha256:' + '0' * 64,
             'browser_download_url': base + 'codex-package_SHA256SUMS'},
        ],
    } | flags


def brave_release(ver, digest=BRAVE_DIGEST, **flags):
    tag = f'v{ver}'
    base = f'https://github.com/brave/brave-browser/releases/download/{tag}/'
    asset = f'brave-origin_{ver}_amd64.deb'
    return {
        'tag_name': tag,
        'name': f'Release {tag} (Chromium 136.0.0.0)',
        'prerelease': False,
        'draft': False,
        'assets': [
            {'name': asset, 'digest': 'sha256:' + digest, 'browser_download_url': base + asset},
            {'name': asset + '.sha256', 'digest': 'sha256:' + '0' * 64,
             'browser_download_url': base + asset + '.sha256'},
        ],
    } | flags


def claude_manifest(ver, binary, checksum):
    return json.dumps({
        'version': ver,
        'buildDate': '2026-12-08T00:00:00Z',
        'platforms': {'linux-x64': {'binary': binary, 'checksum': checksum, 'size': 1}},
    }).encode()


class FakeFetcher:
    def __init__(self):
        self.gh = {}
        self.urls = {}
        self.errors = {}

    def github(self, path, *, max_age=None):
        del max_age
        if path in self.errors:
            raise self.errors[path]
        if path not in self.gh:
            raise Failure(f'not recorded: {path}')
        return self.gh[path]

    def get(self, url, *, limit=2 * 1024 * 1024, accept=None, max_age=None):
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
        atomic(self.software, software_manifest({'folio': '0.7.5', 'codex': '0.172.0'}))
        self.fetcher.gh['/repos/omacom/folio/releases/latest'] = {'tag_name': 'v0.8.0', 'draft': False, 'prerelease': False}
        self.fetcher.gh['/repos/openai/codex/releases?per_page=20&page=1'] = [codex_release('0.172.0')]
        result = app_pins.discover(self.root / 'cache', self.software, state=self.state, fetcher=self.fetcher)
        self.assertEqual(result['state'], 'available')
        self.assertEqual(result['available'], 'folio=0.8.0')
        self.assertEqual(result['updates'], [
            {'name': 'folio', 'title': 'Files', 'installed': '0.7.5', 'available': '0.8.0', 'tag': 'v0.8.0'},
        ])

    def test_github_rate_limit_stops_github_checks_but_still_checks_claude_code(self):
        atomic(self.software, software_manifest({'folio': '0.7.5', 'omasnap': '1.25.0', 'claude-code': '2.1.332'}))
        self.fetcher.errors['/repos/omacom/folio/releases/latest'] = app_pins.RateLimited('rate limited')
        self.fetcher.urls[f'{CLAUDE_BASE}/latest'] = b'2.1.340\n'
        result = app_pins.discover(self.root / 'cache', self.software, state=self.state, fetcher=self.fetcher)
        self.assertEqual(result['state'], 'available')
        self.assertEqual(result['available'], 'claude-code=2.1.340')
        self.assertIn('folio', result['errors'])
        self.assertIn('omasnap', result['errors'])

    def test_codex_and_brave_require_matching_dual_checksums(self):
        codex = app_pins.APPS['codex']
        rel = codex_release('0.175.0')
        sums_url = rel['assets'][1]['browser_download_url']
        self.fetcher.urls[sums_url] = f'{CODEX_DIGEST}  codex-package-x86_64-unknown-linux-musl.tar.gz\n'.encode()
        pin = codex.resolve({'version': '0.175.0', 'release': rel}, self.fetcher, None)
        self.assertEqual(pin['hash'], sri(CODEX_DIGEST))
        self.fetcher.urls[sums_url] = f'{"99" * 32}  codex-package-x86_64-unknown-linux-musl.tar.gz\n'.encode()
        with self.assertRaisesRegex(Failure, 'checksums disagree'):
            codex.resolve({'version': '0.175.0', 'release': rel}, self.fetcher, None)

        brave = app_pins.APPS['brave-origin']
        brel = brave_release('1.101.0')
        bsums_url = brel['assets'][1]['browser_download_url']
        self.fetcher.urls[bsums_url] = f'{BRAVE_DIGEST}  brave-origin_1.101.0_amd64.deb\n'.encode()
        bpin = brave.resolve({'version': '1.101.0', 'release': brel}, self.fetcher, None)
        self.assertEqual(bpin['hash'], sri(BRAVE_DIGEST))
        self.fetcher.urls[bsums_url] = f'{"00" * 32}  brave-origin_1.101.0_amd64.deb\n'.encode()
        with self.assertRaisesRegex(Failure, 'checksums disagree'):
            brave.resolve({'version': '1.101.0', 'release': brel}, self.fetcher, None)

    def test_claude_code_requires_valid_openpgp_signatures(self):
        claude = app_pins.APPS['claude-code']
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
            pin = claude.resolve({'version': '2.1.340'}, self.fetcher, None)
        self.assertEqual(pin, {
            'version': '2.1.340',
            'url': f'{CLAUDE_BASE}/2.1.340/linux-x64/claude.zst',
            'hash': sri(CLAUDE_PACKED),
            'binarySha256': CLAUDE_BINARY,
        })
        with patch.object(app_pins, 'signed', return_value=False):
            with self.assertRaisesRegex(Failure, 'not signed'):
                claude.resolve({'version': '2.1.340'}, self.fetcher, None)

    def test_github_source_dereferences_annotated_tag_and_prefetches(self):
        folio = app_pins.APPS['folio']
        tag_sha = '3' * 40
        self.fetcher.gh['/repos/omacom/folio/git/ref/tags/v0.8.0'] = {'object': {'type': 'tag', 'sha': tag_sha}}
        self.fetcher.gh[f'/repos/omacom/folio/git/tags/{tag_sha}'] = {'object': {'type': 'commit', 'sha': FOLIO_SHA}}
        calls = []

        def fake_run(*args, **kwargs):
            del kwargs
            calls.append(args)
            return json.dumps({'hash': FOLIO_SRI, 'storePath': '/nix/store/' + 'b' * 32 + '-folio'})

        pin = folio.resolve({'version': '0.8.0', 'tag': 'v0.8.0'}, self.fetcher, fake_run)
        self.assertEqual(pin, {
            'version': '0.8.0',
            'url': f'https://codeload.github.com/omacom/folio/tar.gz/{FOLIO_SHA}',
            'hash': FOLIO_SRI,
        })
        self.assertEqual(calls[0][:4], ('nix', 'store', 'prefetch-file', '--json'))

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
        self.fetcher.gh['/repos/omacom/folio/releases/latest'] = {'tag_name': 'v0.8.0', 'draft': False, 'prerelease': False}
        app_pins.remember_failure(self.state, 'folio', '0.8.0', 'patch failed', release_version='1.0.61')
        skipped = app_pins.discover(self.root / 'cache', self.software, state=self.state, release_version='1.0.61', fetcher=self.fetcher)
        self.assertEqual(skipped['state'], 'current')
        self.assertEqual(skipped['skipped'][0]['version'], '0.8.0')
        # A newer Cybex OS release retries the same upstream version.
        retried = app_pins.discover(self.root / 'cache', self.software, state=self.state, release_version='1.0.62', fetcher=self.fetcher)
        self.assertEqual(retried['state'], 'available')
        # Or a newer upstream version retries on the same Cybex OS release.
        self.fetcher.gh['/repos/omacom/folio/releases/latest'] = {'tag_name': 'v0.8.1', 'draft': False, 'prerelease': False}
        newer = app_pins.discover(self.root / 'cache', self.software, state=self.state, release_version='1.0.61', fetcher=self.fetcher)
        self.assertEqual(newer['state'], 'available')
        self.assertEqual(newer['available'], 'folio=0.8.1')


class AppPinStagingAndFallbackTests(unittest.TestCase):
    setUp = lifecycle.EngineTests.setUp

    def _stage_with_pins(self, resolved, build_fail_for=None, scope='apps'):
        atomic(self.working / 'app-pins.json', {'schema': 1, 'pins': {}}, 0o644)
        atomic(self.working / 'app-pins.nix', app_pins.APP_PINS_NIX.encode(), 0o644)
        flake = self.working / 'flake.nix'
        flake.write_text('inputs.cybexos.url = "github:CybexBV/CybexOS/' + 'b' * 40 + '";\nmodules = [ ./settings.nix ./app-pins.nix ];\n')
        orig_run = self.engine.run

        def wrapped_run(*args, **kwargs):
            if args[:2] == ('nix', 'build') and '--dry-run' not in args and build_fail_for:
                cfg_arg = next(a for a in args if a.startswith('path:'))
                cfg_dir = Path(cfg_arg.split('#', 1)[0].removeprefix('path:'))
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

    def test_apps_scope_stages_without_mutating_flake_lock(self):
        before_lock = (self.working / 'flake.lock').read_text()
        pins = {
            'folio': {'version': '0.8.0', 'url': f'https://codeload.github.com/omacom/folio/tar.gz/{FOLIO_SHA}', 'hash': FOLIO_SRI},
            'codex': {'version': '0.175.0', 'url': 'https://github.com/openai/codex/releases/download/rust-v0.175.0/codex-package-x86_64-unknown-linux-musl.tar.gz', 'hash': sri(CODEX_DIGEST)},
        }
        record = self._stage_with_pins(pins)
        self.assertEqual(record['scope'], 'apps')
        self.assertEqual(record['appUpdates'], 'codex=0.175.0,folio=0.8.0')
        self.assertEqual(record['skippedApps'], [])
        tx_cfg = self.engine.tx(record['id']) / 'config'
        self.assertEqual((tx_cfg / 'flake.lock').read_text(), before_lock)
        self.assertEqual(sorted(app_pins.read_pins(tx_cfg)), ['codex', 'folio'])

    def test_per_app_fallback_drops_only_broken_app_and_succeeds_with_rest(self):
        pins = {
            'folio': {'version': '0.8.0', 'url': f'https://codeload.github.com/omacom/folio/tar.gz/{FOLIO_SHA}', 'hash': FOLIO_SRI},
            'codex': {'version': '0.175.0', 'url': 'https://github.com/openai/codex/releases/download/rust-v0.175.0/codex-package-x86_64-unknown-linux-musl.tar.gz', 'hash': sri(CODEX_DIGEST)},
        }
        record = self._stage_with_pins(pins, build_fail_for={'folio'})
        self.assertEqual(record['appUpdates'], 'codex=0.175.0')
        self.assertEqual([item['name'] for item in record['skippedApps']], ['folio'])
        tx_cfg = self.engine.tx(record['id']) / 'config'
        self.assertEqual(sorted(app_pins.read_pins(tx_cfg)), ['codex'])
        # Failed Folio version is remembered in state.
        failed = app_pins.failed_pins(self.engine.state)
        self.assertEqual(failed['folio']['version'], '0.8.0')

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


if __name__ == '__main__':
    unittest.main()
