"""Readable update summaries and background preparation/confirmation.

Real review, policy and request code with isolated files, a fake system
manager and fake discovery. Not installation qualification.
"""
import json
import unittest
from unittest.mock import patch

import test_lifecycle as lifecycle
from cybexos import automatic, cli, review
from cybexos.common import Failure, atomic, read
from cybexos.engine import config_digest


def change(name, kind, before, after, path='x'):
    store = '/nix/store/' + path * 32 + '-' + name
    return {'name': name, 'kind': kind, 'before': before, 'after': after,
            'oldPath': None if kind == 'added' else store, 'newPath': None if kind == 'removed' else store,
            'description': ''}


class Highlights(unittest.TestCase):
    def test_components_apps_tools_and_background_are_grouped_for_people(self):
        apps = {'firefox': {'title': 'Firefox', 'icon': 'firefox'}, 'obs-studio': {'title': 'OBS Studio', 'icon': 'com.obsproject.Studio'}}
        entry = lambda path: next((value for name, value in apps.items() if path.endswith('-' + name)), None)
        changes = [change('firefox', 'updated', '143.0.4', '144.0.1'), change('git', 'updated', '2.51.0', '2.52.0'),
                   change('obs-studio', 'added', None, '32.0'), change('hello', 'rebuilt', '1', '1')]
        diff = ('\x1b[1mfirefox\x1b[0m: 143.0.4 → 144.0.1, +2048.0 KiB\n'
                'git: 2.51.0 → 2.52.0, -1.0 MiB\nlinux: 6.12.55 → 6.12.58, +1.0 MiB\n'
                'openssl: 3.5.2 → 3.5.4\nglibc: +12.0 KiB\nobs-studio: ∅ → 32.0, +1.0 MiB\nnot a closure line\n')
        before = {'kernel': '6.12.55', 'nixos': '26.05.20261024.abcdef1', 'cybexos': '1.0.0-beta.9'}
        after = {'kernel': '6.12.58', 'nixos': '26.05.20261027.1234567', 'cybexos': '1.0.0-beta.9', 'nvidia': '580.95'}
        result = review.highlights(changes, before, after, diff, entry)
        self.assertEqual([row['id'] for row in result['components']], ['nixos', 'kernel', 'nvidia'])
        self.assertEqual(result['components'][1], {'id': 'kernel', 'before': '6.12.55', 'after': '6.12.58'})
        self.assertEqual(result['components'][2], {'id': 'nvidia', 'before': None, 'after': '580.95'})
        self.assertEqual([(app['title'], app['kind']) for app in result['apps']], [('Firefox', 'updated'), ('OBS Studio', 'added')])
        self.assertEqual(result['tools'], [{'name': 'git', 'kind': 'updated', 'before': '2.51.0', 'after': '2.52.0'}])
        # firefox, git, obs-studio and linux are shown above it; glibc has no new version.
        self.assertEqual(result['packages'], [{'name': 'openssl', 'kind': 'updated', 'before': '3.5.2', 'after': '3.5.4'}])
        self.assertEqual((result['background'], result['rebuilt']), (1, None))
        self.assertEqual(result['sizeChange'], (2048 + 12) * 1024 + 1024 ** 2)
        self.assertNotIn('hello', json.dumps(result))
        self.assertNotIn('/nix/store', json.dumps(result))

    def test_every_other_package_is_listed_once_with_its_pieces_folded(self):
        # As Nix 2.35 prints them: no plus before what grows, outputs as versions.
        diff = ('5km9mdvaq37z0dkji2wjlfzn1x8l2k7g: ε → ∅, -35.6 MiB\ny63iqx2hzsqrr5xj4bmxl3ba99ak6zpy: ∅ → ε, 35.6 MiB\n'
                'cybexos-desktop: 1.0.99 → 1.0.100, 180.0 KiB\ncybexos-updater: 1.0.99 → 1.0.100\n'
                'docker: 29.10.1 → 29.10.2\ndocker-runc: 29.10.1 → 29.10.2\nelectron: 45.4.1 → 45.8.2\n'
                'electron-unwrapped: 45.4.1 → 45.8.2, 730.0 KiB\ninitrd-linux: 7.3.10 → 7.4, 216.0 KiB\nkitty: 16.0 KiB\n'
                'fontconfig: 2.18.3, 2.18.3_fish → 2.18.4, 2.18.4_fish\nlibz: 1.2.8 → ∅, -108.0 KiB\nlinux: 7.3.10 → 7.4\n'
                'nixos-system-pc-CybexOS: 1.0.99-26.11 → 1.0.100-26.11\nqt3d: 6.12.0 → 6.12.1\n'
                'qtbase: 6.12.0, 6.12.0-only-plugins → 6.12.1, 6.12.1-only-plugins, 233.0 KiB\nsource: 31.5 KiB\n'
                'unit-new.service: ∅ → ε\n')
        changes = [change('cybexos-desktop', 'updated', '1.0.99', '1.0.100'), change('docker', 'updated', '29.10.1', '29.10.2'),
                   change('docker', 'updated', '29.10.1', '29.10.2', 'y')]
        result = review.highlights(changes, {'cybexos': '1.0.99', 'kernel': '7.3.10'}, {'cybexos': '1.0.100', 'kernel': '7.4'},
                                   diff, lambda path: {'title': 'Software Update', 'icon': ''} if 'cybexos' in path else None, again=7)
        self.assertEqual(result['apps'], [], 'Cybex OS is a component, not an app of its own')
        self.assertEqual([row['name'] for row in result['tools']], ['docker'])
        self.assertEqual([(row['name'], row['kind'], row['before'], row['after']) for row in result['packages']],
                         [('electron', 'updated', '45.4.1', '45.8.2'), ('fontconfig', 'updated', '2.18.3', '2.18.4'),
                          ('libz', 'removed', '1.2.8', None), ('Qt', 'updated', '6.12.0', '6.12.1')])
        self.assertEqual((result['background'], result['rebuilt']), (4, 7))
        self.assertEqual(result['sizeChange'], int((180 + 730 + 216 + 16 - 108 + 233 + 31.5) * 1024))

    def test_rebuilt_packages_are_counted_apart_from_what_every_update_stamps(self):
        names = ('openssl-3.6.1', 'openssl-3.6.1-bin', 'restic-0.20.0', 'etc', 'dbus-1', 'nixos-manual-html',
                 'nixos-system-pc-CybexOS-1.0.100-26.11', 'cybexos-updater-1.0.100', 'initrd-linux-7.4', 'unit-mandb.service')
        old = {f'{"a" * 32}-{name}' for name in names} | {'c' * 32 + '-hello-2.12', 'a' * 32 + '-gh-1.0'}
        new = {f'{"b" * 32}-{name}' for name in names} | {'c' * 32 + '-hello-2.12', 'b' * 32 + '-gh-1.1'}
        self.assertEqual(review.rebuilt(old, new), 2)
        # A system whose only news is NixOS's version number.
        stamped = names[3:]
        self.assertEqual(review.rebuilt({f'{"a" * 32}-{name}' for name in stamped}, {f'{"b" * 32}-{name}' for name in stamped}), 0)

    def test_a_system_without_a_manifest_lists_no_components(self):
        result = review.highlights([], {}, {'kernel': '6.12.58'}, '', lambda path: None)
        self.assertEqual(result['components'], [])
        for body in ('', '[]', json.dumps({'schema': 2, 'components': {}}),
                     json.dumps({'schema': 1, 'components': {'kernel': 6, 'unknown': '1', 'nixos': ''}})):
            self.assertEqual(review.components(body), {})
        self.assertEqual(review.components(json.dumps({'schema': 1, 'components': {'kernel': '6.12.58'}})),
                         {'kernel': '6.12.58'})

    def test_staged_review_publishes_highlights_and_binds_them_to_the_token(self):
        engine = lifecycle.EngineTests()
        engine.setUp()
        try:
            record = engine.engine.stage('upstream')
            status = read(engine.engine.status_path)
            self.assertEqual(status['highlights'], record['highlights'])
            self.assertEqual(status['highlights']['components'],
                             [{'id': 'kernel', 'before': '6.12.55', 'after': '6.12.58'}])
            self.assertEqual(status['highlights']['tools'][0]['name'], 'hello')
            import hashlib
            changes = 'hello: 1 → 2\n'
            expected = hashlib.sha256((record['configDigest'] + changes + review.identity(record['packageChanges'])
                                       + review.identity(record['highlights']) + review.identity(record['firmware'])
                                       + review.identity(record['sessionRestarts'])).encode()).hexdigest()
            self.assertEqual(record['reviewToken'], expected)
            # A new transaction must not inherit an earlier review summary.
            fresh = engine.engine.status(transaction='c' * 32, state='discovering')
            self.assertIsNone(fresh['highlights'])
            self.assertEqual((fresh['sessionRestarts'], fresh['desktopRestart']), ([], ''))
        finally:
            engine.doCleanups()


class Automation(unittest.TestCase):
    setUp = lifecycle.EngineTests.setUp

    def discovery(self, upstream='available', cybexos='unpublished'):
        return {'upstream': {'state': upstream, 'available': '2' * 40},
                'cybexos': {'state': cybexos, 'available': '1.1.0'}}

    def enqueue(self, state, action, values):
        with patch('cybexos.cli.subprocess.run'):
            return cli.enqueue_update(state, action, values)

    def finish(self, accepted, state='done'):
        path = self.engine.state / 'request-status' / (accepted['requestId'] + '.json')
        atomic(path, read(path) | {'state': state}, 0o644)

    def status(self):
        return cli.update_status(self.engine.state, self.working)

    def prepare(self, discovery=None, metered=False, now=1000.0):
        return automatic.prepare(self.engine, self.enqueue, self.status, config_digest,
                                 discover=lambda: discovery or self.discovery(),
                                 is_metered=lambda: metered, now=lambda: now)

    def test_app_installs_require_opt_in_and_an_unreadable_choice_disables(self):
        state = self.engine.state
        self.assertEqual(automatic.policy(state), {'prepare': True, 'apps': False, 'confirm': True})
        self.assertEqual(self.status()['automatic'], {'prepare': True, 'apps': False, 'confirm': True})
        self.assertEqual(automatic.choose(state, 'prepare', False), {'prepare': False, 'apps': False, 'confirm': True})
        self.assertEqual((state / automatic.POLICY).stat().st_mode & 0o777, 0o644)
        with self.assertRaises(Failure):
            automatic.choose(state, 'apply', True)
        (state / automatic.POLICY).write_text('{"prepare": "yes"}')
        self.assertEqual(automatic.policy(state), {'prepare': False, 'apps': False, 'confirm': False})
        (state / automatic.POLICY).write_text('not json')
        self.assertEqual(automatic.policy(state), {'prepare': False, 'apps': False, 'confirm': False})

    def test_preparation_submits_one_ordinary_stage_per_target(self):
        accepted = self.prepare(self.discovery(cybexos='available'))
        self.assertEqual(accepted['scope'], 'both')
        request = read(self.engine.state / 'requests' / (accepted['requestId'] + '.json'))
        self.assertEqual(request, {'action': 'stage', 'arguments': ['both']})
        self.assertEqual(self.prepare(self.discovery(cybexos='available')), {'skipped': 'request'})
        self.finish(accepted)
        # The person discarded or installed nothing new: never prepare it twice.
        self.assertEqual(self.prepare(self.discovery(cybexos='available')), {'skipped': 'prepared'})
        upstream_only = self.prepare(self.discovery())
        self.assertEqual(upstream_only['scope'], 'upstream')

    def test_apps_that_install_themselves_go_before_a_system_update(self):
        both = self.discovery() | {'apps': {'state': 'available', 'available': 'google-chrome=2.0'}}
        # Without the choice they arrive together, for one review.
        together = self.prepare(both)
        self.assertEqual(together['scope'], 'upstream')
        self.finish(together)
        automatic.choose(self.engine.state, 'apps', True)
        first = self.prepare(both)
        self.assertEqual(first['scope'], 'apps')
        # They had their turn: a failure doesn't hold the system update back.
        self.finish(first, 'failed')
        atomic(self.engine.status_path, {'state': 'failed', 'requestId': first['requestId']})
        newer = both | {'upstream': both['upstream'] | {'available': '4' * 40}}
        second = self.prepare(newer)
        self.assertEqual(second['scope'], 'upstream')
        self.finish(second)
        atomic(self.engine.status_path, {'state': 'idle'})
        self.assertEqual(self.prepare(newer), {'skipped': 'prepared'}, 'neither is tried again')
        later = newer | {'apps': {'state': 'available', 'available': 'google-chrome=3.0'}}
        self.assertEqual(self.prepare(later)['scope'], 'apps')

    def test_a_release_whose_nixpkgs_is_unknown_is_prepared_with_it(self):
        # Staging reads the release's Nixpkgs from its own source; leaving it
        # out would make the new packages a second update.
        accepted = self.prepare(self.discovery(upstream='unreachable', cybexos='available'))
        self.assertEqual(accepted['scope'], 'both')
        self.assertEqual(automatic.target({}, self.discovery(upstream='current', cybexos='available'))[0], 'cybexos')

    def test_preparation_waits_for_people_power_and_networks(self):
        self.assertEqual(self.prepare(self.discovery('current')), {'skipped': 'current'})
        self.assertEqual(self.prepare(metered=True), {'skipped': 'metered'})
        for state in ('ready', 'stale', 'building', 'awaiting-boot', 'awaiting-login', 'rolled-back',
                      'recovery-failed', 'failed'):
            atomic(self.engine.status_path, {'state': state})
            self.assertEqual(self.prepare(), {'skipped': state})
        atomic(self.engine.status_path, {'state': 'idle'})
        automatic.choose(self.engine.state, 'prepare', False)
        self.assertEqual(self.prepare(), {'skipped': 'disabled'})
        self.assertFalse(list((self.engine.state / 'requests').glob('*.json')))

    def test_an_own_failure_is_retried_for_a_new_target_or_after_a_day(self):
        accepted = self.prepare()
        self.finish(accepted, 'failed')
        atomic(self.engine.status_path, {'state': 'failed', 'requestId': accepted['requestId']})
        self.assertEqual(self.prepare(now=2000.0), {'skipped': 'prepared'})
        retried = self.prepare(now=1000.0 + automatic.RETRY_SECONDS)
        self.assertEqual(retried['scope'], 'upstream')
        self.finish(retried, 'failed')
        atomic(self.engine.status_path, {'state': 'failed', 'requestId': retried['requestId']})
        newer = self.discovery()
        newer['upstream']['available'] = '3' * 40
        self.assertEqual(self.prepare(newer, now=1000.0 + automatic.RETRY_SECONDS + 1)['scope'], 'upstream')

    def held(self, **values):
        atomic(self.engine.status_path, {'state': 'failed', 'changeKind': 'update',
            'notPrebuilt': ['opencode-2.2.5'], 'finishedAt': 1000.0,
            'baseline': config_digest(self.working), 'inputs': {
                'nixpkgs': {'rev': '2' * 40}, 'cybexos': {'rev': 'c' * 40}}, **values})

    def test_a_new_source_or_configuration_retries_a_package_hold_promptly(self):
        self.held()
        newer = self.discovery()
        newer['upstream']['available'] = '3' * 40
        accepted = self.prepare(newer, now=1001.0)
        self.assertEqual(accepted['scope'], 'upstream')
        self.finish(accepted)
        self.held()
        (self.config / 'local/personal.nix').write_text('# a personal change\n{}')
        self.assertEqual(self.prepare(now=1002.0)['scope'], 'upstream')

    def ready(self, scope='both', version='1.1.0', requestId='b' * 32, finishedAt=1000.0, **values):
        record = self.engine.state / 'request-status' / (requestId + '.json')
        if not record.exists():
            atomic(record, {'id': requestId, 'action': 'stage', 'state': 'done', 'createdAt': 1.0}, 0o644)
        atomic(self.engine.status_path, {'state': 'ready', 'changeKind': 'update', 'scope': scope,
            'transaction': 'a' * 32, 'availableVersion': version, 'requestId': requestId,
            'finishedAt': finishedAt, 'inputs': {'nixpkgs': {'rev': '2' * 40}}, **values})

    def newer(self, release='1.2.0', packages='2' * 40):
        return {'upstream': {'state': 'available', 'available': packages},
                'cybexos': {'state': 'available', 'available': release}}

    def test_a_newer_release_prepares_a_prepared_update_again(self):
        self.ready()
        self.assertEqual(self.prepare(self.newer('1.1.0')), {'skipped': 'ready'})
        accepted = self.prepare(self.newer())
        self.assertEqual(accepted['scope'], 'both')
        self.assertEqual(read(self.engine.state / 'requests' / (accepted['requestId'] + '.json')),
                         {'action': 'stage', 'arguments': ['both']})
        # While it runs, nothing else is submitted.
        self.assertEqual(self.prepare(self.newer()), {'skipped': 'request'})
        self.finish(accepted, 'failed')
        # It failed and the prepared update stayed: the same set waits a day.
        self.ready(replacement={'state': 'failed', 'requestId': accepted['requestId']})
        self.assertEqual(self.prepare(self.newer(), now=2000.0), {'skipped': 'prepared'})
        self.assertEqual(self.prepare(self.newer(), now=1000.0 + automatic.RETRY_SECONDS)['scope'], 'both')

    def test_a_prepared_update_keeps_the_sources_the_person_chose(self):
        # The person prepared NixOS packages alone: a release is not added.
        self.ready('upstream', '1.0.0')
        self.assertEqual(self.prepare(self.newer('1.2.0')), {'skipped': 'ready'})
        accepted = self.prepare(self.newer('1.2.0', '3' * 40), now=1000.0 + automatic.OUTDATED_SECONDS)
        self.assertEqual(accepted['scope'], 'upstream')
        self.finish(accepted)
        # Cybex OS alone: newer packages are not added, a newer release is.
        self.ready('cybexos', '1.1.0', requestId='c' * 32)
        self.assertEqual(self.prepare(self.newer('1.1.0', '3' * 40), now=1000.0 + automatic.OUTDATED_SECONDS),
                         {'skipped': 'ready'})
        self.assertEqual(self.prepare(self.newer('1.2.0', '3' * 40))['scope'], 'cybexos')

    def test_background_preparation_takes_in_every_source_for_its_own_preview(self):
        accepted = self.prepare(self.discovery())
        self.assertEqual(accepted['scope'], 'upstream')
        self.finish(accepted)
        self.ready('upstream', '1.0.0', requestId=accepted['requestId'])
        self.assertEqual(self.prepare(self.newer('1.2.0'))['scope'], 'both')
        self.assertEqual(len(read(self.engine.state / automatic.LAST_RUN)['requests']), 2)
        # A record from before the list counts its one request as its own.
        atomic(self.engine.state / automatic.LAST_RUN, {'requestId': 'd' * 32, 'target': '', 'at': 0})
        self.assertEqual(automatic.submitted(read(self.engine.state / automatic.LAST_RUN)), ['d' * 32])

    def test_personal_changes_and_firmware_are_never_prepared_again(self):
        for values in ({'changeKind': 'software', 'scope': 'local'}, {'changeKind': 'configuration', 'scope': 'local'},
                       {'scope': 'firmware'}):
            self.ready(**values)
            self.assertEqual(self.prepare(self.newer()), {'skipped': 'ready'})
        self.ready()
        self.assertEqual(self.prepare(self.newer(), metered=True), {'skipped': 'metered'})
        automatic.choose(self.engine.state, 'prepare', False)
        self.assertEqual(self.prepare(self.newer()), {'skipped': 'disabled'})

    def test_confirmation_is_requested_only_for_a_trial_boot(self):
        confirm = lambda: automatic.confirm(self.engine, self.enqueue, self.status)
        atomic(self.engine.status_path, {'state': 'awaiting-boot'})
        self.assertEqual(confirm(), {'skipped': 'awaiting-boot'})
        atomic(self.engine.status_path, {'state': 'awaiting-login'})
        automatic.choose(self.engine.state, 'confirm', False)
        self.assertEqual(confirm(), {'skipped': 'disabled'})
        automatic.choose(self.engine.state, 'confirm', True)
        accepted = confirm()
        self.assertEqual(read(self.engine.state / 'requests' / (accepted['requestId'] + '.json')),
                         {'action': 'confirm', 'arguments': []})
        self.assertEqual(confirm(), {'skipped': 'request'})

    def test_metered_reads_network_manager(self):
        class Result:
            def __init__(self, stdout, returncode=0):
                self.stdout, self.returncode = stdout, returncode
        for stdout, expected in (('u 1\n', True), ('u 3\n', True), ('u 2\n', False), ('u 4\n', False), ('', False)):
            self.assertEqual(automatic.metered(lambda *args, **kwargs: Result(stdout)), expected)
        self.assertFalse(automatic.metered(lambda *args, **kwargs: Result('u 1', 1)))
        def missing(*args, **kwargs):
            raise OSError('no busctl')
        self.assertFalse(automatic.metered(missing))

    def test_finished_failures_can_be_dismissed_without_touching_files(self):
        for state in ('failed', 'interrupted', 'rolled-back'):
            identifier = state[0] * 32 if state[0] in 'abcdef' else 'a' * 32
            self.engine.tx(identifier).mkdir(exist_ok=True)
            atomic(self.engine.status_path, {'state': state, 'transaction': identifier, 'error': 'private cause'})
            self.engine.discard(identifier)
            result = read(self.engine.status_path)
            self.assertEqual((result['state'], result['error'], result['transaction']), ('idle', '', None))
            self.assertTrue(self.engine.tx(identifier).is_dir())
        atomic(self.engine.status_path, {'state': 'recovery-failed', 'transaction': 'a' * 32})
        with self.assertRaises(Failure):
            self.engine.discard('a' * 32)
        atomic(self.engine.status_path, {'state': 'awaiting-boot', 'transaction': 'a' * 32})
        with self.assertRaises(Failure):
            self.engine.discard('a' * 32)

    def test_cadence_jitter_tolerance_prevents_skipping_weekly_runs_and_preserves_short_cadence(self):
        # Weekly cadence (7d) subtracts 3h jitter so RandomizedDelaySec=2h firing 2h early still runs!
        start = 10_000_000.0
        atomic(self.engine.state / automatic.LAST_RUN, {'target': 'old', 'at': start}, 0o644)
        # 6d 20h (< 7d - 3h = 6d 21h) -> still skipped!
        early = automatic.prepare(
            self.engine, self.enqueue, self.status, config_digest,
            discover=lambda: self.discovery(), is_metered=lambda: False,
            now=lambda: start + automatic.ARCH_CADENCE_SECONDS - 4 * 3600,
            cadence=automatic.ARCH_CADENCE_SECONDS,
        )
        self.assertEqual(early, {'skipped': 'cadence'})
        # 6d 22h (>= 7d - 3h) -> runs cleanly without skipping a week!
        on_time = automatic.prepare(
            self.engine, self.enqueue, self.status, config_digest,
            discover=lambda: self.discovery(), is_metered=lambda: False,
            now=lambda: start + automatic.ARCH_CADENCE_SECONDS - 2 * 3600,
            cadence=automatic.ARCH_CADENCE_SECONDS,
        )
        self.assertEqual(on_time['scope'], 'upstream')
        self.finish(on_time)

        # Short NixOS 6h cadence (< 24h) has ZERO jitter subtraction (5h59m still skipped).
        short_start = 20_000_000.0
        atomic(self.engine.state / automatic.LAST_RUN, {'target': 'old2', 'at': short_start}, 0o644)
        short_early = automatic.prepare(
            self.engine, self.enqueue, self.status, config_digest,
            discover=lambda: self.discovery(), is_metered=lambda: False,
            now=lambda: short_start + automatic.NIXOS_CADENCE_SECONDS - 60,
            cadence=automatic.NIXOS_CADENCE_SECONDS,
        )
        self.assertEqual(short_early, {'skipped': 'cadence'})
        short_due = automatic.prepare(
            self.engine, self.enqueue, self.status, config_digest,
            discover=lambda: self.discovery(), is_metered=lambda: False,
            now=lambda: short_start + automatic.NIXOS_CADENCE_SECONDS,
            cadence=automatic.NIXOS_CADENCE_SECONDS,
        )
        self.assertEqual(short_due['scope'], 'upstream')


if __name__ == '__main__':
    unittest.main()
