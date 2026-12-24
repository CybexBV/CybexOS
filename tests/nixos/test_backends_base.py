"""Tests for the Phase 0 OS backend abstraction, path resolver, and Arch-neutral guards."""
import ctypes.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import MagicMock, patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'lifecycle'))

from cybexos import (
    automatic,
    backends,
    cli,
    cli_flows,
    desktop_check,
    hardware,
    password,
    passwordless_sudo,
    paths,
    review,
)
from cybexos.backends import NixosBackend, OSBackend, get_backend
from cybexos.backends.arch import ArchBackend
from cybexos.common import Failure, atomic


class PathsResolverTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='cybexos-paths-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

    def write_release(self, payload):
        path = self.root / 'release.json'
        path.write_text(json.dumps(payload))
        return path

    def test_nixos_defaults_with_and_without_base_field(self):
        missing = self.root / 'missing-release.json'
        legacy = self.write_release({'version': '1.0.80', 'updaterApi': 1})
        explicit = self.root / 'explicit.json'
        explicit.write_text(json.dumps({
            'version': '1.0.81',
            'base': 'nixos',
            'capabilities': {
                'immediateRegion': False,
                'separateUpdateSources': True,
                'rebootRequiredForUpdates': False,
                'supportsRepoRebuildHold': False,
                'supportsPrebuiltHold': True,
                'immediateMaintenancePolicy': False,
                'configModel': 'nixos',
            },
        }))

        for path in (missing, legacy, explicit):
            with self.subTest(path=path.name):
                self.assertEqual(paths.os_base(path), 'nixos')
                self.assertTrue(paths.is_nixos(path))
                self.assertFalse(paths.is_arch(path))
                caps = paths.capabilities(path)
                self.assertEqual(caps['configModel'], 'nixos')
                self.assertFalse(caps['immediateRegion'])
                self.assertTrue(caps['separateUpdateSources'])
                self.assertTrue(caps['supportsPrebuiltHold'])
                self.assertFalse(caps['supportsRepoRebuildHold'])

        with patch.dict(os.environ, {'CYBEXOS_RELEASE_FILE': str(legacy)}, clear=False):
            self.assertEqual(paths.load_release()['version'], '1.0.80')
            self.assertEqual(paths.os_base(), 'nixos')
            self.assertEqual(paths.share_dir(), Path('/run/current-system/sw/share/cybexos'))
            self.assertEqual(paths.booted_system_root(), Path('/run/booted-system'))
            self.assertEqual(paths.runtime_dir(), Path('/etc/cybexos/runtime'))

    def test_arch_release_and_overrides(self):
        arch_release = self.write_release({'version': '2.0.0', 'base': 'arch'})
        with patch.dict(os.environ, {'CYBEXOS_RELEASE_FILE': str(arch_release)}, clear=False):
            self.assertEqual(paths.os_base(), 'arch')
            self.assertTrue(paths.is_arch())
            self.assertFalse(paths.is_nixos())
            caps = paths.capabilities()
            self.assertEqual(caps['configModel'], 'arch')
            self.assertTrue(caps['immediateRegion'])
            self.assertFalse(caps['separateUpdateSources'])
            self.assertTrue(caps['rebootRequiredForUpdates'])
            self.assertTrue(caps['supportsRepoRebuildHold'])
            self.assertFalse(caps['supportsPrebuiltHold'])
            self.assertTrue(caps['immediateMaintenancePolicy'])
            self.assertEqual(paths.share_dir(), Path('/usr/share/cybexos'))
            self.assertEqual(paths.booted_system_root(), Path('/'))

        with patch.dict(os.environ, {'CYBEXOS_SHARE_DIR': str(self.root / 'share')}):
            self.assertEqual(paths.share_dir(base='arch'), self.root / 'share')
            self.assertEqual(paths.share_dir(base='nixos'), self.root / 'share')

    def test_executable_resolution_and_trusted_binary_checks(self):
        with patch.dict(os.environ, {'PATH': '/tmp/hostile'}):
            self.assertEqual(
                paths.executable('pkexec', wrapper=True, base='nixos'),
                '/run/wrappers/bin/pkexec',
            )
            self.assertEqual(
                paths.executable('passwd', wrapper=True, base='nixos'),
                '/run/wrappers/bin/passwd',
            )
            self.assertEqual(
                paths.executable('cybexos-request', base='nixos'),
                '/run/current-system/sw/bin/cybexos-request',
            )
            self.assertEqual(
                paths.executable('pkexec', wrapper=True, base='arch'),
                '/usr/bin/pkexec',
            )
            self.assertEqual(
                paths.executable('passwd', wrapper=True, base='arch'),
                '/usr/bin/passwd',
            )
            self.assertEqual(
                paths.executable('cybexos-request', base='arch'),
                '/usr/bin/cybexos-request',
            )

        self.assertTrue(
            paths.is_trusted_system_binary('/nix/store/0000-sudo/bin/visudo', base='nixos')
        )
        self.assertTrue(
            paths.is_trusted_system_binary('/run/current-system/sw/bin/visudo', base='nixos')
        )
        self.assertTrue(
            paths.is_trusted_system_binary('/run/wrappers/bin/pkexec', base='nixos')
        )
        self.assertFalse(paths.is_trusted_system_binary('/usr/bin/visudo', base='nixos'))
        self.assertFalse(paths.is_trusted_system_binary('/nix/store/../tmp/visudo', base='nixos'))

        # Arch's links, not those of the machine the tests run on: Ubuntu's
        # visudo is a link to one outside the trusted directories.
        with patch('os.path.realpath', lambda path: path.replace('/usr/sbin/', '/usr/bin/')):
            self.assertTrue(paths.is_trusted_system_binary('/usr/bin/visudo', base='arch'))
            self.assertTrue(paths.is_trusted_system_binary('/usr/lib/cybexos/helper', base='arch'))
            self.assertTrue(paths.is_trusted_system_binary('/usr/sbin/visudo', base='arch'))
        with patch('os.path.realpath', lambda path: '/tmp/visudo'):
            self.assertFalse(paths.is_trusted_system_binary('/usr/bin/visudo', base='arch'))
        self.assertFalse(
            paths.is_trusted_system_binary('/nix/store/0000-sudo/bin/visudo', base='arch')
        )
        self.assertFalse(paths.is_trusted_system_binary('/tmp/visudo', base='arch'))
        self.assertFalse(paths.is_trusted_system_binary('/usr/bin/../tmp/visudo', base='arch'))
        self.assertFalse(paths.is_trusted_system_binary('visudo', base='arch'))

        # Symlink escaping a trusted prefix must be rejected.
        with patch.object(paths.os.path, 'realpath', return_value='/tmp/evil'):
            self.assertFalse(paths.is_trusted_system_binary('/usr/bin/visudo', base='arch'))
            self.assertFalse(
                paths.is_trusted_system_binary('/run/current-system/sw/bin/visudo', base='nixos')
            )


class PasswordlessSudoBaseTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='cybexos-sudo-base-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.state = self.root / 'state'
        self.state.mkdir()
        self.config = self.root / 'config.json'
        self.nix_release = self.root / 'nixos-release.json'
        self.nix_release.write_text(json.dumps({'version': '1.0.80', 'base': 'nixos'}))
        self.arch_release = self.root / 'arch-release.json'
        self.arch_release.write_text(json.dumps({'version': '2.0.0', 'base': 'arch'}))

    def test_nixos_requires_nix_store_visudo(self):
        base_cfg = {'available': True, 'user': 'tester', 'passwordRequired': True}
        with patch.dict(os.environ, {'CYBEXOS_RELEASE_FILE': str(self.nix_release)}), \
             patch.object(os, 'geteuid', return_value=0):
            atomic(self.config, base_cfg | {'visudo': '/nix/store/0000-sudo/bin/visudo'})
            with patch.object(
                passwordless_sudo.subprocess,
                'run',
                return_value=subprocess.CompletedProcess([], 0, ''),
            ) as run:
                result = passwordless_sudo.change('enable', self.state, self.config)
            self.assertTrue(result['enabled'])
            self.assertEqual(run.call_args.args[0][0], '/nix/store/0000-sudo/bin/visudo')

            for bad in ('/usr/bin/visudo', '/run/current-system/sw/bin/visudo', '/tmp/visudo'):
                atomic(self.config, base_cfg | {'visudo': bad})
                with patch.object(passwordless_sudo.subprocess, 'run') as run:
                    with self.assertRaisesRegex(Failure, 'unavailable'):
                        passwordless_sudo.change('enable', self.state, self.config)
                    run.assert_not_called()

    def test_arch_requires_canonical_usr_bin_visudo(self):
        base_cfg = {'available': True, 'user': 'tester', 'passwordRequired': True}
        with patch.dict(os.environ, {'CYBEXOS_RELEASE_FILE': str(self.arch_release)}), \
             patch.object(os, 'geteuid', return_value=0):
            atomic(self.config, base_cfg | {'visudo': '/usr/bin/visudo'})
            with patch.object(
                passwordless_sudo.subprocess,
                'run',
                return_value=subprocess.CompletedProcess([], 0, ''),
            ) as run:
                result = passwordless_sudo.change('enable', self.state, self.config)
            self.assertTrue(result['enabled'])
            self.assertEqual(run.call_args.args[0][0], '/usr/bin/visudo')

            for bad in (
                '/nix/store/0000-sudo/bin/visudo',
                '/tmp/visudo',
                '/usr/bin/true',
                '/usr/bin/../tmp/visudo',
                'visudo',
            ):
                atomic(self.config, base_cfg | {'visudo': bad})
                with patch.object(passwordless_sudo.subprocess, 'run') as run:
                    with self.assertRaisesRegex(Failure, 'unavailable'):
                        passwordless_sudo.change('enable', self.state, self.config)
                    run.assert_not_called()


class PasswordArchGuardTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='cybexos-pass-arch-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.arch_release = self.root / 'arch-release.json'
        self.arch_release.write_text(json.dumps({'version': '2.0.0', 'base': 'arch'}))
        self.nix_release = self.root / 'nix-release.json'
        self.nix_release.write_text(json.dumps({'version': '1.0.80', 'base': 'nixos'}))
        self.pending = self.root / 'pending.json'
        libcrypt = os.environ.get('CYBEXOS_LIBCRYPT') or ctypes.util.find_library('crypt')
        self.env = patch.dict(os.environ, {'CYBEXOS_LIBCRYPT': libcrypt})
        self.env.start()
        self.addCleanup(self.env.stop)
        self.shadow = password.crypt_hash('old-password', '$6$archtest$')
        self.calls = []
        self.metadata = {'username': 'tester', 'sharedPassword': True, 'encrypted': False}

        def fake_cmd(*args, **kwargs):
            self.calls.append((args, kwargs))
            if args[:2] == ('getent', 'shadow'):
                return f'tester:{self.shadow}:1:0:99999:7:::\n'.encode()
            return b''

        for p in (
            patch.object(password, 'command', side_effect=fake_cmd),
            patch.object(password.pwd, 'getpwnam', return_value=SimpleNamespace(pw_uid=1000)),
            patch.object(password, 'TRANSACTION', self.root / 'tx.json'),
            patch.object(password, 'PENDING', self.pending),
        ):
            p.start()
            self.addCleanup(p.stop)

    def test_arch_refuses_password_change_while_awaiting_boot(self):
        atomic(self.pending, {'state': 'awaiting-boot', 'id': 'a' * 32})
        with patch.dict(os.environ, {'CYBEXOS_RELEASE_FILE': str(self.arch_release)}):
            with self.assertRaisesRegex(Failure, 'Restart your computer first'):
                password.change('tester', 'old-password', 'new-password', metadata=self.metadata)
        self.assertEqual(self.calls, [])

    def test_arch_allows_password_change_when_idle_and_uses_usr_bin_passwd(self):
        # Any existing pending.json on Arch fails closed; idle means the file is absent.
        atomic(self.pending, {'state': 'done'})
        with patch.dict(os.environ, {'CYBEXOS_RELEASE_FILE': str(self.arch_release)}):
            with self.assertRaises(Failure):
                password.change(
                    'tester', 'old-password', 'new-password', metadata=self.metadata
                )
        self.pending.unlink()
        with patch.dict(os.environ, {'CYBEXOS_RELEASE_FILE': str(self.arch_release)}):
            result = password.change(
                'tester', 'old-password', 'new-password', metadata=self.metadata
            )
        self.assertTrue(result['success'])
        runuser_call = next(args for args, _ in self.calls if args[0] == 'runuser')
        self.assertIn('/usr/bin/passwd', runuser_call)

    def test_nixos_ignores_arch_pending_guard_and_uses_wrapper_passwd(self):
        atomic(self.pending, {'state': 'awaiting-boot', 'id': 'a' * 32})
        with patch.dict(os.environ, {'CYBEXOS_RELEASE_FILE': str(self.nix_release)}):
            result = password.change(
                'tester', 'old-password', 'new-password', metadata=self.metadata
            )
        self.assertTrue(result['success'])
        runuser_call = next(args for args, _ in self.calls if args[0] == 'runuser')
        self.assertIn('/run/wrappers/bin/passwd', runuser_call)


class BackendContractTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='cybexos-backend-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

    def test_get_backend_nixos_and_arch(self):
        backend = get_backend('nixos')
        self.assertIsInstance(backend, OSBackend)
        self.assertIsInstance(backend, NixosBackend)
        self.assertEqual(backend.name, 'nixos')
        caps = backend.capabilities()
        self.assertEqual(caps['configModel'], 'nixos')
        self.assertTrue(caps['separateUpdateSources'])
        self.assertTrue(caps['supportsPrebuiltHold'])

        arch_backend = get_backend('arch')
        self.assertIsInstance(arch_backend, OSBackend)
        self.assertIsInstance(arch_backend, ArchBackend)
        self.assertEqual(arch_backend.name, 'arch')
        arch_caps = arch_backend.capabilities()
        self.assertEqual(arch_caps['configModel'], 'arch')
        self.assertTrue(arch_caps['immediateRegion'])
        self.assertTrue(arch_caps['supportsRepoRebuildHold'])
        self.assertFalse(arch_caps['separateUpdateSources'])

        with self.assertRaisesRegex(Failure, 'Unsupported Cybex OS base'):
            get_backend('freebsd')

        with patch.dict(sys.modules, {'cybexos.backends.arch': None}):
            with self.assertRaisesRegex(Failure, 'Arch Linux lifecycle backend is not installed'):
                get_backend('arch')

    def test_nixos_backend_delegates_contract_methods(self):
        state = self.root / 'state'
        working = self.root / 'nixos'
        (state / 'transactions').mkdir(parents=True)
        working.mkdir()
        tx_id = 'a' * 32
        tx_dir = state / 'transactions' / tx_id
        tx_dir.mkdir()
        atomic(
            tx_dir / 'deployment.json',
            {'id': tx_id, 'system': '/nix/store/' + 'b' * 32 + '-sys'},
        )
        atomic(tx_dir / 'good.json', {'at': 100})
        (tx_dir / 'build.log').write_text('hello build\n')

        fake_engine = MagicMock()
        fake_engine.state = state
        fake_engine.working = working
        fake_engine.release = self.root / 'release.json'
        fake_engine.policy = self.root / 'update.json'
        fake_engine.software = self.root / 'software.json'
        fake_engine.check.return_value = {'cybexos': {'state': 'current'}}
        fake_engine.stage.return_value = {'id': tx_id}
        fake_engine.apply.return_value = {'state': 'done'}
        fake_engine.confirm.return_value = {'state': 'done'}
        fake_engine.rollback.return_value = {'state': 'rolled-back'}
        fake_engine.discard.return_value = {'state': 'idle'}
        fake_engine.recover.return_value = {'state': 'idle'}

        backend = NixosBackend(engine=fake_engine)
        self.assertEqual(backend.check_updates(cached=True), {'cybexos': {'state': 'current'}})
        fake_engine.check.assert_called_once()

        self.assertEqual(backend.stage_update('both', request_id='1' * 32), {'id': tx_id})
        self.assertEqual(backend.apply_update(tx_id, 'f' * 64), {'state': 'done'})
        self.assertEqual(backend.confirm_update(), {'state': 'done'})
        self.assertEqual(backend.rollback_update(tx_id), {'state': 'rolled-back'})
        self.assertEqual(backend.discard_update(tx_id), {'state': 'idle'})
        self.assertEqual(backend.recover(), {'state': 'idle'})
        self.assertEqual(backend.software_stage({'packages': []}), {'id': tx_id})
        self.assertEqual(backend.maintenance_policy({'policy': {}}), {'id': tx_id})
        self.assertEqual(backend.region_apply({'changes': []}), {'id': tx_id})

        history = backend.update_history()
        self.assertEqual(len(history), 1)
        self.assertTrue(history[0]['good'])
        self.assertIn('hello build', backend.update_log(tx_id))

        with patch('cybexos.software.catalogue', return_value={'apps': []}) as cat, \
             patch('cybexos.software.search', return_value={'results': []}) as srch, \
             patch('cybexos.software.check', return_value={'packages': {}}) as chk, \
             patch('cybexos.software.inventory', return_value={'packages': []}) as inv, \
             patch('cybexos.maintenance.public_status', return_value={'state': 'idle'}) as mst, \
             patch('cybexos.boot.trial') as b_trial, \
             patch('cybexos.boot.confirm_start', return_value=True) as b_confirm:
            self.assertEqual(backend.software_catalogue(), {'apps': []})
            self.assertEqual(backend.software_search('git'), {'results': []})
            self.assertEqual(backend.software_check(['git']), {'packages': {}})
            self.assertEqual(backend.software_installed(), {'packages': []})
            self.assertEqual(backend.maintenance_status(), {'state': 'idle'})
            cat.assert_called_once()
            srch.assert_called_once()
            chk.assert_called_once()
            inv.assert_called_once()
            mst.assert_called_once()

            sys_a = '/nix/store/' + 'a' * 32 + '-sys'
            sys_b = '/nix/store/' + 'b' * 32 + '-sys'
            backend.boot_arm_trial(sys_a, sys_b)
            self.assertTrue(backend.boot_confirm())
            backend.boot_restore(sys_b)
            self.assertEqual(b_trial.call_count, 2)
            b_confirm.assert_called_once()

        parsed = backend.boot_entries("menuentry 'Cybex OS' {\n  linux /vmlinuz\n}\n")
        self.assertEqual(len(parsed['children']), 1)

        with patch('cybexos.desktop_check.verify_compositor') as verify_mock:
            backend.desktop_check('/nix/store/' + 'a' * 32 + '-sys', self.root)
            verify_mock.assert_called_once()

        with patch('cybexos.automatic.confirm', return_value={'skipped': 'idle'}) as auto_c:
            self.assertEqual(backend.automatic_tick('confirm'), {'skipped': 'idle'})
            auto_c.assert_called_once()


class ArchNeutralModuleTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='cybexos-arch-mods-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.arch_release = self.root / 'arch-release.json'
        self.arch_release.write_text(json.dumps({'version': '2.0.0', 'base': 'arch'}))

    def test_desktop_check_sandboxes_arch_rootfs(self):
        candidate = self.root / 'candidate-root'
        (candidate / 'usr/bin').mkdir(parents=True)
        (candidate / 'usr/lib').mkdir(parents=True)
        (candidate / 'etc/cybexos').mkdir(parents=True)
        (candidate / 'lib').mkdir()
        (candidate / 'usr/bin/Hyprland').touch()
        (candidate / 'usr/bin/bash').touch()
        with patch('cybexos.desktop_check.shutil.which', return_value='/usr/bin/bwrap'):
            cmd = desktop_check.compositor_command(candidate, '/tmp/check.lua', base='arch')
        binds = [cmd[i + 1:i + 3] for i, v in enumerate(cmd) if v == '--ro-bind']
        self.assertIn([str(candidate / 'usr'), '/usr'], binds)
        self.assertIn([str(candidate / 'etc'), '/etc'], binds)
        self.assertIn([str(candidate / 'lib'), '/lib'], binds)
        self.assertNotIn(['/nix/store', '/nix/store'], binds)

        with self.assertRaisesRegex(Failure, 'candidate Arch root'):
            desktop_check.compositor_command(self.root / 'missing', '/tmp/check.lua', base='arch')

    def test_review_accepts_arch_packages_and_component(self):
        before = json.dumps({'schema': 1, 'packages': [
            {'name': 'firefox', 'version': '143.0-1'},
            {'name': 'bash', 'version': '5.2-1'},
        ]})
        after = json.dumps({'schema': 1, 'packages': [
            {'name': 'firefox', 'version': '144.0-1'},
            {'name': 'bash', 'version': '5.2-1'},
            {'name': 'ripgrep', 'version': '14.1.1-1'},
        ]})
        changes = review.compare(before, after, base='arch')
        self.assertEqual(
            {row['name']: (row['kind'], row['before'], row['after']) for row in changes},
            {'firefox': ('updated', '143.0-1', '144.0-1'), 'ripgrep': ('added', None, '14.1.1-1')},
        )
        self.assertIn('arch', review.COMPONENTS)
        comps = review.components(json.dumps({'schema': 1, 'components': {'arch': '2026.12.19'}}))
        self.assertEqual(comps, {'arch': '2026.12.19'})
        # NixOS strict mode still rejects non-/nix/store paths.
        with self.assertRaises(Failure):
            review.compare(before, after, base='nixos')

    def test_automatic_supports_arch_cadence_target_identity_and_hold(self):
        self.assertEqual(automatic.default_cadence('arch'), 7 * 24 * 3600)
        self.assertEqual(automatic.default_cadence('nixos'), 6 * 3600)
        state = self.root / 'auto-state'
        state.mkdir()
        engine = SimpleNamespace(state=state, working=self.root)
        submitted = []

        def enqueue(st, action, values):
            submitted.append((action, values))
            return {'accepted': True, 'requestId': 'c' * 32}

        with patch.dict(os.environ, {'CYBEXOS_RELEASE_FILE': str(self.arch_release)}):
            held = automatic.prepare(
                engine, enqueue, lambda: {'state': 'idle'}, lambda _w: 'cfg',
                discover=lambda: {'hold': {'active': True, 'reason': 'repo rebuild'},
                                  'arch': {'state': 'available', 'available': 'snap-1'}},
                is_metered=lambda: False, now=lambda: 1000.0,
            )
            self.assertEqual(held, {'skipped': 'held'})
            self.assertEqual(submitted, [])

            first = automatic.prepare(
                engine, enqueue, lambda: {'state': 'idle'}, lambda _w: 'cfg',
                discover=lambda: {'arch': {'state': 'available', 'available': 'snap-1'},
                                  'targetIdentity': 'arch-snap-1', 'scope': 'both'},
                is_metered=lambda: False, now=lambda: 1000.0,
            )
            self.assertEqual(first['scope'], 'both')
            self.assertEqual(len(submitted), 1)

            # Within weekly cadence, Arch skips preparation.
            within_week = automatic.prepare(
                engine, enqueue, lambda: {'state': 'idle'}, lambda _w: 'cfg',
                discover=lambda: {'arch': {'state': 'available', 'available': 'snap-2'},
                                  'targetIdentity': 'arch-snap-2', 'scope': 'both'},
                is_metered=lambda: False, now=lambda: 1000.0 + 2 * 24 * 3600,
            )
            self.assertEqual(within_week, {'skipped': 'cadence'})

    def test_hardware_report_on_arch_reads_machine_json_without_flake_lock(self):
        sysroot = self.root / 'sys'
        dmi = sysroot / 'class/dmi/id'
        dmi.mkdir(parents=True)
        (dmi / 'sys_vendor').write_text('Framework')
        (dmi / 'product_name').write_text('Laptop 13 (AMD Ryzen 7040Series)')
        (sysroot / 'firmware/efi').mkdir(parents=True)
        cpu = self.root / 'cpuinfo'
        cpu.write_text('vendor_id : AuthenticAMD\nmodel name : AMD Ryzen\n')
        etc = self.root / 'etc'
        etc.mkdir()
        (etc / 'release.json').write_text(json.dumps({'version': '2.0.0', 'base': 'arch'}))
        (etc / 'machine.json').write_text(json.dumps({'schema': 1, 'hardware': {'profile': None}}))

        result = hardware.report(
            sysroot, cpu, etc=etc, machine_lock=self.root / 'nonexistent-flake.lock',
            catalogue={}, kernel_log='', kernel='7.3',
        )
        self.assertEqual(result['release']['base'], 'arch')
        self.assertEqual(result['nixpkgs'], {})
        self.assertEqual(result['configuration']['state'], 'available')
        self.assertIn('/etc/cybexos/machine.json', result['configuration']['guidance'])
        self.assertNotIn('NixOS', result['configuration']['guidance'])

    def test_status_json_includes_base_and_capabilities_and_routes_arch(self):
        fake_backend = MagicMock()
        fake_backend.update_status.return_value = {'state': 'idle', 'phase': ''}
        fake_backend.maintenance_status.return_value = {
            'state': 'idle', 'space': {'available': 1024, 'total': 2048, 'low': False},
        }
        with patch.dict(os.environ, {'CYBEXOS_RELEASE_FILE': str(self.arch_release)}), \
             patch.object(cli, 'LIVE_MARKER', self.root / 'no-live'), \
             patch.object(backends, 'get_backend', return_value=fake_backend) as getter, \
             patch.object(cli_flows, 'read_region_state',
                          return_value={'timezone': 'UTC', 'locale': 'en_US.UTF-8'}):
            data = cli_flows.collect_status()
        self.assertEqual(data['base'], 'arch')
        self.assertEqual(data['capabilities']['configModel'], 'arch')
        self.assertTrue(data['capabilities']['immediateRegion'])
        self.assertTrue(getter.called)

    def test_cli_routes_arch_subcommands_and_resolves_arch_helpers(self):
        fake_backend = MagicMock()
        fake_backend.check_updates.return_value = {'arch': {'state': 'current'}}
        fake_backend.software_catalogue.return_value = {'apps': []}
        fake_backend.maintenance_status.return_value = {'state': 'idle'}
        fake_backend.recover.return_value = {'state': 'idle'}
        with patch.dict(os.environ, {'CYBEXOS_RELEASE_FILE': str(self.arch_release)}), \
             patch.object(cli, 'LIVE_MARKER', self.root / 'no-live'), \
             patch.object(backends, 'get_backend', return_value=fake_backend):
            self.assertEqual(cli.run_check(cached=True), {'arch': {'state': 'current'}})
            fake_backend.check_updates.assert_called_once_with(cached=True)

            self.assertEqual(cli._pkexec(), '/usr/bin/pkexec')
            self.assertEqual(cli._request_bin(), '/usr/bin/cybexos-request')
            self.assertEqual(
                cli_flows.records_bin(),
                os.path.realpath('/usr/bin/cybexos-update-records'),
            )
            self.assertEqual(
                cli_flows.update_program('stage', 'both'),
                os.path.realpath('/usr/bin/cybexos-update-routine'),
            )
            self.assertEqual(
                cli_flows.update_program('stage', 'local'),
                '/usr/bin/cybexos-request',
            )

            fake_backend.recover.return_value = {'state': 'idle', 'journal': {'skipped': 'recovery-failed'}}
            with patch.object(os, 'geteuid', return_value=0), \
                 patch.object(sys, 'argv', ['cybexos-admin', 'recover']), \
                 patch('builtins.print') as mock_print:
                cli.admin()
            fake_backend.recover.assert_called_once_with()
            self.assertEqual(json.loads(mock_print.call_args.args[0])['state'], 'idle')

            # NixOS run_update rejects Arch-only --etc-conflict arguments cleanly without TypeError.
            nix_state = self.root / 'nix-run-update'
            rid = '9' * 32
            atomic(nix_state / 'requests' / f'{rid}.json', {'action': 'apply', 'arguments': ['a' * 32, 'b' * 64, 'keep-mine']})
            atomic(nix_state / 'request-status' / f'{rid}.json', {'state': 'queued'}, 0o644)
            fake_nix = SimpleNamespace(state=nix_state, request_context={})
            with self.assertRaisesRegex(Failure, 'only supported on Arch Linux'):
                cli.run_update(fake_nix, rid)

    def test_cybexos_health_system_mode_on_arch_does_not_require_booted_system(self):
        fake_bin = self.root / 'bin'
        fake_bin.mkdir()
        systemctl = fake_bin / 'systemctl'
        systemctl.write_text('#!/bin/sh\necho active\n')
        systemctl.chmod(0o755)
        pacman = fake_bin / 'pacman'
        pacman.write_text('#!/bin/sh\necho "hyprland 0.56.2-1"\n')
        pacman.chmod(0o755)
        declaration = self.root / 'health-services.json'
        declaration.write_text(json.dumps({'schema': 1, 'units': ['NetworkManager.service']}))
        mountinfo = self.root / 'mountinfo'
        mountinfo.write_text('30 1 0:25 /@roots/trial / rw - btrfs /dev/vda2 rw\n')
        source = (ROOT / 'lifecycle/bin/cybexos-health').read_text()
        script = self.root / 'cybexos-health'
        script.write_text(
            source.replace("'/etc/cybexos/health-services.json'", repr(str(declaration)))
            .replace('btrfs.active_root_id()', f'btrfs.active_root_id(mountinfo_path={str(mountinfo)!r})')
            .replace("'/run/booted-system'", repr(str(self.root / 'missing-booted')))
        )
        env = os.environ | {
            'PATH': f'{fake_bin}:{os.environ["PATH"]}',
            'PYTHONPATH': str(ROOT / 'lifecycle'),
            'CYBEXOS_RELEASE_FILE': str(self.arch_release),
        }
        res = subprocess.run([sys.executable, '-B', str(script), 'system'],
                             env=env, capture_output=True, text=True)
        self.assertEqual(res.returncode, 0, res.stderr)

        mountinfo.write_text('30 1 0:25 /@other / rw - btrfs /dev/vda2 rw\n')
        invalid = subprocess.run([sys.executable, '-B', str(script), 'system'],
                                 env=env, capture_output=True, text=True)
        self.assertNotEqual(invalid.returncode, 0)
        self.assertIn('not managed under @roots', invalid.stderr)

        # Also test arch_expected_runtime reading pacman + compatibility contract.
        share = self.root / 'arch-share'
        share.mkdir()
        (share / 'desktop-compatibility.json').write_text(json.dumps({'hyprland': ['0.56']}))
        probe = (
            f"import importlib.machinery, importlib.util, pathlib\n"
            f"loader = importlib.machinery.SourceFileLoader('h', {str(script)!r})\n"
            f"spec = importlib.util.spec_from_loader('h', loader)\n"
            f"mod = importlib.util.module_from_spec(spec)\n"
            f"import sys; sys.argv = ['h', 'baseline']\n"
            f"try:\n    loader.exec_module(mod)\nexcept SystemExit:\n    pass\n"
            f"print(mod.arch_expected_runtime(pathlib.Path({str(share)!r}))['hyprland'])\n"
        )
        out = subprocess.run([sys.executable, '-B', '-c', probe],
                             env=env, capture_output=True, text=True)
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertEqual(out.stdout.strip().splitlines()[-1], '0.56.2')


if __name__ == '__main__':
    unittest.main()
