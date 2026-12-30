"""Installer safety and hardware detection regression fixtures, not ISO tests."""
import contextlib
import copy
import importlib.machinery
import importlib.util
import io
import json
import os
import re
from pathlib import Path
import shutil
import sys
import tempfile
import threading
import tomllib
import unittest
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'lifecycle'))
loader = importlib.machinery.SourceFileLoader('cybexos_installer', str(ROOT / 'installer/cybexos-install'))
spec = importlib.util.spec_from_loader(loader.name, loader)
installer = importlib.util.module_from_spec(spec)
loader.exec_module(installer)
# The record of what was written to a disk, beside /run on the medium.
RUN = tempfile.TemporaryDirectory(prefix='cybexos-installer-run-')
installer.WRITTEN = Path(RUN.name) / 'written'
HeldDisk = installer.HeldDisk


class UnheldDisk:
    """The held disk for installations whose disk and commands are made up (HeldDiskTests has the real one)."""

    def __init__(self, plan):
        installer.disk_guard(plan)
        self.path = plan['disk']

    def __enter__(self):
        return self

    def __exit__(self, *_error):
        pass

    def guarded(self, run):
        return run

    def reread(self, run, *_partitions):
        run('blockdev', '--rereadpt', self.path)
        run('udevadm', 'settle')


installer.HeldDisk = UnheldDisk


# The vendor checkout's own lock is the tested-Nixpkgs fixture.
VENDOR_LOCK = json.loads((ROOT / 'flake.lock').read_text())
TESTED_NIXPKGS = VENDOR_LOCK['nodes'][VENDOR_LOCK['nodes'][VENDOR_LOCK['root']]['inputs']['nixpkgs']]
STORE_SOURCE = '/nix/store/' + 'c' * 32 + '-source'


def nix_lock(config, nixpkgs=None):
    """Fixture for nix flake lock: reuse the seeded root entry (or simulate a
    refresh to `nixpkgs`) and add the vendor input that follows it."""
    lock = json.loads((config / 'flake.lock').read_text())
    if nixpkgs is not None:
        lock['nodes']['nixpkgs'] = nixpkgs
    lock['nodes']['root']['inputs']['cybexos'] = 'cybexos'
    lock['nodes']['cybexos'] = {'inputs': {'nixpkgs': ['nixpkgs']},
                                'locked': {'type': 'path', 'path': str(ROOT), 'narHash': 'sha256-' + 'C' * 43 + '='},
                                'original': {'type': 'path', 'path': str(ROOT)}}
    (config / 'flake.lock').write_text(json.dumps(lock))


WIFI_JOINED = installer.wifi_joined


def plan():
    return {'disk': '/dev/vda', 'serial': 'QA-DISK', 'hostname': 'cybexos-test', 'username': 'tester',
            'timezone': 'UTC', 'locale': 'en_US.UTF-8', 'keyboard': 'us',
            'encrypted': True, 'autoLogin': True, 'nvidiaOpen': True}


class PlanTests(unittest.TestCase):
    def setUp(self):
        timezone = patch.object(installer, 'known_timezone', return_value=True)
        timezone.start(); self.addCleanup(timezone.stop)

    def test_typed_choices_and_encryption_gate(self):
        self.assertEqual(installer.validate(plan()), plan())
        invalid = [('autoLogin', 'true'), ('encrypted', False), ('hostname', '../etc'),
                   ('username', 'root'), ('disk', '/dev/vda1'), ('timezone', '../../etc'), ('timezone', '/etc/passwd'), ('locale', 'en/US'),
                   ('features', {'unknown': True}), ('features', {'steam': 1}),
                   ('desktopKeyboard', 'us;echo unsafe'), ('keepNetwork', 'yes'), ('desktopKeyboardVariant', 'intl'), ('desktopKeyboardVariant', 5), ('serial', 'a\nb'), ('locale', None)]
        for key, value in invalid:
            choice = plan(); choice[key] = value
            with self.subTest(key=key, value=value), self.assertRaises(installer.Failure):
                installer.validate(choice)
        with self.assertRaises(installer.Failure):
            installer.validate([])
        # NixOS and Linux refuse such a name only after the disk is erased.
        with self.assertRaisesRegex(installer.Failure, 'hyphen'):
            installer.validate(plan() | {'hostname': 'ada-'})
        choice = plan() | {'keyboard': 'us-acentos', 'desktopKeyboard': 'us', 'desktopKeyboardVariant': 'intl', 'keepNetwork': True}
        self.assertEqual(installer.validate(choice), choice)
        with self.assertRaises(installer.Failure):
            installer.validate(choice | {'desktopKeyboardVariant': 'intl";'})

    def test_only_nixos_plans_are_accepted(self):
        for extra in ({}, {'base': 'nixos'}):
            installer.validate(plan() | extra)
        for extra in ({'base': 'arch'}, {'base': 'fedora'}, {'base': None}, {'arch': {}},
                      {'extraKernelParams': []}, {'software': {'apps': []}}):
            with self.subTest(extra=extra), self.assertRaises(installer.Failure):
                installer.validate(plan() | extra)

    def test_software_choices_are_valid_distinct_package_attributes(self):
        choice = plan(); choice['software'] = {'packages': ['zed-editor', 'kdePackages.okular', 'python3Packages.black']}
        self.assertEqual(installer.validate(choice)['software']['packages'], ['zed-editor', 'kdePackages.okular', 'python3Packages.black'])
        invalid = [[], {'packages': 'gimp'}, {'packages': ['gimp', 'gimp']}, {'packages': ['gimp'], 'profiles': ['graphics']},
                   {'packages': ['../gimp']}, {'packages': ['pkgs.${evil}']}, {'packages': ['gimp; rm']}, {'packages': ['.gimp']},
                   {'packages': ['gimp.']}, {'packages': [1]}, {'packages': ['a' * 201]}, {'packages': [f'p{i}' for i in range(513)]}, {}]
        for software in invalid:
            choice = plan(); choice['software'] = software
            with self.subTest(software=str(software)[:60]), self.assertRaises(installer.Failure):
                installer.validate(choice)
        choice = plan(); choice['software'] = {'packages': [f'p{i}' for i in range(512)]}
        installer.validate(choice)

    def test_missing_or_unsafe_live_layout_stops_before_disk_enumeration(self):
        for policy in (None, {}, {'minimumDiskGiB': 64, 'espGiB': -1},
                       {'minimumDiskGiB': 64, 'espGiB': 64}):
            with self.subTest(policy=policy), patch.object(installer, 'read', return_value=policy), \
                    patch.object(installer, 'disks') as disks, self.assertRaises(installer.Failure):
                installer.disk_guard(plan())
            disks.assert_not_called()


class AccountNameTests(unittest.TestCase):
    def setUp(self):
        timezone = patch.object(installer, 'known_timezone', return_value=True)
        timezone.start(); self.addCleanup(timezone.stop)

    def test_optional_full_name_is_a_safe_description(self):
        for name in ('Ada Lovelace', 'José García', "Seán O'Brien-Smith"):
            candidate = plan(); candidate['fullName'] = name
            with self.subTest(name=name):
                self.assertEqual(installer.validate(candidate)['fullName'], name)
        for name in ('Ada: admin', 'a,b', '${pkgs.x}', 'a"b', 'back\\slash', 'tab\tname', ' padded', '', 'x' * 65):
            candidate = plan(); candidate['fullName'] = name
            with self.subTest(name=name), self.assertRaises(installer.Failure):
                installer.validate(candidate)

    def test_system_names_from_the_installed_product_are_reserved(self):
        with tempfile.TemporaryDirectory() as directory:
            etc = Path(directory)
            (etc / 'installer-reserved-names.json').write_text(json.dumps(['messagebus', 'nobody', 'wheel']))
            with patch.object(installer, 'ETC', etc):
                for name in ('messagebus', 'nobody', 'wheel', 'root', 'nixos'):
                    with self.subTest(name=name), self.assertRaises(installer.Failure):
                        installer.validate_field('username', name)
                installer.validate_field('username', 'ada')
                # Computer names only avoid the two account names.
                installer.validate_field('hostname', 'messagebus')

    def test_lost_screen_output_never_stops_the_worker(self):
        class Broken(io.StringIO):
            def write(self, _text):
                raise BrokenPipeError()
        with patch.object(installer, 'JSON_UI', True), patch.object(installer.sys, 'stdout', Broken()):
            installer.event('stage', stage=4, message='Building')
            self.assertFalse(installer.JSON_UI)
            installer.event('stage', stage=5, message='Account')


class InstallationDetailsTests(unittest.TestCase):
    def test_private_details_are_bounded_plain_text_and_missing_log_is_readable(self):
        with tempfile.TemporaryDirectory(prefix='cybexos-details-') as directory:
            log = Path(directory) / 'installation.log'
            with patch.object(installer, 'INSTALL_LOG', log), patch.object(installer, 'MAX_DETAILS', 160):
                self.assertIn('No installation log', installer.installation_details()['text'])
                log.write_bytes(b'old output\n' * 100 + b'\x1b[31merror: build failed\x1b[0m\nlast line\n')
                details = installer.installation_details()
                self.assertTrue(details['truncated'])
                self.assertLessEqual(len(details['text']), 160)
                self.assertIn('error: build failed\nlast line', details['text'])
                self.assertNotIn('\x1b', details['text'])

    def test_details_do_not_take_the_installation_lock_or_start_disk_work(self):
        with tempfile.TemporaryDirectory(prefix='cybexos-details-') as directory:
            etc = Path(directory)
            (etc / 'installer').touch()
            output = io.StringIO()
            with patch.object(installer, 'ETC', etc), patch.object(installer.os, 'geteuid', return_value=0), \
                    patch.object(sys, 'argv', ['cybexos-install', '--diagnostics']), \
                    patch.object(installer, 'LOCK') as lock, patch.object(installer, 'install') as install, \
                    patch.object(installer, 'installation_details', return_value={'text': 'build failure', 'truncated': False}), \
                    patch.object(installer.os, 'umask'), contextlib.redirect_stdout(output):
                installer.main()
            self.assertEqual(json.loads(output.getvalue())['text'], 'build failure')
            lock.open.assert_not_called()
            install.assert_not_called()


class PrivilegeTests(unittest.TestCase):
    def test_a_non_root_start_is_refused_without_sudo_or_the_lock(self):
        # The medium has no sudo; its services and recovery shell are root.
        with tempfile.TemporaryDirectory(prefix='cybexos-privilege-') as directory:
            etc = Path(directory)
            (etc / 'installer').touch()
            with patch.object(installer, 'ETC', etc), patch.object(installer.os, 'geteuid', return_value=1000), \
                    patch.object(sys, 'argv', ['cybexos-install', '--terminal']), patch.object(installer.os, 'umask'), \
                    patch.object(installer.os, 'execv') as execute, patch.object(installer, 'LOCK') as lock, \
                    self.assertRaisesRegex(installer.Failure, 'Run the installer as root'):
                installer.main()
            execute.assert_not_called()
            lock.open.assert_not_called()


class InteractiveTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-installer-interactive-')
        self.addCleanup(directory.cleanup)
        self.etc = Path(directory.name)
        self.defaults = {key: True for key in installer.FEATURES}
        (self.etc / 'installer-defaults.json').write_text(json.dumps(self.defaults))
        (self.etc / 'installer-layout.json').write_text(json.dumps({'minimumDiskGiB': 64, 'espGiB': 16}))
        disk = {'path': '/dev/vda', 'type': 'disk', 'size': 80 * 1024**3, 'model': 'QA disk', 'serial': 'QA-DISK'}
        for fixture in (patch.object(installer, 'ETC', self.etc), patch.object(installer, 'check_platform'),
                        patch.object(installer, 'detect', return_value={'nvidia': False}),
                        patch.object(installer, 'disks', return_value=[{'path':'/dev/zram0', 'type':'disk'}, disk]), patch.object(installer, 'disk_guard'),
                        patch.object(installer, 'known_timezone', side_effect=lambda value: value == 'UTC'),
                        patch.object(installer, 'wifi_joined', return_value=False), patch.object(installer, 'load_keymap'),
                        patch.dict(os.environ, {'CYBEXOS_UPDATER_SHARE': str(ROOT / 'assets'),
                                                'CYBEXOS_INSTALLER_SOFTWARE': str(ROOT / 'desktop/software')})):
            fixture.start(); self.addCleanup(fixture.stop)
        self.addCleanup(installer.SHOWN.clear)

    def test_a_disk_that_changed_after_the_list_shows_a_new_list(self):
        changed = installer.coded('disk', 'What is on this disk changed since it was shown. Nothing has been erased.')
        with patch.object(installer, 'disk_guard', side_effect=[changed, None]) as guard:
            result, output = self.run_flow(['1', '1', 'cybexqa', '', '', '', '', '', '', *[''] * 7, 'n', 'no', 'continue', 'yes'],
                                           ['private-qualification-password'])
        self.assertEqual((guard.call_count, output.count('1 of 5')), (2, 2))
        self.assertEqual(result[0]['disk'], '/dev/vda')
        self.assertIn('/dev/vda', installer.SHOWN, 'the check before erasing compares with this list')

    def test_a_replaced_disk_is_never_the_default_after_a_change(self):
        disk = {'path': '/dev/vda', 'type': 'disk', 'size': 80 * 1024**3, 'model': 'QA disk', 'serial': 'QA-DISK', 'disk-seq': 9}
        for change in ({}, {'disk-seq': 10}, {'wwn': '0x5000c500ffffffff'}, {'ptuuid': 'table-2'}):
            # At the second list only Enter, which can only mean the disk of the first one. Whoever sees another one chooses it.
            answers = {'Disk number or path': ['1', '', '1'], 'Your username': ['cybexqa', ''],
                       'Continue, change settings, or cancel': ['change', 'continue'], 'Erase all data': ['yes']}
            prompts = []
            def answer(prompt):
                prompts.append(prompt)
                return next((left.pop(0) for start, left in answers.items() if prompt.startswith(start)), '')
            output = io.StringIO()
            with self.subTest(change=change), patch.object(installer, 'disks', side_effect=[[disk], [{**disk, **change}]]), \
                    patch('builtins.input', side_effect=answer), \
                    patch.object(installer.getpass, 'getpass', return_value='private-qualification-password'), \
                    contextlib.redirect_stdout(output):
                choice, _ = installer.interactive('UNRELEASED TEST INSTALLATION')
            asked = [prompt for prompt in prompts if prompt.startswith('Disk number')]
            self.assertEqual(asked, ['Disk number or path: ', 'Disk number or path: ', 'Disk number or path: '] if change
                             else ['Disk number or path: ', 'Disk number or path [/dev/vda]: '])
            self.assertEqual('The disk you chose is gone or was replaced' in output.getvalue(), bool(change))
            self.assertEqual(choice['disk'], '/dev/vda')

    def run_flow(self, answers, passwords):
        output = io.StringIO()
        with patch('builtins.input', side_effect=answers), \
                patch.object(installer.getpass, 'getpass', side_effect=passwords), contextlib.redirect_stdout(output):
            result = installer.interactive('UNRELEASED TEST INSTALLATION')
        return result, output.getvalue()

    def test_correctable_answers_passwords_and_independent_keyboard(self):
        # The empty answer after the keymap skips the optional full name. Then
        # the six profiles and the proprietary question keep their defaults.
        answers = ['/dev/vda1', '1', 'Bad Name', 'cybexqa', '', 'Unknown/Place', 'UTC', '', 'uk', 'Ada: admin', '', '',
                   'perhaps', *[''] * 7, 'n', 'no', 'continue', 'yes']
        secret = 'private-qualification-password'
        (choice, secrets), output = self.run_flow(answers, ['short', secret])
        self.assertEqual(choice['disk'], '/dev/vda')
        self.assertNotIn('/dev/zram0', output)
        self.assertEqual(choice['desktopKeyboard'], 'gb')
        # The recommended Development profile: its tools, containers and apps.
        self.assertEqual(choice['features'], {key: key != 'steam' for key in installer.FEATURES})
        self.assertEqual(choice['software'], {'packages': ['bruno', 'dbeaver-bin', 'meld', 'zed-editor']})
        self.assertFalse(choice['encrypted'])
        self.assertFalse(choice['autoLogin'])
        self.assertEqual(secrets, {'password': secret})
        self.assertNotIn(secret, output)
        self.assertNotIn('Type the complete disk serial', output)
        self.assertIn('Use at least 8 characters', output)
        self.assertIn('Your name may not contain', output)
        self.assertNotIn('fullName', choice)
        self.assertIn('Review your installation', output)
        self.assertIn('Software: Development · 4 apps', output)
        self.assertIn('Local network discovery services: included', output)

    def test_console_keymap_suggests_its_own_desktop_layout(self):
        # Swedish: the console keymap sv-latin1 is the desktop layout se.
        answers = ['1', 'cybexqa', '', '', '', 'sv-latin1', '', '', *[''] * 7, 'n', 'no', 'continue', 'yes']
        (choice, _), output = self.run_flow(answers, ['private-qualification-password'])
        self.assertEqual((choice['keyboard'], choice['desktopKeyboard']), ('sv-latin1', 'se'))
        self.assertIn('Keyboard: console sv-latin1 · desktop se', output)

    def test_a_listed_keyboard_brings_its_keymap_and_variant(self):
        for keyboard, desktop, expected, shown in (
                ('us:intl', '', ('us-acentos', 'us', 'intl'), 'console us-acentos · desktop us:intl'),
                # A name in the list means that keyboard, not kbd's old map of the same name.
                ('de', '', ('de-latin1', 'de', None), 'console de-latin1 · desktop de'),
                ('gr', '', ('us', 'gr', None), 'console us · desktop gr'),
                ('dvorak-uk', 'gb:dvorak', ('dvorak-uk', 'gb', 'dvorak'), 'console dvorak-uk · desktop gb:dvorak')):
            answers = ['1', 'cybexqa', '', '', '', 'bad name!', keyboard, '', 'us:in tl', desktop, *[''] * 7, 'n', 'no', 'continue', 'yes']
            with self.subTest(keyboard=keyboard):
                (choice, _), output = self.run_flow(answers, ['private-qualification-password'])
                self.assertEqual((choice['keyboard'], choice['desktopKeyboard'], choice.get('desktopKeyboardVariant')), expected)
                self.assertIn('Keyboard: ' + shown, output)
                installer.load_keymap.assert_called_with(expected[0])
                self.assertNotIn('keepNetwork', choice, 'nothing is asked without a Wi-Fi network')
        for key, name, _ in installer.install_features.LAYOUTS:
            self.assertRegex(output, rf'(?m)(^|  ){re.escape(key)} +{re.escape(name)}( |$)')
        self.assertLessEqual(max(map(len, installer.keyboard_list().splitlines())), 79)

    def test_the_wifi_network_is_kept_unless_turned_off(self):
        with patch.object(installer, 'wifi_joined', return_value=True):
            for answer, kept in (('', True), ('n', False)):
                answers = ['1', 'cybexqa', '', '', '', '', '', '', answer, *[''] * 7, 'n', 'no', 'continue', 'yes']
                (choice, _), output = self.run_flow(answers, ['private-qualification-password'])
                self.assertIs(choice['keepNetwork'], kept)
                self.assertIn('Wi-Fi network: ' + ('kept' if kept else 'not kept'), output)
        with patch.object(installer.installer_wifi, 'joined', side_effect=FileNotFoundError('nmcli')):
            self.assertIs(WIFI_JOINED(), False)

    def test_review_changes_preserve_choices_and_encryption_gate(self):
        answers = ['1', 'cybexqa', '', '', '', '', 'Ada Lovelace', '', *[''] * 7, 'n', 'n', 'change',
                   '', '', 'new-name', '', '', '', '', '',
                   # Development off; Graphics and Gaming on; no proprietary apps.
                   'n', '', 'y', '', 'y', '', 'n', 'y',
                   # Docker keeps Development's (now off) state; Podman is chosen alone.
                   '', 'y', '', 'n', '',
                   'yes', 'yes', 'continue', 'yes']
        (choice, _), output = self.run_flow(answers, ['private-password-123'] * 4)
        self.assertEqual(choice['username'], 'cybexqa')
        self.assertEqual(choice['hostname'], 'new-name')
        # Changing settings keeps the optional name, like every other answer.
        self.assertEqual(choice['fullName'], 'Ada Lovelace')
        features = choice['features']
        self.assertEqual((features['developer'], features['docker'], features['podman']), (False, False, True))
        self.assertEqual((features['tailscale'], features['localNetworkServices'], features['connectedWidgets']), (True, False, True))
        # Steam is unfree: Gaming without proprietary applications leaves it out.
        self.assertEqual((features['proprietary'], features['steam']), (False, False))
        # The assistant is always included, independent of developer tooling.
        self.assertTrue(features['assistant'])
        self.assertEqual(choice['software']['packages'],
                         ['blender', 'darktable', 'gimp', 'heroic', 'inkscape', 'krita', 'prismlauncher', 'scribus'])
        self.assertTrue(choice['encrypted'])
        self.assertTrue(choice['autoLogin'])
        self.assertEqual(output.count('Review your installation'), 2)
        self.assertIn('Software: Graphics, Gaming · 8 apps', output)

    def test_unfree_profile_apps_need_proprietary_applications(self):
        catalogue = installer.software_catalogue()
        defaults = {key: True for key in installer.FEATURES}
        features, software = installer.software_choice(catalogue, ['chat', 'office'], {'proprietary': True}, defaults)
        self.assertEqual(software['packages'], ['discord', 'foliate', 'kdePackages.okular', 'libreoffice', 'obsidian',
                                                'signal-desktop', 'slack', 'telegram-desktop', 'xournalpp', 'zoom-us'])
        # No profile with developer or Docker: those stay off, the rest keep the medium defaults.
        self.assertEqual({key for key, value in features.items() if not value}, {'developer', 'docker', 'podman', 'steam'})
        features, software = installer.software_choice(catalogue, ['chat', 'office', 'gaming'], {'proprietary': False}, defaults)
        self.assertEqual(software['packages'], ['foliate', 'heroic', 'kdePackages.okular', 'libreoffice', 'prismlauncher',
                                                'signal-desktop', 'telegram-desktop', 'xournalpp'])
        self.assertFalse(features['steam'])
        features, software = installer.software_choice(catalogue, [], {'proprietary': True}, defaults)
        self.assertEqual(software['packages'], [])
        self.assertFalse(features['developer'])

    def test_missing_software_catalogue_stops_before_disk_selection(self):
        with patch.dict(os.environ, {'CYBEXOS_INSTALLER_SOFTWARE': str(self.etc)}), \
                patch.object(installer, 'disks') as disks, self.assertRaisesRegex(installer.Failure, 'software catalogue'):
            self.run_flow([], [])
        disks.assert_not_called()

    def test_a_catalogue_entry_the_installer_cannot_offer_stops_before_disk_selection(self):
        (self.etc / 'catalogue.json').write_text(json.dumps({'apps': [{'id': 'evil', 'attribute': 'pkgs.${x}'}],
                                                             'profiles': [{'id': 'mine', 'apps': ['evil']}]}))
        with patch.dict(os.environ, {'CYBEXOS_INSTALLER_SOFTWARE': str(self.etc)}), \
                patch.object(installer, 'disks') as disks, self.assertRaisesRegex(installer.Failure, 'software catalogue'):
            self.run_flow([], [])
        disks.assert_not_called()

    def test_review_cancellation_does_not_request_secrets(self):
        with self.assertRaises(installer.Cancelled):
            self.run_flow(['1', 'cybexqa', '', '', '', '', '', '', *[''] * 7, 'n', 'n', 'cancel'], [])

    def test_erasure_requires_explicit_confirmation(self):
        with self.assertRaises(installer.Cancelled):
            self.run_flow(['1', 'cybexqa', '', '', '', '', '', '', *[''] * 7, 'n', 'n', 'continue', 'no'],
                          ['private-password-123'] * 2)


class GraphicalProtocolTests(unittest.TestCase):
    def run_protocol(self, requests, guard=None, **source):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-ui-protocol-')
        self.addCleanup(directory.cleanup)
        etc = Path(directory.name)
        (etc / 'installer-defaults.json').write_text(json.dumps({key: True for key in installer.FEATURES}))
        (etc / 'installer-layout.json').write_text(json.dumps({'minimumDiskGiB': 64, 'espGiB': 16}))
        disk = {'path': '/dev/vda', 'serial': 'QA-DISK', 'type': 'disk', 'model': 'QA', 'size': 80 * 1024**3}
        def same_disk(candidate):
            if candidate.get('serial') != disk['serial']:
                raise installer.Failure('Disk identity changed')
        self.installs = []
        def install(*args, **kwargs):
            self.installs.append(copy.deepcopy(args[:2]))
        fixtures = [patch.object(installer, 'ETC', etc), patch.object(installer, 'JSON_UI', True),
                    patch.object(installer, 'known_timezone', return_value=True),
                    patch.object(installer, 'check_platform'), patch.object(installer, 'detect', return_value={}),
                    patch.object(installer, 'disks', return_value=[disk]), patch.object(installer, 'disk_guard', side_effect=guard or same_disk),
                    patch.object(installer, 'resolve_source', return_value=('path:/source', 'revision', 'nar', 'beta', 'TEST BUILD')),
                    patch.object(installer.random_secrets, 'token_urlsafe', return_value='review-token'),
                    patch.object(installer, 'install', side_effect=install),
                    patch.object(installer.sys, 'stdin', io.StringIO(''.join(json.dumps(request)+'\n' for request in requests)))]
        output = io.StringIO()
        with contextlib.ExitStack() as stack:
            for fixture in fixtures:
                stack.enter_context(fixture)
            stack.enter_context(contextlib.redirect_stdout(output))
            self.output = output
            installer.graphical_session(installer.argparse.Namespace(serial_console=False, development_source=None, **source), Mock(return_value=''))
        return [json.loads(line) for line in output.getvalue().splitlines()]

    def test_ready_says_whether_the_source_is_unreleased(self):
        # resolve_source marks the medium's own verified release as bundled;
        # every other source is an unreleased test build.
        def ready(**source):
            with self.assertRaises(installer.Cancelled):
                self.run_protocol([], **source)
            return next(e for e in map(json.loads, self.output.getvalue().splitlines()) if e['event'] == 'ready')
        self.assertIs(ready()['unreleased'], True)
        self.assertNotIn('development', ready())
        self.assertIs(ready(bundled_source=True)['unreleased'], False)

    def test_a_disk_in_the_list_only_gives_its_reason(self):
        def guard(_plan):
            raise installer.coded('disk', 'This disk contains active swap. Nothing has been erased.')
        with self.assertRaises(installer.Cancelled):
            self.run_protocol([], guard)
        ready = next(e for e in map(json.loads, self.output.getvalue().splitlines()) if e['event'] == 'ready')
        self.assertEqual([(disk['available'], disk['reason']) for disk in ready['disks']], [(False, 'This disk contains active swap.')])
        self.assertRegex(ready['disks'][0]['device'], r'^[0-9a-f]{32}$')

    def test_preflight_tells_a_missing_network_from_a_medium_problem(self):
        for target, kind in (('ensure_network', 'network'), ('resolve_source', 'medium')):
            output = io.StringIO()
            with (self.subTest(kind=kind), patch.object(installer, 'JSON_UI', True), patch.object(installer, 'check_platform'),
                  patch.object(installer, 'resolve_source', return_value=('path:/source', 'revision', 'nar', 'beta', 'TEST')),
                  patch.object(installer, 'ensure_network'), patch.object(installer.sys, 'stdin', io.StringIO('{"action": "cancel"}\n')),
                  patch.object(installer, target, side_effect=installer.Failure('stopped')),
                  contextlib.redirect_stdout(output), self.assertRaises(installer.Cancelled)):
                installer.graphical_session(installer.argparse.Namespace(), Mock())
            self.assertEqual(json.loads(output.getvalue()), {'event': 'preflight-error', 'kind': kind, 'message': 'stopped'})

    def test_final_confirmation_binds_review_and_never_echoes_password(self):
        # An encrypted plan signs in automatically after disk unlock.
        candidate = plan(); candidate['software'] = {'packages': ['gimp', 'zed-editor']}
        events = self.run_protocol([{'action': 'review', 'plan': candidate},
            {'action': 'install', 'confirmed': True, 'token': 'review-token', 'secrets': {'password': 'Cybexos8!'}}])
        self.assertEqual(events[-1]['event'], 'complete')
        self.assertEqual(self.installs, [(candidate, {'password': 'Cybexos8!'})])
        self.assertNotIn('Cybexos8!', self.output.getvalue())

    def test_no_install_without_a_review_and_exact_confirmation_token(self):
        candidate = plan(); candidate['autoLogin'] = False
        for requests in ([{'action': 'install', 'token': 'review-token', 'confirmed': True}],
                         [{'action': 'review', 'plan': candidate}, {'action': 'install', 'token': 'wrong', 'confirmed': True}],
                         [{'action': 'review', 'plan': candidate}, {'action': 'install', 'token': 'review-token', 'confirmed': False}]):
            with self.subTest(requests=requests), self.assertRaises(installer.Failure):
                self.run_protocol(requests)
            self.assertEqual(self.installs, [])

    def test_changed_disk_or_unencrypted_autologin_rejects_review(self):
        for key, value in (('serial', 'OTHER'), ('encrypted', False), ('software', {'packages': ['gimp', 'gimp']})):
            candidate = plan(); candidate[key] = value
            with self.subTest(key=key), self.assertRaises(installer.Cancelled):
                self.run_protocol([{'action': 'review', 'plan': candidate}, {'action': 'cancel'}])
            self.assertIn('validation-error', self.output.getvalue())
            self.assertEqual(self.installs, [])


    def test_a_disk_that_changed_after_the_review_starts_nothing(self):
        candidate = plan(); candidate['autoLogin'] = False
        install = {'action': 'install', 'confirmed': True, 'token': 'review-token', 'secrets': {'password': 'Cybexos8!'}}
        # The list, the review, and then the last look before anything starts.
        looks = iter((None, None, installer.coded('disk', 'What is on the disk changed.')))
        def guard(_plan):
            error = next(looks)
            if error:
                raise error
        with patch.object(installer, 'end_writing') as ended, self.assertRaises(installer.Failure):
            # The old confirmation is used up: the same request again is refused.
            self.run_protocol([{'action': 'review', 'plan': candidate}, install, install], guard)
        ended.assert_not_called()
        events = [json.loads(line) for line in self.output.getvalue().splitlines()]
        self.assertEqual([event['event'] for event in events if event['event'] != 'network'], ['ready', 'review', 'validation-error'])
        self.assertIs(events[-1]['diskChanged'], True)
        self.assertEqual(self.installs, [])
        self.assertNotIn('Cybexos8!', self.output.getvalue())


class HeldDiskTests(unittest.TestCase):
    """A disk that is pulled out or replaced at any moment gets no further command (nix/tests/installer-disk.nix: a real kernel)."""

    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix='cybexos-held-disk-')
        self.addCleanup(directory.cleanup)
        self.dev, self.block = Path(directory.name) / 'dev', Path(directory.name) / 'sys'
        self.dev.mkdir()
        self.numbers, self.sequences = {}, {}
        self.attach('sda', 9, '8:0')
        (self.dev / 'sda').touch()
        real_open = os.open
        def number(target):
            if isinstance(target, int):
                return '8:0'
            if target not in self.numbers:
                raise FileNotFoundError(target)
            return self.numbers[target]
        for fixture in (patch.object(installer, 'BLOCK', self.block), patch.object(installer, 'device_number', side_effect=number),
                        patch.object(installer, 'disk_sequence', side_effect=lambda _descriptor: self.held),
                        patch.object(installer.os, 'open', side_effect=lambda path, *rest, **named: real_open(
                            self.dev / 'sda' if path == '/dev/sda' else path, *rest, **named)),
                        patch.object(installer, 'disk_guard', side_effect=lambda _plan: {'disk-seq': self.sequences['sda']}),
                        patch.dict(installer.PROBED, {'/dev/sda': [{'ID_PART_TABLE_UUID': 'table-1'}]}, clear=True),
                        patch.object(installer, 'probe_disk', side_effect=lambda _descriptor, _disk: self.probed)):
            fixture.start(); self.addCleanup(fixture.stop)
        self.probed = [{'ID_PART_TABLE_UUID': 'table-1'}]
        self.held = 9
        self.plan = {**plan(), 'disk': '/dev/sda'}

    def attach(self, name, sequence, number, partitions=2):
        """A disk as the kernel shows it: its folder holds its partitions', and /sys/dev/block leads to each by number."""
        major, minor = number.split(':')
        disk = self.block / 'devices' / f'{number}-{sequence}' / name
        for folder, own in ((disk, number), *((disk / f'{name}{n}', f'{major}:{int(minor) + n}') for n in range(1, partitions + 1))):
            folder.mkdir(parents=True, exist_ok=True)
            (folder / 'dev').write_text(own + '\n')
            (folder / ('diskseq' if folder == disk else 'partition')).write_text(f'{sequence if folder == disk else folder.name[len(name):]}\n')
            (self.block / own).unlink(missing_ok=True)
            (self.block / own).symlink_to(folder)
            self.numbers['/dev/' + folder.name] = own
        self.sequences[name] = sequence

    def detach(self, name):
        for path in [path for path in self.numbers if path.startswith('/dev/' + name)]:
            (self.block / self.numbers.pop(path)).unlink()

    def mapping(self, *slaves):
        folder = self.block / 'devices/virtual/dm-0'
        shutil.rmtree(folder, ignore_errors=True)
        for index, slave in enumerate(slaves):
            (folder / 'slaves' / str(index)).mkdir(parents=True)
            (folder / 'slaves' / str(index) / 'dev').write_text(slave + '\n')
        (self.block / '253:0').unlink(missing_ok=True)
        (self.block / '253:0').symlink_to(folder)
        self.numbers['/dev/mapper/cybexos-install-root'] = '253:0'

    def test_a_command_runs_while_every_device_it_names_is_of_this_disk(self):
        run = Mock(return_value='done')
        with HeldDisk(self.plan) as held:
            write = held.guarded(run)
            self.assertEqual(write('sgdisk', '--zap-all', '/dev/sda'), 'done')
            write('mkfs.vfat', '-F', '32', '/dev/sda1')
            write('cryptsetup', 'open', '--key-file', '-', '/dev/sda2', 'cybexos-install-root', input=b'secret', sensitive=True)
            self.mapping('8:2')
            write('mkfs.ext4', '/dev/mapper/cybexos-install-root')
            self.assertEqual(run.call_count, 4)
            self.assertEqual(run.call_args_list[2].kwargs, {'input': b'secret', 'sensitive': True})
            self.attach('sdb', 12, '8:16')
            for path in ('/dev/sdb', '/dev/sdb1', '/dev/sda3'):
                with self.subTest(path=path), self.assertRaisesRegex(installer.Failure, 'removed or replaced'):
                    write('mkfs.ext4', path)
            self.attach('sda', 9, '8:0', partitions=12)
            for slaves in ((), ('8:1',), ('8:12',), ('8:18',), ('8:2', '8:18')):
                self.mapping(*slaves)
                with self.subTest(slaves=slaves), self.assertRaisesRegex(installer.Failure, 'removed or replaced'):
                    write('mkfs.ext4', '/dev/mapper/cybexos-install-root')
            self.assertEqual(run.call_count, 4)
        with self.assertRaises(OSError):
            os.fstat(held.descriptor)

    def test_a_disk_pulled_out_or_replaced_stops_the_next_command(self):
        def gone():
            self.detach('sda')
        def replaced():  # The same path, another disk.
            self.detach('sda'); self.attach('sda', 12, '8:16')
        def same_number():
            self.detach('sda'); self.attach('sda', 12, '8:0')
        def medium():  # Another card in the same reader.
            self.held = 12
        def foreign_partition():
            self.attach('sdb', 12, '8:16')
            self.numbers['/dev/sda1'] = '8:17'
        for change in (gone, replaced, same_number, medium, foreign_partition):
            run = Mock()
            with self.subTest(change=change.__name__), HeldDisk(self.plan) as held:
                held.guarded(run)('mkfs.vfat', '/dev/sda1')
                change()
                with self.assertRaisesRegex(installer.Failure, 'removed or replaced') as refused:
                    held.guarded(run)('mkfs.vfat', '/dev/sda1')
                self.assertEqual((refused.exception.code, run.call_count), ('disk', 1))
                self.assertNotIn('erased', str(refused.exception))
            self.numbers.clear(); self.held = 9
            shutil.rmtree(self.block); self.attach('sda', 9, '8:0')

    def test_the_disk_itself_must_hold_what_was_reviewed(self):
        """udev and lsblk can go on about a disk that a bridge swapped without a word."""
        for reviewed, probed in (([{'ID_PART_TABLE_UUID': 'table-1'}], [{'ID_PART_TABLE_UUID': 'table-2'}]), ([{}], [{'ID_FS_UUID': 'files'}]),
                                 ([{'ID_FS_UUID': 'files'}], [{}]), ([{}], None), (None, None), (None, [{}])):
            installer.PROBED['/dev/sda'], self.probed = reviewed, probed
            with self.subTest(reviewed=reviewed, probed=probed), self.assertRaisesRegex(installer.Failure, 'changed since it was shown'):
                HeldDisk(self.plan)
        installer.PROBED.clear()
        with self.assertRaisesRegex(installer.Failure, 'changed since it was shown'):
            HeldDisk(self.plan)  # Nothing was ever looked at.
        installer.PROBED['/dev/sda'] = self.probed = [{}]
        HeldDisk(self.plan).__exit__()  # A blank disk is a disk too.

    def test_a_card_that_changed_without_notice_is_seen_by_opening_the_reader(self):
        """The kernel asks a drive for its medium every two seconds, and whenever somebody opens it."""
        with HeldDisk(self.plan) as held:
            real, run = installer.os.open, Mock()
            def opened(path, *rest, **named):
                if path == '/dev/sda':
                    self.held = 12
                return real(path, *rest, **named)
            with patch.object(installer.os, 'open', side_effect=opened), self.assertRaisesRegex(installer.Failure, 'removed or replaced'):
                held.guarded(run)('sgdisk', '--zap-all', '/dev/sda')
            run.assert_not_called()

    def test_a_card_that_changed_during_a_command_stops_right_after_it(self):
        failed = installer.CommandFailure('sgdisk', 2, 'private output')
        for outcome in ('done', failed):
            def sgdisk(*_command):
                self.held = 12
                if outcome is failed:
                    raise failed
                return outcome
            with self.subTest(outcome=outcome), HeldDisk(self.plan) as held, \
                    self.assertRaisesRegex(installer.Failure, 'removed or replaced'):
                held.guarded(sgdisk)('sgdisk', '--zap-all', '/dev/sda')
            self.held = 9
        with HeldDisk(self.plan) as held, self.assertRaisesRegex(installer.CommandFailure, 'sgdisk'):
            held.guarded(Mock(side_effect=failed))('sgdisk', '--zap-all', '/dev/sda')  # The disk is there: the command's own failure.

    def test_new_partitions_are_waited_for_while_udev_looks_into_what_was_there(self):
        busy, waits, ran = installer.CommandFailure('blockdev', 1, 'Device or resource busy'), [], []
        def run(*command):
            ran.append(command[0])
            if command[0] == 'blockdev' and ran.count('blockdev') == 1:
                raise busy
            if command[0] == 'blockdev' and ran.count('blockdev') == 2:  # Read again, and gone for a moment.
                self.detach('sda'); self.attach('sda', 9, '8:0', partitions=0)
            elif ran.count('blockdev') == 3:
                self.attach('sda', 9, '8:0')
        with patch.object(installer.time, 'sleep', waits.append), HeldDisk(self.plan) as held:
            held.reread(run, '/dev/sda1', '/dev/sda2')
            self.assertEqual((ran, waits), (['blockdev', 'udevadm'] * 3, [0.5, 0.5]))
            # A disk that stays busy is the command's own failure, and one that went is never waited for.
            with self.assertRaisesRegex(installer.CommandFailure, 'blockdev'):
                held.reread(lambda *command: (_ for _ in ()).throw(busy) if command[0] == 'blockdev' else None, '/dev/sda1')
            self.assertEqual(waits[2:], list(installer.REREAD))
            ran.clear(); self.detach('sda')
            with self.assertRaisesRegex(installer.Failure, 'removed or replaced'):
                held.reread(run, '/dev/sda1')
            self.assertEqual(ran, [])

    def test_the_last_check_is_about_the_disk_that_is_held(self):
        self.sequences['sda'] = 12  # Another disk took the path before lsblk looked at it.
        before = len(os.listdir('/proc/self/fd'))
        with self.assertRaisesRegex(installer.Failure, 'removed or replaced'):
            HeldDisk(self.plan)
        self.assertEqual(len(os.listdir('/proc/self/fd')), before)

    def test_every_writing_command_of_an_installation_is_checked(self):
        """Taken from the source: a new command on the disk cannot skip the check."""
        source = (ROOT / 'installer/cybexos-install').read_text()
        body = source[source.index('def install('):source.index('def main(')]
        writes = re.findall(r"\b(\w+)\('(sgdisk|blockdev|mkfs\.\w+|cryptsetup|mount)', ('\w+')?", body)
        self.assertGreater(len(writes), 8)
        self.assertEqual({(function, command) for function, command, word in writes
                          if function != 'write' and word != "'close'"}, set())


class LookTests(unittest.TestCase):
    """What the installer knows of a disk comes from the disk (nix/tests/installer-disk.nix compares it with udev's)."""

    DISK = {'path': '/dev/sda', 'type': 'disk', 'size': 80 * 1024**3, 'mountpoints': [None], 'ptuuid': 'table-1', 'uuid': None,
            'children': [{'path': '/dev/sda1', 'type': 'part', 'start': 2048, 'size': 10**9, 'uuid': 'files-1', 'mountpoints': [None]}]}

    def setUp(self):
        self.addCleanup(installer.forget_disks)
        self.commands, self.answers = [], {}
        for fixture in (patch.object(installer.subprocess, 'run', side_effect=self.command), patch.object(installer.fcntl, 'ioctl'),
                        patch.object(installer.os, 'open', return_value=99), patch.object(installer.os, 'close')):
            fixture.start(); self.addCleanup(fixture.stop)

    def command(self, command, **options):
        self.commands.append(command)
        if command[0] == 'blkid':
            self.assertEqual((command[-1], options['pass_fds']), ('/proc/self/fd/99', (99,)), 'read past the descriptor')
            return self.answers['part' if '--offset' in command else 'disk']
        return Mock(returncode=0)

    def answer(self, disk, part):
        done = lambda text: Mock(returncode=0 if text else 2, stdout=text)
        self.answers = {'disk': done(disk), 'part': done(part)}

    def test_a_disk_is_read_through_the_descriptor_and_past_what_memory_holds(self):
        self.answer('ID_PART_TABLE_UUID=table-1\nID_PART_TABLE_TYPE=gpt\n', 'ID_FS_UUID=files-1\nID_FS_LABEL=a=b\n')
        self.assertEqual(installer.probe_disk(99, self.DISK), [{'ID_PART_TABLE_UUID': 'table-1', 'ID_PART_TABLE_TYPE': 'gpt'},
                                                              {'ID_FS_UUID': 'files-1', 'ID_FS_LABEL': 'a=b'}])
        installer.fcntl.ioctl.assert_called_once_with(99, installer.BLKFLSBUF)
        self.assertEqual(self.commands[1][4:8], ['--offset', str(2048 * 512), '--size', str(10**9)])
        self.answers['part'] = Mock(returncode=8, stdout='ID_FS_AMBIVALENT=a b\n')
        self.assertIsNotNone(installer.probe_disk(99, self.DISK))
        for broken in (Mock(returncode=4, stdout=''), Mock(returncode=-9, stdout='')):
            self.answers['part'] = broken
            self.assertIsNone(installer.probe_disk(99, self.DISK))
        for error in (OSError(), installer.subprocess.TimeoutExpired('blkid', 30)):
            with patch.object(installer.subprocess, 'run', side_effect=error):
                self.assertIsNone(installer.probe_disk(99, self.DISK))

    def test_a_list_that_is_out_of_date_is_read_again_and_an_unread_disk_in_use_is_left_alone(self):
        fresh = {**self.DISK, 'ptuuid': 'table-2', 'children': []}
        used = {'path': '/dev/sdb', 'type': 'disk', 'size': 10**9, 'children': [{'type': 'part', 'mountpoints': ['/iso']}]}
        self.answer('ID_PART_TABLE_UUID=table-2\n', '')
        with patch.object(installer, 'disks', side_effect=[[self.DISK, used], [fresh, used]]):
            found = installer.look_at_disks()
        self.assertEqual(found, [fresh, used])
        self.assertEqual(installer.PROBED, {'/dev/sda': [{'ID_PART_TABLE_UUID': 'table-2'}], '/dev/sdb': None})
        self.assertEqual(installer.SHOWN['/dev/sda'], installer.disk_contents(fresh))
        again = [command for command in self.commands if command[0] == 'blockdev' or 'trigger' in command]
        self.assertEqual(again, [('blockdev', '--rereadpt', '/dev/sda'), ('udevadm', 'trigger', '--action=change', '/dev/sda')])
    def test_a_disk_the_list_may_describe_wrongly_cannot_be_chosen(self):
        """A silent swap that a second look doesn't settle: the list shows one disk, the other one is there."""
        self.addCleanup(installer.forget_disks)
        plan = {'disk': '/dev/sda', 'serial': 'S'}
        cases = (('table-9', 'files-1', True), ('table-1', 'files-9', True),
                 # Nothing there that the list names wrongly: what it says is only more than there is.
                 ('table-1', '', False), ('table-1', 'files-1', False))
        for table, files, unclear in cases:
            self.answer(f'ID_PART_TABLE_UUID={table}\n', f'ID_FS_UUID={files}\n' if files else '')
            with self.subTest(table=table, files=files), patch.object(installer, 'disks', return_value=[self.DISK]):
                installer.look_at_disks()
                self.assertEqual(installer.UNCLEAR, {'/dev/sda'} if unclear else set())
                if unclear:
                    with patch.object(installer, 'disk_identity', return_value='S'), \
                            patch.object(installer, 'layout', return_value={'minimumDiskGiB': 0}), \
                            patch.object(installer.subprocess, 'check_output', return_value='/dev/sda\n'), \
                            patch.object(installer, 'disks', return_value=[self.DISK | {'ro': False}]), \
                            self.assertRaisesRegex(installer.Failure, 'not certain what is on this disk'):
                        installer.disk_guard(plan)
        installer.forget_disks()
        self.assertEqual(installer.UNCLEAR, set())

    def test_a_list_in_agreement_reads_once_and_one_that_never_agrees_still_ends(self):
        for ptuuid, reads in (('table-1', 1), ('table-9', 2)):
            self.commands.clear()
            self.answer(f'ID_PART_TABLE_UUID={ptuuid}\n', 'ID_FS_UUID=files-1\n')
            with self.subTest(ptuuid=ptuuid), patch.object(installer, 'disks', return_value=[self.DISK]) as disks:
                installer.look_at_disks()
                self.assertEqual(disks.call_count, reads)
                self.assertEqual(len([command for command in self.commands if 'trigger' in command]), reads - 1)


class PlanFileTests(unittest.TestCase):
    """An automated installation has no list, but its disk is known from the moment the plan is accepted."""

    def test_the_disk_of_a_plan_file_cannot_change_during_the_downloads(self):
        shown = {'path': '/dev/vda', 'type': 'disk', 'ro': False, 'serial': 'QA-DISK', 'size': 80 * 1024**3, 'mountpoints': [None],
                 'children': [], 'wwn': '0x5000c500a1b2c3d4', 'model': 'Bridge', 'disk-seq': 9, 'ptuuid': 'table-1'}
        for change in ({}, {'wwn': '0x5000c500ffffffff'}, {'disk-seq': 10}, {'ptuuid': 'table-2'}):
            with self.subTest(change=change), tempfile.TemporaryDirectory(prefix='cybexos-plan-file-') as directory:
                plan_file, now, erased = Path(directory) / 'plan.json', dict(shown), []
                plan_file.write_text(json.dumps(plan()))
                read_end, write_end = os.pipe()
                os.write(write_end, b'{"password": "private-password-123"}'); os.close(write_end)
                def install(candidate, *_rest, **_named):
                    now.update(change)  # While it downloads.
                    installer.disk_guard(candidate)
                    erased.append(candidate['disk'])
                args = installer.argparse.Namespace(plan_file=plan_file, secrets_fd=read_end, serial_console=False)
                with patch.object(installer, 'resolve_source', return_value=('path:/source', 'revision', 'nar', 'beta', 'TEST')), \
                        patch.object(installer, 'ensure_network'), patch.object(installer, 'known_timezone', return_value=True), \
                        patch.object(installer, 'layout', return_value={'minimumDiskGiB': 64, 'espGiB': 16}), \
                        patch.object(installer, 'disks', side_effect=lambda now=now: [dict(now)]), \
                        patch.object(installer.subprocess, 'check_output', return_value='/dev/vda\n'), \
                        patch.object(installer, 'install', side_effect=install), patch.object(installer, 'end_writing'), \
                        contextlib.redirect_stdout(io.StringIO()):
                    if change:
                        with self.assertRaisesRegex(installer.Failure, 'changed since it was shown'):
                            installer.run_installation(args, Mock())
                    else:
                        installer.run_installation(args, Mock())
                self.assertEqual(erased, [] if change else ['/dev/vda'])
            installer.SHOWN.clear()

    def test_a_plan_file_for_a_disk_that_is_not_there_stops_before_the_network(self):
        with tempfile.TemporaryDirectory(prefix='cybexos-plan-file-') as directory:
            plan_file = Path(directory) / 'plan.json'
            plan_file.write_text(json.dumps(plan()))
            args = installer.argparse.Namespace(plan_file=plan_file, secrets_fd=0, serial_console=False)
            with patch.object(installer, 'resolve_source', return_value=('path:/source', 'revision', 'nar', 'beta', 'TEST')), \
                    patch.object(installer, 'ensure_network') as network, patch.object(installer, 'known_timezone', return_value=True), \
                    patch.object(installer, 'layout', return_value={'minimumDiskGiB': 64, 'espGiB': 16}), \
                    patch.object(installer, 'disks', return_value=[]), patch.object(installer.os, 'fdopen'), \
                    self.assertRaisesRegex(installer.Failure, 'identity changed'):
                installer.run_installation(args, Mock())
            network.assert_not_called()


class ReassuranceTests(unittest.TestCase):
    """"Nothing has been erased" is only said while no installer of this boot wrote to a disk."""

    def setUp(self):
        installer.WRITTEN.unlink(missing_ok=True)
        self.addCleanup(installer.WRITTEN.unlink, missing_ok=True)

    def said(self):
        """What a second attempt says when the network is still away: on the screen, on the terminal and in the disk list."""
        output = io.StringIO()
        offline = installer.CommandFailure('curl', 6, 'could not resolve')
        run = Mock(side_effect=offline)
        with patch.object(installer, 'JSON_UI', True), patch.object(installer, 'check_platform'), patch.object(installer, 'note'), \
                patch.object(installer, 'resolve_source', return_value=('path:/source', 'revision', 'nar', 'beta', 'TEST')), \
                patch.object(installer.sys, 'stdin', io.StringIO('')), \
                contextlib.redirect_stdout(output), self.assertRaises(installer.Cancelled):
            installer.graphical_session(installer.argparse.Namespace(), run)
        events = [json.loads(line) for line in output.getvalue().splitlines()]
        error = installer.Failure('Secure Boot is on. Nothing has been erased.')
        return next(e['message'] for e in events if e['event'] == 'preflight-error'), installer.failure_message(error)

    def test_a_message_reassures_until_a_disk_was_written_to(self):
        first, second = self.said()
        self.assertIn('No disk has been erased.', first)
        self.assertEqual(second, 'Secure Boot is on. Nothing has been erased')
        installer.WRITTEN.write_text('{}')
        first, second = self.said()
        self.assertRegex(first, r'then retry\.$')
        self.assertEqual(second, 'Secure Boot is on')

    def test_every_wording_of_the_reassurance_is_recognised(self):
        for text, rest in (('Stopped. Nothing has been erased.', 'Stopped.'), ('Boot in UEFI mode. Nothing has been erased', 'Boot in UEFI mode.'),
                           ('No stack; no disk has been erased.', 'No stack'), ('This disk is in use.', 'This disk is in use.')):
            self.assertEqual(installer.install_features.without_reassurance(text), rest)


class WrittenRecordTests(unittest.TestCase):
    """What the screen's service reads when it was restarted (installerd's written_record)."""

    def setUp(self):
        for fixture in (patch.object(installer, 'JSON_UI', True), patch.dict(installer.WRITING, {'disk': ''})):
            fixture.start(); self.addCleanup(fixture.stop)
        installer.WRITTEN.unlink(missing_ok=True)
        self.addCleanup(installer.WRITTEN.unlink, missing_ok=True)

    def record(self):
        return json.loads(installer.WRITTEN.read_text())

    def test_nothing_is_on_record_until_the_disk_is_about_to_change(self):
        installer.end_writing('failed', code='network', message='No connection')
        self.assertFalse(installer.WRITTEN.exists(), 'a failure before the first write wrote nothing')
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            installer.begin_writing(plan())
        first = self.record()['id']
        self.assertRegex(first, r'^[0-9a-f]{16}$')
        self.assertEqual(self.record(), {'id': first, 'disk': '/dev/vda', 'outcome': 'writing'})
        self.assertEqual(json.loads(output.getvalue()), {'event': 'disk-writing', 'id': first})
        self.assertEqual(installer.WRITTEN.stat().st_mode & 0o777, 0o600)
        installer.end_writing('failed', code='build', message='nixos-install failed')
        self.assertEqual(self.record(), {'id': first, 'disk': '/dev/vda', 'outcome': 'failed', 'code': 'build', 'message': 'nixos-install failed'})
        with contextlib.redirect_stdout(output):
            installer.begin_writing(plan())
        self.assertNotEqual(self.record()['id'], first, 'another installation is another record')

    def test_without_a_record_nothing_is_written(self):
        output = io.StringIO()
        with patch.object(installer, 'atomic', side_effect=OSError(28, 'No space left on device')), \
                contextlib.redirect_stdout(output), self.assertRaisesRegex(installer.Failure, 'Nothing has been erased') as refused:
            installer.begin_writing(plan())
        self.assertEqual((output.getvalue(), refused.exception.code, installer.WRITING['disk']), ('', 'space', ''))

    def test_the_end_is_on_record_before_the_lock_is_free(self):
        with tempfile.TemporaryDirectory(prefix='cybexos-lock-') as directory:
            etc, lock = Path(directory), Path(directory) / 'lock'
            (etc / 'installer').touch()
            free = []
            def ended(outcome, **values):
                with lock.open() as other:
                    try:
                        installer.fcntl.flock(other, installer.fcntl.LOCK_EX | installer.fcntl.LOCK_NB)
                        free.append(True)
                    except BlockingIOError:
                        free.append(False)
                self.assertEqual((outcome, values), ('failed', {'code': 'disk', 'message': 'sgdisk failed (exit 2)'}))
            failure = installer.CommandFailure('sgdisk', 2, 'private output')
            with patch.object(installer, 'ETC', etc), patch.object(installer, 'LOCK', lock), \
                    patch.object(installer.os, 'geteuid', return_value=0), patch.object(installer.os, 'umask'), \
                    patch.object(sys, 'argv', ['cybexos-install', '--json-ui']), \
                    patch.object(installer, 'graphical_session', side_effect=failure), \
                    patch.object(installer, 'end_writing', side_effect=ended), self.assertRaises(installer.CommandFailure):
                installer.main()
            self.assertEqual(free, [False])

    def test_the_boot_loader_step_comes_from_nixos_install_itself(self):
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            installer.boot_loader_step(b'copying path /nix/store/x\n')
            installer.boot_loader_step(b'installing the boot loader...\n')
        self.assertEqual(json.loads(output.getvalue()), {'event': 'activity', 'message': 'Setting up the boot loader…', 'step': True})


class DiskPartsTests(unittest.TestCase):
    EFI, RESERVED = 'c12a7328-f81f-11d2-ba4b-00a0c93ec93b', 'e3c9e316-0b5c-4db8-817d-f92df00215ae'
    DATA, RECOVERY = 'ebd0a0a2-b9e5-4433-87c0-68b6b72699c7', 'de94bba4-06d1-4d40-a16a-bfd50179d6ac'

    @staticmethod
    def part(start, size, fstype=None, label=None, parttype=None, **values):
        return {'type': 'part', 'start': start, 'size': size, 'fstype': fstype, 'label': label, 'parttype': parttype, **values}

    def test_windows_is_the_main_ntfs_or_bitlocker_partition_beside_its_own_boot_partitions(self):
        for fstype in ('ntfs', 'BitLocker'):
            disk = {'type': 'disk', 'children': [
                self.part(900, 700, 'ntfs', 'Recovery', self.RECOVERY), self.part(1, 100, 'vfat', 'SYSTEM', self.EFI),
                self.part(2, 16, None, None, self.RESERVED), self.part(3, 600, fstype, 'OS', self.DATA),
                self.part(700, 200, 'ntfs', 'Games', self.DATA)]}
            self.assertEqual(installer.disk_parts(disk), [
                {'label': 'SYSTEM', 'kind': 'vfat', 'size': 100}, {'label': '', 'kind': '', 'size': 16},
                {'label': 'Windows', 'kind': fstype, 'size': 600}, {'label': 'Games', 'kind': 'ntfs', 'size': 200},
                {'label': 'Recovery', 'kind': 'ntfs', 'size': 700}])

    def test_a_data_disk_keeps_its_own_labels(self):
        disk = {'type': 'disk', 'children': [
            self.part(1, 500, 'ntfs', 'Photos\x07', '0x7'), self.part(600, 1, None, None, '0x5'),
            self.part(601, 90, 'crypto_LUKS', None, '0x83', children=[{'type': 'crypt', 'fstype': 'ext4', 'size': 89}])]}
        self.assertEqual(installer.disk_parts(disk), [{'label': 'Photos', 'kind': 'ntfs', 'size': 500},
                                                      {'label': '', 'kind': 'crypto_LUKS', 'size': 90}])
        self.assertEqual(installer.disk_parts({'type': 'disk', 'fstype': 'ext4', 'label': 'backup', 'size': 9}),
                         [{'label': 'backup', 'kind': 'ext4', 'size': 9}])
        self.assertEqual(installer.disk_parts({'type': 'disk', 'size': 9}), [])

    def test_at_most_twelve_parts_the_largest_in_disk_order(self):
        disk = {'type': 'disk', 'children': [self.part(n, 1 if n < 5 else n, 'ext4', str(n)) for n in range(1, 17)]}
        self.assertEqual([part['label'] for part in installer.disk_parts(disk)], [str(n) for n in range(5, 17)])


class FailureCodeTests(unittest.TestCase):
    def test_a_failure_says_what_a_person_can_act_on(self):
        failed, coded = installer.CommandFailure, installer.coded
        for stage, error, code in (
                (4, coded('network', 'The network did not return within 15 minutes.'), 'network'),
                (4, failed('nixos-install', 1, 'error: unable to download \'https://cache.nixos.org\''), 'download'),
                (4, failed('nixos-install', 1, 'error: builder for initrd failed with exit code 1'), 'build'),
                (4, failed('nix', 1, 'error: writing to file: No space left on device'), 'space'),
                (4, failed('nix', -9), 'interrupted'), (2, failed('/run/bin/cryptsetup', 4), 'disk'), (1, coded('disk', 'Disk identity changed'), 'disk'),
                (5, failed('nixos-enter', 1), 'account'),
                (6, failed('nix', 1), 'download'),
                (4, OSError(28, 'No space left on device'), 'space'),
                (4, KeyboardInterrupt(), 'interrupted'), (0, installer.Failure('Secure Boot is on'), 'unknown')):
            with self.subTest(error=str(error), stage=stage), patch.dict(installer.STARTED, {'stage': stage}):
                self.assertEqual(installer.failure_code(error), code)


class PrebuiltStoreTests(unittest.TestCase):
    derivation = '/nix/store/' + 'a' * 32 + '-machine.drv'
    package = '/nix/store/' + 'b' * 32 + '-prebuilt-completions'
    source = '/nix/store/' + 'c' * 32 + '-source'

    def test_copies_only_available_dependencies_of_the_chosen_machine(self):
        run = Mock(side_effect=[self.derivation, '\n'.join((self.derivation, self.package, self.source, self.package)), ''])
        with patch.object(installer.time, 'monotonic', side_effect=[100.0, 102.5]):
            result = installer.seed_prebuilt(Path('/run/new-machine'), Path('/run/fresh-target'), run)
        self.assertEqual(result, {'paths': 2, 'seconds': 2.5})
        self.assertEqual(run.call_args_list[0].args,
                         ('nix', 'eval', '--raw', '--no-update-lock-file',
                          'path:/run/new-machine#nixosConfigurations.cybexos.config.system.build.toplevel.drvPath'))
        self.assertEqual(run.call_args_list[1].args,
                         ('nix-store', '--query', '--requisites', '--include-outputs', self.derivation))
        # An explicit copy reuses allowSubstitutes=false outputs too. No
        # derivations or packages outside this machine's graph are requested.
        copied = run.call_args_list[2]
        self.assertEqual(copied.args, ('nix', 'copy', '--no-check-sigs', '--to', 'local?root=/run/fresh-target', '--stdin'))
        self.assertEqual(copied.kwargs['input'], (self.package + '\n' + self.source + '\n').encode())

    def test_the_package_count_covers_the_copy_and_what_is_still_missing(self):
        built, fetched = '/nix/store/' + 'd' * 32 + '-initrd.drv', '/nix/store/' + 'e' * 32 + '-firefox-161.0'
        output = '/nix/store/' + 'f' * 32 + '-initrd'
        plan = (f'this derivation will be built:\n  {built}\n'
                f'this path will be fetched (1.0 MiB download, 2.0 MiB unpacked):\n  {fetched}\n')
        for failure in (None, installer.CommandFailure('nix', 1, 'offline')):
            planned = threading.Event()

            def run(*args, planned=planned, failure=failure, **options):
                if args[:3] == ('nix', 'build', '--dry-run'):
                    self.assertEqual(args[-1], self.derivation + '^*')
                    if failure:
                        planned.set()
                        raise failure
                    return plan
                if args[:3] == ('nix-store', '--query', '--outputs'):
                    self.assertEqual(args[3:], (built,))
                    return output + '\n'
                return {'eval': self.derivation, '--query': '\n'.join((self.derivation, self.package, self.source))}.get(args[1], '')

            count = installer.StoreCount('/run/fresh-target')
            expect = count.expect

            def record(paths, expect=expect, planned=planned):
                paths = list(paths)
                expect(paths)
                if fetched in paths:
                    planned.set()
            count.expect = record
            installer.seed_prebuilt(Path('/run/new-machine'), Path('/run/fresh-target'), run, count)
            self.assertTrue(planned.wait(5))
            expected = {self.package, self.source} | (set() if failure else {output, fetched})
            self.assertEqual(count.expected, {Path(path).name for path in expected})

    def test_rejects_invalid_dependency_metadata_before_copying(self):
        for derivation, closure in (('/tmp/unsafe.drv', self.package),
                                    (self.derivation, self.package + '\n--all'),
                                    (self.derivation, self.package + '/../../etc'),
                                    (self.derivation, '')):
            run = Mock(side_effect=[derivation, closure])
            with self.subTest(derivation=derivation, closure=closure), self.assertRaises(installer.Failure):
                installer.seed_prebuilt(Path('/run/config'), Path('/run/target'), run)
            self.assertFalse(any(call.args[:2] == ('nix', 'copy') for call in run.call_args_list))

    def test_failed_local_copy_stops_without_a_network_retry_or_reformat(self):
        error = installer.CommandFailure('nix', 1, 'local store copy failed')
        run = Mock(side_effect=[self.derivation, self.package, error])
        with patch.object(installer, 'ensure_network') as network, self.assertRaises(installer.CommandFailure):
            installer.seed_prebuilt(Path('/run/config'), Path('/run/target'), run)
        self.assertEqual(run.call_count, 3)
        network.assert_not_called()


class HardwareTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix='cybexos-installer-fixture-')
        self.addCleanup(self.directory.cleanup)
        self.sys = Path(self.directory.name)
        self.cpu = self.sys / 'cpuinfo'; self.cpu.write_text('Intel Core Ultra')

    def pci(self, address, vendor, display_class='0x030000', device='0x1234'):
        path = self.sys / 'bus/pci/devices' / address; path.mkdir(parents=True)
        for key, value in {'vendor':vendor, 'class':display_class, 'device':device}.items():
            (path / key).write_text(value)

    def test_hybrid_prime_uses_display_class_and_decimal_pci_ids(self):
        self.pci('0000:00:02.0', '0x8086')
        self.pci('0000:0a:1f.2', '0x10de')
        self.pci('0000:0a:1f.3', '0x10de', display_class='0x040300')
        found = installer.detect(self.sys, self.cpu)
        self.assertTrue(found['nvidia'])
        self.assertEqual(found['nvidiaPrime'], {'enable':True, 'intelBusId':'PCI:0:2:0',
                                             'amdgpuBusId':'', 'nvidiaBusId':'PCI:10:31:2'})

    def test_multiple_or_nonzero_domain_gpus_require_explicit_choice(self):
        self.pci('0000:00:02.0', '0x1002')
        self.pci('0001:01:00.0', '0x10de')
        self.assertFalse(installer.detect(self.sys, self.cpu)['nvidiaPrime']['enable'])
        self.pci('0000:01:00.0', '0x10de')
        self.pci('0000:02:00.0', '0x10de')
        self.assertFalse(installer.detect(self.sys, self.cpu)['nvidiaPrime']['enable'])

    def test_camera_requires_exact_dmi_sku_acpi_and_pci(self):
        dmi = self.sys / 'class/dmi/id'; dmi.mkdir(parents=True)
        for key, value in {'sys_vendor':'Dell Inc.', 'product_name':'Dell XPS 14 DA14260', 'product_sku':'0DB9'}.items():
            (dmi / key).write_text(value)
        (self.sys / 'bus/acpi/devices/OVTI08F4:00').mkdir(parents=True)
        self.pci('0000:00:05.0', '0x8086', '0x048000', '0xb05d')
        found = installer.detect(self.sys, self.cpu)
        self.assertTrue(found['cameraDetected'])
        self.assertFalse(found['camera'])
        self.assertIn('Built-in IPU7 camera is unsupported', ' '.join(found['support']['limitations']))
        (dmi / 'product_sku').write_text('unreviewed')
        self.assertFalse(installer.detect(self.sys, self.cpu)['cameraDetected'])


class InstallerFixture(unittest.TestCase):
    def trusted_install_directory(self):
        # Exercise the installer with ordinary fixture storage while requiring
        # the real invocation to select /run, never world-writable /tmp.
        create = tempfile.mkdtemp
        def temporary(*args, **kwargs):
            self.assertEqual(kwargs.pop('dir', None), '/run')
            return create(*args, **kwargs)
        return patch.object(installer, 'mkdtemp', side_effect=temporary)

    def setUp(self):
        prebuilt = patch.object(installer, 'seed_prebuilt', return_value={'paths': 12, 'seconds': 0.1})
        self.prebuilt = prebuilt.start(); self.addCleanup(prebuilt.stop)
        network = patch.object(installer, 'ensure_network')
        network.start(); self.addCleanup(network.stop)
        timezone = patch.object(installer, 'known_timezone', return_value=True)
        timezone.start(); self.addCleanup(timezone.stop)
        layout = patch.object(installer, 'layout', return_value={'minimumDiskGiB': 64, 'espGiB': 16})
        layout.start(); self.addCleanup(layout.stop)


class DiskSafetyTests(InstallerFixture):
    def test_unsupported_hardware_stops_before_disk_inspection_or_writes(self):
        for hardware in ({'blockers': ['No packaged NVIDIA driver supports this GPU']},
                         {'nvidia': True, 'nvidiaSelection': {'open': False, 'closed': True}}):
            run = Mock()
            with self.subTest(hardware=hardware), patch.object(installer, 'check_platform'), \
                    patch.object(installer, 'detect', return_value=hardware), \
                    patch.object(installer, 'disk_guard') as guard, patch.object(installer, 'vendor_nixpkgs') as source, \
                    self.assertRaises(installer.Failure):
                installer.install(plan(), {'password': 'Cybexos8!'}, f'path:{ROOT}', 'revision', 'nar', run, channel='beta')
            guard.assert_not_called(); source.assert_not_called(); run.assert_not_called()

    def test_dns_failure_stops_before_disk_preparation(self):
        run = Mock()
        with patch.object(installer, 'check_platform'), patch.object(installer, 'detect', return_value={'camera': False}), \
                patch.object(installer, 'vendor_nixpkgs'), patch.object(installer, 'disk_guard') as guard, \
                patch.object(installer, 'ensure_network', side_effect=installer.Failure('DNS unavailable')), \
                self.assertRaisesRegex(installer.Failure, 'DNS unavailable'):
            installer.install(plan(), {'password': 'Cybexos8!'}, f'path:{ROOT}', 'revision', 'nar', run, channel='beta')
        guard.assert_not_called()
        run.assert_not_called()

    def disk(self):
        return {'path':'/dev/vda','type':'disk','ro':False,'serial':'QA-DISK',
                'size':80 * 1024**3,'mountpoints':[None], 'children':[]}

    def test_a_disk_must_still_look_as_it_was_shown(self):
        disk = self.disk() | {'children': [{'path': '/dev/vda1', 'type': 'part', 'start': 2048, 'size': 10**10, 'fstype': 'ntfs',
                                            'label': 'Windows', 'mountpoints': [None]}]}
        with patch.object(installer, 'disks', return_value=[disk]), patch.dict(installer.SHOWN, clear=True), \
                patch.object(installer.subprocess, 'check_output', return_value='/dev/vda\n/dev/vda1\n'):
            installer.disk_guard(plan())  # The text installer has no list that could be out of date.
            installer.SHOWN['/dev/vda'] = installer.disk_contents(disk)
            installer.disk_guard(plan())
            for change in ({'fstype': 'ext4'}, {'label': 'Photos'}, {'size': 5}, {'start': 4096}):
                original = dict(disk['children'][0])
                disk['children'][0].update(change)
                with self.subTest(change=change), self.assertRaisesRegex(installer.Failure, 'changed since it was shown') as refused:
                    installer.disk_guard(plan())
                self.assertEqual(refused.exception.code, 'disk')
                disk['children'][0] = original
            installer.disk_guard(plan())
            del installer.SHOWN['/dev/vda']
            installer.SHOWN['/dev/vdb'] = []
            with self.assertRaisesRegex(installer.Failure, 'changed since it was shown'):
                installer.disk_guard(plan())  # A disk that was not in the list at all.

    def test_another_disk_with_the_same_serial_number_is_not_the_shown_one(self):
        """USB bridges give every disk the same serial number, and a cloned disk has the same layout and labels."""
        partition = {'path': '/dev/vda1', 'type': 'part', 'start': 2048, 'size': 10**10, 'fstype': 'ext4', 'label': 'Data',
                     'partuuid': 'part-1', 'uuid': 'file-system-1', 'mountpoints': [None]}
        shown = {**self.disk(), 'wwn': '0x5000c500a1b2c3d4', 'model': 'Bridge', 'disk-seq': 9, 'ptuuid': 'table-1',
                 'children': [partition]}
        with patch.dict(installer.SHOWN, {'/dev/vda': installer.disk_contents(shown)}, clear=True), \
                patch.object(installer.subprocess, 'check_output', return_value='/dev/vda\n/dev/vda1\n'):
            for change in ({}, {'wwn': '0x5000c500ffffffff'}, {'wwn': None}, {'model': 'Other'}, {'disk-seq': 10}, {'ptuuid': 'table-2'},
                           {'children': [{**partition, 'partuuid': 'part-2'}]},
                           {'children': [{**partition, 'uuid': 'file-system-2'}]}):
                with self.subTest(change=change), patch.object(installer, 'disks', return_value=[{**shown, **change}]):
                    if not change:
                        installer.disk_guard(plan())
                        continue
                    with self.assertRaisesRegex(installer.Failure, 'changed since it was shown'):
                        installer.disk_guard(plan())

    def test_a_disk_choice_belongs_to_one_attached_disk(self):
        shown = {**self.disk(), 'wwn': '0x5000c500a1b2c3d4', 'model': 'Bridge', 'disk-seq': 9}
        device = installer.disk_device(shown)
        # Erasing the disk doesn't make it another one: Try again finds it back.
        self.assertEqual(installer.disk_device({**shown, 'ptuuid': 'new', 'children': [{'type': 'part'}]}), device)
        for change in ({'wwn': '0x1'}, {'model': 'Other'}, {'disk-seq': 10}, {'size': 5}, {'serial': 'OTHER'}):
            with self.subTest(change=change):
                self.assertNotEqual(installer.disk_device({**shown, **change}), device)

    def test_mounted_readonly_wrong_identity_and_small_disks_rejected(self):
        invalid = [{'serial':'OTHER'}, {'ro':True}, {'size':1024}, {'size':63 * 1024**3},
                   {'children':[{'mountpoints':['/home'], 'children':[]}]}]
        for change in invalid:
            disk = self.disk(); disk.update(change)
            with self.subTest(change=change), patch.object(installer, 'disks', return_value=[disk]), self.assertRaises(installer.Failure):
                installer.disk_guard(plan())

    def test_disks_without_a_serial_number_are_identified_by_wwn_or_device_path(self):
        device = '/sys/devices/pci0000:00/0000:00:04.0/virtio1/block/vda'
        disk = self.disk(); disk['serial'] = None
        real = installer.os.path.realpath
        sysfs = lambda path, *args, **kwargs: device if path == '/sys/class/block/vda' else real(path, *args, **kwargs)
        with patch.object(installer.os.path, 'realpath', side_effect=sysfs):
            identity = installer.disk_identity(disk)
            self.assertEqual(identity, f'/devices/pci0000:00/0000:00:04.0/virtio1/block/vda {80 * 1024**3} bytes')
            self.assertEqual(installer.disk_identity({**disk, 'wwn': ' 0x5000c500a1b2c3d4 '}), '0x5000c500a1b2c3d4')
            with patch.object(installer, 'disks', return_value=[disk]), \
                    patch.object(installer.subprocess, 'check_output', return_value='/dev/vda\n'):
                installer.disk_guard({**plan(), 'serial': identity})
                with self.assertRaisesRegex(installer.Failure, 'identity changed'):
                    installer.disk_guard(plan())
        # Without a kernel device, a disk has no usable identity at all.
        with patch.object(installer.os.path, 'realpath', return_value='/elsewhere'):
            self.assertEqual(installer.disk_identity(disk), '')
            with patch.object(installer, 'disks', return_value=[disk]), self.assertRaisesRegex(installer.Failure, 'identity changed'):
                installer.disk_guard({**plan(), 'serial': ''})

    def test_whole_emmc_disks_are_targets_but_their_boot_areas_are_not(self):
        for path in ('/dev/mmcblk0', '/dev/mmcblk12', '/dev/nvme0n1', '/dev/sda', '/dev/vda'):
            self.assertTrue(installer.re.fullmatch(installer.DISK_PATTERN, path), path)
        for path in ('/dev/mmcblk0boot0', '/dev/mmcblk0rpmb', '/dev/mmcblk0p1', '/dev/nvme0n1p1', '/dev/sr0'):
            self.assertIsNone(installer.re.fullmatch(installer.DISK_PATTERN, path), path)
        disk = {**self.disk(), 'path': '/dev/mmcblk0', 'serial': '0x8f2a71c4'}
        with patch.object(installer, 'disks', return_value=[disk]), \
                patch.object(installer.subprocess, 'check_output', return_value='/dev/mmcblk0\n'):
            installer.disk_guard({**plan(), 'disk': '/dev/mmcblk0', 'serial': '0x8f2a71c4'})

    def test_active_swap_is_rejected(self):
        swap = Mock(); swap.read_text.return_value = 'Filename Type Size Used Priority\n/dev/vda2 partition 100 0 -2\n'
        real_path = Path
        def path(value, *args):
            return swap if value == '/proc/swaps' else real_path(value, *args)
        with patch.object(installer, 'disks', return_value=[self.disk()]), patch.object(installer, 'Path', side_effect=path), patch.object(installer.subprocess, 'check_output', return_value='/dev/vda\n/dev/vda2\n'), self.assertRaises(installer.Failure):
            installer.disk_guard(plan())

    def test_unmounted_encryption_lvm_and_raid_mappings_are_rejected(self):
        for kind in ('crypt', 'lvm', 'raid1', 'mpath'):
            disk = self.disk()
            disk['children'] = [{'type': 'part', 'mountpoints': [None],
                                 'children': [{'type': kind, 'mountpoints': [None]}]}]
            with self.subTest(kind=kind), patch.object(installer, 'disks', return_value=[disk]), \
                    self.assertRaisesRegex(installer.Failure, 'active device mappings'):
                installer.disk_guard(plan())

    def test_secure_boot_rejected_before_any_disk_command(self):
        efi = Mock(); efi.exists.return_value = True
        variables = Mock(); flag = Mock(); flag.read_bytes.return_value = b'\x07\x00\x00\x00\x01'
        variables.glob.return_value = [flag]
        real_path = Path
        def path(value, *args):
            return {'/sys/firmware/efi':efi, '/sys/firmware/efi/efivars':variables}.get(value, real_path(value, *args))
        run = Mock()
        with patch.object(installer, 'disk_guard'), patch.object(installer, 'Path', side_effect=path), self.assertRaisesRegex(installer.Failure, 'Turn it off in the firmware settings'):
            installer.install(plan(), {'password':'not-used'}, 'path:/source', 'revision', 'nar', run, channel='beta')
        run.assert_not_called()

    def test_authenticated_source_precedes_disk_work_and_vendor_evaluation(self):
        efi = Mock(); efi.exists.return_value = True
        variables = Mock(); variables.glob.return_value = []
        real_path = Path
        def path(value, *args):
            return {'/sys/firmware/efi':efi, '/sys/firmware/efi/efivars':variables, STORE_SOURCE:ROOT}.get(value, real_path(value, *args))
        revision = 'a' * 40
        nar = 'sha256-' + 'A' * 43 + '='
        source = 'github:CybexBV/CybexOS/' + revision
        choice = plan(); choice.update(encrypted=False, autoLogin=False)
        for fetched in ({'hash': nar, 'storePath': STORE_SOURCE}, {'hash': nar}, {'hash': nar, 'storePath': '../source'},
                        {'hash': 'sha256-' + 'B' * 43 + '='}, {}):
            calls = []
            def run(*args, **kwargs):
                calls.append(args)
                if args[:3] == ('nix', 'flake', 'prefetch'):
                    return json.dumps(fetched)
                raise installer.Failure('stop before any destructive fixture command')
            with self.subTest(fetched=fetched), self.trusted_install_directory(), patch.object(installer, 'disk_guard', side_effect=lambda _: calls.append(('disk-guard',))), patch.object(installer, 'detect', return_value={'camera':False}), patch.object(installer, 'Path', side_effect=path), self.assertRaises(installer.Failure):
                installer.install(choice, {'password':'qualification-password-123'}, source, revision, nar, run, channel='beta')
            self.assertEqual(calls[0][:4], ('nix', 'flake', 'prefetch', '--json'))
            self.assertIn(revision + '?narHash=sha256-', calls[0][-1])
            if fetched.get('storePath') == STORE_SOURCE:
                self.assertEqual(calls[1], ('disk-guard',))
                self.assertEqual(calls[2], ('sgdisk', '--zap-all', '/dev/vda'))
            else:
                self.assertEqual(len(calls), 1, 'unauthenticated source reached disk work or vendor evaluation')

    def test_new_filesystem_mount_does_not_use_stale_udev_type(self):
        efi = Mock(); efi.exists.return_value = True
        variables = Mock(); variables.glob.return_value = []
        real_path = Path
        def path(value, *args):
            return {'/sys/firmware/efi':efi, '/sys/firmware/efi/efivars':variables}.get(value, real_path(value, *args))
        calls = []
        def run(*args, **kwargs):
            calls.append(args)
            if args[0] == 'mount':
                raise installer.Failure('stop before mounting fixture')
            return ''
        choice = plan(); choice.update(encrypted=False, autoLogin=False)
        hardware = {'camera':False}
        with self.trusted_install_directory(), patch.object(installer, 'disk_guard'), patch.object(installer, 'detect', return_value=hardware), patch.object(installer, 'Path', side_effect=path), self.assertRaisesRegex(installer.Failure, 'stop before mounting'):
            installer.install(choice, {'password':'qualification-password-123'}, f'path:{ROOT}', 'revision', 'nar', run, channel='beta')
        mount = next(args for args in calls if args[0] == 'mount')
        self.assertEqual(mount[:4], ('mount', '-t', 'ext4', '/dev/vda2'))

    def test_download_recovery_reuses_target_and_never_repeats_disk_preparation(self):
        calls, builds = [], []
        def run(*args, **kwargs):
            calls.append(args)
            if args[0] == 'nixos-generate-config':
                (Path(args[-1]) / 'hardware-configuration.nix').write_text('{}')
            elif args[:3] == ('nix', 'flake', 'lock'):
                nix_lock(Path(str(args[-1]).removeprefix('path:')))
            elif args[0] == 'nixos-install':
                builds.append(args)
                if len(builds) == 1:
                    raise installer.CommandFailure('nixos-install', 1, 'unable to download: connection reset by peer')
                raise installer.Failure('stop after resumed build')
            return 'unused-credential-hash'
        retry = installer.retry_download
        choice = plan(); choice.update(encrypted=False, autoLogin=False)
        with self.trusted_install_directory(), \
                patch.dict(os.environ, {'CYBEXOS_UPDATER_SHARE': str(ROOT / 'templates')}), \
                patch.object(installer, 'check_platform'), patch.object(installer, 'disk_guard'), \
                patch.object(installer, 'detect', return_value={'camera': False, 'nvidia': False, 'nvidiaPrime': {'enable': False}, 'xps': False}), \
                patch('cybexos.inputs.validate_machine'), patch('cybexos.inputs.identity', return_value={}), \
                patch.object(installer, 'ensure_network') as network, \
                patch.object(installer, 'retry_download', side_effect=lambda operation, check, notify: retry(operation, check, notify, wait=lambda _: None)), \
                self.assertRaisesRegex(installer.Failure, 'stop after resumed build'):
            installer.install(choice, {'password': 'qualification-password-123'}, f'path:{ROOT}', 'revision', 'nar', run, channel='beta')
        self.assertEqual(len(builds), 2)
        self.assertEqual(builds[0], builds[1])
        self.assertEqual(sum(args[0] == 'sgdisk' and '--zap-all' in args for args in calls), 1)
        self.assertEqual(sum(args[0] == 'mkfs.ext4' for args in calls), 1)
        self.assertEqual(sum(args[0] == 'mkfs.vfat' for args in calls), 1)
        self.assertEqual(network.call_args.kwargs, {'disk_touched': True})
        self.assertFalse(installer.NETWORK_WAITING.is_set())


    def test_install_public_ancestry_is_traversable_with_private_secrets(self):
        efi = Mock(); efi.exists.return_value = True
        variables = Mock(); variables.glob.return_value = []
        real_path = Path
        def path(value, *args):
            return {'/sys/firmware/efi':efi, '/sys/firmware/efi/efivars':variables}.get(value, real_path(value, *args))
        def run(*args, **kwargs):
            if args[0] == 'nixos-generate-config':
                config = real_path(args[-1])
                (config / 'hardware-configuration.nix').write_text('{}')
                (config / 'configuration.nix').write_text('{}')
            elif args[:3] == ('nix', 'flake', 'lock'):
                nix_lock(real_path(str(args[-1]).removeprefix('path:')))
            elif args[0] == 'nixos-install':
                self.assertIn('--no-channel-copy', args)
                target = real_path(args[2])
                for directory in (target.parent, target, target / 'var', target / 'var/lib',
                                  target / 'var/lib/cybexos', target / 'var/lib/cybexos/working', target / 'etc'):
                    self.assertEqual(directory.stat().st_mode & 0o777, 0o755, str(directory))
                self.assertEqual((target / 'var/lib/cybexos/secrets').stat().st_mode & 0o777, 0o700)
                self.assertEqual((target / 'var/lib/cybexos/working/initial/flake.nix').stat().st_mode & 0o777, 0o644)
                raise installer.Failure('stop before fixture system build')
            return 'unused-credential-hash'
        choice = plan(); choice.update(encrypted=False, autoLogin=False)
        hardware = {'camera':False, 'nvidia':False, 'nvidiaPrime':{'enable':False}, 'xps':False}
        previous_umask = os.umask(0o077)
        try:
            with self.trusted_install_directory(), patch.dict(os.environ, {'CYBEXOS_UPDATER_SHARE':str(ROOT / 'templates')}), patch.object(installer, 'disk_guard'), patch.object(installer, 'detect', return_value=hardware), patch.object(installer, 'Path', side_effect=path), patch('cybexos.inputs.validate_machine'), patch('cybexos.inputs.identity', return_value={}), self.assertRaisesRegex(installer.Failure, 'stop before fixture system build'):
                installer.install(choice, {'password':'qualification-password-123'}, f'path:{ROOT}', 'revision', 'nar', run, channel='beta')
        finally:
            os.umask(previous_umask)

    def test_machine_owns_medium_channel_choice(self):
        efi = Mock(); efi.exists.return_value = True
        variables = Mock(); variables.glob.return_value = []
        real_path = Path
        def path(value, *args):
            return {'/sys/firmware/efi':efi, '/sys/firmware/efi/efivars':variables}.get(value, real_path(value, *args))
        choice = plan(); choice.update(encrypted=False, autoLogin=False)
        hardware = {'camera':False, 'nvidia':False, 'nvidiaPrime':{'enable':False}, 'xps':False}
        for channel, keyboard, xkb in (
                ('beta', {}, ' services.xserver.xkb.layout = "us";'),
                ('stable', {'keyboard': 'us-acentos', 'desktopKeyboard': 'us', 'desktopKeyboardVariant': 'intl'},
                 ' services.xserver.xkb.layout = "us"; services.xserver.xkb.variant = "intl";'),
                ('stable', {'desktopKeyboard': 'gr'},
                 ' services.xserver.xkb.layout = "us,gr"; services.xserver.xkb.options = "grp:alt_shift_toggle";')):
            choice.update(keyboard)
            if 'desktopKeyboardVariant' not in keyboard:
                choice.pop('desktopKeyboardVariant', None)
            machine = []
            def run(*args, **kwargs):
                if args[0] == 'nixos-generate-config':
                    (real_path(args[-1]) / 'hardware-configuration.nix').write_text('{}')
                elif args[:3] == ('nix', 'flake', 'lock'):
                    nix_lock(real_path(str(args[-1]).removeprefix('path:')))
                elif args[0] == 'nixos-install':
                    machine.append((real_path(args[2]) / 'var/lib/cybexos/working/initial/machine.nix').read_text())
                    raise installer.Failure('stop before fixture system build')
                return 'unused-credential-hash'
            with self.subTest(channel=channel), self.trusted_install_directory(), patch.dict(os.environ, {'CYBEXOS_UPDATER_SHARE':str(ROOT / 'templates')}), patch.object(installer, 'disk_guard'), patch.object(installer, 'detect', return_value=hardware), patch.object(installer, 'Path', side_effect=path), patch('cybexos.inputs.validate_machine'), patch('cybexos.inputs.identity', return_value={}), self.assertRaisesRegex(installer.Failure, 'stop before fixture system build'):
                installer.install(choice, {'password':'qualification-password-123'}, f'path:{ROOT}', 'revision', 'nar', run, channel=channel)
            # A later vendor release changes only the version-derived default;
            # the machine keeps the explicit channel it was installed with.
            self.assertEqual(machine[0].count('updates.channel'), 1)
            self.assertIn(f'    updates.channel = "{channel}";\n', machine[0])
            self.assertTrue(machine[0].startswith('{ lib, ... }:'))
            self.assertIn('time.timeZone = lib.mkDefault ', machine[0])
            self.assertIn('i18n.defaultLocale = lib.mkDefault ', machine[0])
            self.assertIn(f' console.keyMap = "{choice["keyboard"]}";{xkb}\n', machine[0])
        for channel in (None, '', 'nightly', ['beta']):
            run = Mock()
            with self.subTest(channel=channel), patch.object(installer, 'disk_guard') as guard, self.assertRaisesRegex(installer.Failure, 'supported release channel'):
                installer.install(choice, {'password':'qualification-password-123'}, f'path:{ROOT}', 'revision', 'nar', run, channel=channel)
            run.assert_not_called(); guard.assert_not_called()


class InstallationCleanupTests(unittest.TestCase):
    setUp = DiskSafetyTests.setUp
    trusted_install_directory = DiskSafetyTests.trusted_install_directory

    def run_mount_failure(self, encrypted, unmount_fails, root_mount_fails=False):
        paths, calls = {}, []

        def run(*args, **kwargs):
            calls.append(args)
            if args[:3] == ('mount', '-t', 'ext4'):
                paths['target'] = target = Path(args[-1])
                self.addCleanup(shutil.rmtree, target.parent, True)
                (target / 'installed-data').write_text('data on the installed filesystem')
                if root_mount_fails:
                    raise installer.Failure('root mount command interrupted after mounting')
            elif args[:3] == ('mount', '-t', 'vfat'):
                raise installer.Failure('boot filesystem mount failed')
            elif args[0] == 'umount' and unmount_fails:
                raise installer.Failure('installation target is busy')
            return ''

        choice = plan(); choice.update(encrypted=encrypted, autoLogin=encrypted)
        with tempfile.TemporaryDirectory(prefix='cybexos-cleanup-log-') as diagnostics, \
                patch.object(installer, 'INSTALL_LOG', Path(diagnostics) / 'installation.log'), \
                self.trusted_install_directory(), patch.object(installer, 'check_platform'), \
                patch.object(installer, 'disk_guard'), patch.object(installer, 'detect', return_value={'camera': False}), \
                contextlib.redirect_stderr(io.StringIO()) as errors:
            with self.assertRaises(installer.Failure):
                installer.install(choice, {'password': 'qualification-password-123'}, f'path:{ROOT}', 'revision', 'nar', run, channel='beta')
            if paths['target'].parent.exists():
                self.assertIn(str(paths['target']), installer.installation_details()['text'])
        return paths['target'], calls, errors.getvalue()

    def test_failed_unmount_retains_target_files_and_the_open_encryption_mapping(self):
        for encrypted in (False, True):
            with self.subTest(encrypted=encrypted):
                target, calls, errors = self.run_mount_failure(encrypted, unmount_fails=True)
                self.assertTrue((target / 'installed-data').is_file(), 'Never recursively delete a still-mounted target')
                self.assertNotIn(('cryptsetup', 'close', 'cybexos-install-root'), calls)
                self.assertIn(str(target), errors, 'Report the retained mount for recovery')

    def test_unmounted_target_is_cleaned_and_its_encryption_mapping_is_closed(self):
        for encrypted in (False, True):
            with self.subTest(encrypted=encrypted):
                target, calls, _ = self.run_mount_failure(encrypted, unmount_fails=False)
                self.assertFalse(target.parent.exists())
                close = ('cryptsetup', 'close', 'cybexos-install-root')
                self.assertEqual(close in calls, encrypted)
                if encrypted:
                    self.assertLess(calls.index(('umount', '-R', target)), calls.index(close))

    def test_interrupted_mount_command_does_not_delete_a_mount_it_failed_to_record(self):
        with patch.object(Path, 'is_mount', lambda path: path.name == 'target'):
            target, calls, errors = self.run_mount_failure(True, unmount_fails=False, root_mount_fails=True)
        self.assertEqual((target / 'installed-data').read_text(), 'data on the installed filesystem')
        self.assertNotIn(('cryptsetup', 'close', 'cybexos-install-root'), calls)
        self.assertIn(str(target), errors)


class FullNameMachineTests(InstallerFixture):
    def test_full_name_becomes_the_account_description(self):
        efi = Mock(); efi.exists.return_value = True
        variables = Mock(); variables.glob.return_value = []
        real_path = Path
        def path(value, *args):
            return {'/sys/firmware/efi':efi, '/sys/firmware/efi/efivars':variables}.get(value, real_path(value, *args))
        choice = plan(); choice.update(encrypted=False, autoLogin=False, fullName='José García')
        hardware = {'camera':False, 'nvidia':False, 'nvidiaPrime':{'enable':False}, 'xps':False}
        machine = []
        def run(*args, **kwargs):
            if args[0] == 'nixos-generate-config':
                (real_path(args[-1]) / 'hardware-configuration.nix').write_text('{}')
            elif args[:3] == ('nix', 'flake', 'lock'):
                nix_lock(real_path(str(args[-1]).removeprefix('path:')))
            elif args[0] == 'nixos-install':
                machine.append((real_path(args[2]) / 'var/lib/cybexos/working/initial/machine.nix').read_text())
                raise installer.Failure('stop before fixture system build')
            return 'unused-credential-hash'
        with self.trusted_install_directory(), patch.dict(os.environ, {'CYBEXOS_UPDATER_SHARE':str(ROOT / 'templates')}), patch.object(installer, 'disk_guard'), patch.object(installer, 'detect', return_value=hardware), patch.object(installer, 'Path', side_effect=path), patch('cybexos.inputs.validate_machine'), patch('cybexos.inputs.identity', return_value={}), self.assertRaisesRegex(installer.Failure, 'stop before fixture system build'):
            installer.install(choice, {'password':'qualification-password-123'}, f'path:{ROOT}', 'revision', 'nar', run, channel='beta')
        # UTF-8 as written, never \\u escapes, which Nix strings do not understand.
        self.assertIn('  users.users."tester".description = "José García";\n', machine[0])


class MatchedLaptopMachineTests(InstallerFixture):
    def machine(self, hardware):
        efi = Mock(); efi.exists.return_value = True
        variables = Mock(); variables.glob.return_value = []
        real_path = Path
        def path(value, *args):
            return {'/sys/firmware/efi':efi, '/sys/firmware/efi/efivars':variables}.get(value, real_path(value, *args))
        choice = plan(); choice.update(encrypted=False, autoLogin=False)
        machine = []
        def run(*args, **kwargs):
            if args[0] == 'nixos-generate-config':
                (real_path(args[-1]) / 'hardware-configuration.nix').write_text('{}')
            elif args[:3] == ('nix', 'flake', 'lock'):
                nix_lock(real_path(str(args[-1]).removeprefix('path:')))
            elif args[0] == 'nixos-install':
                machine.append((real_path(args[2]) / 'var/lib/cybexos/working/initial/machine.nix').read_text())
                raise installer.Failure('stop before fixture system build')
            return 'unused-credential-hash'
        with self.trusted_install_directory(), patch.dict(os.environ, {'CYBEXOS_UPDATER_SHARE':str(ROOT / 'templates')}), patch.object(installer, 'disk_guard'), patch.object(installer, 'detect', return_value=hardware), patch.object(installer, 'Path', side_effect=path), patch('cybexos.inputs.validate_machine'), patch('cybexos.inputs.identity', return_value={}), self.assertRaisesRegex(installer.Failure, 'stop before fixture system build'):
            installer.install(choice, {'password':'qualification-password-123'}, f'path:{ROOT}', 'revision', 'nar', run, channel='beta')
        return machine[0]

    def test_detected_laptop_profiles_are_recorded_in_the_machine(self):
        base = {'camera':False, 'nvidia':False, 'nvidiaPrime':{'enable':False}, 'xps':False, 'panel':''}
        xps13 = self.machine(dict(base, xps=True, sku='0E54', panel='4d104a1b'))
        self.assertIn('    hardware.xps = { enable = true; sku = "0E54"; panel = "4d104a1b"; camera = false; };\n', xps13)
        self.assertNotIn('zbookUltraG1a', xps13)
        zbook = self.machine(dict(base, zbookUltraG1a=True, sku='A3ZJ3ET#UUW', panel='4c83b341'))
        self.assertIn('    hardware.zbookUltraG1a.enable = true;\n', zbook)
        self.assertNotIn('hardware.xps', zbook)
        # Older detection results without the field install no profile.
        self.assertNotIn('zbookUltraG1a', self.machine(base))

    def test_detected_graphics_vendors_are_recorded_only_when_known(self):
        base = {'camera':False, 'nvidia':False, 'nvidiaPrime':{'enable':False}, 'xps':False, 'panel':''}
        self.assertIn('    hardware.gpuVendors = [ "amd" ];\n', self.machine(dict(base, gpuVendors=['amd'])))
        self.assertIn('    hardware.gpuVendors = [ "intel" "nvidia" ];\n',
                      self.machine(dict(base, gpuVendors=['intel', 'nvidia'])))
        self.assertIn('    hardware.gpuVendors = [ ];\n', self.machine(dict(base, gpuVendors=[])))
        # Unknown graphics, or an older detection result, keep nouveau's default.
        for hardware in (dict(base, gpuVendors=None), base):
            self.assertNotIn('gpuVendors', self.machine(hardware))

    def test_encrypted_install_enables_luks_discards_and_workqueue_bypass(self):
        efi = Mock(); efi.exists.return_value = True
        variables = Mock(); variables.glob.return_value = []
        real_path = Path
        def path(value, *args):
            return {'/sys/firmware/efi':efi, '/sys/firmware/efi/efivars':variables}.get(value, real_path(value, *args))
        hardware = {'camera':False, 'nvidia':False, 'nvidiaPrime':{'enable':False}, 'xps':False}
        for encrypted in (True, False):
            choice = plan(); choice.update(encrypted=encrypted, autoLogin=encrypted)
            machine = []
            def run(*args, **kwargs):
                if args[0] == 'nixos-generate-config':
                    (real_path(args[-1]) / 'hardware-configuration.nix').write_text('{}')
                elif args[:3] == ('nix', 'flake', 'lock'):
                    nix_lock(real_path(str(args[-1]).removeprefix('path:')))
                elif args[0] == 'nixos-install':
                    machine.append((real_path(args[2]) / 'var/lib/cybexos/working/initial/machine.nix').read_text())
                    raise installer.Failure('stop before fixture system build')
                return 'unused-credential-hash'
            with self.subTest(encrypted=encrypted), self.trusted_install_directory(), patch.dict(os.environ, {'CYBEXOS_UPDATER_SHARE':str(ROOT / 'templates')}), patch.object(installer, 'disk_guard'), patch.object(installer, 'detect', return_value=hardware), patch.object(installer, 'Path', side_effect=path), patch('cybexos.inputs.validate_machine'), patch('cybexos.inputs.identity', return_value={}), self.assertRaisesRegex(installer.Failure, 'stop before fixture system build'):
                installer.install(choice, {'password':'qualification-password-123'}, f'path:{ROOT}', 'revision', 'nar', run, channel='beta')
            expected = '  boot.initrd.luks.devices."cybexos-install-root" = { allowDiscards = lib.mkDefault true; bypassWorkqueues = lib.mkDefault true; };\n'
            if encrypted:
                self.assertIn(expected, machine[0])
            else:
                self.assertNotIn('boot.initrd.luks.devices', machine[0])

    def test_approved_profile_is_a_fresh_machine_choice_and_camera_stays_off(self):
        base = {'camera': True, 'nvidia': False, 'nvidiaPrime': {'enable': False},
                'xps': True, 'sku': '0DB9', 'panel': '',
                'support': {'profileId': 'fixture-xps', 'profileName': 'Fixture XPS', 'status': 'experimental',
                            'summary': 'Not physically qualified.', 'limitations': ['Camera unavailable.'], 'sources': []}}
        machine = self.machine(base)
        self.assertIn('hardware.profile = "fixture-xps";', machine)
        self.assertIn('camera = false;', machine)
        self.assertNotIn('camera = true;', machine)
        for support in ({'profileId': None, 'status': 'generic'},
                        {'profileId': 'out-of-scope', 'status': 'unsupported'}):
            self.assertNotIn('hardware.profile =', self.machine(dict(base, support=dict(base['support'], **support))))

    def test_support_is_shown_before_disk_work_and_recorded_with_nixpkgs(self):
        support = {'profileId': 'fixture-laptop', 'profileName': 'Fixture laptop', 'status': 'experimental',
                   'summary': 'Physical qualification has not run.', 'limitations': ['Built-in camera unavailable.'],
                   'sources': []}
        hardware = {'camera': False, 'nvidia': False, 'nvidiaPrime': {'enable': False}, 'xps': False,
                    'support': support}
        choice = plan(); choice.update(encrypted=False, autoLogin=False)
        output, seen = io.StringIO(), {}
        personal = '{ cybexos.hardware.xps.camera = true; services.example.enable = true; }\n'
        preferences = '{"v":1,"keyboard":{"layouts":[{"layout":"de"}]}}'
        def run(*args, **kwargs):
            if args[0] == 'sgdisk':
                self.assertIn('Fixture laptop (fixture-laptop) · experimental', output.getvalue())
                self.assertIn('Built-in camera unavailable.', output.getvalue())
            elif args[0] == 'nixos-generate-config':
                config = Path(args[-1])
                (config / 'hardware-configuration.nix').write_text('{}')
                (config / 'local/personal.nix').write_text(personal)
            elif args[:3] == ('nix', 'flake', 'lock'):
                nix_lock(Path(str(args[-1]).removeprefix('path:')))
            elif args[0] == 'nixos-install':
                target = Path(args[2]); seen['target'] = target
                (target / 'etc/passwd').write_text('tester:x:1000:100:Test:/home/tester:/bin/sh\n')
                config = target / 'home/tester/.config/cybexos'
                config.mkdir(parents=True)
                (config / 'input.json').write_text(preferences)
                seen['lock'] = (target / 'var/lib/cybexos/working/initial/flake.lock').read_bytes()
            elif args[:3] == ('nix', 'flake', 'archive'):
                target = seen['target']
                seen['evidence'] = json.loads((target / 'var/lib/cybexos/installation.json').read_text())
                deployed = target / 'var/lib/cybexos/initial-deployed'
                self.assertEqual((deployed / 'flake.lock').read_bytes(), seen['lock'])
                self.assertEqual((deployed / 'local/personal.nix').read_text(), personal)
                self.assertEqual((target / 'home/tester/.config/cybexos/input.json').read_text(), preferences)
                return '{}'
            return 'unused-credential-hash'
        with self.trusted_install_directory(), \
                patch.dict(os.environ, {'CYBEXOS_UPDATER_SHARE': str(ROOT / 'templates')}), \
                patch.object(installer, 'check_platform'), patch.object(installer, 'disk_guard'), \
                patch.object(installer, 'detect', return_value=hardware), patch.object(installer.os, 'chown'), \
                patch.object(installer, 'copy_initial_inputs'), contextlib.redirect_stdout(output):
            installer.install(choice, {'password': 'qualification-password-123'}, f'path:{ROOT}', 'revision', 'nar', run, channel='beta')
        self.assertEqual(seen['evidence']['hardware']['support'], support)
        self.assertEqual(seen['evidence']['nixpkgs'], TESTED_NIXPKGS['locked'])
        self.assertFalse(seen['target'].exists(), 'fixture workspace is removed')
        self.assertNotIn('complete native stack will be built', output.getvalue())


class SoftwareMachineTests(InstallerFixture):
    def machine_files(self, choice):
        efi = Mock(); efi.exists.return_value = True
        variables = Mock(); variables.glob.return_value = []
        real_path = Path
        def path(value, *args):
            return {'/sys/firmware/efi':efi, '/sys/firmware/efi/efivars':variables}.get(value, real_path(value, *args))
        hardware = {'camera':False, 'nvidia':False, 'nvidiaPrime':{'enable':False}, 'xps':False}
        seen = {}
        def run(*args, **kwargs):
            if args[0] == 'nixos-generate-config':
                (real_path(args[-1]) / 'hardware-configuration.nix').write_text('{}')
            elif args[:3] == ('nix', 'flake', 'lock'):
                nix_lock(real_path(str(args[-1]).removeprefix('path:')))
            elif args[0] == 'nixos-install':
                config = real_path(args[2]) / 'var/lib/cybexos/working/initial'
                seen['machine'] = (config / 'machine.nix').read_text()
                seen['software'] = config / 'local/software.json'
                seen['json'] = json.loads(seen['software'].read_text())
                seen['mode'] = seen['software'].stat().st_mode & 0o777
                from cybexos import software
                seen['document'] = software.document(config)
                raise installer.Failure('stop before fixture system build')
            return 'unused-credential-hash'
        with self.trusted_install_directory(), patch.dict(os.environ, {'CYBEXOS_UPDATER_SHARE':str(ROOT / 'templates')}), patch.object(installer, 'disk_guard'), patch.object(installer, 'detect', return_value=hardware), patch.object(installer, 'Path', side_effect=path), patch('cybexos.inputs.validate_machine'), patch('cybexos.inputs.identity', return_value={}), self.assertRaisesRegex(installer.Failure, 'stop before fixture system build'):
            installer.install(choice, {'password':'qualification-password-123'}, f'path:{ROOT}', 'revision', 'nar', run, channel='beta')
        return seen

    def test_chosen_apps_become_the_machine_software_declaration(self):
        choice = plan(); choice.update(encrypted=False, autoLogin=False,
                                       features={'developer': True, 'steam': False, 'docker': True},
                                       software={'packages': ['zed-editor', 'gimp', 'kdePackages.okular']})
        seen = self.machine_files(choice)
        # Software's own format, sorted as it records choices; the template's
        # software.nix turns it into cybexos.software.packages.
        self.assertEqual(seen['json'], {'schema': 1, 'packages': ['gimp', 'kdePackages.okular', 'zed-editor']})
        self.assertEqual(seen['mode'], 0o644)
        self.assertEqual(seen['document']['packages'], ['gimp', 'kdePackages.okular', 'zed-editor'])
        self.assertIn('    features.developer = true;\n', seen['machine'])
        self.assertIn('    features.steam = false;\n', seen['machine'])

class TestedNixpkgsTests(unittest.TestCase):
    def setUp(self):
        prebuilt = patch.object(installer, 'seed_prebuilt', return_value={'paths': 12, 'seconds': 0.1})
        prebuilt.start(); self.addCleanup(prebuilt.stop)
        timezone = patch.object(installer, 'known_timezone', return_value=True)
        timezone.start(); self.addCleanup(timezone.stop)
        layout = patch.object(installer, 'layout', return_value={'minimumDiskGiB': 64, 'espGiB': 16})
        layout.start(); self.addCleanup(layout.stop)
        directory = tempfile.TemporaryDirectory(prefix='cybexos-installer-nixpkgs-')
        self.addCleanup(directory.cleanup)
        self.base = Path(directory.name)

    def source(self, lock=None, raw=None):
        source = self.base / 'source'
        source.mkdir(exist_ok=True)
        (source / 'flake.lock').write_text(raw if raw is not None else json.dumps(lock))
        return source

    def test_vendor_lock_supplies_exact_tested_nixpkgs_and_branch(self):
        node = installer.vendor_nixpkgs(ROOT)
        self.assertEqual(node, {'original': TESTED_NIXPKGS['original'], 'locked': TESTED_NIXPKGS['locked']})
        self.assertEqual(node['original'], {'type': 'github', 'owner': 'NixOS', 'repo': 'nixpkgs', 'ref': 'nixos-26.11'})
        self.assertRegex(node['locked']['rev'], '^[0-9a-f]{40}$')

    def test_vendor_lock_on_a_stable_branch_is_accepted(self):
        for ref in ('nixos-26.11', 'nixos-27.05'):
            with self.subTest(ref):
                lock = copy.deepcopy(VENDOR_LOCK)
                lock['nodes'][lock['nodes'][lock['root']]['inputs']['nixpkgs']]['original']['ref'] = ref
                self.assertEqual(installer.vendor_nixpkgs(self.source(lock))['original']['ref'], ref)

    def test_malformed_or_moving_vendor_nixpkgs_is_rejected(self):
        def changed(update):
            lock = copy.deepcopy(VENDOR_LOCK)
            update(lock, lock['nodes'][lock['nodes'][lock['root']]['inputs']['nixpkgs']])
            return lock
        cases = {
            'missing': None, 'not json': '{', 'duplicate field': '{"version":7,"version":7}', 'list': '[]',
            'version': changed(lambda lock, node: lock.update(version=6)),
            'follows': changed(lambda lock, node: lock['nodes'][lock['root']]['inputs'].update(nixpkgs=['other'])),
            'no root input': changed(lambda lock, node: lock['nodes'][lock['root']]['inputs'].pop('nixpkgs')),
            'stable branch before 26.11': changed(lambda lock, node: node['original'].update(ref='nixos-26.05')),
            'not a NixOS branch': changed(lambda lock, node: node['original'].update(ref='nixpkgs-unstable')),
            'other repository': changed(lambda lock, node: node['original'].update(repo='nixpkgs-fork')),
            'no branch': changed(lambda lock, node: node['original'].pop('ref')),
            'pinned selector': changed(lambda lock, node: node['original'].update(rev='a' * 40)),
            'fork': changed(lambda lock, node: node['locked'].update(owner='someone')),
            'moving rev': changed(lambda lock, node: node['locked'].update(rev='nixos-unstable')),
            'no content identity': changed(lambda lock, node: node['locked'].pop('narHash')),
            'bad content identity': changed(lambda lock, node: node['locked'].update(narHash='sha256:abc')),
            'path source': changed(lambda lock, node: node['locked'].update(type='path')),
            'extra locked field': changed(lambda lock, node: node['locked'].update(url='https://example.invalid')),
            'extra node field': changed(lambda lock, node: node.update(inputs={})),
            'lastModified type': changed(lambda lock, node: node['locked'].update(lastModified='1')),
        }
        for name, lock in cases.items():
            with self.subTest(name):
                if lock is None:
                    source = self.base / 'empty'; source.mkdir(exist_ok=True)
                else:
                    source = self.source(raw=lock if isinstance(lock, str) else json.dumps(lock))
                with self.assertRaisesRegex(installer.Failure, 'exact tested Nixpkgs lock'):
                    installer.vendor_nixpkgs(source)

    def efi(self):
        efi = Mock(); efi.exists.return_value = True
        variables = Mock(); variables.glob.return_value = []
        real_path = Path
        def path(value, *args):
            return {'/sys/firmware/efi':efi, '/sys/firmware/efi/efivars':variables}.get(value, real_path(value, *args))
        return patch.object(installer, 'Path', side_effect=path)

    def test_unusable_vendor_nixpkgs_stops_before_disk_work(self):
        lock = copy.deepcopy(VENDOR_LOCK)
        lock['nodes']['nixpkgs']['original']['ref'] = 'nixos-26.05'
        source = self.source(lock)
        choice = plan(); choice.update(encrypted=False, autoLogin=False)
        run = Mock()
        with self.efi(), patch.object(installer, 'disk_guard') as guard, patch.object(installer, 'detect', return_value={'camera': False}), \
                self.assertRaisesRegex(installer.Failure, 'No disk has been erased'):
            installer.install(choice, {'password': 'qualification-password-123'}, f'path:{source}', 'revision', 'nar', run, channel='beta')
        run.assert_not_called(); guard.assert_not_called()

    def test_machine_flake_follows_the_medium_s_nixos_branch(self):
        lock = copy.deepcopy(VENDOR_LOCK)
        node = lock['nodes'][lock['nodes'][lock['root']]['inputs']['nixpkgs']]
        node['original']['ref'] = 'nixos-26.11'
        source = self.source(lock)
        choice = plan(); choice.update(encrypted=False, autoLogin=False)
        hardware = {'camera': False, 'nvidia': False, 'nvidiaPrime': {'enable': False}, 'xps': False}
        create = tempfile.mkdtemp
        seen = {}
        def run(*args, **kwargs):
            if args[0] == 'nixos-generate-config':
                (Path(args[-1]) / 'hardware-configuration.nix').write_text('{}')
            elif args[:3] == ('nix', 'flake', 'lock'):
                config = Path(str(args[-1]).removeprefix('path:'))
                seen['flake'] = (config / 'flake.nix').read_text()
                seen['mode'] = (config / 'flake.nix').stat().st_mode & 0o777
                nix_lock(config)
            elif args[0] == 'nixos-install':
                raise installer.Failure('stop before fixture system build')
            return 'unused-credential-hash'
        with patch.object(installer, 'mkdtemp', side_effect=lambda *a, **k: create(*a, **{x: y for x, y in k.items() if x != 'dir'})), \
                patch.dict(os.environ, {'CYBEXOS_UPDATER_SHARE': str(ROOT / 'templates')}), self.efi(), patch.object(installer, 'disk_guard'), \
                patch.object(installer, 'detect', return_value=hardware), \
                self.assertRaisesRegex(installer.Failure, 'stop before fixture system build'):
            installer.install(choice, {'password': 'qualification-password-123'}, f'path:{source}', 'revision', 'nar', run, channel='beta')
        # The flake names the lock's own branch, so Nix reuses the seeded node.
        self.assertIn('nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";', seen['flake'])
        self.assertNotIn('nixos-unstable', seen['flake'])
        self.assertEqual(seen['mode'], 0o644)

    def test_machine_lock_is_seeded_with_tested_nixpkgs_and_checked_after_locking(self):
        choice = plan(); choice.update(encrypted=False, autoLogin=False)
        hardware = {'camera': False, 'nvidia': False, 'nvidiaPrime': {'enable': False}, 'xps': False}
        refreshed = copy.deepcopy(TESTED_NIXPKGS)
        refreshed['locked'].update(rev='f' * 40, narHash='sha256-' + 'F' * 43 + '=')
        create = tempfile.mkdtemp
        for name, result in {'reused': None, 'refreshed': refreshed}.items():
            seen = {}
            def run(*args, **kwargs):
                if args[0] == 'nixos-generate-config':
                    (Path(args[-1]) / 'hardware-configuration.nix').write_text('{}')
                elif args[:3] == ('nix', 'flake', 'lock'):
                    config = Path(str(args[-1]).removeprefix('path:'))
                    seen['seed'] = json.loads((config / 'flake.lock').read_text())
                    seen['flake'] = (config / 'flake.nix').read_text()
                    nix_lock(config, result)
                elif args[0] == 'nixos-install':
                    seen['installed'] = True
                    raise installer.Failure('stop before fixture system build')
                return 'unused-credential-hash'
            with self.subTest(name), patch.object(installer, 'mkdtemp', side_effect=lambda *a, **k: create(*a, **{x: y for x, y in k.items() if x != 'dir'})), \
                    patch.dict(os.environ, {'CYBEXOS_UPDATER_SHARE': str(ROOT / 'templates')}), self.efi(), patch.object(installer, 'disk_guard'), \
                    patch.object(installer, 'detect', return_value=hardware), self.assertRaises(installer.Failure) as raised:
                installer.install(choice, {'password': 'qualification-password-123'}, f'path:{ROOT}', 'revision', 'nar', run, channel='beta')
            # Only the root Nixpkgs node is seeded; its branch selector stays.
            self.assertEqual(seen['seed'], {'version': 7, 'root': 'root', 'nodes': {
                'root': {'inputs': {'nixpkgs': 'nixpkgs'}},
                'nixpkgs': {'original': TESTED_NIXPKGS['original'], 'locked': TESTED_NIXPKGS['locked']}}})
            self.assertIn('nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";', seen['flake'])
            if result is None:
                self.assertIn('stop before fixture system build', str(raised.exception))
            else:
                self.assertIn('differs from the tested release Nixpkgs', str(raised.exception))
                self.assertNotIn('installed', seen)


REVISION = '1' * 40
NAR, OTHER_NAR = 'sha256-' + 'A' * 43 + '=', 'sha256-' + 'B' * 43 + '='
DEVELOPMENT_SOURCE = '/nix/store/' + 'a' * 32 + '-source'


class MediaSourceTests(unittest.TestCase):
    """A medium installs only its own bundled source and never asks GitHub.

    A release published later must not change what a tested ISO installs; the
    installed machine follows its channel's releases from then on.
    """

    def setUp(self):
        timezone = patch.object(installer, 'known_timezone', return_value=True)
        timezone.start(); self.addCleanup(timezone.stop)
        directory = tempfile.TemporaryDirectory(prefix='cybexos-installer-media-')
        self.addCleanup(directory.cleanup)
        self.base = Path(directory.name)
        self.etc = self.base / 'etc'; self.etc.mkdir()
        (self.etc / 'installer').write_text('fresh-install-only\n')
        (self.etc / 'installer-source').write_text(str(self.base))
        self.medium()
        self.requests = []
        network = patch('urllib.request.urlopen', side_effect=lambda request, **_: self.requests.append(request) or self.fail(
            'An installation medium contacted ' + getattr(request, 'full_url', str(request))))
        network.start(); self.addCleanup(network.stop)

    def medium(self, version='1.0.0', channel='stable', **changes):
        release = {'version': version, 'revision': REVISION, 'narHash': NAR, 'configurationApi': 1, 'pluginApi': 1,
                   'updaterApi': 1, 'nixos': 'unstable', 'architecture': 'x86_64-linux'}
        release.update(changes)
        (self.etc / 'release.json').write_text(json.dumps(release))
        (self.etc / 'update.json').write_text(json.dumps({'schema': 1, 'channel': channel, 'branch': 'nixos-unstable'}))

    def bundle(self, nar=NAR, path=STORE_SOURCE):
        return Mock(return_value=json.dumps({'path': path, 'locked': {'narHash': nar}}))

    def main(self, *arguments, runner=None):
        plan_file = self.base / 'plan.json'
        plan_file.write_text(json.dumps(plan()))
        read_end, write_end = os.pipe()
        os.write(write_end, json.dumps({'password':'qualification-password-123'}).encode())
        os.close(write_end)
        output = io.StringIO()
        argv = ['cybexos-install', '--plan-file', str(plan_file), '--secrets-fd', str(read_end), *arguments]
        try:
            with patch.object(installer, 'ETC', self.etc), \
                    patch.object(installer, 'INSTALL_LOG', self.base / 'installer.log'), \
                    patch.object(installer, 'LOCK', self.base / 'installer.lock'), \
                    patch.object(installer.os, 'geteuid', return_value=0), patch.object(installer, 'Runner', return_value=runner or Mock(return_value='')), \
                    patch.object(installer, 'look_at_disks'), patch.object(installer, 'disk_guard'), \
                    patch.object(installer, 'install') as install, patch.object(sys, 'argv', argv), contextlib.redirect_stdout(output):
                installer.main()
        finally:
            with contextlib.suppress(OSError):
                os.close(read_end)
        return install, output.getvalue()

    def test_final_medium_installs_its_exact_bundle_without_testing_consent(self):
        for channel in ('stable', 'beta'):
            with self.subTest(channel=channel):
                self.medium(channel=channel)
                install, output = self.main(runner=self.bundle())
                self.assertEqual(install.call_args.args[2:5], ('path:' + STORE_SOURCE, REVISION, NAR))
                self.assertEqual(install.call_args.kwargs['channel'], channel)
                self.assertIn('Cybex OS 1.0.0 • bundled source verified', output)
                self.assertNotIn('TEST', output)
        self.assertEqual(self.requests, [])

    def test_final_medium_rejects_a_different_bundle_before_disk_selection(self):
        for changes in ({'narHash': OTHER_NAR}, {'revision': 'uncommitted'}):
            self.medium(**changes)
            with self.subTest(changes=changes), patch.object(installer, 'interactive') as choices, \
                    self.assertRaisesRegex(installer.Failure, 'Bundled source identity differs') as raised:
                self.main(runner=self.bundle())
            self.assertIn('erased', str(raised.exception))
            choices.assert_not_called()

    def test_invalid_media_are_rejected_before_disk_selection(self):
        for changes, pattern in (({'version': '1.0'}, 'semantic release version'),
                                 ({'version': None}, 'semantic release version')):
            with self.subTest(changes=changes):
                runner = Mock()
                self.medium(**changes)
                with self.assertRaisesRegex(installer.Failure, pattern):
                    self.main(runner=runner)
                runner.assert_not_called()
        self.medium(channel='nightly')
        with self.assertRaisesRegex(installer.Failure, 'supported release channel'):
            self.main(runner=self.bundle())

    def test_prerelease_medium_requires_explicit_consent(self):
        self.medium(version='1.0.0-beta.1', channel='beta')
        runner = Mock()
        with self.assertRaisesRegex(installer.DevelopmentMedia, 'explicit consent') as raised:
            self.main(runner=runner)
        self.assertIn('erased', str(raised.exception))
        runner.assert_not_called()
        self.assertEqual(self.requests, [])

    def test_second_installer_is_blocked_before_source_selection(self):
        with (self.base / 'installer.lock').open('a') as active, patch.object(installer, 'run_installation') as work:
            installer.fcntl.flock(active, installer.fcntl.LOCK_EX | installer.fcntl.LOCK_NB)
            with self.assertRaisesRegex(installer.Failure, 'Another installer is running'):
                self.main()
            work.assert_not_called()

    def test_development_source_keeps_medium_channel(self):
        self.medium(version='1.0.0-beta.1', channel='beta')
        install, output = self.main('--development-source', str(self.base), runner=self.bundle(path=DEVELOPMENT_SOURCE))
        args, kwargs = install.call_args
        self.assertEqual(args[2], 'path:' + DEVELOPMENT_SOURCE)
        self.assertEqual(kwargs['channel'], 'beta')
        self.assertIn('UNRELEASED TEST INSTALLATION', output)

    def test_interactive_unreleased_medium_requires_explicit_consent_before_choices(self):
        self.medium(version='1.0.0-beta.1', channel='beta')
        args = installer.argparse.Namespace(development_source=None, plan_file=None, serial_console=False)
        runner = self.bundle(path=DEVELOPMENT_SOURCE)
        with patch.object(installer, 'ETC', self.etc), patch.object(sys.stdin, 'isatty', return_value=True), \
             patch('builtins.input', return_value='n'), patch.object(installer, 'interactive') as choices, \
             patch.object(installer, 'install') as install, contextlib.redirect_stdout(io.StringIO()), \
             self.assertRaises(installer.Cancelled):
            installer.run_installation(args, runner)
        runner.assert_not_called()
        choices.assert_not_called()
        install.assert_not_called()
        with patch.object(installer, 'ETC', self.etc), patch.object(sys.stdin, 'isatty', return_value=True), \
             patch('builtins.input', return_value='y'), \
             patch.object(installer, 'interactive', return_value=(plan(), {'password':'qualification-password-123'})), \
             patch.object(installer, 'install') as install, contextlib.redirect_stdout(io.StringIO()):
            installer.run_installation(args, runner)
        self.assertEqual(install.call_args.args[2], 'path:' + DEVELOPMENT_SOURCE)
        self.assertEqual(self.requests, [])

    def test_installer_screen_version_is_decoupled_from_release_version(self):
        release_version = (ROOT / 'VERSION').read_text().strip()
        cargo = tomllib.loads((ROOT / 'installer/kiosk/Cargo.toml').read_text())
        self.assertNotEqual(cargo['package']['version'], release_version)
        nix = (ROOT / 'nix/packages/installer.nix').read_text()
        self.assertIn(
            'screenVersion = (builtins.fromTOML (builtins.readFile (source + "/installer/kiosk/Cargo.toml"))).package.version;',
            nix,
        )
        screen_block = nix.split('screen = rustPlatform.buildRustPackage {', 1)[1].split('\n  };', 1)[0]
        self.assertIn('version = screenVersion;', screen_block)
        self.assertNotIn('inherit version;', screen_block)
        self.assertIn(
            'cargoLock.lockFileContents = builtins.readFile (source + "/installer/kiosk/Cargo.lock");',
            screen_block,
        )
        self.assertNotIn('cargoLock.lockFile =', screen_block)
        outer_block = nix.split('in stdenvNoCC.mkDerivation {', 1)[1]
        self.assertIn('inherit version;', outer_block)
        for rs in (ROOT / 'installer/kiosk/src').rglob('*.rs'):
            self.assertNotIn('CARGO_PKG_VERSION', rs.read_text(), str(rs))


if __name__ == '__main__':
    unittest.main()
