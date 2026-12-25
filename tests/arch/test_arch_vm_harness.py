"""Hermetic unit tests for arch/tests/vm_harness.py and arch/tests/test_transactional_vm.py.

No KVM, QEMU, or network access required.
"""
from __future__ import annotations

from http.server import BaseHTTPRequestHandler, HTTPServer, ThreadingHTTPServer
import io
import json
import os
from pathlib import Path
import socket
import ssl
import stat
import subprocess
import sys
import tarfile
import tempfile
import threading
from types import SimpleNamespace
import unittest
from unittest.mock import MagicMock, Mock, call, patch
import urllib.error
import urllib.request

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'arch/tests'))

import test_transactional_vm as tvm  # noqa: E402
import vm_harness  # noqa: E402


def database(packages):
    data = io.BytesIO()
    with tarfile.open(fileobj=data, mode='w:gz') as archive:
        for name, version in packages.items():
            text = f'%FILENAME%\n{name}-{version}-x86_64.pkg.tar.zst\n\n%NAME%\n{name}\n\n%VERSION%\n{version}\n\n'.encode()
            entry = tarfile.TarInfo(f'{name}-{version}/desc')
            entry.size = len(text)
            archive.addfile(entry, io.BytesIO(text))
    return data.getvalue()


class WorkspaceIsolationTests(unittest.TestCase):
    def test_workspace_uses_explicit_work_dir_and_overrides_xdg_and_tmp(self):
        with tempfile.TemporaryDirectory(prefix='cybexos-ws-parent-') as parent:
            parent_path = Path(parent)
            polluted = {
                'PATH': '/usr/bin:/bin',
                'TMPDIR': '/tmp',
                'XDG_RUNTIME_DIR': '/run/user/1000',
            }
            with vm_harness.VMWorkspace(parent_path, env=polluted) as ws:
                root = ws.root
                self.assertEqual(root.parent, parent_path.resolve())
                self.assertTrue(ws.tmp_dir.is_dir())
                self.assertTrue(ws.xdg_runtime_dir.is_dir())
                self.assertEqual(stat.S_IMODE(ws.xdg_runtime_dir.stat().st_mode), 0o700)
                env = ws.child_env(polluted)
                self.assertEqual(env['TMPDIR'], str(ws.tmp_dir))
                self.assertEqual(env['TEMP'], str(ws.tmp_dir))
                self.assertEqual(env['TMP'], str(ws.tmp_dir))
                self.assertEqual(env['XDG_RUNTIME_DIR'], str(ws.xdg_runtime_dir))
                self.assertNotIn('/run/user/', env['XDG_RUNTIME_DIR'])
            self.assertFalse(root.exists(), 'workspace was not removed on exit')

    def test_workspace_uses_agent_resource_workspace_env(self):
        with tempfile.TemporaryDirectory(prefix='cybexos-lease-ws-') as lease_dir:
            lease_path = Path(lease_dir)
            resolved = vm_harness.resolve_work_dir(
                None, env={'AGENT_RESOURCE_WORKSPACE': str(lease_path)},
            )
            self.assertEqual(resolved, lease_path.resolve())
            with vm_harness.VMWorkspace(
                None, env={'AGENT_RESOURCE_WORKSPACE': str(lease_path)},
            ) as ws:
                self.assertEqual(ws.root.parent, lease_path.resolve())
                self.assertEqual(ws.qmp_socket.parent, ws.root)

    def test_workspace_cleans_up_on_exception(self):
        with tempfile.TemporaryDirectory(prefix='cybexos-err-ws-') as parent:
            captured_root: Path | None = None
            with self.assertRaises(RuntimeError):
                with vm_harness.VMWorkspace(parent) as ws:
                    captured_root = ws.root
                    (ws.disks_dir / 'dummy.qcow2').write_bytes(b'qcow2')
                    raise RuntimeError('simulated failure')
            self.assertIsNotNone(captured_root)
            assert captured_root is not None
            self.assertFalse(captured_root.exists(), 'workspace leaked after exception')

    def test_ovmf_discovery_and_private_vars_copy(self):
        with tempfile.TemporaryDirectory(prefix='cybexos-ovmf-') as tmp:
            base = Path(tmp)
            fw = base / 'ovmf'
            fw.mkdir()
            (fw / 'OVMF_CODE.fd').write_bytes(b'CODE')
            (fw / 'OVMF_VARS.fd').write_bytes(b'VARS-ORIG')
            code, vars_tpl = vm_harness.find_ovmf(env={'CYBEXOS_OVMF': str(fw)}, search_dirs=())
            self.assertEqual(code, fw / 'OVMF_CODE.fd')
            self.assertEqual(vars_tpl, fw / 'OVMF_VARS.fd')

            with vm_harness.VMWorkspace(base / 'work') as ws:
                private_vars = ws.prepare_ovmf_vars(vars_tpl)
                self.assertEqual(private_vars.parent, ws.root)
                self.assertEqual(private_vars.read_bytes(), b'VARS-ORIG')
                private_vars.write_bytes(b'VARS-MUTATED')
                self.assertEqual(vars_tpl.read_bytes(), b'VARS-ORIG')

        with self.assertRaises(vm_harness.HarnessError):
            vm_harness.find_ovmf(env={}, search_dirs=(Path('/nonexistent/cybexos-ovmf'),))


class QemuCommandBuilderTests(unittest.TestCase):
    def _config(self, base: Path, **overrides) -> vm_harness.VMConfig:
        defaults = {
            'disk': base / 'system.qcow2',
            'ovmf_code': base / 'OVMF_CODE.fd',
            'ovmf_vars': base / 'ovmf-vars.fd',
            'qmp_socket': base / 'q.sock',
        }
        defaults.update(overrides)
        return vm_harness.VMConfig(**defaults)

    def test_kvm_and_tcg_commands_with_iso_and_shared_dir(self):
        base = Path('/workspace/arch-run')
        cmd_kvm = vm_harness.build_qemu_command(
            self._config(base, use_kvm=True, iso=base / 'live.iso', shared_dir=base / 'share'),
        )
        self.assertEqual(cmd_kvm[0], 'qemu-system-x86_64')
        self.assertIn('kvm', cmd_kvm)
        self.assertIn('host', cmd_kvm)
        self.assertIn('-cdrom', cmd_kvm)
        self.assertIn(str(base / 'live.iso'), cmd_kvm)
        self.assertIn('-fsdev', cmd_kvm)
        self.assertIn(f'unix:{base / "q.sock"},server=on,wait=off', cmd_kvm)

        cmd_tcg = vm_harness.build_qemu_command(self._config(base, use_kvm=False))
        self.assertIn('tcg,thread=multi', cmd_tcg)
        self.assertIn('max', cmd_tcg)
        self.assertNotIn('-cdrom', cmd_tcg)

    def test_require_kvm_fails_closed_without_kvm(self):
        with self.assertRaises(vm_harness.HarnessError):
            vm_harness.build_qemu_command(
                self._config(Path('/workspace/run'), use_kvm=False, require_kvm=True),
            )


class FakeQMPServer:
    """In-process AF_UNIX QMP responder for hermetic client testing."""

    def __init__(self, socket_path: Path) -> None:
        self.socket_path = socket_path
        self.received: list[dict] = []
        self._server: socket.socket | None = None
        self._thread: threading.Thread | None = None

    def __enter__(self) -> FakeQMPServer:
        self._server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        raw = str(self.socket_path)
        if len(raw.encode('utf-8')) <= vm_harness.UNIX_PATH_SAFE_LIMIT:
            self._server.bind(raw)
        else:
            dir_fd = os.open(self.socket_path.parent, os.O_RDONLY | os.O_DIRECTORY)
            try:
                self._server.bind(f'/proc/self/fd/{dir_fd}/{self.socket_path.name}')
            finally:
                os.close(dir_fd)
        self._server.listen(4)
        self._server.settimeout(5.0)
        self._thread = threading.Thread(target=self._serve, daemon=True)
        self._thread.start()
        return self

    def _serve(self) -> None:
        assert self._server is not None
        while True:
            try:
                conn, _ = self._server.accept()
            except OSError:
                return
            with conn:
                stream = conn.makefile('rwb', buffering=0)
                stream.write(b'{"QMP": {"version": {"qemu": {"major": 9}}}}\n')
                while True:
                    line = stream.readline()
                    if not line:
                        break
                    req = json.loads(line)
                    self.received.append(req)
                    cmd = req.get('execute')
                    if cmd == 'qmp_capabilities':
                        stream.write(b'{"return": {}}\n')
                    elif cmd == 'fail-me':
                        stream.write(b'{"error": {"class": "GenericError", "desc": "boom"}}\n')
                    elif cmd == 'screendump':
                        # Emit an async event before the return payload to verify event skipping.
                        stream.write(b'{"event": "RTC_CHANGE", "data": {}}\n')
                        shot_path = Path(req['arguments']['filename'])
                        shot_path.write_bytes(b'P6\n1 1\n255\n\x00\x00\x00')
                        stream.write(b'{"return": {}}\n')
                    elif cmd == 'quit':
                        stream.write(b'{"return": {}}\n')
                        return
                    else:
                        stream.write(b'{"return": {}}\n')

    def __exit__(self, *_exc: object) -> None:
        if self._server is not None:
            self._server.close()
        if self._thread is not None:
            self._thread.join(timeout=2.0)


class QMPAndSerialTests(unittest.TestCase):
    def test_graphical_login_uses_sddm_only_for_plain_and_always_requires_desktop(self):
        for encrypted in (True, False):
            with self.subTest(encrypted=encrypted):
                vm = MagicMock()
                vm_harness.ArchVM.login_desktop(vm, encrypted=encrypted, password='qa-password')
                self.assertIn('cybexos-health desktop-required', vm.run_stdout.call_args.args[0])
                if encrypted:
                    vm.qmp.assert_not_called()
                else:
                    self.assertIn('sddm-greeter', vm.run_stdout.call_args_list[0].args[0])
                    client = vm.qmp.return_value.__enter__.return_value
                    client.type_text.assert_called_once_with('qa-password', delay=0.1)
                    client.send_key.assert_called_once_with('ret')

    def test_qmp_client_handshake_events_keys_screendump_and_power_off(self):
        with tempfile.TemporaryDirectory(prefix='cybexos-qmp-') as tmp:
            sock_path = Path(tmp) / 'q.sock'
            with FakeQMPServer(sock_path) as server, vm_harness.QMPClient(sock_path) as client:
                self.assertIn('QMP', client.greeting)
                client.type_text('A!-', delay=0.0)
                ppm = client.screendump(Path(tmp) / 'shot.ppm')
                self.assertTrue(ppm.is_file())
                with self.assertRaises(vm_harness.HarnessError):
                    client.execute('fail-me')
                client.system_reset()
                client.inject_nmi()
                client.force_power_off()

            cmds = [item['execute'] for item in server.received]
            self.assertEqual(cmds[0], 'qmp_capabilities')
            self.assertIn('screendump', cmds)
            self.assertIn('system_reset', cmds)
            self.assertIn('inject-nmi', cmds)
            self.assertIn('quit', cmds)
            sendkeys = [
                item['arguments']['command-line']
                for item in server.received
                if item['execute'] == 'human-monitor-command'
            ]
            self.assertEqual(sendkeys, ['sendkey shift-a', 'sendkey shift-1', 'sendkey minus'])

    def test_qmp_connects_even_with_deep_workspace_path(self):
        with tempfile.TemporaryDirectory(prefix='cybexos-deep-') as tmp:
            deep = Path(tmp) / ('a' * 40) / ('b' * 40) / ('c' * 40)
            deep.mkdir(parents=True)
            sock_path = deep / 'q.sock'
            self.assertGreater(len(str(sock_path)), vm_harness.UNIX_PATH_SAFE_LIMIT)
            with FakeQMPServer(sock_path), vm_harness.QMPClient(sock_path) as client:
                self.assertIn('QMP', client.greeting)

    def test_run_json_handles_a_final_heredoc_and_propagates_errors(self):
        vm = object.__new__(vm_harness.ArchVM)
        vm.run_stdout = lambda script, **kwargs: subprocess.check_output(['bash', '-ec', script], text=True)
        self.assertEqual(vm.run_json("cat <<'EOF'\n{\"ok\": true}\nEOF"), {'ok': True})
        with self.assertRaises(subprocess.CalledProcessError):
            vm.run_json("false")

    def test_serial_command_and_cleanup_on_exception(self):
        class FakeProcess:
            def __init__(self, responses: list[tuple[str, str]]) -> None:
                self.responses = list(responses)
                self.sent: list[str] = []
                self.before = ''
                self.match: object = None
                self.terminated = False
                self.closed = False
                self._alive = True

            def isalive(self) -> bool:
                return self._alive

            def sendline(self, line: str) -> None:
                self.sent.append(line)

            def expect(self, pattern: str, timeout: int = 0) -> int:
                del timeout
                if '_BEGIN' in pattern:
                    self.before = ''
                    return 0
                body, rc = self.responses.pop(0)
                self.before = body

                class Match:
                    def group(self_inner, idx: int) -> str:
                        assert idx == 1
                        return rc

                self.match = Match()
                return 0

            def terminate(self, force: bool = False) -> None:
                del force
                self.terminated = True
                self._alive = False

            def close(self) -> None:
                self.closed = True

        with tempfile.TemporaryDirectory(prefix='cybexos-serial-') as tmp:
            base = Path(tmp)
            fw = base / 'ovmf'
            fw.mkdir()
            (fw / 'OVMF_CODE.fd').write_bytes(b'CODE')
            (fw / 'OVMF_VARS.fd').write_bytes(b'VARS')
            with vm_harness.VMWorkspace(base / 'work') as ws:
                vm = vm_harness.ArchVM(ws, ws.disks_dir / 'sys.qcow2', ovmf_dir=fw)
                with patch.object(vm, '_spawn', side_effect=OSError('no KVM')), self.assertRaises(tvm.InfraError):
                    vm.start()
                fake = FakeProcess([('hello\n', '0'), ('bad\n', '42')])
                with self.assertRaises(vm_harness.GuestCommandError):
                    with vm:
                        vm.process = fake
                        vm.command_ready = True
                        rc, out = vm.command('echo hello')
                        self.assertEqual((rc, out), (0, 'hello\n'))
                        vm.command('false')
                self.assertTrue(fake.terminated)
                self.assertTrue(fake.closed)
                self.assertIsNone(vm.process)


class LocalRepoServerTests(unittest.TestCase):
    def test_https_mirror_requires_its_ephemeral_ca_and_preserves_layout(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            (repo / 'cybexos.db').write_bytes(b'database')
            with vm_harness.LocalArchRepoServer(
                work_dir=repo, repo_dir=repo, mirror_url='https://upstream.invalid/$repo/os/$arch',
            ) as srv:
                ca = srv.ca_path
                self.assertTrue(ca.is_file())
                self.assertEqual(srv.mirror_url, 'https://upstream.invalid')
                self.assertEqual(srv.guest_mirror_url, f'https://10.0.2.2:{srv.port}/mirror/$repo/os/$arch')
                url = srv.host_url + '/arch/beta/gen/1/x86_64/cybexos.db'
                with self.assertRaises(urllib.error.URLError):
                    urllib.request.urlopen(url, timeout=5)
                context = ssl.create_default_context(cafile=str(ca))
                with urllib.request.urlopen(url, timeout=5, context=context) as resp:
                    self.assertEqual(resp.read(), b'database')
                vm = Mock(disk_serial='test')
                tvm.install_arch_from_iso(vm, encrypted=True, repo_server=srv)
                script = vm.run_stdout.call_args.args[0]
                self.assertIn('CYBEXOS_EXTRA_KERNEL_PARAMS=console=ttyS0,115200n8', script)
                self.assertIn(f"CYBEXOS_ARCH_MIRROR='{srv.guest_mirror_url}'", script)
                self.assertNotIn('CYBEXOS_ARCH_MIRROR_URL', script)
                self.assertIn(f'CYBEXOS_ARCH_REPO_URL={srv.guest_repo_url}', script)
                self.assertIn('CYBEXOS_TEST_CA_FILE=/run/qa-ca.pem cybexos-install ', script)
                for race in ('until ', 'cybexos.gpg', 'ca_pid', 'update-ca-trust', ') &'):
                    self.assertNotIn(race, script)
                subprocess.run(['bash', '-n'], input=script, text=True, check=True)
                tvm.configure_guest_staging_sources(vm, srv)
                self.assertEqual(vm.upload_file.call_args.args[1], f'Server = {srv.guest_mirror_url}\n')
            self.assertFalse(ca.exists())

    def test_single_repo_rolling_install_uses_the_target_archive_for_titlebars(self):
        mirror = 'https://archive.archlinux.org/repos/2026/01/03'
        with vm_harness.LocalArchRepoServer(mirror_url=mirror, tls=False) as srv:
            vm = Mock(disk_serial='test')
            evidence = tvm.install_arch_from_iso(vm, encrypted=True, repo_server=srv, rolling=True)
            self.assertTrue(json.loads(vm.upload_file.call_args.args[1])['autoLogin'])
            self.assertIn(srv.guest_baseline_url, vm.run_stdout.call_args.args[0])
            self.assertEqual(evidence['baselineUrl'], mirror)
            self.assertNotIn('CYBEXOS_TEST_CA_FILE', vm.run_stdout.call_args.args[0])
            with patch.object(vm_harness._RepoProxyHandler, '_proxy_mirror', autospec=True,
                              side_effect=lambda h, *args: h._send(200, b'ok')) as upstream:
                with urllib.request.urlopen(srv.host_url + '/baseline/core/os/x86_64/core.db',
                                            timeout=5) as response:
                    self.assertEqual(response.read(), b'ok')
                self.assertEqual(upstream.call_args.args[1:], ('core/os/x86_64/core.db', srv.baseline_url))
            self.assertEqual(tvm.configure_guest_staging_sources(vm, srv)['mirrorUrl'],
                             srv.guest_mirror_url)
            self.assertEqual(srv.mirror_url, mirror)

    def test_the_relay_reconnects_when_the_archive_stalls(self):
        """The archive can go silent for longer than pacman waits (ten seconds)."""
        package = bytes(range(256)) * 1024
        seen = []

        class Upstream(BaseHTTPRequestHandler):
            def log_message(self, *_args):
                pass

            def do_GET(self):
                seen.append((self.path, self.headers.get('Range')))
                if self.path.startswith('/fast/') and 'old-' in self.path:
                    self.send_response(404)
                    self.send_header('Content-Length', '0')
                    self.end_headers()
                    return
                start = int((self.headers.get('Range') or 'bytes=0-').removeprefix('bytes=').rstrip('-'))
                self.send_response(206 if start else 200)
                self.send_header('Content-Length', str(len(package) - start))
                self.end_headers()
                if self.path.startswith('/slow/') and not start:
                    self.wfile.write(package[:100_000])
                    self.wfile.flush()
                    done.wait(20)
                    return
                self.wfile.write(package[start:])

        done = threading.Event()
        upstream = ThreadingHTTPServer(('127.0.0.1', 0), Upstream)
        upstream.daemon_threads = True
        threading.Thread(target=upstream.serve_forever, args=(.05,), daemon=True).start()
        base = f'http://127.0.0.1:{upstream.server_address[1]}'
        self.addCleanup(upstream.server_close)
        self.addCleanup(upstream.shutdown)
        self.addCleanup(done.set)
        with tempfile.TemporaryDirectory() as tmp, \
                patch.object(vm_harness, 'ARCHIVE', base + '/slow/'), \
                patch.object(vm_harness, 'FAST_MIRROR', base + '/fast'), \
                patch.object(vm_harness, 'STALL_SECONDS', 0.5), \
                vm_harness.LocalArchRepoServer(mirror_url=base + '/slow/2026/01/03', work_dir=tmp, tls=False) as srv:
            def fetch(name):
                with urllib.request.urlopen(f'{srv.host_url}/mirror/core/os/x86_64/{name}', timeout=15) as response:
                    self.assertEqual(int(response.headers['Content-Length']), len(package))
                    return response.read()

            # A package comes from the fast mirror: pacman checks its signature.
            self.assertEqual(fetch('new-1-1-x86_64.pkg.tar.zst'), package)
            self.assertEqual(seen, [('/fast/core/os/x86_64/new-1-1-x86_64.pkg.tar.zst', None)])
            # One that mirror dropped comes from the archive, resumed after a stall.
            seen.clear()
            self.assertEqual(fetch('old-1-1-x86_64.pkg.tar.zst'), package)
            archive = '/slow/2026/01/03/core/os/x86_64/old-1-1-x86_64.pkg.tar.zst'
            self.assertEqual(seen, [('/fast/core/os/x86_64/old-1-1-x86_64.pkg.tar.zst', None),
                                    (archive, None), (archive, 'bytes=100000-')])
            # The whole file is kept; the day's database only ever comes from the archive.
            self.assertEqual(fetch('old-1-1-x86_64.pkg.tar.zst'), package)
            self.assertEqual(len(seen), 3)
            self.assertEqual(fetch('core.db'), package)
            self.assertTrue(all(path.startswith('/slow/2026/01/03/') for path, _range in seen[3:]))
            # The next day's snapshot has the same package: it is here already.
            seen.clear()
            with urllib.request.urlopen(f'{srv.host_url}/baseline/core/os/x86_64/new-1-1-x86_64.pkg.tar.zst', timeout=15) as response:
                self.assertEqual(response.read(), package)
            self.assertEqual(seen, [])
            # pacman resumes a part it has.
            resumed = urllib.request.Request(f'{srv.host_url}/mirror/core/os/x86_64/core.db', headers={'Range': 'bytes=1000-'})
            with urllib.request.urlopen(resumed, timeout=15) as response:
                self.assertEqual((response.status, response.read()), (206, package[1000:]))
        self.assertEqual({entry['status'] for entry in srv.requests}, {200}, 'a guest with the whole file did not give up')
        self.assertEqual(srv.silences, [])

    def test_a_download_goes_on_when_the_guest_gives_up(self):
        """pacman hangs up after ten silent seconds; its next try must find the file."""
        answer, asked = threading.Event(), []

        class Upstream(BaseHTTPRequestHandler):
            def log_message(self, *_args):
                pass

            def do_GET(self):
                asked.append(self.path)
                answer.wait(20)
                self.send_response(200)
                self.send_header('Content-Length', '8')
                self.end_headers()
                self.wfile.write(b'database')

        upstream = ThreadingHTTPServer(('127.0.0.1', 0), Upstream)
        upstream.daemon_threads = True
        threading.Thread(target=upstream.serve_forever, args=(.05,), daemon=True).start()
        self.addCleanup(upstream.server_close)
        self.addCleanup(upstream.shutdown)
        self.addCleanup(answer.set)
        with (patch.object(vm_harness, 'STALL_SECONDS', 30), patch.object(vm_harness, 'SILENT_SECONDS', 1),
              vm_harness.LocalArchRepoServer(mirror_url=f'http://127.0.0.1:{upstream.server_address[1]}', tls=False) as srv):
            url = f'{srv.host_url}/mirror/extra/os/x86_64/extra.db'
            with self.assertRaises(TimeoutError):
                urllib.request.urlopen(url, timeout=1.5)
            for _ in range(60):
                if srv.silences:
                    break
                threading.Event().wait(0.1)
            self.assertRegex(srv.silences[0], r'^extra/os/x86_64/extra\.db \(\d+ s\)$')
            answer.set()
            with urllib.request.urlopen(url, timeout=10) as response:
                self.assertEqual(response.read(), b'database')
        self.assertEqual(len(asked), 1, 'the file was asked for again')

    def test_the_update_s_packages_are_here_before_the_guest_asks(self):
        files = {'/core/os/x86_64/core.db': database({'linux': '7.4-1', 'bash': '5.3-1', 'other': '1-1'}),
                 '/extra/os/x86_64/extra.db': database({'firefox': '162-1'})}
        for name in ('core/os/x86_64/linux-7.4-1', 'extra/os/x86_64/firefox-162-1'):
            files |= {f'/{name}-x86_64.pkg.tar.zst': b'package', f'/{name}-x86_64.pkg.tar.zst.sig': b'signature'}

        class Upstream(BaseHTTPRequestHandler):
            def log_message(self, *_args):
                pass

            def do_GET(self):
                body = files.get(self.path)
                self.send_response(404 if body is None else 200)
                self.send_header('Content-Length', str(len(body or b'')))
                self.end_headers()
                self.wfile.write(body or b'')

        upstream = ThreadingHTTPServer(('127.0.0.1', 0), Upstream)
        upstream.daemon_threads = True
        threading.Thread(target=upstream.serve_forever, args=(.05,), daemon=True).start()
        self.addCleanup(upstream.server_close)
        self.addCleanup(upstream.shutdown)
        with vm_harness.LocalArchRepoServer(mirror_url=f'http://127.0.0.1:{upstream.server_address[1]}', tls=False) as srv:
            srv.prepare_databases()
            self.assertEqual(srv.prepare_update({'linux': '7.3-1', 'bash': '5.3-1', 'firefox': '161-1'}), 2)
            self.assertEqual(len(list(srv.cache_dir.iterdir())), 6)
            # A package that can't be had is the runner's trouble, not the candidate's.
            del files['/extra/os/x86_64/firefox-162-1-x86_64.pkg.tar.zst.sig']
            for cached in srv.cache_dir.iterdir():
                cached.unlink()
            with self.assertRaises(vm_harness.InfraError):
                srv.prepare_update({'firefox': '161-1'})

    def test_explicit_pair_serves_baseline_channels_only_during_installation(self):
        baseline = vm_harness.ARCHIVE + '2026/01/01'
        target = vm_harness.ARCHIVE + '2026/01/03'
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for name in ('baseline', 'candidate'):
                (root / name / 'repo').mkdir(parents=True)
                (root / name / 'channels').mkdir()
                (root / name / 'repo/cybexos.db').write_text(name)
                for suffix in ('', '-hold'):
                    (root / name / f'channels/stable{suffix}.json').write_text(name)
            (root / 'baseline/trust-keys.json').write_bytes(b'baseline public keys')
            with vm_harness.LocalArchRepoServer(
                repo_dir=root / 'candidate/repo', channels_dir=root / 'candidate/channels',
                baseline_repo_dir=root / 'baseline/repo', baseline_snapshot_url=baseline + tvm.MIRROR_SUFFIX,
                mirror_url=target, tls=False,
            ) as srv:
                def read(path):
                    with urllib.request.urlopen(srv.host_url + path, timeout=5) as response:
                        return response.read().decode()

                def install(command, **_kwargs):
                    self.assertIn(f'CYBEXOS_ARCH_REPO_URL={srv.guest_baseline_repo_url}', command)
                    self.assertIn(srv.guest_baseline_url, command)
                    self.assertEqual(read('/baseline-repo/cybexos.db'), 'baseline')
                    self.assertEqual(read('/arch/channels/stable.json'), 'baseline')
                    self.assertEqual(read('/arch/channels/stable-hold.json'), 'baseline')

                vm = Mock(disk_serial='test', test_keys=root / 'candidate/trust-keys.json')
                vm.run_stdout.side_effect = install
                result = tvm.install_arch_from_iso(vm, encrypted=False, repo_server=srv, rolling=True)
                vm.upload_file.assert_any_call('/run/cybexos/trust-keys.json', b'baseline public keys')
                self.assertEqual(result['baselineUrl'], baseline)
                self.assertEqual(srv.mirror_url, target)
                self.assertEqual(read('/arch/channels/stable.json'), 'candidate')
                self.assertEqual(read('/arch/channels/stable-hold.json'), 'candidate')
                self.assertEqual(read('/repo/cybexos.db'), 'candidate')
                self.assertEqual(read('/arch/stable/gen/1/x86_64/cybexos.db'), 'baseline')
                self.assertEqual(read('/arch/stable/gen/2/x86_64/cybexos.db'), 'candidate')
                vm.run_stdout.side_effect = tvm.GuestCommandError('cybexos-install', 1, 'installation failed')
                with self.assertRaises(tvm.BaselineError):
                    tvm.install_arch_from_iso(vm, encrypted=False, repo_server=srv, rolling=True)
                self.assertEqual(read('/arch/channels/stable.json'), 'candidate')

    def test_default_archive_matches_local_hold_even_if_vm_starts_the_next_day(self):
        target = vm_harness.ARCHIVE + '2026/01/03'
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            vm_harness.create_canary_trial(root, 'stable', target)
            with vm_harness.LocalArchRepoServer(
                repo_dir=root / 'repo', channels_dir=root / 'channels', tls=False,
            ) as srv:
                self.assertEqual((srv.baseline_url, srv.mirror_url), (target, target))

    def test_baseline_requires_a_matching_repository_and_dated_archive(self):
        for kwargs in ({'baseline_repo_dir': 'old'}, {'baseline_snapshot_url': vm_harness.ARCHIVE + '2026/01/01'},
                       {'baseline_repo_dir': 'old', 'baseline_snapshot_url': 'https://undated.invalid'}):
            with self.subTest(kwargs=kwargs), self.assertRaises(ValueError):
                vm_harness.LocalArchRepoServer(repo_dir='new', **kwargs)

    def test_guest_receives_ca_and_test_keys_on_live_and_installed_boot(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            keys = root / 'keys'
            keys.write_bytes(b'public keys')
            with vm_harness.LocalArchRepoServer(work_dir=root, channels_dir=root) as srv:
                for live in (True, False):
                    vm = Mock(test_keys=keys)
                    vm_harness.ArchVM.trust_test_server(vm, srv, live=live)
                    vm.upload_file.assert_any_call('/run/qa-ca.pem', srv.ca_path.read_bytes())
                    vm.upload_file.assert_any_call('/run/cybexos/trust-keys.json', keys.read_bytes())
                    self.assertIn('mount --bind' if live else 'update-ca-trust',
                                  vm.run_stdout.call_args_list[0].args[0])

    def test_serves_repo_channels_proxies_mirror_and_blocks_traversal_and_writes(self):
        class UpstreamMirror(BaseHTTPRequestHandler):
            def log_message(self, _fmt: str, *_args: object) -> None:
                pass

            def do_GET(self) -> None:
                body = f'upstream:{self.path}'.encode()
                self.send_response(200)
                self.send_header('Content-Length', str(len(body)))
                self.end_headers()
                self.wfile.write(body)

        upstream = HTTPServer(('127.0.0.1', 0), UpstreamMirror)
        up_thread = threading.Thread(target=upstream.serve_forever, args=(.05,), daemon=True)
        up_thread.start()
        self.addCleanup(upstream.server_close)
        self.addCleanup(upstream.shutdown)
        mirror_url = f'http://127.0.0.1:{upstream.server_address[1]}'

        with tempfile.TemporaryDirectory(prefix='cybexos-repo-http-') as tmp:
            base = Path(tmp)
            repo = base / 'repo'
            channels = base / 'channels'
            repo.mkdir()
            channels.mkdir()
            (base / 'secret.txt').write_text('top-secret', encoding='utf-8')
            (repo / 'cybexos.db').write_bytes(b'DB-BYTES')
            (channels / 'beta.json').write_text('{"channel":"beta"}\n', encoding='utf-8')

            with vm_harness.LocalArchRepoServer(
                repo_dir=repo, channels_dir=channels, mirror_url=mirror_url, tls=False,
            ) as srv:
                self.assertTrue(srv.guest_repo_url.startswith('http://10.0.2.2:'))
                with urllib.request.urlopen(srv.host_url + '/health', timeout=5) as resp:
                    self.assertEqual(resp.read(), b'ok\n')
                with urllib.request.urlopen(srv.host_url + '/repo/cybexos.db', timeout=5) as resp:
                    self.assertEqual(resp.read(), b'DB-BYTES')
                with urllib.request.urlopen(
                    srv.host_url + '/channels/beta.json', timeout=5,
                ) as resp:
                    self.assertEqual(json.loads(resp.read()), {'channel': 'beta'})
                with urllib.request.urlopen(
                    srv.host_url + '/mirror/core/os/x86_64/core.db', timeout=5,
                ) as resp:
                    self.assertEqual(resp.read(), b'upstream:/core/os/x86_64/core.db')
                with self.assertRaises(urllib.error.HTTPError) as traversal:
                    urllib.request.urlopen(srv.host_url + '/repo/%2e%2e/secret.txt', timeout=5)
                self.assertEqual(traversal.exception.code, 404)
                traversal.exception.close()

                post_req = urllib.request.Request(
                    srv.host_url + '/repo/cybexos.db', data=b'x', method='POST',
                )
                with self.assertRaises(urllib.error.HTTPError) as write_err:
                    urllib.request.urlopen(post_req, timeout=5)
                self.assertEqual(write_err.exception.code, 405)
                write_err.exception.close()
                self.assertTrue(any(row['route'] == 'repo' for row in srv.summary()))


class TransactionalCLIAndGatesTests(unittest.TestCase):
    def test_baseline_pair_forwarded_to_proxy(self):
        baseline = vm_harness.ARCHIVE + '2026/12/18'
        argv = ['--iso', 'qa.iso', '--repo-dir', 'new/repo', '--channels-dir', 'new/channels',
                '--mirror-url', vm_harness.ARCHIVE + '2026/12/19',
                '--baseline-repo-dir', 'old/repo', '--baseline-snapshot-url', baseline]
        with (patch.object(tvm, 'LocalArchRepoServer') as server,
              patch.object(tvm, 'run_case', return_value={'result': 'passed'}), patch('builtins.print')):
            server.return_value.__enter__.return_value.summary.return_value = []
            self.assertEqual(tvm.main(argv), 0)
            self.assertEqual(server.call_args.kwargs['baseline_repo_dir'], Path('old/repo'))
            self.assertEqual(server.call_args.kwargs['baseline_snapshot_url'], baseline)
            with patch('sys.stderr'), self.assertRaises(SystemExit):
                tvm.main(argv[:-2])

    @patch.object(tvm, 'time')
    def test_canary_exit_codes_follow_the_pair_under_test(self, clock):
        # The mocked process can stay alive after EOF forever. Exercise the
        # real reap deadline without waiting five seconds for each fake VM.
        now = 0.0

        def advance(seconds):
            nonlocal now
            now += seconds

        clock.monotonic.side_effect = lambda: now
        clock.sleep.side_effect = advance
        target = vm_harness.ARCHIVE + '2026/12/19'
        baseline = vm_harness.ARCHIVE + '2026/12/18'
        argv = ['--iso', 'qa.iso', '--mode', 'canary', '--canary-channel', 'stable',
                '--mirror-url', target]
        with patch.object(tvm, 'create_canary_trial', side_effect=OSError('no openssl')), patch('sys.stderr'):
            self.assertEqual(tvm.main(argv), 2)
        for paired in (False, True):
            extra = (['--baseline-repo-dir', 'old/repo', '--baseline-snapshot-url', baseline]
                     if paired else [])
            infrastructure = ('ovmf', 'kvm', 'iso', 'plan', 'installer-eof', 'installer-io',
                              'installer-lost', 'restart', 'boot-eof', 'boot-dead', 'baseline', 'trial-io')
            for phase in (*infrastructure, 'install', 'first-boot', 'boot-layout', 'rolling-upgrade-confirm', 'pass'):
                with (self.subTest(phase=phase, paired=paired),
                      patch.object(tvm, 'create_canary_trial'),
                      patch.object(tvm, 'LocalArchRepoServer') as server,
                      patch.object(tvm, 'create_qcow2'), patch.object(tvm, 'ArchVM') as arch_vm,
                      patch.object(tvm, 'gate_boot_layout') as boot,
                      patch.object(tvm, 'gate_rolling_upgrade_confirm') as rolling,
                      patch('builtins.print') as output):
                    proxy = server.return_value.__enter__.return_value
                    proxy.summary.return_value = []
                    proxy.repo_dir = None
                    proxy.baseline_repo_dir = Path('old/repo') if paired else None
                    proxy.baseline_url = baseline if paired else target
                    proxy.guest_baseline_repo_url = 'https://10.0.2.2/baseline-repo'
                    proxy.guest_baseline_url = 'https://10.0.2.2/baseline' + tvm.MIRROR_SUFFIX
                    vm = arch_vm.return_value.__enter__.return_value
                    vm.disk_serial = 'test'
                    boot.return_value = rolling.return_value = {'result': 'passed'}
                    error = tvm.HarnessError(phase)
                    if phase == 'ovmf':
                        arch_vm.side_effect = error
                    elif phase == 'kvm':
                        vm.start.side_effect = error
                    elif phase == 'iso':
                        vm.login.side_effect = error
                    elif phase == 'plan':
                        vm.upload_file.side_effect = error
                    elif phase == 'install':
                        vm.run_stdout.side_effect = tvm.GuestCommandError('cybexos-install', 5, phase)
                    elif phase == 'installer-eof':
                        vm.run_stdout.side_effect = tvm.VM_EOF[-1](phase)
                    elif phase == 'installer-io':
                        vm.run_stdout.side_effect = OSError(phase)
                    elif phase == 'installer-lost':
                        vm.run_stdout.side_effect = error
                    elif phase == 'restart':
                        vm.start.side_effect = [None, error]
                    elif phase == 'boot-eof':
                        vm.login.side_effect = [None, tvm.VM_EOF[-1](phase)]
                    elif phase == 'boot-dead':
                        vm.process.isalive.return_value = False
                        vm.login.side_effect = [None, TimeoutError(phase)]
                    elif phase == 'first-boot':
                        vm.login.side_effect = [None, TimeoutError(phase)]
                    elif phase == 'boot-layout':
                        boot.side_effect = error
                    elif phase == 'baseline':
                        rolling.side_effect = tvm.BaselineError('bad baseline')
                    elif phase == 'trial-io':
                        rolling.side_effect = OSError(phase)
                    elif phase == 'rolling-upgrade-confirm':
                        rolling.side_effect = error
                    relay = server.return_value.__enter__.return_value
                    relay.silences, relay.mirror_url = [], None
                    result = tvm.main(argv + extra)
                    self.assertEqual(server.call_args.kwargs['canary_channel'], 'stable')
                    self.assertEqual(server.call_args.kwargs['baseline_snapshot_url'], baseline if paired else None)
                    self.assertIsNone(server.call_args.kwargs['repo_dir'])
                    if phase == 'install':
                        self.assertIn('cybexos-install --plan-file', vm.run_stdout.call_args.args[0])
                    if phase == 'pass':
                        self.assertEqual(result, 0)
                    elif phase in infrastructure or (paired and phase != 'rolling-upgrade-confirm'):
                        self.assertEqual(result, 2)
                    else:
                        self.assertEqual(result, 1)
                        case = json.loads(output.call_args.args[0])['cases']['encrypted']
                        self.assertEqual(case['failedGate'], phase)
                        # The same failure while Arch's archive was silent says nothing
                        # about its packages: no hold, exit 2.
                        relay.silences = ['extra/os/x86_64/extra.db (11 s)']
                        self.assertEqual(tvm.main(argv + extra), 2)

    def test_pre_stage_failures_are_distinct_from_a_rejected_stage_command(self):
        target = vm_harness.ARCHIVE + '2026/12/19'
        for phase in ('sources', 'automatic', 'fixture', 'identity', 'root', 'packages', 'status', 'stage'):
            vm = Mock(fresh_install=True)
            server = Mock(baseline_repo_dir=None if phase == 'fixture' else Path('old'),
                          baseline_url=target.replace('/19', '/18'), mirror_url=target)
            error = tvm.GuestCommandError(phase, 1, 'failed')
            with (self.subTest(phase=phase), patch.object(tvm, 'configure_guest_staging_sources') as sources,
                  patch.object(tvm, 'install_upgrade_fixture') as fixture,
                  patch.object(tvm, 'check_baseline') as identity, patch.object(tvm, 'active_root_id') as root,
                  patch.object(tvm, 'installed_packages') as packages, patch.object(tvm, 'read_status') as status):
                if phase == 'stage':
                    vm.run_stdout.side_effect = ['', '', 'kernel', error]
                else:
                    {'sources': sources, 'automatic': vm.run_stdout, 'fixture': fixture, 'identity': identity,
                     'root': root, 'packages': packages, 'status': status}[phase].side_effect = error
                with self.assertRaises(tvm.GuestCommandError if phase == 'stage' else tvm.BaselineError):
                    tvm.gate_rolling_upgrade_confirm(vm, encrypted=True, password='qa', repo_server=server)
                self.assertEqual(any('cybex update stage' in c.args[0] for c in vm.run_stdout.call_args_list),
                                 phase == 'stage')

    def test_canary_installs_pinned_baseline_then_stages_the_real_channel_generation(self):
        target = vm_harness.ARCHIVE + '2026/12/19'
        old = vm_harness.ARCHIVE + '2026/12/18'
        repo = 'https://download.cybex.net/arch/beta/gen/'
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / 'old/channels').mkdir(parents=True)
            (root / 'old/repo').mkdir()
            (root / 'old/repo/cybexos.db').write_bytes(b'old')
            for path, serial in (('old/channels/beta.json', 17), ('candidate.json', 23)):
                payload = dict(serial=serial, repoUrl=repo + str(serial) + '/x86_64/')
                (root / path).write_text(json.dumps({'payload': json.dumps(payload)}))

            def exercise(args, *, repo_server, **kwargs):
                ctx = ssl.create_default_context(cafile=str(repo_server.ca_path))
                def read(path):
                    with urllib.request.urlopen(repo_server.host_url + path, context=ctx, timeout=5) as response:
                        return response.read()

                vm = Mock(fresh_install=True, disk_serial='test')
                def install(command, **kwargs):
                    self.assertIn(repo_server.guest_baseline_repo_url, command)
                    self.assertIn(repo_server.guest_baseline_url, command)
                    self.assertEqual(read('/baseline-repo/cybexos.db'), b'old')
                    self.assertEqual(read('/arch/channels/beta.json'), (root / 'old/channels/beta.json').read_bytes())

                vm.run_stdout.side_effect = install
                tvm.install_arch_from_iso(vm, encrypted=True, rolling=True, repo_server=repo_server)
                self.assertEqual(read('/arch/channels/beta.json'), (root / 'candidate.json').read_bytes())
                vm.run_stdout.side_effect = None
                vm.run_stdout.return_value = '1'
                machine = dict(channel='beta', cybexosRepoUrl=repo + '17/x86_64/')
                state = dict(channels={'beta': 17}, testedSnapshotDates={'beta': '2026-12-18'})
                pending = dict(snapshotId='2', kernelParams=[tvm.SERIAL_CONSOLE], channel='beta',
                               mirror=target + tvm.MIRROR_SUFFIX, testedSnapshotUrl=target + tvm.MIRROR_SUFFIX,
                               manifestSerial=23, manifestRepoUrl=repo + '23/x86_64/')
                vm.run_json.side_effect = [machine, state, {'linux': '1-1'}, pending,
                                           {'linux': '2-1'}, {'linux': '2-1'}]
                with (patch.object(tvm, 'request_stage'), patch.object(tvm, 'install_upgrade_fixture') as fixture,
                      patch.object(tvm, 'wait_update_state', return_value=dict(transaction='2', reviewToken='token')),
                      patch.object(tvm, 'active_root_id', side_effect=['1', '2']),
                      patch.object(tvm, 'read_grubenv', side_effect=[
                          dict(saved_entry=tvm.arch_entry_id('1'), next_entry=tvm.arch_entry_id('2')),
                          {}, dict(saved_entry=tvm.arch_entry_id('2'))])):
                    result = tvm.gate_rolling_upgrade_confirm(vm, encrypted=True, password='qa', repo_server=repo_server)
                    self.assertEqual(result['upgradedPackage'], dict(name='linux', before='1-1', after='2-1'))
                    fixture.assert_not_called()
                    return result

            # Keep TLS, channel switching and the real prefetch planner.
            # Only the archive boundary is local. Never query a dated public
            # mirror for packages to install in a mocked guest.
            files = {}
            for mirror, version in ((old, '1-1'), (target, '2-1')):
                for section in ('core', 'extra'):
                    path = root / f'{section}-{version}.db'
                    path.write_bytes(database({'linux': version} if section == 'core' else {}))
                    files[mirror, f'{section}/os/x86_64/{section}.db'] = path
            for suffix in ('', '.sig'):
                name = 'linux-2-1-x86_64.pkg.tar.zst' + suffix
                (root / name).write_bytes(b'fixture')
                files[target, 'core/os/x86_64/' + name] = root / name

            with (patch.object(tvm, 'run_case', side_effect=exercise), patch('builtins.print') as output,
                  patch.object(vm_harness.LocalArchRepoServer, 'fetch',
                               side_effect=lambda mirror, path: files[mirror, path]) as fetched):
                result = tvm.main(['--iso', 'qa.iso', '--mode', 'canary', '--canary-channel', 'beta',
                                   '--mirror-url', target, '--canary-manifest', str(root / 'candidate.json'),
                                   '--baseline-repo-dir', str(root / 'old/repo'), '--baseline-snapshot-url', old])
                self.assertEqual(result, 0, output.call_args.args[0])
                self.assertEqual({request.args for request in fetched.call_args_list}, set(files))

    def test_archive_upgrade_rejects_stale_databases_and_fixture_only_changes(self):
        vm = Mock()
        target = vm_harness.ARCHIVE + '2026/12/19'
        tvm.synced_arch_packages(vm, target)
        script = vm.run_json.call_args.args[0].split("\n", 1)[1].removesuffix('\nPY')
        with (patch('urllib.request.urlopen', side_effect=lambda *a, **k: io.BytesIO(b'target')) as fetch,
              patch.object(Path, 'open', side_effect=lambda *a: io.BytesIO(b'old')) as db,
              patch('subprocess.check_output', return_value='core linux 2-1 [installed]\nextra git 3-1\n') as pacman,
              patch('builtins.print') as output):
            with self.assertRaisesRegex(SystemExit, 'sync database differs'):
                exec(script, {})
            pacman.assert_not_called()
            db.side_effect = lambda *a: io.BytesIO(b'target')
            exec(script, {})
            self.assertEqual(json.loads(output.call_args.args[0]), {'linux': '2-1', 'git': '3-1'})
            self.assertEqual([c.args[0].full_url for c in fetch.call_args_list[-2:]],
                             [target + f'/{repo}/os/x86_64/{repo}.db' for repo in ('core', 'extra')])
            self.assertEqual(fetch.call_args.args[0].get_header('User-agent'), 'CybexOS-Updater/1')
        before = {tvm.TRIAL_PACKAGE: '0-1', 'linux': '1-1'}
        vm.run_stdout.return_value = '1'
        for after in ({tvm.TRIAL_PACKAGE: '2-1'}, {'linux': '3-1'}, {'linux': '1-1'}):
            vm.run_json.side_effect = [after, {'linux': '2-1'}]
            with self.assertRaisesRegex(tvm.HarnessError, 'Arch upgrade missing for linux'):
                tvm.upgraded_package(vm, before, archive_url=target)

    def test_archive_requires_every_newer_package_and_accepts_a_verified_quiet_day(self):
        vm = Mock()
        target = vm_harness.ARCHIVE + '2026/12/19'
        before = {'git': '1-1', 'linux': '1-1', tvm.TRIAL_PACKAGE: '1-1'}
        synced = {'git': '2-1', 'linux': '2-1'}
        vm.run_stdout.return_value = '1'
        vm.run_json.side_effect = [before | {'git': '2-1'}, synced]
        with self.assertRaisesRegex(tvm.HarnessError, 'missing for linux'):
            tvm.upgraded_package(vm, before, archive_url=target)
        vm.run_json.side_effect = [before | synced, synced]
        self.assertEqual(tvm.upgraded_package(vm, before, archive_url=target)['name'], 'git')
        vm.run_stdout.return_value = '-1'
        for after in (before, before | {tvm.TRIAL_PACKAGE: '2-1'}):
            vm.run_json.side_effect = [after, {'git': '1-1', 'linux': '0-9'}]
            self.assertEqual(tvm.upgraded_package(vm, before, archive_url=target),
                             {'verifiedArchive': target, 'availableUpgrades': 'none'})

    def test_trial_requires_an_upgrade_of_an_existing_package(self):
        vm = Mock()
        before = {'cybexos-system': '1.0-9', 'removed': '1'}
        for after in ({}, before, {'added': '2'}, {'cybexos-system': '1.0-8'}):
            vm.run_json.return_value = after
            vm.run_stdout.return_value = '-1'
            with self.subTest(after=after), self.assertRaisesRegex(vm_harness.HarnessError,
                                                                   'version increased'):
                tvm.upgraded_package(vm, before)
        vm.run_json.return_value = {'cybexos-system': '1.0-10'}
        vm.run_stdout.return_value = '1'
        self.assertEqual(tvm.upgraded_package(vm, before),
                         {'name': 'cybexos-system', 'before': '1.0-9', 'after': '1.0-10'})
        self.assertIn("['pacman', '-Q']", vm.run_json.call_args.args[0])
        self.assertEqual(vm.run_stdout.call_args.args[0], 'vercmp 1.0-10 1.0-9')

    def test_same_snapshot_requires_the_signed_fixture_to_upgrade_in_the_trial(self):
        vm = Mock()
        tvm.install_upgrade_fixture(vm)
        script = vm.run_stdout.call_args.args[0]
        subprocess.run(['bash', '-n'], input=script, text=True, check=True)
        self.assertIn('repo-add --sign', script)
        self.assertIn('/gen/1', script)
        self.assertIn('pacman -Qlq', script)
        self.assertIn('pkgver = 0-1', script)
        self.assertNotIn('>> /etc/pacman.conf', script)
        self.assertIn('pacman --config /run/qa-pacman.conf -Sy --noconfirm', script)
        before = {tvm.TRIAL_PACKAGE: '0-1', 'unrelated': '1'}
        for version in (None, '0-1'):
            vm.run_json.return_value = {tvm.TRIAL_PACKAGE: version, 'unrelated': '2'}
            with self.subTest(version=version), self.assertRaisesRegex(tvm.HarnessError, 'boot theme'):
                tvm.upgraded_package(vm, before, fixture=True)
        vm.run_json.return_value = {tvm.TRIAL_PACKAGE: '2-1'}
        vm.run_stdout.return_value = '1'
        self.assertEqual(tvm.upgraded_package(vm, before, fixture=True),
                         dict(name=tvm.TRIAL_PACKAGE, before='0-1', after='2-1'))
        self.assertIn("['pacman', '-Q']", vm.run_json.call_args.args[0])
        self.assertIn('test ! -e /usr/share/cybexos-qa-baseline', vm.run_stdout.call_args_list[-2].args[0])
        self.assertEqual(vm.run_stdout.call_args.args[0], 'vercmp 2-1 0-1')

    def test_confirmation_requires_desktop_success_first(self):
        vm = Mock()
        with patch.object(tvm, 'wait_update_state'):
            vm.login_desktop.side_effect = vm_harness.HarnessError('desktop unavailable')
            with self.assertRaises(vm_harness.HarnessError):
                tvm.confirm_trial(vm, encrypted=True, password='test')
            vm.run_stdout.assert_called_once_with('cybexos-health system', timeout=180)
            vm.login_desktop.side_effect = None
            tvm.confirm_trial(vm, encrypted=False, password='test')
            self.assertEqual(vm.method_calls[-2:], [
                call.login_desktop(encrypted=False, password='test'),
                call.run_stdout('cybex update confirm --json', timeout=300),
            ])

    def test_two_repos_require_signed_generations_and_an_actual_upgrade(self):
        target = vm_harness.ARCHIVE + '2026/12/19'
        server = Mock(canary_channel=None, mirror_url=target, repo_dir=Path('candidate'),
                      baseline_repo_dir=Path('old'), baseline_url=vm_harness.ARCHIVE + '2026/12/18')
        repo = 'https://download.cybex.net/arch/stable/gen/'
        machine = dict(channel='stable', cybexosRepoUrl=repo + '1/x86_64/')
        state = dict(channels={'stable': 1}, testedSnapshotDates={'stable': '2026-12-18'})
        pending = dict(snapshotId='2', kernelParams=[tvm.SERIAL_CONSOLE], channel='stable',
                       mirror=target + tvm.MIRROR_SUFFIX, testedSnapshotUrl=target + tvm.MIRROR_SUFFIX,
                       manifestSerial=2, manifestRepoUrl=repo + '2/x86_64/')
        for serial, version in ((1, '2-1'), (2, '1-1'), (2, '2-1')):
            vm = Mock(fresh_install=True)
            vm.run_json.side_effect = [machine, state, {'linux': '1-1'},
                                       pending | {'manifestSerial': serial}, {'linux': version}, {'linux': '2-1'}]
            vm.run_stdout.return_value = '1'
            with (self.subTest(serial=serial, version=version),
                  patch.object(tvm, 'install_upgrade_fixture') as fixture,
                  patch.object(tvm, 'request_stage'),
                  patch.object(tvm, 'wait_update_state', return_value=dict(transaction='2', reviewToken='token')),
                  patch.object(tvm, 'active_root_id', side_effect=['1', '2']),
                  patch.object(tvm, 'read_grubenv', side_effect=[
                      dict(saved_entry=tvm.arch_entry_id('1'), next_entry=tvm.arch_entry_id('2')),
                      {}, dict(saved_entry=tvm.arch_entry_id('2'))])):
                args = dict(encrypted=True, password='qa', repo_server=server)
                if serial != 2 or version != '2-1':
                    with self.assertRaises(tvm.HarnessError):
                        tvm.gate_rolling_upgrade_confirm(vm, **args)
                    vm.login_desktop.assert_not_called()
                else:
                    result = tvm.gate_rolling_upgrade_confirm(vm, **args)
                    self.assertEqual(result['upgradedPackage']['name'], 'linux')
                    self.assertIn(target, vm.run_json.call_args.args[0])
                fixture.assert_not_called()

    def test_rolling_trial_checks_the_channel_snapshot_and_package_before_confirmation(self):
        mirror = 'https://archive.archlinux.org/repos/2026/12/19'
        target = mirror + '/$repo/os/$arch'
        server = Mock(canary_channel='stable', mirror_url=mirror, repo_dir=None, baseline_repo_dir=None)
        server.channels_dir = Path('no-local-channel')
        pending = dict(snapshotId='2', kernelParams=[tvm.SERIAL_CONSOLE], channel='stable',
                       mirror=target, testedSnapshotUrl=target)
        for change in ({'kernelParams': []}, {'channel': 'beta'}, {'mirror': 'wrong'},
                       {'testedSnapshotUrl': None}, {}):
            vm = Mock()
            vm.run_json.side_effect = [{tvm.TRIAL_PACKAGE: '0-1'}, pending | change,
                                       {tvm.TRIAL_PACKAGE: '2-1'}]
            vm.run_stdout.return_value = '1'
            with (self.subTest(change=change),
                  patch.object(tvm, 'request_stage'),
                  patch.object(tvm, 'wait_update_state', return_value=dict(transaction='2', reviewToken='token')),
                  patch.object(tvm, 'active_root_id', side_effect=['1', '2']),
                  patch.object(tvm, 'read_grubenv', side_effect=[
                      dict(saved_entry=tvm.arch_entry_id('1'), next_entry=tvm.arch_entry_id('2')),
                      {}, dict(saved_entry=tvm.arch_entry_id('2'))])):
                args = dict(encrypted=True, password='qa', repo_server=server)
                if change:
                    with self.assertRaises(vm_harness.HarnessError):
                        tvm.gate_rolling_upgrade_confirm(vm, **args)
                    vm.reboot.assert_not_called()
                else:
                    result = tvm.gate_rolling_upgrade_confirm(vm, **args)
                    self.assertEqual(result['upgradedPackage']['after'], '2-1')
                    self.assertTrue(any('repo-add --sign' in c.args[0] for c in vm.run_stdout.call_args_list))
                    self.assertEqual(result['mirror'], target)
                    self.assertEqual(result['channel'], 'stable')
                    vm.login_desktop.assert_called_once_with(encrypted=True, password='qa')

    def test_cache_mount_and_password_worker(self):
        vm = Mock()
        tvm._invoke_password_change(vm, 'first', 'second')
        self.assertIn('cybexos-password-worker <<<', vm.command.call_args.args[0])
        mounts = {name: {'fstype': 'btrfs', 'subvol': subvol} for name, subvol in (
            ('/', '@roots/1'), ('/var', '@var'), ('/home', '@home'), ('/var/log', '@var_log'),
            ('/var/cache/pacman/pkg', '@var_cache_pacman'))}
        vm.run_json.return_value = dict(grubEfi=True, fallbackEfi=True, grubCfg=True, grubenv=True,
                                        mounts=mounts, dbPathConfigured=True, localDbExists=True,
                                        repoOrder=['core', 'extra', 'cybexos'],
                                        cmdline=tvm.SERIAL_CONSOLE, params=[tvm.SERIAL_CONSOLE])
        tvm.gate_boot_layout(vm, encrypted=False)
        self.assertIn('"/var/cache/pacman/pkg"', vm.run_json.call_args.args[0])
        vm.run_json.return_value['params'] = []
        with self.assertRaisesRegex(vm_harness.HarnessError, 'serial console'):
            tvm.gate_boot_layout(vm, encrypted=False)

    def test_gate_order_canary_subset_and_cli_parsing(self):
        self.assertEqual(len(tvm.GATE_ORDER), 7)
        self.assertEqual(tvm.arch_entry_id('1'), 'cybexos-generations>cybexos-arch-1')
        parser = tvm.build_parser()
        full_args = parser.parse_args(['--disk', '/tmp/arch.qcow2', '--case', 'encrypted'])
        self.assertEqual(tvm.resolve_gates(full_args), list(tvm.GATE_ORDER))

        canary_args = parser.parse_args(['--disk', '/tmp/arch.qcow2', '--mode', 'canary'])
        self.assertEqual(tvm.resolve_gates(canary_args), list(tvm.CANARY_GATES))

        custom_args = parser.parse_args([
            '--disk', '/tmp/arch.qcow2',
            '--gates', 'boot-layout,dkms-fail-closed,space-exhaustion-guard',
        ])
        self.assertEqual(
            tvm.resolve_gates(custom_args),
            ['boot-layout', 'dkms-fail-closed', 'space-exhaustion-guard'],
        )

        bad_args = parser.parse_args(['--disk', '/tmp/arch.qcow2', '--gates', 'nonexistent'])
        with self.assertRaises(ValueError):
            tvm.resolve_gates(bad_args)

        with patch('builtins.print') as mock_print:
            rc = tvm.main(['--list-gates'])
        self.assertEqual(rc, 0)
        listed = json.loads(mock_print.call_args.args[0])
        self.assertEqual(listed['full'], list(tvm.GATE_ORDER))
        self.assertEqual(listed['canary'], list(tvm.CANARY_GATES))

    def test_qemu_clean_no_reboot_exit_is_guest_failure_and_day_zero_timeout_is_install_error(self):
        eof_cls = vm_harness.VM_EOF[0] if vm_harness.VM_EOF else EOFError

        class LazyReapProc:
            """Mimics real pexpect 4.9: exitstatus stays None until isalive() reaps child."""
            def __init__(self, final_exit: int, polls_before_exit: int = 0) -> None:
                self.exitstatus = None
                self.signalstatus = None
                self._final_exit = final_exit
                self._polls_remaining = polls_before_exit
                self.isalive_calls = 0

            def isalive(self) -> bool:
                self.isalive_calls += 1
                if self._polls_remaining > 0:
                    self._polls_remaining -= 1
                    return True
                self.exitstatus = self._final_exit
                return False

        vm = Mock()
        vm.process = LazyReapProc(final_exit=0, polls_before_exit=1)
        # Clean exitstatus=0 populated only after isalive() reaps -> guest failure, NOT InfraError.
        tvm.check_vm_failure(vm, eof_cls('eof'))
        self.assertGreaterEqual(vm.process.isalive_calls, 2)

        vm.process = LazyReapProc(final_exit=1)
        with self.assertRaises(tvm.InfraError):
            tvm.check_vm_failure(vm, eof_cls('eof'))
        self.assertGreaterEqual(vm.process.isalive_calls, 1)

        vm_live = Mock()
        vm_live.disk_serial = 'QA-DISK-1'
        vm_live.process = Mock()
        vm_live.process.isalive.return_value = True
        vm_live.test_keys = None
        vm_live.run_stdout.side_effect = TimeoutError('installer hung')
        with self.assertRaises(tvm.InstallError):
            tvm.install_arch_from_iso(vm_live, encrypted=False, repo_server=None, rolling=False)

        # Clean -no-reboot guest crash during day-zero install also classifies as InstallError.
        vm_crash = Mock()
        vm_crash.disk_serial = 'QA-DISK-1'
        vm_crash.process = LazyReapProc(final_exit=0, polls_before_exit=1)
        vm_crash.test_keys = None
        vm_crash.run_stdout.side_effect = eof_cls('eof')
        with self.assertRaises(tvm.InstallError):
            tvm.install_arch_from_iso(vm_crash, encrypted=False, repo_server=None, rolling=False)
        self.assertGreaterEqual(vm_crash.process.isalive_calls, 2)

        # Same-day optional-only generation bump passes archive_url + include_cybexos without false hold.
        vm_same = Mock()
        with (patch.object(tvm, 'installed_packages', return_value={'linux': '6.18.0-1', 'cybexos-system': '1.0-1'}),
              patch.object(tvm, 'synced_arch_packages', return_value={'linux': '6.18.0-1', 'cybexos-system': '1.0-1'}) as sync_mock):
            res = tvm.upgraded_package(
                vm_same, {'linux': '6.18.0-1', 'cybexos-system': '1.0-1'},
                archive_url='https://archive.archlinux.org/repos/2026/12/19',
                include_cybexos=True,
            )
        sync_mock.assert_called_once_with(
            vm_same, 'https://archive.archlinux.org/repos/2026/12/19', include_cybexos=True,
        )
        self.assertEqual(res['availableUpgrades'], 'none')

        # synced_arch_packages preserves pacman repo precedence ([core]/[extra] over [cybexos]).
        captured = {}

        def _capture_json(cmd, **kwargs):
            captured['cmd'] = cmd
            return {}

        vm_prec = Mock()
        vm_prec.run_json.side_effect = _capture_json
        tvm.synced_arch_packages(
            vm_prec, 'https://archive.archlinux.org/repos/2026/12/19', include_cybexos=True,
        )
        script = captured['cmd'].split("<<'PY'\n", 1)[1].rsplit('\nPY', 1)[0]
        # Execute the pacman -Sl parsing tail directly with duplicate names across extra & cybexos.
        tail = script[script.index('lines = '):]
        sample_lines = (
            'core linux 6.18.1-1\n'
            'extra wayfreeze 0.2.0-1\n'
            'cybexos wayfreeze 0.1.9-1\n'
            'cybexos cybexos-system 1.0.72-1\n'
        )
        out = []
        ns = {
            'json': json,
            'subprocess': SimpleNamespace(check_output=lambda *a, **kw: sample_lines),
            'print': out.append,
        }
        exec(tail, ns)
        parsed = json.loads(out[0])
        self.assertEqual(parsed['wayfreeze'], '0.2.0-1')
        self.assertEqual(parsed['cybexos-system'], '1.0.72-1')
        self.assertEqual(parsed['linux'], '6.18.1-1')


if __name__ == '__main__':
    unittest.main()
