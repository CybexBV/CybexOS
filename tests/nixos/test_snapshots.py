"""Tested NixOS package snapshots: the signed list, the choice of one, and staging it."""
import json
from pathlib import Path
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import test_lifecycle as lifecycle
from cybexos import cli, inputs, schedule, snapshots, trust
from cybexos.common import CommandFailure, Failure, atomic, read
from cybexos.staging import NotBuilt

DAY = 24 * 3600
NOW = 1800000000
RELEASE = '1.1.0'


def rev(number):
    return f'{number:02x}' * 20


def stamp(seconds):
    return time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime(seconds))


def entry(number, modified, *, tested=None, releases=(RELEASE,), ref='nixos-26.11', **extra):
    """A list entry for a revision named by its number."""
    return {'rev': rev(number), 'narHash': 'sha256-' + 'A' * 43 + '=', 'lastModified': modified, 'ref': ref,
            'release': f'{ref}.{number}.{rev(number)[:12]}', 'testedAt': stamp(modified if tested is None else tested),
            'releases': list(releases)} | extra


def record(*entries, serial=1):
    return {'schema': 1, 'kind': snapshots.KIND, 'serial': serial, 'publishedAt': stamp(NOW - DAY), 'expiresAt': stamp(NOW + 6 * DAY),
            'snapshots': list(entries)}


def machine(modified=NOW - 20 * DAY, ref='nixos-26.11'):
    value = lifecycle.lock()
    node = value['nodes']['nixpkgs']
    node['locked']['lastModified'] = modified
    node['original']['ref'] = ref
    return value


class SignedList(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.base = Path(temp.name)
        self.key, public = lifecycle.make_ed25519_keypair(self.base)
        self.keys = {trust.SNAPSHOT_KEY_ID: public, trust.ARCH_CANARY_KEY_ID: public, 'test-1': public}

    def signed(self, value, key_id=trust.SNAPSHOT_KEY_ID):
        # sign_manifest checks an Arch hold's own shape; the envelope is what matters here.
        with patch('cybexos.trust._validate_arch_hold'):
            return trust.sign_manifest(value, key_id, self.key)

    def test_only_its_own_signer_may_publish_the_list(self):
        value = record(entry(1, NOW))
        self.assertEqual(snapshots.verify(self.signed(value), self.keys, now=NOW), value)
        for other in ('test-1', trust.ARCH_CANARY_KEY_ID):
            with self.subTest(other=other), self.assertRaisesRegex(Failure, 'not authorized'):
                snapshots.verify(self.signed(value, other), self.keys, now=NOW)

    def test_the_signer_can_sign_no_release_and_no_hold(self):
        channel = {'schema': 1, 'channel': 'stable', 'releases': []}
        with self.assertRaisesRegex(Failure, 'not authorized'):
            trust.verify_manifest(self.signed(channel), 'stable', self.keys)
        with self.assertRaisesRegex(Failure, 'not authorized'):
            trust.verify_arch_hold(self.signed({}), channel='stable', keys=self.keys)

    def test_a_changed_list_and_an_unprovisioned_key_are_refused(self):
        data = json.loads(self.signed(record(entry(1, NOW))))
        data['payload'] = data['payload'].replace(rev(1), rev(2))
        with self.assertRaisesRegex(Failure, 'signature is invalid'):
            snapshots.verify(json.dumps(data), self.keys, now=NOW)
        with patch.dict(trust.SNAPSHOT_KEYS, clear=True), self.assertRaisesRegex(Failure, 'not been provisioned'):
            snapshots.fetch(self.base)

    def test_the_updater_ships_the_public_key(self):
        self.assertIn('BEGIN PUBLIC KEY', trust.SNAPSHOT_KEYS[trust.SNAPSHOT_KEY_ID])
        self.assertNotIn(trust.SNAPSHOT_KEY_ID, trust.TRUSTED_KEYS)

    def test_malformed_entries_refuse_the_whole_list(self):
        good = entry(1, NOW)
        for change in ({'rev': 'main'}, {'rev': rev(2)}, {'ref': 'nixos-unstable'}, {'ref': 'nixos-27.05'}, {'releases': []},
                       {'releases': ['latest']}, {'yanked': ''}, {'yanked': True}, {'without': []}, {'without': [1]},
                       {'without': 'nvidia'}, {'testedAt': 'today'}, {'narHash': 'sha256-x'},
                       {'release': '../../nixos-26.11.1.' + rev(1)[:12]}):
            with self.subTest(change=change), self.assertRaises(Failure):
                snapshots.validate(record(good | change))
        for value in (record(good, good), record(good) | {'kind': 'arch-hold'}, record(good, serial=0), record(good) | {'expiresAt': stamp(NOW - 2 * DAY)}, {}, None):
            with self.subTest(value=value), self.assertRaises(Failure):
                snapshots.validate(value)

    def test_an_older_list_is_refused_once_a_newer_was_read(self):
        self.serve(record(entry(1, NOW), serial=5))
        self.assertEqual(snapshots.fetch(self.base, keys=self.keys, now=NOW)['serial'], 5)
        self.serve(record(entry(1, NOW), serial=4))
        with self.assertRaisesRegex(Failure, 'older than one'):
            snapshots.fetch(self.base, keys=self.keys, now=NOW)

    def serve(self, value):
        """What download.cybex.net answers: a list, or None when it can't be reached."""
        def get(fetcher, url, **options):
            self.assertEqual(url, 'https://download.cybex.net/cybexos/snapshots/nixpkgs.json')
            if value is None:
                raise Failure('Release endpoint unreachable')
            return self.signed(value)
        patched = patch('cybexos.trust.Fetcher.get', get)
        patched.start()
        self.addCleanup(patched.stop)

    def test_an_expired_list_says_nothing(self):
        data = self.signed(record(entry(1, NOW)))
        snapshots.verify(data, self.keys, now=NOW + 6 * DAY - 1)
        with self.assertRaisesRegex(Failure, 'expired'):
            snapshots.verify(data, self.keys, now=NOW + 6 * DAY)

    def test_installing_needs_a_list_that_still_vouches(self):
        found = entry(1, NOW)
        def ask(now=NOW, release=RELEASE):
            snapshots.authorize(self.base, found, release, keys=self.keys, now=now)
        self.serve(None)
        with self.assertRaisesRegex(Failure, 'Connect to the internet'):
            ask()
        self.serve(record(found, serial=2))
        ask()
        # The list read just now stands in while the network is away, not for long.
        self.serve(None)
        ask(NOW + 2 * DAY)
        with self.assertRaisesRegex(Failure, 'Connect to the internet'):
            ask(NOW + 3 * DAY)
        # A replayed older list doesn't help, nor hide the newer one.
        self.serve(record(found, serial=1))
        ask(NOW + DAY)
        for value, message in ((record(found | {'yanked': 'No sound.'}, serial=3), r'withdrawn .* \(No sound\)'),
                               (record(entry(2, NOW), serial=4), 'too old'),
                               (record(found | {'needs': 'more'}, serial=5), 'too old')):
            with self.subTest(message=message):
                self.serve(value)
                with self.assertRaisesRegex(snapshots.Unauthorized, message):
                    ask()
        self.serve(record(found, serial=6))
        with self.assertRaisesRegex(snapshots.Unauthorized, 'too old'):
            ask(release='1.2.0')


class Choice(unittest.TestCase):
    def pick(self, *entries, chosen='daily', lock=None, **options):
        found = snapshots.pick(record(*entries), chosen=chosen, lock=lock or machine(), release=RELEASE, now=NOW, **options)
        return found and int(found['rev'][:2], 16)

    def test_daily_takes_the_newest_tested_with_the_release(self):
        old, new = entry(1, NOW - 2 * DAY), entry(2, NOW - DAY)
        self.assertEqual(self.pick(old, new), 2)
        self.assertEqual(self.pick(old, entry(2, NOW - DAY, releases=['1.0.0'])), 1)
        self.assertIsNone(self.pick(entry(2, NOW - DAY, releases=['1.0.0'])))

    def test_weekly_waits_a_week_and_moves_once_a_week(self):
        old, new = entry(1, NOW - 8 * DAY), entry(2, NOW - DAY)
        self.assertEqual(self.pick(old, new, chosen='weekly'), 1)
        self.assertIsNone(self.pick(new, chosen='weekly'))
        # A week after the last one was installed, whatever its commit's date.
        self.assertIsNone(self.pick(old, new, chosen='weekly', installed_at=NOW - 6 * DAY))
        self.assertEqual(self.pick(old, new, chosen='weekly', installed_at=NOW - 7 * DAY), 1)
        self.assertEqual(self.pick(old, new, installed_at=NOW), 2, 'daily has no such wait')

    def test_a_machine_can_wait_for_releases(self):
        self.assertIsNone(self.pick(entry(1, NOW), chosen='release'))

    def test_never_back_and_never_to_another_branch(self):
        self.assertIsNone(self.pick(entry(1, NOW - 3 * DAY), lock=machine(NOW - 2 * DAY)))
        self.assertIsNone(self.pick(entry(1, NOW), lock=machine(ref='nixos-unstable')))
        self.assertIsNone(self.pick(entry(1, NOW, ref='nixos-27.05')))

    def test_the_release_keeps_its_own_newer_packages_and_its_own_branch_move(self):
        pinned = {'rev': rev(9), 'narHash': 'sha256-' + 'A' * 43 + '=', 'lastModified': NOW - DAY, 'ref': 'nixos-26.11'}
        self.assertIsNone(self.pick(entry(1, NOW - 2 * DAY), pinned=pinned))
        self.assertEqual(self.pick(entry(1, NOW), pinned=pinned), 1)
        self.assertIsNone(self.pick(entry(1, NOW), pinned=pinned | {'ref': 'nixos-27.05'}))

    def test_withdrawn_failed_and_unfit_snapshots_are_passed_over(self):
        old = entry(1, NOW - 2 * DAY)
        self.assertEqual(self.pick(old, entry(2, NOW, yanked='Sound stops after suspend')), 1)
        self.assertEqual(self.pick(old, entry(2, NOW), skip={rev(2): NOW}), 1)
        unfit = entry(2, NOW, without=['nvidia'])
        self.assertEqual(self.pick(old, unfit, nvidia=True), 1)
        self.assertEqual(self.pick(old, unfit), 2)

    def test_a_later_kind_of_entry_is_passed_over_not_the_list(self):
        old = entry(1, NOW - 2 * DAY)
        for later in ({'without': ['ipu7']}, {'needs': 'something new'}):
            with self.subTest(later=later):
                snapshots.validate(record(old, entry(2, NOW, **later)))
                self.assertEqual(self.pick(old, entry(2, NOW, **later)), 1)

    def test_nixos_itself_must_have_published_the_revision(self):
        asked = []
        class Site:
            def __init__(self, answer):
                self.answer = answer
            def get(self, url, **options):
                asked.append(url)
                return self.answer
        found = entry(1, NOW)
        self.assertEqual(snapshots.published(found, Site(rev(1).encode() + b'\n')), found)
        self.assertEqual(asked, [f'https://releases.nixos.org/nixos/26.11/nixos-26.11.1.{rev(1)[:12]}/git-revision'])
        with self.assertRaisesRegex(Failure, 'did not publish'):
            snapshots.published(found, Site(rev(2).encode()))

    def test_the_content_and_date_come_from_github_not_the_list(self):
        found = entry(1, NOW)
        got = {'hash': found['narHash'], 'locked': {'lastModified': NOW}}
        self.assertEqual(snapshots.confirm(found, got), found)
        for wrong in ({'hash': 'sha256-' + 'B' * 43 + '='}, {'locked': {'lastModified': NOW - DAY}}, {'locked': None}):
            with self.subTest(wrong=wrong), self.assertRaisesRegex(Failure, 'not what NixOS published'):
                snapshots.confirm(found, got | wrong)

    def test_the_schedule_defaults_to_daily_and_fails_to_releases(self):
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory)
            self.assertEqual(schedule.schedule(state), 'daily')
            self.assertEqual(schedule.choose(state, 'weekly'), 'weekly')
            self.assertEqual(schedule.schedule(state), 'weekly')
            with self.assertRaises(Failure):
                schedule.choose(state, 'hourly')
            for broken in ('{', '[]', '{"packages": "hourly"}'):
                (state / schedule.POLICY).write_text(broken)
                self.assertEqual(schedule.schedule(state), 'release', broken)


class Staging(unittest.TestCase):
    def setUp(self):
        lifecycle.EngineTests.setUp(self)
        # A machine on the stable branch, whose installed release pins what it has.
        old = machine()
        locked = old['nodes']['nixpkgs']['locked']
        self.pinned = {'rev': locked['rev'], 'narHash': locked['narHash'], 'lastModified': locked['lastModified'], 'ref': 'nixos-26.11'}
        atomic(self.config / 'flake.lock', old)
        atomic(self.release, {'version': '1.0.0', 'architecture': 'x86_64-linux', 'nixos': '26.11', 'nixpkgs': self.pinned})
        self.list = record(entry(1, NOW, releases=['1.0.0', RELEASE]))
        self.published = True
        def fetch(state, max_age=0, keys=None, now=None):
            if self.list is None:
                raise Failure('The list is unreachable.')
            return self.list
        def published(found, fetcher):
            if not self.published:
                raise Failure('NixOS did not publish this')
            return found
        for name, value in (('fetch', fetch), ('published', published)):
            patched = patch(f'cybexos.engine.snapshots.{name}', value)
            patched.start()
            self.addCleanup(patched.stop)
        # GitHub's own answer for the bare revision.
        self.content = {'hash': entry(1, NOW)['narHash'], 'locked': {'lastModified': NOW}}
        original = self.engine.run
        def run(*args, **kwargs):
            if args[:3] == ('nix', 'flake', 'prefetch') and args[4].startswith('github:NixOS/nixpkgs/'):
                self.assertEqual(args[4], 'github:NixOS/nixpkgs/' + rev(1))
                return json.dumps(self.content)
            return original(*args, **kwargs)
        run.log = run.observer = None
        self.engine.run = run

    def nixpkgs(self, stage):
        return inputs.identity(read(self.engine.tx(stage['id']) / 'config/flake.lock'), 'nixpkgs')['rev']

    def test_discovery_offers_the_snapshot_without_a_release(self):
        current = {'state': 'current', 'available': '1.0.0'}
        found = self.engine.upstream(read(self.config / 'flake.lock'), current)
        self.assertEqual((found['state'], found['available'], found['release']), ('available', rev(1), '1.0.0'))
        for change in ('list', 'published'):
            with self.subTest(change=change):
                setattr(self, change, None)
                unknown = self.engine.upstream(read(self.config / 'flake.lock'), current)
                self.assertEqual(unknown['state'], 'unreachable', 'never "up to date" by guess')
                self.assertIn('status is unknown', unknown['error'])
                self.list, self.published = record(entry(1, NOW, releases=['1.0.0', RELEASE])), True

    def test_packages_alone_move_to_the_snapshot_and_keep_everything_else(self):
        stage = self.engine.stage('upstream')
        self.assertEqual(self.nixpkgs(stage), rev(1))
        self.assertEqual(stage['snapshot']['rev'], rev(1))
        after = read(self.engine.tx(stage['id']) / 'config/flake.lock')
        self.assertTrue(inputs.unchanged_graph(read(self.config / 'flake.lock'), after, 'cybexos'))
        self.assertEqual((self.config / 'local/personal.nix').read_text(), '# packages, VPN, services sentinel\n{}')

    def test_a_broken_snapshot_falls_back_and_is_not_tried_again(self):
        original = self.engine._build_candidate_system
        def build(kind, scope, config, old, new, root=None):
            if inputs.identity(new, 'nixpkgs')['rev'] == rev(1):
                raise NotBuilt(['voxtype-1'])
            return original(kind, scope, config, old, new, root=root)
        with patch.object(self.engine, '_build_candidate_system', build):
            with self.assertRaises(NotBuilt):
                cli.stage_update(self.engine, 'upstream', 'a' * 32)
        self.assertEqual(list(snapshots.failed(self.engine.channel_state)), [rev(1)])
        self.assertEqual(self.engine.upstream(read(self.config / 'flake.lock'), {'state': 'current'})['state'], 'current')

    def test_app_updates_do_not_wait_for_packages_that_cannot_be_prepared(self):
        stages, stage = [], self.engine.stage
        def staged(scope, **options):
            stages.append(scope)
            if scope == 'upstream':
                raise NotBuilt(['voxtype-1'])
            return {'id': 'b' * 32, 'reviewToken': 'c' * 64, 'appsOnly': False}
        for apps, expected in (('available', ['upstream', 'apps']), ('current', ['upstream'])):
            with self.subTest(apps=apps), patch.object(self.engine, 'stage', staged), \
                    patch.object(self.engine, 'check_apps', lambda max_age=0, found=apps: {'state': found}):
                stages.clear()
                if apps == 'available':
                    cli.stage_update(self.engine, 'upstream', 'a' * 32)
                else:
                    with self.assertRaises(NotBuilt):
                        cli.stage_update(self.engine, 'upstream', 'a' * 32)
                self.assertEqual(stages, expected)
        # A prepared update stays the one to install.
        stage('upstream')
        with patch.object(self.engine, 'check_apps', lambda max_age=0: {'state': 'available'}):
            self.assertFalse(cli.apps_alone(self.engine, 'upstream'))

    def test_a_withdrawn_snapshot_is_not_installed(self):
        stage = self.engine.stage('upstream')
        self.list = record(entry(1, NOW, releases=['1.0.0'], yanked='Sound stops after suspend.'))
        with self.assertRaisesRegex(Failure, 'withdrawn after they were prepared'):
            self.engine.apply(stage['id'], stage['reviewToken'])
        self.assertEqual(read(self.engine.status_path)['state'], 'stale')

    def test_without_the_list_a_prepared_snapshot_waits(self):
        stage = self.engine.stage('upstream')
        self.list = None
        with self.assertRaisesRegex(Failure, 'Connect to the internet'):
            self.engine.apply(stage['id'], stage['reviewToken'])
        self.assertEqual(read(self.engine.status_path)['state'], 'ready', 'it can be installed once connected')

    def test_waiting_for_releases_sets_a_prepared_snapshot_aside(self):
        stage = self.engine.stage('upstream')
        self.assertFalse(self.engine.schedule_changed())
        schedule.choose(self.engine.state, 'release')
        with self.assertRaisesRegex(Failure, 'only with Cybex OS releases'):
            self.engine.apply(stage['id'], stage['reviewToken'])
        stage = self.engine.status(state='ready', transaction=stage['id'], reviewToken=stage['reviewToken'])
        self.assertTrue(self.engine.schedule_changed())
        self.assertEqual(read(self.engine.status_path)['state'], 'stale')

    def test_other_content_under_the_revision_is_refused(self):
        self.content['hash'] = 'sha256-' + 'B' * 43 + '='
        with self.assertRaisesRegex(Failure, 'not what NixOS published'):
            self.engine.stage('upstream')
        self.assertIn(rev(1), snapshots.failed(self.engine.channel_state))

    def test_a_failed_newer_snapshot_never_replaces_a_prepared_one_with_older_packages(self):
        self.engine.release_source = lambda candidate: candidate | {'narHash': lifecycle.NAR_NEW, 'nixpkgs': self.pinned}
        prepared = self.engine.stage('both')
        self.assertEqual(self.nixpkgs(prepared), rev(1))
        def broken(*args, **options):
            raise NotBuilt(['voxtype-1'])
        with patch.object(self.engine, '_build_candidate_system', broken), self.assertRaises(NotBuilt):
            cli.stage_update(self.engine, 'both', 'a' * 32)
        status = read(self.engine.status_path)
        self.assertEqual((status['state'], status['transaction']), ('ready', prepared['id']))

    def test_a_desktop_that_fails_its_check_is_not_offered_again(self):
        original = self.engine.run
        def run(*args, **kwargs):
            if args[0].endswith('/cybexos-desktop-check'):
                raise CommandFailure('cybexos-desktop-check', 1, 'Hyprland does not start')
            return original(*args, **kwargs)
        run.log = run.observer = None
        self.engine.run = run
        with self.assertRaises(CommandFailure):
            self.engine.stage('upstream')
        self.assertIn(rev(1), snapshots.failed(self.engine.channel_state))
        snapshots.forget_failure(self.engine.channel_state, rev(1))
        self.assertEqual(snapshots.failed(self.engine.channel_state), {})

    def test_going_back_offers_the_next_snapshot_instead(self):
        stage = self.engine.stage('upstream')
        with patch.object(self.engine, 'select_config'):
            self.engine.restore(stage, 'Explicit rollback requested')
        self.assertIn(rev(1), snapshots.failed(self.engine.channel_state))


class TrialBoot(unittest.TestCase):
    def test_a_new_desktop_stack_needs_a_trial_boot(self):
        from cybexos.config_tree import boot_path
        with tempfile.TemporaryDirectory() as directory:
            paths = []
            for name, stack in (('old', ['mesa-1']), ('same', ['mesa-1']), ('new', ['mesa-2']), ('before', None)):
                system = Path(directory, name)
                atomic_target = system / 'etc/cybexos/components.json'
                atomic_target.parent.mkdir(parents=True)
                atomic(atomic_target, {'schema': 1, 'components': {}} | ({'stack': stack} if stack else {}))
                for item in ('kernel', 'initrd'):
                    (system / item).symlink_to('/nix/store/' + item)
                paths.append(boot_path(system))
        self.assertEqual(paths[0], paths[1])
        self.assertNotEqual(paths[0], paths[2])
        self.assertNotEqual(paths[0], paths[3])


if __name__ == '__main__':
    unittest.main()
