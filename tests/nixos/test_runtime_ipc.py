"""Isolated runtime resolver and real minimal headless IPC regression.

No live menubar or user service is started, stopped or replaced.
"""
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[2]
QS = shutil.which('qs')


class RuntimeIpcTests(unittest.TestCase):
    def setUp(self):
        # Nix builders can have a long TMPDIR. Quickshell's IPC socket lives
        # below XDG_RUNTIME_DIR and must fit Linux's 108-byte sockaddr_un path.
        self.temporary = tempfile.TemporaryDirectory(prefix='cy-ipc.', dir='/tmp')
        self.addCleanup(self.temporary.cleanup)
        root = Path(self.temporary.name)
        vendor = root / 'vendor'; vendor.mkdir()
        self.shell = vendor / 'quickshell'; self.shell.mkdir()
        runtime = root / 'runtime'; runtime.symlink_to(vendor)
        self.alias_shell = runtime / 'quickshell'
        self.helper = self.alias_shell / 'compat/omarchy/bin/omarchy-shell'
        self.helper.parent.mkdir(parents=True)
        shutil.copy2(ROOT / 'desktop/quickshell/compat/omarchy/bin/omarchy-shell', self.helper)
        (self.shell / 'shell.qml').write_text('''import Quickshell
import Quickshell.Io
ShellRoot {
    IpcHandler {
        target: "shell"
        function ping(): string { return "pong" }
        function rescanPlugins(): string { return "rescanned" }
        // Blocks the shell for 3 s, as opening a full-screen view can in a
        // software-rendered VM.
        function slow(): string { const end = Date.now() + 3000; while (Date.now() < end) {} return "slow" }
    }
}
''')
        (self.shell / 'scripts').mkdir()
        shutil.copy2(ROOT / 'desktop/quickshell/scripts/shell-recovery.py', self.shell / 'scripts/shell-recovery.py')
        self.command = root / 'cybexos-runtime'
        source = (ROOT / 'assets/scripts/cybexos-runtime').read_text()
        self.assertEqual(source.count('runtime_root=/etc/cybexos/runtime'), 1)
        self.command.write_text(source.replace('runtime_root=/etc/cybexos/runtime', 'runtime_root=' + shlex.quote(str(runtime))))
        self.command.chmod(0o755)
        xdg = root / 'xdg'; xdg.mkdir(mode=0o700)
        self.environment = os.environ | {
            'HOME': str(root / 'home'), 'XDG_RUNTIME_DIR': str(xdg),
            'XDG_CONFIG_HOME': str(root / 'config'), 'XDG_DATA_HOME': str(root / 'data'),
            'XDG_STATE_HOME': str(root / 'state'), 'QT_QPA_PLATFORM': 'offscreen',
            'QT_QUICK_BACKEND': 'software', 'CYBEXOS_RUNTIME_TESTING': '1',
        }
        self.environment.pop('DISPLAY', None)
        self.environment.pop('WAYLAND_DISPLAY', None)

    def run_command(self, *arguments, environment=None, timeout=5):
        return subprocess.run(list(map(str, arguments)), env=self.environment | (environment or {}),
                              capture_output=True, text=True, timeout=timeout)

    def start_fixture(self, log, environment=None):
        process = subprocess.Popen([str(self.command), 'exec', 'quickshell'],
                                   env=self.environment | (environment or {}), stdout=log, stderr=subprocess.STDOUT)
        self.addCleanup(self.stop_fixture, process)
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            result = self.run_command(self.command, 'ipc', 'shell', 'ping', environment=environment)
            if result.returncode == 0 and result.stdout.strip() == 'pong':
                return process
            if process.poll() is not None:
                log.seek(0)
                self.fail('Headless fixture exited: ' + log.read())
            time.sleep(.1)
        log.seek(0)
        self.fail('Headless fixture IPC unavailable: ' + log.read())

    @staticmethod
    def stop_fixture(process):
        # Terminate only this test's own minimal fixture process.
        if process.poll() is None:
            process.terminate()
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait(timeout=5)

    def test_immutable_runtime_alias_resolves_to_one_canonical_identity(self):
        result = self.run_command(self.command, 'path', 'quickshell')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), str(self.shell))

    @unittest.skipUnless(QS, 'Quickshell required for the real headless IPC regression')
    def test_service_launcher_runtime_ipc_and_omarchy_plugin_reload_share_identity(self):
        with tempfile.TemporaryFile(mode='w+') as log:
            self.start_fixture(log)
            # Even through the installed alias, the helper must reach this shell.
            helper = self.run_command(self.helper, 'shell', 'ping')
            self.assertEqual(helper.returncode, 0, helper.stderr)
            self.assertEqual(helper.stdout.strip(), 'pong')
            reload = self.run_command(self.command, 'plugin', 'reload')
            self.assertEqual(reload.returncode, 0, reload.stderr)
            self.assertEqual(reload.stdout.strip(), 'rescanned')

    def test_ipc_timeout_arguments(self):
        # Record the exact deadline at the process boundary. Waiting for six
        # more busy shells to time out could not distinguish 1s from 2s.
        directory = Path(self.temporary.name)
        timeout = directory / 'timeout'
        timeout.write_text('#!/bin/sh\nprintf "%s\\n" "$@"\n')
        timeout.chmod(0o755)
        for value, seconds in [('0', 2), ('121', 2), ('5s', 2), ('05', 2), ('-3', 2),
                               ('', 2), ('1', 1), ('120', 120), ('10', 10)]:
            with self.subTest(value=value):
                result = self.run_command(self.command, 'ipc', 'shell', 'slow', environment={
                    'PATH': f"{directory}:{os.environ['PATH']}", 'CYBEXOS_IPC_TIMEOUT': value})
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout.splitlines()[:2], ['--kill-after=1s', f'{seconds}s'])

    @unittest.skipUnless(QS, 'Quickshell required for the real headless IPC regression')
    def test_ipc_limit_is_two_seconds_unless_a_check_lengthens_it(self):
        with tempfile.TemporaryFile(mode='w+') as log:
            self.start_fixture(log)
            started = time.monotonic()
            result = self.run_command(self.command, 'ipc', 'shell', 'slow', timeout=10)
            self.assertEqual(result.returncode, 124, result)
            self.assertLess(time.monotonic() - started, 4)
            # Queue behind the still busy shell, just as a real caller does.
            result = self.run_command(self.command, 'ipc', 'shell', 'slow',
                                      environment={'CYBEXOS_IPC_TIMEOUT': '10'}, timeout=15)
            self.assertEqual((result.returncode, result.stdout.strip()), (0, 'slow'), result)

    def _run_shell_startup_stub(self, *, process_dirs, session_dirs):
        """Run `cybexos-runtime exec quickshell` with stubbed systemd/D-Bus/qs."""
        root = Path(self.temporary.name) / 'scrub'
        if root.exists():
            shutil.rmtree(root)
        bin_dir = root / 'bin'
        bin_dir.mkdir(parents=True)
        calls = root / 'calls.log'
        captured_dirs = root / 'shell-xdg-data-dirs.txt'
        # Remove shell-recovery.py so exec_runtime runs `qs` directly.
        recovery = self.shell / 'scripts/shell-recovery.py'
        if recovery.exists():
            recovery.unlink()
        systemctl = bin_dir / 'systemctl'
        systemctl.write_text(f'''#!/usr/bin/env bash
printf 'systemctl %s\\n' "$*" >> {shlex.quote(str(calls))}
if [[ $1 == --user && $2 == show-environment ]]; then
  printf 'DISPLAY=:0\\nXDG_DATA_DIRS=%s\\n' {shlex.quote(session_dirs)}
  exit 0
fi
if [[ $1 == --user && $2 == show ]]; then
  printf 'not-found\\n'
  exit 0
fi
if [[ $1 == --user && $2 == is-active ]]; then
  exit 3
fi
exit 0
''')
        systemctl.chmod(0o755)
        dbus_update = bin_dir / 'dbus-update-activation-environment'
        dbus_update.write_text(f'''#!/usr/bin/env bash
printf 'dbus-update %s\\n' "$*" >> {shlex.quote(str(calls))}
''')
        dbus_update.chmod(0o755)
        qs_stub = bin_dir / 'qs'
        qs_stub.write_text(f'''#!/usr/bin/env bash
printf '%s' "${{XDG_DATA_DIRS:-}}" > {shlex.quote(str(captured_dirs))}
''')
        qs_stub.chmod(0o755)
        env = self.environment | {
            'PATH': str(bin_dir) + ':' + os.environ.get('PATH', '/usr/bin:/bin'),
            'XDG_DATA_DIRS': process_dirs,
            'CYBEXOS_RUNTIME_TESTING': '0',
        }
        result = subprocess.run([str(self.command), 'exec', 'quickshell'], env=env,
                                capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stderr)
        log = calls.read_text().splitlines() if calls.exists() else []
        return captured_dirs.read_text(), log

    def test_shell_startup_scrubs_stale_unindexed_gnome_data_dirs_from_live_session(self):
        stale_goa = '/nix/store/p47gb5gx7zma9q41iabhdr6xq9v5mdlx-gnome-online-accounts-3.58.1/share'
        stale_eds = '/nix/store/2p0ixzs62nnmlxs2ycp44lwnl5chzz5n-evolution-data-server-3.62.1/share'
        kept_icons = '/nix/store/7p1mqi8qw9syn29s2d29svjv4sflfm7i-gnome-online-accounts-icons/share'
        kept_eds_icons = '/nix/store/983byyss2j1hkygwb77989s5w4wrcivy-evolution-data-server-icons/share'
        kept_schemas = '/nix/store/2p0ixzs62nnmlxs2ycp44lwnl5chzz5n-evolution-data-server-3.62.1/share/gsettings-schemas/evolution-data-server-3.62.1'
        kept_sw = '/run/current-system/sw/share'
        session_dirs = ':'.join([stale_goa, stale_eds, kept_schemas, kept_sw])
        process_dirs = ':'.join([kept_icons, kept_eds_icons, session_dirs])
        expected_session = ':'.join([kept_schemas, kept_sw])
        expected_process = ':'.join([kept_icons, kept_eds_icons, kept_schemas, kept_sw])

        got_dirs, log = self._run_shell_startup_stub(process_dirs=process_dirs, session_dirs=session_dirs)
        self.assertEqual(got_dirs, expected_process)
        self.assertIn(f'systemctl --user set-environment XDG_DATA_DIRS={expected_session}', log)
        self.assertIn(f'dbus-update --systemd XDG_DATA_DIRS={expected_session}', log)
        self.assertIn('systemctl --user try-restart --no-block xdg-desktop-portal.service xdg-desktop-portal-gtk.service', log)

    def test_shell_startup_leaves_clean_session_data_dirs_untouched(self):
        clean_dirs = ':'.join([
            '/nix/store/7p1mqi8qw9syn29s2d29svjv4sflfm7i-gnome-online-accounts-icons/share',
            '/nix/store/983byyss2j1hkygwb77989s5w4wrcivy-evolution-data-server-icons/share',
            '/nix/store/2p0ixzs62nnmlxs2ycp44lwnl5chzz5n-evolution-data-server-3.62.1/share/gsettings-schemas/evolution-data-server-3.62.1',
            '/run/current-system/sw/share',
        ])
        got_dirs, log = self._run_shell_startup_stub(process_dirs=clean_dirs, session_dirs=clean_dirs)
        self.assertEqual(got_dirs, clean_dirs)
        self.assertFalse(any('set-environment' in line or 'dbus-update' in line or 'try-restart' in line for line in log), log)

    def test_idle_timeouts_come_from_the_settings_file_the_shell_writes(self):
        # The shell writes ~/.config/cybexos/shell.json even when
        # XDG_CONFIG_HOME names another folder, as it does here.
        root = Path(self.temporary.name)
        (root / 'vendor/hypr').mkdir()
        (root / 'vendor/hypr/hypridle.conf').write_text('vendor\n')
        (self.shell / 'scripts/hypridle-config.py').write_text(
            'import sys\nprint("rendered from " + sys.argv[1])\n')
        bin_dir = root / 'bin'; bin_dir.mkdir()
        for name, body in (('hypridle', 'cat "$2"'), ('cybexos-session-action', 'true')):
            (bin_dir / name).write_text('#!/bin/sh\n' + body + '\n')
            (bin_dir / name).chmod(0o755)
        result = self.run_command(self.command, 'exec', 'hypridle',
                                  environment={'PATH': f"{bin_dir}:{os.environ['PATH']}"})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(),
                         'rendered from ' + str(root / 'home/.config/cybexos/shell.json'))

    def _run_software_gl_probe(self, *, drm_root, extra_env=None):
        """Run `cybexos-runtime exec quickshell` with a stub `qs` that prints CYBEXOS_SOFTWARE_GL."""
        root = Path(self.temporary.name) / 'swgl'
        if root.exists():
            shutil.rmtree(root)
        bin_dir = root / 'bin'
        bin_dir.mkdir(parents=True)
        recovery = self.shell / 'scripts/shell-recovery.py'
        if recovery.exists():
            recovery.unlink()
        qs_stub = bin_dir / 'qs'
        qs_stub.write_text('#!/usr/bin/env bash\nprintf "%s" "${CYBEXOS_SOFTWARE_GL-<unset>}"\n')
        qs_stub.chmod(0o755)
        env = dict(self.environment)
        for key in ('QT_QUICK_BACKEND', 'CYBEXOS_SOFTWARE_GL', 'LIBGL_ALWAYS_SOFTWARE',
                    'GALLIUM_DRIVER', 'WLR_RENDERER'):
            env.pop(key, None)
        env['PATH'] = str(bin_dir) + ':' + os.environ.get('PATH', '/usr/bin:/bin')
        env['CYBEXOS_DRM_ROOT'] = str(drm_root)
        if extra_env:
            env.update(extra_env)
        result = subprocess.run([str(self.command), 'exec', 'quickshell'], env=env,
                                capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout

    def _make_drm_tree(self, name, nodes):
        """Create a mock /sys/class/drm tree with (node_name, dev_name, driver, features, nested_virtio)."""
        base = Path(self.temporary.name) / 'drm' / name
        if base.exists():
            shutil.rmtree(base)
        drm = base / 'drm'
        drm.mkdir(parents=True)
        for index, spec in enumerate(nodes):
            node_name, dev_name, driver, features, nested_virtio = spec
            dev = base / 'devices' / f'{index}-{dev_name}' / dev_name
            dev.mkdir(parents=True)
            if driver:
                drv = base / 'drivers' / driver
                drv.mkdir(parents=True, exist_ok=True)
                (dev / 'driver').symlink_to(drv)
            if features is not None:
                target = (dev / 'virtio0') if nested_virtio else dev
                target.mkdir(parents=True, exist_ok=True)
                (target / 'features').write_text(features)
            node = drm / node_name
            node.mkdir()
            (node / 'device').symlink_to(dev)
        return drm

    def test_software_gl_leaves_hardware_gpus_enabled(self):
        for driver in ('i915', 'xe', 'amdgpu', 'radeon', 'nvidia', 'nouveau', 'vmwgfx'):
            with self.subTest(driver=driver):
                drm = self._make_drm_tree(f'hw-{driver}', [('renderD128', '0000:00:02.0', driver, None, False)])
                self.assertEqual(self._run_software_gl_probe(drm_root=drm), '<unset>')

        # Dual GPU (virtual device + real GPU) still counts as hardware.
        drm = self._make_drm_tree('dual', [
            ('renderD128', 'vgem', None, None, False),
            ('renderD129', '0000:00:02.0', 'i915', None, False),
        ])
        self.assertEqual(self._run_software_gl_probe(drm_root=drm), '<unset>')

        # virtio-gpu with VIRGL (bit 0) or CONTEXT_INIT (bit 4) negotiated.
        for label, features, nested in (
            ('virtio-pci-virgl', '11000000', True),
            ('virtio-gpu-venus', '00001000', False),
        ):
            with self.subTest(label=label):
                drm = self._make_drm_tree(label, [('renderD128', '0000:00:02.0', 'virtio-pci' if nested else 'virtio_gpu', features, nested)])
                self.assertEqual(self._run_software_gl_probe(drm_root=drm), '<unset>')

        # Missing /sys/class/drm fails open (assumes hardware).
        self.assertEqual(self._run_software_gl_probe(drm_root=Path(self.temporary.name) / 'no-such-drm'), '<unset>')

    def test_software_gl_detects_vm_and_software_renderers(self):
        cases = (
            ('no-render-node-simpledrm', [('card0', 'simple-framebuffer.0', 'simple-framebuffer', None, False)]),
            ('virtio-vga-2d-pci', [('renderD128', '0000:00:02.0', 'virtio-pci', '01000000', True)]),
            ('virtio-vga-2d-direct', [('renderD128', 'virtio0', 'virtio_gpu', '01000000', False)]),
            ('virtio-vga-no-features', [('renderD128', '0000:00:02.0', 'virtio-pci', None, False)]),
            ('vgem-only', [('renderD128', 'vgem', None, None, False)]),
            ('vkms-only', [('renderD128', 'vkms', 'vkms', None, False)]),
            ('evdi-only', [('renderD128', 'evdi.0', None, None, False)]),
        )
        for label, nodes in cases:
            with self.subTest(label=label):
                drm = self._make_drm_tree(label, nodes)
                self.assertEqual(self._run_software_gl_probe(drm_root=drm), '1')

        # Explicit software env vars trigger even on a real GPU.
        hw_drm = self._make_drm_tree('hw-env', [('renderD128', '0000:73:00.0', 'amdgpu', None, False)])
        for env_override in (
            {'LIBGL_ALWAYS_SOFTWARE': '1'},
            {'GALLIUM_DRIVER': 'llvmpipe'},
            {'GALLIUM_DRIVER': 'softpipe'},
            {'QT_QUICK_BACKEND': 'software'},
            {'WLR_RENDERER': 'pixman'},
        ):
            with self.subTest(env=env_override):
                self.assertEqual(self._run_software_gl_probe(drm_root=hw_drm, extra_env=env_override), '1')

        # CYBEXOS_SOFTWARE_GL=0 overrides both DRM absence and software env vars.
        empty_drm = self._make_drm_tree('override', [])
        self.assertEqual(
            self._run_software_gl_probe(
                drm_root=empty_drm,
                extra_env={'CYBEXOS_SOFTWARE_GL': '0', 'LIBGL_ALWAYS_SOFTWARE': '1'},
            ),
            '0',
        )


if __name__ == '__main__':
    unittest.main()
