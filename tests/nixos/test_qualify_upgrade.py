"""scripts/qualify-upgrade's pure logic and its GitHub API stand-in, without a VM or network."""
import http.client
import importlib.machinery
import importlib.util
import json
from pathlib import Path
import shutil
import socket
import ssl
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'lifecycle'))
from cybexos.trust import discover  # noqa: E402

loader = importlib.machinery.SourceFileLoader('qualify_upgrade', str(ROOT / 'scripts/qualify-upgrade'))
upgrade = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
loader.exec_module(upgrade)

REVISION = 'c' * 40


def release(tag, prerelease=False, draft=False, body=''):
    return {'tag_name': tag, 'prerelease': prerelease, 'draft': draft, 'body': body or f'# Cybex OS {tag[1:]}\n'}


LISTING = [release('v1.0.32', True), release('v1.0.31', True), release('v1.0.26', True),
           release('v1.0.25'), release('v1.0.40', draft=True), release('nightly'), release('v1.0.24', True)]
TARGET = {'version': '1.0.32', 'revision': REVISION, 'notes': '# Cybex OS 1.0.32\n\nUnder test.\n'}


class FakeFetcher:
    """What the updater's Fetcher reads, answered by the stand-in's signed R2 manifests."""

    def __init__(self, channels, target):
        self.channels, self.target = channels, target

    def get(self, url, limit=0, accept='application/json'):
        path = url.removeprefix('https://download.cybex.net')
        kind = upgrade.route('GET', path, accept, self.target['version'], self.target['revision'])
        if kind == 'channel-beta':
            return self.channels['beta']
        if kind == 'channel-stable':
            return self.channels['stable']
        raise AssertionError('unexpected path: ' + path)


class QualificationTests(unittest.TestCase):
    def test_install_and_upgrade_have_no_base_selection(self):
        install = upgrade.load_harness().build_parser()
        args = install.parse_args(['qa.iso'])
        self.assertEqual((args.case, args.scenario, args.cpus), ('both', 'lifecycle', 4))
        for parser, prefix in ((install, ['qa.iso']), (upgrade.build_parser(), ['run', 'qa.iso'])):
            with self.subTest(prefix=prefix), self.assertRaises(SystemExit), patch('sys.stderr'):
                parser.parse_args([*prefix, '--base', 'arch'])

    def test_install_cpus_argument_defaults_validates_and_threads_to_vm(self):
        harness = upgrade.load_harness()
        parser = harness.build_parser()
        self.assertEqual(parser.parse_args(['qa.iso']).cpus, 4)
        self.assertEqual(parser.parse_args(['qa.iso', '--cpus', '6']).cpus, 6)
        self.assertEqual(parser.parse_args(['qa.iso', '--cpus', '8']).cpus, 8)
        for bad in ('0', '-1', 'abc'):
            with self.subTest(bad=bad), self.assertRaises(SystemExit), patch('sys.stderr'):
                parser.parse_args(['qa.iso', '--cpus', bad])
        with self.assertRaises(ValueError):
            harness.VM(Path('/tmp'), Path('/tmp/disk.qcow2'), cpus=0)
        with tempfile.TemporaryDirectory(prefix='cybexos-cpus-') as temporary:
            iso = Path(temporary) / 'qa.iso'
            iso.write_bytes(b'iso')
            seen = []

            def fake_qualify(*args, **kwargs):
                seen.append(kwargs['cpus'])
                args[4].update(result='passed')

            with patch.object(harness, 'qualify', side_effect=fake_qualify), patch('builtins.print'):
                harness.main([str(iso), '--case', 'encrypted', '--cpus', '8', '--work-dir', temporary])
            self.assertEqual(seen, [8])

            vm_cpus = []

            class StopAfterInit(RuntimeError):
                pass

            def fake_vm(*args, **kwargs):
                vm_cpus.append(kwargs['cpus'])
                raise StopAfterInit

            with patch.object(harness.subprocess, 'run'), patch.object(harness, 'VM', side_effect=fake_vm), \
                    self.assertRaises(StopAfterInit):
                harness.qualify(iso, True, Path(temporary), cpus=8)
            self.assertEqual(vm_cpus, [8])


class ReleaseChoiceTests(unittest.TestCase):

    def test_previous_release_ignores_drafts_and_other_tags(self):
        self.assertEqual(upgrade.previous_release(LISTING, '1.0.50')['tag_name'], 'v1.0.32')
        self.assertEqual(upgrade.previous_release(LISTING, '1.0.25')['tag_name'], 'v1.0.24')

    def test_no_older_release_is_an_error(self):
        with self.assertRaises(ValueError):
            upgrade.previous_release(LISTING, '1.0.24')

    def test_the_served_listing_makes_the_release_under_test_the_newest(self):
        served = upgrade.served_listing(LISTING, TARGET)
        self.assertEqual([item['tag_name'] for item in served], ['v1.0.32', 'v1.0.31', 'v1.0.26', 'v1.0.25', 'v1.0.24'])
        self.assertEqual(served[0], {'tag_name': 'v1.0.32', 'name': 'Cybex OS 1.0.32', 'draft': False,
                                     'prerelease': False, 'body': TARGET['notes'], 'target_commitish': REVISION})
        self.assertTrue(served[1]['prerelease'])
        # For a machine on beta the release under test is a prerelease, as published.
        self.assertTrue(upgrade.served_listing(LISTING, TARGET | {'prerelease': True})[0]['prerelease'])
        # Newer releases than the one under test are left out.
        older = upgrade.served_listing(LISTING, TARGET | {'version': '1.0.30'})
        self.assertEqual([item['tag_name'] for item in older][:2], ['v1.0.30', 'v1.0.26'])

    @unittest.skipUnless(shutil.which('openssl'), 'needs openssl')
    def test_an_installed_updater_discovers_the_release_under_test_on_either_channel(self):
        with tempfile.TemporaryDirectory(prefix='cybexos-qualify-keys-') as directory:
            priv, pub = upgrade.test_signing_key(Path(directory))
            channels = upgrade.served_manifests(LISTING, TARGET, upgrade.STANDIN_KEY_ID, priv)
            fetch = FakeFetcher(channels, TARGET)
            keys = {upgrade.STANDIN_KEY_ID: pub}
            for channel, installed, included in (('stable', '1.0.25', ['1.0.32']),
                                                 ('beta', '1.0.25', ['1.0.32', '1.0.31', '1.0.26']),
                                                 ('beta', '1.0.31', ['1.0.32'])):
                with self.subTest(channel=channel, installed=installed):
                    found = discover(fetch, channel, installed, keys=keys)
                    self.assertEqual((found['version'], found['revision'], found['releases']), ('1.0.32', REVISION, included))
                    self.assertIn('Under test.', found['notes'])


class RouteTests(unittest.TestCase):
    def test_the_listing_under_either_repository_name(self):
        for path in ('/repos/CybexBV/CybexOS/releases?per_page=100', '/repos/CybexHQ/CybexOS/releases',
                     '/repos/cybexhq/cybexos/releases?per_page=100'):
            self.assertEqual(upgrade.route('GET', path, 'application/vnd.github+json', '1.0.32'), 'listing', path)

    def test_only_the_tag_under_test_as_a_bare_commit(self):
        sha = 'application/vnd.github.sha'
        self.assertEqual(upgrade.route('GET', '/repos/CybexHQ/CybexOS/commits/v1.0.32', sha, '1.0.32'), 'revision')
        self.assertEqual(upgrade.route('GET', '/repos/CybexBV/CybexOS/commits/v1.0.25', sha, '1.0.32'), 'proxy')
        self.assertEqual(upgrade.route('GET', '/repos/CybexBV/CybexOS/commits/v1.0.32',
                                       'application/vnd.github+json', '1.0.32'), 'proxy')

    def test_everything_else_is_passed_on(self):
        for method, path in (('GET', '/repos/CybexBV/CybexOS/contents/flake.lock?ref=' + REVISION),
                             ('GET', '/repos/NixOS/nixpkgs/tarball/' + REVISION),
                             ('GET', '/repos/NixOS/nixpkgs/releases'),
                             ('GET', '/repos/CybexBV/CybexOS/releases/latest'),
                             ('POST', '/repos/CybexBV/CybexOS/releases'),
                             ('GET', '/repositories/123/releases')):
            self.assertEqual(upgrade.route(method, path, 'application/vnd.github+json', '1.0.32'), 'proxy', path)
        self.assertEqual(upgrade.route('GET', '/cybexos-upgrade-test/nix', '*/*', '1.0.32'), 'probe')
        self.assertEqual(upgrade.route('GET', '/cybexos/channels/beta.json', 'application/json', '1.0.32'), 'channel-beta')
        self.assertEqual(upgrade.route('GET', '/cybexos/channels/stable.json', 'application/json', '1.0.32'), 'channel-stable')
        self.assertEqual(upgrade.route('GET', '/cybexos/snapshots/nixpkgs.json', 'application/json', '1.0.32'), 'snapshots')
        self.assertEqual(upgrade.route('GET', f'/cybexos/src/{REVISION}.tar.gz', '*/*', '1.0.32', REVISION), 'source-archive')


class UpdaterPathTests(unittest.TestCase):
    AVAILABLE = {'upstream': {'state': 'available'}, 'cybexos': {'state': 'available'}}
    CURRENT = {'upstream': {'state': 'current'}, 'cybexos': {'state': 'available'}}

    def test_updaters_without_a_fallback_prepare_the_release_alone(self):
        self.assertEqual(upgrade.stage_scope('1.0.25', self.AVAILABLE), 'cybexos')
        self.assertEqual(upgrade.stage_scope('1.0.26', self.AVAILABLE), 'cybexos')

    def test_later_updaters_prepare_what_software_update_offers(self):
        self.assertEqual(upgrade.stage_scope('1.0.27', self.AVAILABLE), 'both')
        self.assertEqual(upgrade.stage_scope('1.0.32', self.AVAILABLE), 'both')
        self.assertEqual(upgrade.stage_scope('1.0.32', self.CURRENT), 'cybexos')

    def test_only_updaters_before_1_0_32_are_helped_to_the_release_alone(self):
        failed = {'state': 'failed'}
        self.assertEqual(upgrade.fallback_scope('1.0.31', 'both', failed), 'cybexos')
        self.assertIsNone(upgrade.fallback_scope('1.0.31', 'both', {'state': 'ready'}))
        self.assertIsNone(upgrade.fallback_scope('1.0.31', 'cybexos', failed))
        self.assertIsNone(upgrade.fallback_scope('1.0.32', 'both', failed))

    def test_a_release_pinned_updater_must_keep_the_combined_update(self):
        self.assertFalse(upgrade.combined_held('1.0.32', 'both', 'cybexos'))
        self.assertTrue(upgrade.combined_held('1.0.32', 'both', 'both'))
        # Before release-pinned Nixpkgs the fallback is the documented path.
        self.assertTrue(upgrade.combined_held('1.0.31', 'both', 'cybexos'))
        self.assertTrue(upgrade.combined_held('1.0.25', 'cybexos', 'cybexos'))

    def test_a_fallback_reports_what_the_combined_attempt_would_build(self):
        class Guest:
            def __init__(self, answer):
                self.answer, self.scripts = answer, []

            def command(self, script, timeout):
                self.scripts.append((script, timeout))
                if isinstance(self.answer, Exception):
                    raise self.answer
                return self.answer

        guest = Guest('transaction: /var/lib/cybexos/transactions/x/\nthis derivation will be built:\n')
        self.assertIn('will be built', upgrade.combined_plan(guest))
        script, timeout = guest.scripts[0]
        # The installed updater's own check, on the attempt's configuration.
        self.assertIn('prebuilt.compiles', script)
        self.assertIn('nixosConfigurations.cybexos.config.system.build', script)
        self.assertGreaterEqual(timeout, 300)
        # Collecting it never hides the failure being reported.
        self.assertTrue(upgrade.combined_plan(Guest(RuntimeError('no guest'))).startswith('not collected'))

    def test_the_plan_matches_the_source_release_installer(self):
        loader = importlib.machinery.SourceFileLoader('qualify_installations', str(ROOT / 'scripts/qualify-installations'))
        harness = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
        loader.exec_module(harness)
        # Installers before 1.0.43 refuse a plan without secureBoot.
        self.assertIs(upgrade.installation_plan(harness, '1.0.42', 'minimal')['secureBoot'], False)
        self.assertIs(upgrade.installation_plan(harness, '1.0.37', 'standard')['secureBoot'], False)
        self.assertNotIn('secureBoot', upgrade.installation_plan(harness, '1.0.43', 'minimal'))

    def test_expected_nixpkgs(self):
        before = {'rev': 'b' * 40, 'lastModified': 100}
        staged = {'rev': 'd' * 40, 'lastModified': 300}
        newer, older = {'rev': 'e' * 40, 'lastModified': 200}, {'rev': 'f' * 40, 'lastModified': 50}
        self.assertEqual(upgrade.expected_nixpkgs('1.0.25', 'cybexos', before, before, newer), before['rev'])
        self.assertEqual(upgrade.expected_nixpkgs('1.0.32', 'cybexos', before, before, newer), before['rev'])
        self.assertEqual(upgrade.expected_nixpkgs('1.0.32', 'both', before, newer, newer), newer['rev'])
        # Never backwards, from a machine ahead of the release's pin.
        self.assertEqual(upgrade.expected_nixpkgs('1.0.32', 'both', before, before, older), before['rev'])
        # An updater before 1.0.32 takes the channel head of the day.
        self.assertEqual(upgrade.expected_nixpkgs('1.0.31', 'both', before, staged, newer), staged['rev'])
        # A release on a later branch moves the machine even with an older
        # commit (the move to nixos-26.11); from 1.0.33 never to an earlier one.
        unstable, stable, next_stable = 'nixos-unstable', 'nixos-26.11', 'nixos-27.05'
        for source in ('1.0.32', '1.0.33'):
            self.assertEqual(upgrade.expected_nixpkgs(source, 'both', before, older, older, unstable, stable),
                             older['rev'], source)
        self.assertEqual(upgrade.expected_nixpkgs('1.0.33', 'both', before, before, newer, next_stable, stable),
                         before['rev'])
        self.assertEqual(upgrade.expected_nixpkgs('1.0.33', 'both', before, before, newer, stable, unstable),
                         before['rev'])
        # From 1.0.38 a machine on nixos-unstable moves to a stable branch only
        # from a revision no later than where that branch left unstable.
        cut = upgrade.BRANCH_OFF[stable]['lastModified']
        early, late = {'rev': 'a' * 40, 'lastModified': cut}, {'rev': 'c' * 40, 'lastModified': cut + 1}
        self.assertEqual(upgrade.expected_nixpkgs('1.0.38', 'both', early, older, older, unstable, stable),
                         older['rev'])
        self.assertEqual(upgrade.expected_nixpkgs('1.0.38', 'both', late, late, older, unstable, stable), late['rev'])
        self.assertEqual(upgrade.expected_nixpkgs('1.0.37', 'both', late, older, older, unstable, stable),
                         older['rev'])
        # A branch the updater has no record of holds it too.
        self.assertEqual(upgrade.expected_nixpkgs('1.0.38', 'both', early, early, older, unstable, next_stable),
                         early['rev'])
        # 1.0.32's updater took any other branch.
        self.assertEqual(upgrade.expected_nixpkgs('1.0.32', 'both', before, newer, newer, stable, unstable),
                         newer['rev'])
        self.assertEqual(upgrade.expected_nixpkgs('1.0.33', 'both', before, newer, newer, unstable, unstable),
                         newer['rev'])

    def test_the_upgraded_branch_and_state_version(self):
        unstable, stable = 'nixos-unstable', 'nixos-26.11'
        before = {'locked': {'rev': 'b' * 40}, 'original': {'ref': unstable}}
        pinned = {'rev': 'e' * 40}
        # The machine took the release's revision: its branch too.
        self.assertEqual(upgrade.expected_branch(before, pinned['rev'], pinned, stable), stable)
        # It kept its own (the release alone, or held back).
        self.assertEqual(upgrade.expected_branch(before, before['locked']['rev'], pinned, stable), unstable)
        # Updaters from 1.0.46 move 26.05 with 26.11; earlier ones leave it, and
        # nothing moves on nixos-unstable or from another value.
        self.assertEqual(upgrade.expected_state_version('1.0.46', '26.05', stable), '26.11')
        self.assertEqual(upgrade.expected_state_version('1.0.45', '26.05', stable), '26.05')
        self.assertEqual(upgrade.expected_state_version('1.0.46', '26.05', unstable), '26.05')
        self.assertEqual(upgrade.expected_state_version('1.0.46', '25.11', stable), '25.11')
        # The installers' own literals; anything else reads as missing.
        flake = 'inputs = {\n    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";\n};\n'
        self.assertEqual(upgrade.flake_branch(flake), stable)
        self.assertIsNone(upgrade.flake_branch(flake + flake))
        self.assertEqual(upgrade.state_version('{\n  system.stateVersion = "26.05";\n}\n'), '26.05')
        self.assertIsNone(upgrade.state_version('{ system.stateVersion = lib.mkDefault "26.05"; }'))


@unittest.skipUnless(shutil.which('openssl'), 'needs openssl')
class StandInTests(unittest.TestCase):
    def test_serves_over_tls_trusted_only_through_its_test_ca(self):
        with tempfile.TemporaryDirectory(prefix='cybexos-standin-') as directory, \
                upgrade.StandIn(Path(directory), LISTING, TARGET) as standin:
            port = standin.server_address[1]
            context = ssl.create_default_context(cafile=str(standin.ca))

            def get(path, accept='application/vnd.github+json', method='GET', host='api.github.com'):
                connection = http.client.HTTPSConnection(host, context=context, timeout=10)
                connection.sock = context.wrap_socket(socket.create_connection(('127.0.0.1', port), 10),
                                                      server_hostname=host)
                connection.request(method, path, headers={'Accept': accept})
                response = connection.getresponse()
                body = response.read()
                connection.close()
                return response.status, body

            status, body = get('/repos/CybexHQ/CybexOS/releases?per_page=100')
            self.assertEqual((status, json.loads(body)[0]['tag_name']), (200, 'v1.0.32'))
            self.assertEqual(get('/repos/CybexBV/CybexOS/commits/v1.0.32', 'application/vnd.github.sha'),
                             (200, REVISION.encode()))
            r2_status, r2_body = get('/cybexos/channels/stable.json', 'application/json', host='download.cybex.net')
            self.assertEqual(r2_status, 200)
            from cybexos.trust import verify_manifest
            verified = verify_manifest(r2_body, 'stable', keys=standin.trust_keys)
            self.assertEqual(verified['releases'][0]['version'], '1.0.32')
            self.assertEqual(get('/cybexos-upgrade-test/python'), (200, f'cybexos-upgrade-test {standin.nonce}\n'.encode()))
            # Writes are never passed on to GitHub.
            self.assertEqual(get('/repos/CybexBV/CybexOS/issues', method='POST')[0], 405)
            self.assertEqual([(row['route'], row['count'], row['status']) for row in standin.summary()],
                             [('listing', 1, [200]), ('revision', 1, [200]), ('channel-stable', 1, [200]),
                              ('probe', 1, [200]), ('refused', 1, [405])])
            # Without the test CA it is neither api.github.com nor download.cybex.net.
            for host in ('api.github.com', 'download.cybex.net'):
                with self.assertRaises(ssl.SSLCertVerificationError):
                    ssl.create_default_context().wrap_socket(socket.create_connection(('127.0.0.1', port), 10),
                                                             server_hostname=host)



class TokenTests(unittest.TestCase):
    def test_the_stand_in_lends_its_token_only_to_reads_of_this_repository(self):
        own = 1438845778
        for method, path in (('GET', '/repos/CybexBV/CybexOS/contents/flake.lock?ref=abc'),
                             ('GET', '/repos/CybexHQ/CybexOS/tarball/abc'),
                             ('GET', '/repos/cybexbv/cybexos/commits/v1.0.32'),
                             ('HEAD', '/repos/CybexBV/CybexOS'),
                             ('GET', '/repositories/1438845778/releases?per_page=30&page=2')):
            self.assertTrue(upgrade.lends_token(method, path, own), path)
        for method, path in (('POST', '/repos/CybexBV/CybexOS/issues'),
                             ('GET', '/repos/CybexBV/private-thing/contents/x'),
                             ('GET', '/repos/CybexBV/CybexOS-fork/contents/x'),
                             ('GET', '/repos/CybexBV/CybexOS/../../other/private/contents/x'),
                             ('GET', '/repos/CybexBV/CybexOS/%2e%2e/%2e%2e/other/private'),
                             ('GET', '/repositories/1/releases'),
                             ('GET', '/repositories/1438845778/contents/secret'),
                             ('GET', '/user'), ('GET', '/user/repos')):
            self.assertFalse(upgrade.lends_token(method, path, own), path)
        # Without the repository's id, no page by id gets the token.
        self.assertFalse(upgrade.lends_token('GET', '/repositories/1438845778/releases'))

if __name__ == '__main__':
    unittest.main()
