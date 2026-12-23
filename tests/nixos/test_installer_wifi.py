"""The Wi-Fi network of the installation, kept for the installed system."""
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'lifecycle'))
from cybexos import installer_wifi
from cybexos.common import CommandFailure

HOME = r'''[connection]
id=Home
uuid=11111111-2222-4333-8444-555555555555
type=wifi
interface-name=wlan0
permissions=user:root:;
timestamp=1798000000

[wifi]
mode=infrastructure
ssid=Home

[wifi-security]
key-mgmt=wpa-psk
psk=a\\b=c;\sd

[ipv4]
method=auto

[proxy]

[user]
note=dropped
'''
OFFICE = '''[connection]
id=Office
type=wifi

[wifi]
ssid=Office

[wifi-security]
key-mgmt=wpa-eap

[802-1x]
eap=peap;
identity=ada
password=secret
phase2-auth=mschapv2
'''


class PortableTests(unittest.TestCase):
    def test_a_profile_loses_only_what_was_true_of_this_boot(self):
        kept = installer_wifi.portable(HOME)
        for gone in ('interface-name', 'timestamp', 'permissions', '[user]', 'dropped'):
            self.assertNotIn(gone, kept)
        self.assertIn('[wifi-security]\nkey-mgmt=wpa-psk\npsk=a\\\\b=c;\\sd\n', kept, 'the password keeps its own escapes')
        self.assertIn('[ipv4]\nmethod=auto\n', kept)
        old = HOME.replace('[wifi]', '[802-11-wireless]').replace('type=wifi', 'type=802-11-wireless')
        self.assertIn('[wifi]\nmode=infrastructure\n', installer_wifi.portable(old))
        self.assertIsNotNone(installer_wifi.portable('[connection]\ntype=wifi\n[wifi]\nssid=Cafe\n'), 'an open network')

    def test_enterprise_networks_need_only_a_user_name_and_password(self):
        self.assertIn('[802-1x]\neap=peap;\nidentity=ada\npassword=secret\n', installer_wifi.portable(OFFICE))
        for change in ('ca-cert=/run/ca.pem', 'client-cert=/x', 'private-key=/x', 'pac-file=/x', 'password-flags=1'):
            with self.subTest(change=change):
                self.assertIsNone(installer_wifi.portable(OFFICE + change + '\n'))
        for old, new in (('eap=peap;', 'eap=tls;'), ('password=secret\n', ''), ('identity=ada\n', '')):
            with self.subTest(old=old, new=new):
                self.assertIsNone(installer_wifi.portable(OFFICE.replace(old, new)))

    def test_what_would_not_work_there_is_not_kept(self):
        for old, new in (('mode=infrastructure', 'mode=ap'), ('type=wifi', 'type=ethernet'), ('psk=', 'psk-flags=1\npsk='),
                         ('psk=a\\\\b=c;\\sd\n', ''), ('key-mgmt=wpa-psk', 'key-mgmt=ieee8021x')):
            with self.subTest(old=old, new=new):
                self.assertNotEqual(HOME, HOME.replace(old, new))
                self.assertIsNone(installer_wifi.portable(HOME.replace(old, new)))


class KeepTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(); self.addCleanup(directory.cleanup)
        self.live, self.target = Path(directory.name) / 'live', Path(directory.name) / 'target'
        self.live.mkdir(), self.target.mkdir()
        self.calls = []

    def run_nmcli(self, *lines):
        def run(*args, **options):
            self.calls.append((args, options))
            return '\n'.join(lines) + '\n'
        return run

    def row(self, name, kind='802-11-wireless', time=5, active='no', folder=None):
        return f'11111111-2222-4333-8444-555555555555:{kind}:{time}:{active}:{folder or self.live}/{name}.nmconnection'

    def test_the_network_in_use_is_kept_as_a_private_file_of_root(self):
        (self.live / 'a:Home.nmconnection').write_text(HOME)
        (self.live / 'Old.nmconnection').write_text(HOME.replace('Home', 'Old'))
        run = self.run_nmcli(self.row('Old', time=9), self.row('a:Home', active='yes'), self.row('Cable', '802-3-ethernet', 99, 'yes'))
        previous = os.umask(0o077)
        try:
            self.assertTrue(installer_wifi.keep(run, self.target, (self.live,)))
        finally:
            os.umask(previous)
        directory = self.target / installer_wifi.CONNECTIONS
        self.assertEqual([path.name for path in directory.iterdir()], ['a:Home.nmconnection'])
        self.assertEqual((directory / 'a:Home.nmconnection').stat().st_mode & 0o7777, 0o600)
        self.assertEqual(directory.stat().st_mode & 0o7777, 0o700)
        self.assertEqual([(self.target / path).stat().st_mode & 0o7777 for path in ('etc', 'etc/NetworkManager')], [0o755, 0o755])
        # Neither a command nor the log sees the password, or even the name.
        self.assertEqual(len(self.calls), 1)
        self.assertTrue(self.calls[0][1]['sensitive'])

    def test_without_a_network_that_worked_nothing_is_written(self):
        (self.live / 'Home.nmconnection').write_text(HOME)
        outside = self.target.parent / 'Elsewhere.nmconnection'
        outside.write_text(HOME)
        (self.live / 'Link.nmconnection').symlink_to(outside)
        for rows in ((), (self.row('Home', time=0),), (self.row('Elsewhere', folder=outside.parent),), ('garbage',)):
            with self.subTest(rows=rows):
                self.assertFalse(installer_wifi.keep(self.run_nmcli(*rows), self.target, (self.live,)))
        with self.assertRaises(OSError):
            installer_wifi.keep(self.run_nmcli(self.row('Link')), self.target, (self.live,))
        self.assertEqual(list(self.target.iterdir()), [])
        # The last network that worked, after its access point went away.
        self.assertTrue(installer_wifi.keep(self.run_nmcli(self.row('Home')), self.target, (self.live,)))


class WorkerTests(unittest.TestCase):
    def test_keeping_the_network_is_a_choice_and_never_stops_the_installation(self):
        from test_installer import installer
        from unittest.mock import Mock, patch
        with patch.object(installer.installer_wifi, 'keep') as keep, patch.object(installer, 'note') as note:
            for plan in ({}, {'keepNetwork': False}):
                installer.keep_network(plan, '/target', Mock())
            keep.assert_not_called()
            installer.keep_network({'keepNetwork': True}, '/target', 'runner')
            keep.assert_called_once_with('runner', '/target')
            for error in (CommandFailure('nmcli', 8, 'Home'), FileNotFoundError('nmcli'), UnicodeDecodeError('utf-8', b'', 0, 1, 'Home')):
                keep.side_effect = error
                installer.keep_network({'keepNetwork': True}, '/target', 'runner')
        self.assertNotIn('Home', str(note.call_args_list))


class WiredDefaultTests(unittest.TestCase):
    """The first boot's wired default (networking.nix, and its Arch script) beside a kept Wi-Fi profile."""

    def initialize(self, profiles):
        script = (ROOT / 'arch/system/bin/cybexos-network-defaults').read_text()
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            connections = root / 'etc/NetworkManager/system-connections'
            connections.mkdir(parents=True), (root / 'var/lib/cybexos-network').mkdir(parents=True)
            for name, text in profiles.items():
                (connections / name).write_text(text)
            script = re.sub(r'(?<![\w.])/(etc|run|usr/lib|var/lib)/', rf'{root}/\1/', script)
            wired = root / 'wired'
            wired.write_text('[connection]\ntype=ethernet\n')
            subprocess.run(['sh', '-c', script], check=True, env={**os.environ, 'CYBEXOS_WIRED_PROFILE': str(wired)})
            self.assertTrue((root / 'var/lib/cybexos-network/defaults-initialized').is_file())
            return sorted(path.name for path in connections.iterdir())

    def test_a_kept_wifi_network_leaves_the_wired_default_and_any_other_profile_wins(self):
        self.assertEqual(self.initialize({}), ['cybexos-wired.nmconnection'])
        self.assertEqual(self.initialize({'Home.nmconnection': HOME}), ['Home.nmconnection', 'cybexos-wired.nmconnection'])
        self.assertEqual(self.initialize({'Home.nmconnection': HOME, 'mine': '[connection]\ntype=ethernet\n'}),
                         ['Home.nmconnection', 'mine'])
        # Both bases decide it the same way.
        rule = "grep -Eq '^type=(wifi|802-11-wireless)$'"
        self.assertIn(rule, (ROOT / 'arch/system/bin/cybexos-network-defaults').read_text())
        self.assertIn(rule, (ROOT / 'nix/modules/networking.nix').read_text())


if __name__ == '__main__':
    unittest.main()
