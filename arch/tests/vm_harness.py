"""Reusable QEMU/KVM + OVMF UEFI harness for disposable Arch Linux VM qualification.

All VM disks, OVMF NVRAM copies, QMP sockets, logs, TMPDIR, and XDG_RUNTIME_DIR
stay strictly inside the caller's `--work-dir` (or `$AGENT_RESOURCE_WORKSPACE`),
never `/run/user/<uid>`. Cleanup is guaranteed through context managers and
`finally` blocks.
"""
from __future__ import annotations

import base64
from concurrent.futures import ThreadPoolExecutor
import contextlib
from contextlib import contextmanager
from dataclasses import dataclass, field
from datetime import UTC, datetime
import functools
import hashlib
import http.client
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import runpy
import shlex
import shutil
import socket
import ssl
import subprocess
import tarfile
import tempfile
import threading
import time
from typing import Any
import urllib.parse
import urllib.request

try:
    import pexpect
except ImportError:  # pragma: no cover - optional for unit tests without VM execution
    pexpect = None  # type: ignore[assignment]

VM_EOF = (EOFError, pexpect.EOF) if pexpect else (EOFError,)

DEFAULT_PASSWORD = 'Cybexos8!'
DEFAULT_USERNAME = 'cybexqa'
ARCHIVE = 'https://archive.archlinux.org/repos/'
FAST_MIRROR = 'https://geo.mirror.pkgbuild.com'
# pacman gives a download up after ten silent seconds. Arch's archive can be
# silent for longer, even before its first byte: the relay asks again after
# three seconds, then waits longer each round, and never gives up with pacman.
STALL_SECONDS = 3
PATIENCE_SECONDS = 60
RELAY_ATTEMPTS = 16
# A guest that hangs up after this much silence was let down by the network.
SILENT_SECONDS = 8
PACKAGE = re.compile(r'\.pkg\.tar\.[a-z0-9]+(?:\.sig)?$')
CANARY_USER_AGENT = 'CybexOS-Updater/1'
MIRROR_SUFFIX = '/$repo/os/$arch'
UNIX_PATH_SAFE_LIMIT = 100

OVMF_SEARCH_DIRS = (
    Path('/usr/share/edk2/x64'),
    Path('/usr/share/OVMF'),
    Path('/usr/share/ovmf/x64'),
    Path('/run/libvirt/nix-ovmf'),
)

OVMF_CODE_NAMES = ('OVMF_CODE.4m.fd', 'OVMF_CODE.fd', 'OVMF_CODE.secboot.fd')
OVMF_VARS_NAMES = ('OVMF_VARS.4m.fd', 'OVMF_VARS.fd')

KEY_MAP = {
    '-': 'minus',
    '!': 'shift-1',
    '@': 'shift-2',
    '#': 'shift-3',
    '$': 'shift-4',
    '%': 'shift-5',
    '^': 'shift-6',
    '&': 'shift-7',
    '*': 'shift-8',
    '(': 'shift-9',
    ')': 'shift-0',
    '_': 'shift-minus',
    '=': 'equal',
    '+': 'shift-equal',
    '.': 'dot',
    ',': 'comma',
    '/': 'slash',
    ':': 'shift-semicolon',
    ';': 'semicolon',
    ' ': 'spc',
}


class HarnessError(RuntimeError):
    """Base error for Arch VM harness operations."""


class InfraError(HarnessError):
    """The host or VM harness failed before a guest result was available."""


class BaselineError(InfraError):
    """The previous passing installation could not be prepared or verified."""


class GuestCommandError(HarnessError):
    """A command executed inside the disposable guest exited non-zero."""

    def __init__(self, script: str, returncode: int, output: str) -> None:
        self.script = script
        self.returncode = returncode
        self.output = output
        super().__init__(
            f'Guest command failed (exit {returncode}): {script[:160]}\n{output[-4000:]}'
        )


def resolve_work_dir(
    work_dir: str | Path | None = None,
    *,
    env: dict[str, str] | None = None,
) -> Path | None:
    """Resolve the managed workspace parent from `--work-dir` or `$AGENT_RESOURCE_WORKSPACE`."""
    if work_dir is not None:
        return Path(work_dir).expanduser().resolve()
    source_env = os.environ if env is None else env
    lease_ws = source_env.get('AGENT_RESOURCE_WORKSPACE', '').strip()
    if lease_ws:
        return Path(lease_ws).expanduser().resolve()
    return None


def find_ovmf(
    ovmf_dir: str | Path | None = None,
    *,
    env: dict[str, str] | None = None,
    search_dirs: tuple[Path, ...] = OVMF_SEARCH_DIRS,
) -> tuple[Path, Path]:
    """Locate read-only OVMF_CODE and template OVMF_VARS firmware images."""
    source_env = os.environ if env is None else env
    candidates: list[Path] = []
    if ovmf_dir is not None:
        candidates.append(Path(ovmf_dir))
    elif env_dir := source_env.get('CYBEXOS_OVMF', '').strip():
        candidates.append(Path(env_dir))
    candidates.extend(search_dirs)

    for directory in candidates:
        if not directory.is_dir():
            continue
        code = next((directory / name for name in OVMF_CODE_NAMES if (directory / name).is_file()),
                    None)
        vars_file = next(
            (directory / name for name in OVMF_VARS_NAMES if (directory / name).is_file()),
            None,
        )
        if code is not None and vars_file is not None:
            return code, vars_file
    searched = ', '.join(str(d) for d in candidates)
    raise HarnessError(f'OVMF UEFI firmware (OVMF_CODE/OVMF_VARS) not found in: {searched}')


class VMWorkspace:
    """Private workspace holding VM disks, OVMF vars, QMP socket, TMPDIR, and XDG_RUNTIME_DIR.

    Ensures nothing writes to `/run/user/<uid>` and cleans up all owned files
    on exit (including on exceptions) unless `keep_artifacts=True`.
    """

    def __init__(
        self,
        work_dir: str | Path | None = None,
        *,
        prefix: str = 'arch-vm-',
        keep_artifacts: bool = False,
        env: dict[str, str] | None = None,
    ) -> None:
        parent = resolve_work_dir(work_dir, env=env)
        if parent is not None:
            parent.mkdir(parents=True, exist_ok=True)
        self.parent = parent
        self.keep_artifacts = keep_artifacts
        self.root = Path(tempfile.mkdtemp(prefix=prefix, dir=parent))
        self.tmp_dir = self.root / 'tmp'
        self.xdg_runtime_dir = self.root / 'xdg'
        self.disks_dir = self.root / 'disks'
        self.logs_dir = self.root / 'logs'
        self.qmp_socket = self.root / 'q.sock'
        self.ovmf_vars = self.root / 'ovmf-vars.fd'
        self._cleaned = False

        self.tmp_dir.mkdir(mode=0o700, exist_ok=True)
        self.xdg_runtime_dir.mkdir(mode=0o700, exist_ok=True)
        self.disks_dir.mkdir(mode=0o755, exist_ok=True)
        self.logs_dir.mkdir(mode=0o755, exist_ok=True)

    def child_env(self, base_env: dict[str, str] | None = None) -> dict[str, str]:
        """Return an isolated subprocess environment pointing TMPDIR/XDG_RUNTIME_DIR here."""
        merged = dict(os.environ if base_env is None else base_env)
        merged['TMPDIR'] = str(self.tmp_dir)
        merged['TEMP'] = str(self.tmp_dir)
        merged['TMP'] = str(self.tmp_dir)
        merged['XDG_RUNTIME_DIR'] = str(self.xdg_runtime_dir)
        return merged

    def prepare_ovmf_vars(self, template_vars: Path) -> Path:
        """Copy OVMF_VARS into this workspace so host firmware stays untouched."""
        if not self.ovmf_vars.exists():
            shutil.copyfile(template_vars, self.ovmf_vars)
        return self.ovmf_vars

    def cleanup(self) -> None:
        """Remove owned temporary files unless artifact retention was requested."""
        if self._cleaned:
            return
        self._cleaned = True
        if self.keep_artifacts:
            return
        shutil.rmtree(self.root, ignore_errors=True)

    def __enter__(self) -> VMWorkspace:
        return self

    def __exit__(self, *_exc: object) -> None:
        self.cleanup()


@dataclass(frozen=True)
class VMConfig:
    """Declarative QEMU/KVM configuration for an Arch qualification VM."""

    disk: Path
    ovmf_code: Path
    ovmf_vars: Path
    qmp_socket: Path
    iso: Path | None = None
    memory_mib: int = 8192
    cpus: int = 4
    display: tuple[int, int] = (1280, 800)
    disk_serial: str = 'CYBEXOS-ARCH-QA'
    shared_dir: Path | None = None
    shared_tag: str = 'cybexos-share'
    use_kvm: bool | None = None
    require_kvm: bool = False
    extra_qemu_args: tuple[str, ...] = field(default_factory=tuple)


def kvm_available(device: str = '/dev/kvm') -> bool:
    """Return True when KVM acceleration is readable and writable."""
    return os.access(device, os.R_OK | os.W_OK)


def build_qemu_command(
    config: VMConfig,
    *,
    qmp_bind_path: str | None = None,
    qemu_binary: str = 'qemu-system-x86_64',
) -> list[str]:
    """Construct the QEMU command line for a UEFI Arch Linux VM."""
    use_kvm = kvm_available() if config.use_kvm is None else config.use_kvm
    if config.require_kvm and not use_kvm:
        raise HarnessError('/dev/kvm is unavailable; Arch VM qualification requires KVM')
    qmp_target = qmp_bind_path if qmp_bind_path is not None else str(config.qmp_socket)
    args = [
        qemu_binary,
        '-no-user-config',
        '-machine', 'q35',
        '-accel', 'kvm' if use_kvm else 'tcg,thread=multi',
        '-cpu', 'host' if use_kvm else 'max',
        '-m', str(config.memory_mib),
        '-smp', str(config.cpus),
        '-drive', f'if=pflash,format=raw,readonly=on,file={config.ovmf_code}',
        '-drive', f'if=pflash,format=raw,file={config.ovmf_vars}',
        '-drive', f'file={config.disk},if=none,id=systemdisk,format=qcow2',
        '-device', f'virtio-blk-pci,drive=systemdisk,serial={config.disk_serial}',
        '-netdev', 'user,id=net',
        '-device', 'virtio-net-pci,netdev=net',
        '-device', f'virtio-vga,xres={config.display[0]},yres={config.display[1]}',
        '-device', 'qemu-xhci',
        '-device', 'usb-tablet',
        '-display', 'none',
        '-serial', 'stdio',
        '-no-reboot',
        '-qmp', f'unix:{qmp_target},server=on,wait=off',
    ]
    if config.iso is not None:
        args.extend(['-cdrom', str(config.iso), '-boot', 'd'])
    if config.shared_dir is not None:
        args.extend([
            '-fsdev',
            f'local,id=share0,path={config.shared_dir},security_model=none',
            '-device',
            f'virtio-9p-pci,fsdev=share0,mount_tag={config.shared_tag}',
        ])
    args.extend(config.extra_qemu_args)
    return args


def _connect_unix_socket(path: Path, timeout: float) -> socket.socket:
    """Connect to an AF_UNIX socket even when the workspace path exceeds 100 bytes."""
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    sock.settimeout(timeout)
    raw = str(path)
    if len(raw.encode('utf-8')) <= UNIX_PATH_SAFE_LIMIT:
        try:
            sock.connect(raw)
        except OSError:
            sock.close()
            raise
        return sock

    dir_fd = os.open(path.parent, os.O_RDONLY | os.O_DIRECTORY)
    try:
        sock.connect(f'/proc/self/fd/{dir_fd}/{path.name}')
    except OSError:
        sock.close()
        raise
    finally:
        os.close(dir_fd)
    return sock


class QMPClient:
    """Minimal QEMU Machine Protocol client over a workspace-local Unix socket."""

    def __init__(self, socket_path: Path, *, timeout: float = 30.0) -> None:
        self.socket_path = Path(socket_path)
        self.timeout = timeout
        self._sock: socket.socket | None = None
        self._stream: Any = None
        self.greeting: dict[str, Any] = {}

    def connect(self, *, wait_seconds: float = 15.0) -> QMPClient:
        deadline = time.monotonic() + wait_seconds
        last_error: OSError | None = None
        while True:
            try:
                self._sock = _connect_unix_socket(self.socket_path, self.timeout)
                break
            except OSError as error:
                last_error = error
                if time.monotonic() >= deadline:
                    raise HarnessError(
                        f'Could not connect to QMP socket {self.socket_path}: {last_error}'
                    ) from last_error
                time.sleep(0.1)
        self._stream = self._sock.makefile('rwb', buffering=0)
        line = self._stream.readline()
        if not line:
            self.close()
            raise HarnessError('QMP socket closed before greeting')
        self.greeting = json.loads(line)
        self.execute('qmp_capabilities')
        return self

    def execute(self, command: str, arguments: dict[str, Any] | None = None) -> Any:
        if self._stream is None:
            raise HarnessError('QMP client is not connected')
        payload: dict[str, Any] = {'execute': command}
        if arguments:
            payload['arguments'] = arguments
        self._stream.write((json.dumps(payload) + '\n').encode('utf-8'))
        while True:
            raw = self._stream.readline()
            if not raw:
                raise HarnessError(f'QMP connection closed during {command}')
            message = json.loads(raw)
            if 'event' in message:
                continue
            if 'error' in message:
                raise HarnessError(f'QMP {command} failed: {message["error"]}')
            if 'return' in message:
                return message['return']

    def send_key(self, key: str) -> None:
        self.execute('human-monitor-command', {'command-line': f'sendkey {key}'})

    def type_text(self, text: str, *, delay: float = 0.05) -> None:
        for char in text:
            mapped = KEY_MAP.get(char, f'shift-{char.lower()}' if char.isupper() else char)
            self.send_key(mapped)
            if delay > 0:
                time.sleep(delay)

    def screendump(self, output_path: Path) -> Path:
        """Capture the VM framebuffer to `output_path` (converts PPM->PNG if `.png`)."""
        dest = Path(output_path)
        dest.parent.mkdir(parents=True, exist_ok=True)
        if dest.suffix.lower() == '.ppm':
            self.execute('screendump', {'filename': str(dest)})
            return dest
        ppm = dest.with_suffix('.ppm')
        try:
            self.execute('screendump', {'filename': str(ppm)})
            try:
                from PIL import Image
            except ImportError:
                return ppm
            with Image.open(ppm) as image:
                image.save(dest)
            return dest
        finally:
            if dest.exists() and ppm.exists() and ppm != dest:
                ppm.unlink(missing_ok=True)

    def force_power_off(self) -> None:
        """Cut power instantly via QMP `quit` (simulates sudden power loss)."""
        try:
            self.execute('quit')
        except HarnessError:
            # QEMU often closes the socket immediately on quit.
            pass

    def system_reset(self) -> None:
        """Trigger a hard hardware reset via QMP."""
        self.execute('system_reset')

    def inject_nmi(self) -> None:
        """Inject a non-maskable interrupt into the guest."""
        self.execute('inject-nmi')

    def close(self) -> None:
        if self._stream is not None:
            try:
                self._stream.close()
            except OSError:
                pass
            self._stream = None
        if self._sock is not None:
            try:
                self._sock.close()
            except OSError:
                pass
            self._sock = None

    def __enter__(self) -> QMPClient:
        return self.connect()

    def __exit__(self, *_exc: object) -> None:
        self.close()


def create_qcow2(
    path: Path,
    size: str = '70G',
    *,
    backing_file: Path | None = None,
    env: dict[str, str] | None = None,
) -> Path:
    """Create a disposable qcow2 disk or copy-on-write overlay."""
    path.parent.mkdir(parents=True, exist_ok=True)
    cmd = ['qemu-img', 'create', '-f', 'qcow2']
    if backing_file is not None:
        cmd.extend(['-F', 'qcow2', '-b', str(backing_file.resolve()), str(path)])
    else:
        cmd.extend([str(path), size])
    subprocess.run(cmd, check=True, capture_output=True, text=True, env=env)
    return path


def save_disk_snapshot(disk: Path, name: str, *, env: dict[str, str] | None = None) -> None:
    """Save an internal qcow2 snapshot while the VM is stopped."""
    subprocess.run(
        ['qemu-img', 'snapshot', '-c', name, str(disk)],
        check=True, capture_output=True, text=True, env=env,
    )


def restore_disk_snapshot(disk: Path, name: str, *, env: dict[str, str] | None = None) -> None:
    """Restore an internal qcow2 snapshot while the VM is stopped."""
    subprocess.run(
        ['qemu-img', 'snapshot', '-a', name, str(disk)],
        check=True, capture_output=True, text=True, env=env,
    )


def _safe_relative_subpath(root: Path, url_path: str) -> Path | None:
    decoded = urllib.parse.unquote(url_path.lstrip('/'))
    if not decoded or '\x00' in decoded:
        return None
    parts = Path(decoded).parts
    if any(part in ('', '.', '..') for part in parts):
        return None
    candidate = (root / Path(*parts)).resolve()
    root_resolved = root.resolve()
    try:
        candidate.relative_to(root_resolved)
    except ValueError:
        return None
    return candidate


def database_packages(path: Path):
    """(name, version, file name) of every package in a pacman database."""
    with tarfile.open(path) as archive:
        for member in archive:
            if member.name.endswith('/desc'):
                fields = archive.extractfile(member).read().decode().split('\n\n')
                values = dict(field.strip().split('\n', 1) for field in fields if '\n' in field.strip())
                yield values['%NAME%'], values['%VERSION%'], values['%FILENAME%']


class _Fetch:
    """One file on its way from Arch into the relay's cache.

    It is downloaded once, whoever asks for it, and goes on when a guest gives
    up waiting: the next try finds what has arrived, or all of it.
    """

    def __init__(self, sources: list[str], rel_path: str, file: Path) -> None:
        self.sources, self.rel_path, self.file = list(sources), rel_path, file
        self.partial = file.with_name(file.name + '.part')
        self.status: int | None = None
        self.length: int | None = None
        self.total, self.over = 0, False
        self.heard = time.monotonic()
        self.changed = threading.Condition()
        self.thread = threading.Thread(target=self._run, daemon=True)
        self.partial.touch()
        self.thread.start()

    def _run(self) -> None:
        try:
            with self.partial.open('wb') as out:
                for attempt in range(RELAY_ATTEMPTS):
                    if attempt >= len(self.sources):
                        time.sleep(min(attempt, 10) * STALL_SECONDS / 15)
                    patience = min(STALL_SECONDS * 2 ** (attempt // len(self.sources)), PATIENCE_SECONDS)
                    source = self.sources[attempt % len(self.sources)]
                    try:
                        if self._attempt(source, patience, out):
                            return
                    except (OSError, http.client.HTTPException):
                        continue
        finally:
            with self.changed:
                self.over = True
                self.changed.notify_all()
            self.partial.unlink(missing_ok=True)

    def _attempt(self, source: str, patience: float, out: Any) -> bool:
        """One request, from where the last one stopped. True when there is no more to ask."""
        parsed = urllib.parse.urlsplit(source.rstrip('/') + '/' + self.rel_path.lstrip('/'))
        connect = (functools.partial(http.client.HTTPSConnection, context=ssl.create_default_context())
                   if parsed.scheme == 'https' else http.client.HTTPConnection)
        conn = connect(parsed.hostname, parsed.port, timeout=patience)
        try:
            conn.request('GET', parsed.path, headers={'Range': f'bytes={self.total}-'} if self.total else {})
            resp = conn.getresponse()
            if resp.status not in (200, 206):
                if len(self.sources) > 1:
                    self.sources.remove(source)
                    return False
                if resp.status >= 500 or resp.status == 429:
                    return False
                with self.changed:
                    self.status = resp.status
                return True
            if self.total and resp.status != 206:
                return False  # it would start over
            length = resp.getheader('Content-Length')
            with self.changed:
                self.status, self.heard = 200, time.monotonic()
                if self.length is None and length is not None:
                    self.length = self.total + int(length)
                self.changed.notify_all()
            while chunk := resp.read1(65536):
                out.write(chunk)
                out.flush()
                with self.changed:
                    self.total += len(chunk)
                    self.heard = time.monotonic()
                    self.changed.notify_all()
        finally:
            conn.close()
        if self.length is not None and self.total < self.length:
            return False
        os.replace(self.partial, self.file)
        return True


class _RepoProxyHandler(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    timeout = 120

    def log_message(self, _format: str, *_args: object) -> None:
        pass

    def do_GET(self) -> None:
        self._serve()

    do_HEAD = do_GET

    def _refuse(self) -> None:
        self._send(405, b'', [('Allow', 'GET, HEAD')])
        self.server.record(self.command, self.path, 'refused', 405)

    do_POST = do_PUT = do_PATCH = do_DELETE = _refuse

    def _send(self, status: int, body: bytes, headers: list[tuple[str, str]] = ()) -> None:
        self.send_response(status)
        for name, value in headers:
            self.send_header(name, value)
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        if self.command != 'HEAD' and body:
            self.wfile.write(body)

    def _serve_file(self, root: Path, rel_path: str, route_name: str) -> None:
        target = _safe_relative_subpath(root, rel_path)
        if target is None or not target.is_file():
            self._send(404, b'Not Found\n', [('Content-Type', 'text/plain')])
            self.server.record(self.command, self.path, route_name, 404)
            return
        content_type = (
            'application/json; charset=utf-8'
            if target.suffix == '.json' else 'application/octet-stream'
        )
        data = target.read_bytes()
        self._send(200, data, [('Content-Type', content_type)])
        self.server.record(self.command, self.path, route_name, 200)

    def _proxy_mirror(self, rel_path: str, mirror: str | None = None) -> None:
        mirror = mirror or self.server.mirror_url
        if not mirror:
            self._send(404, b'Mirror proxy not configured\n', [('Content-Type', 'text/plain')])
            self.server.record(self.command, self.path, 'mirror', 404)
            return
        # Archive snapshots contain packages, but no live bootstrap tarball.
        if mirror.startswith(ARCHIVE) and rel_path.startswith('iso/latest/'):
            mirror = FAST_MIRROR
        parsed = urllib.parse.urlsplit(mirror.rstrip('/') + '/' + rel_path.lstrip('/'))
        if parsed.scheme not in ('http', 'https') or not parsed.hostname:
            self._send(502, b'Invalid upstream mirror URL\n', [('Content-Type', 'text/plain')])
            self.server.record(self.command, self.path, 'mirror', 502)
            return
        found = self.server.fetch(mirror, rel_path)
        if isinstance(found, _Fetch):
            with found.changed:
                while found.status is None and not found.over:
                    found.changed.wait(1)
                    if found.status is None and self._hung_up():
                        self._let_down(found)
                        return
            if found.status != 200:
                status = found.status or 502
                self._send(status, b'' if found.status else b'Upstream mirror error\n')
                self.server.record(self.command, self.path, 'mirror', status)
                return
        self._stream(found)

    def _stream(self, found: _Fetch | Path) -> None:
        """A cached file, or one that is still arriving, from the byte the guest asks for."""
        fetch = found if isinstance(found, _Fetch) else None
        try:
            stream = (fetch.partial if fetch else found).open('rb')
        except FileNotFoundError:  # it has just arrived, or never will
            if not fetch.file.is_file():
                self._send(502, b'Upstream mirror error\n')
                return
            stream, fetch = fetch.file.open('rb'), None
        with stream:
            length = fetch.length if fetch else os.fstat(stream.fileno()).st_size
            asked = re.fullmatch(r'bytes=(\d+)-', self.headers.get('Range') or '')
            start = int(asked[1]) if asked and length is not None and int(asked[1]) < length else 0
            self.send_response(206 if start else 200)
            self.send_header('Content-Type', 'application/octet-stream')
            if length is not None:
                self.send_header('Content-Length', str(length - start))
            if start:
                self.send_header('Content-Range', f'bytes {start}-{length - 1}/{length}')
            self.send_header('Connection', 'close')
            self.end_headers()
            self.close_connection = True
            if self.command == 'HEAD':
                self.server.record(self.command, self.path, 'mirror', 200)
                return
            sent = start
            stream.seek(start)
            while length is None or sent < length:
                if fetch:
                    with fetch.changed:
                        while fetch.total <= sent and not fetch.over:
                            fetch.changed.wait(1)
                            if fetch.total <= sent and self._hung_up():
                                self._let_down(fetch)
                                return
                chunk = stream.read(65536)
                if not chunk:
                    break
                try:
                    self.wfile.write(chunk)
                except OSError:
                    if fetch:
                        self._let_down(fetch)
                    return
                sent += len(chunk)
            self.server.record(self.command, self.path, 'mirror', 200 if length is None or sent == length else 502)

    def _hung_up(self) -> bool:
        """The guest closed its side: a silent download would otherwise wait for nobody."""
        try:
            self.connection.settimeout(0.01)
            return self.connection.recv(1) == b''
        except (TimeoutError, ssl.SSLWantReadError):
            return False
        except OSError:
            return True
        finally:
            with contextlib.suppress(OSError):
                self.connection.settimeout(self.timeout)

    def _let_down(self, fetch: _Fetch) -> None:
        silence = time.monotonic() - fetch.heard
        if silence >= SILENT_SECONDS:
            self.server.silences.append(f'{fetch.rel_path} ({silence:.0f} s)')
        self.server.record(self.command, self.path, 'mirror', 499)

    def _serve(self) -> None:
        parsed = urllib.parse.urlsplit(self.path)
        path = parsed.path.removeprefix('/arch')
        generation = re.fullmatch(r'/(?:beta|stable)/gen/([12])/x86_64/([^/]+)', path)
        if generation and self.server.repo_dir is not None:
            repo = self.server.baseline_repo_dir if generation[1] == '1' else self.server.repo_dir
            self._serve_file(repo or self.server.repo_dir, generation[2], 'repo')
            return
        if self.server.canary_channel:
            channel = self.server.canary_channel
            # Serve the pinned offline manifest during install and staging.
            # A manual trial without a local pin still reads the live channel.
            local = self.server.channels_dir and (self.server.channels_dir / f'{channel}.json').is_file()
            if ((path == f'/channels/{channel}.json' and not local)
                    or re.fullmatch(rf'/{channel}/gen/[1-9][0-9]*/x86_64/[a-zA-Z0-9@_+.:%~-]+', path)):
                self._proxy_mirror(path, 'https://download.cybex.net/arch')
                return
        if path == '/health':
            self._send(200, b'ok\n', [('Content-Type', 'text/plain')])
            self.server.record(self.command, self.path, 'health', 200)
            return
        if path.startswith('/channels/') and self.server.channels_dir is not None:
            self._serve_file(self.server.channels_dir, path[len('/channels/'):], 'channel')
            return
        if path.startswith('/repo/') and self.server.repo_dir is not None:
            self._serve_file(self.server.repo_dir, path[len('/repo/'):], 'repo')
            return
        if path.startswith('/baseline-repo/') and self.server.baseline_repo_dir is not None:
            self._serve_file(self.server.baseline_repo_dir, path[len('/baseline-repo/'):], 'repo')
            return
        if path.startswith('/baseline/'):
            self._proxy_mirror(path[len('/baseline/'):], self.server.baseline_url)
            return
        if path.startswith('/mirror/'):
            self._proxy_mirror(path[len('/mirror/'):])
            return
        if self.server.repo_dir is not None:
            self._serve_file(self.server.repo_dir, path.lstrip('/'), 'repo')
            return
        self._send(404, b'Not Found\n', [('Content-Type', 'text/plain')])
        self.server.record(self.command, self.path, 'miss', 404)


def archive_snapshot(mirror_url: str | None = None) -> str:
    """Return a dated archive root for the VM-only signed snapshot pin."""
    if not mirror_url:
        return ARCHIVE + datetime.now(UTC).strftime('%Y/%m/%d')
    root = mirror_url.rstrip('/').removesuffix(MIRROR_SUFFIX)
    if not re.fullmatch(re.escape(ARCHIVE) + r'[0-9]{4}/[0-9]{2}/[0-9]{2}', root):
        raise ValueError('A canary needs a dated Arch Linux Archive snapshot')
    datetime.strptime(root.removeprefix(ARCHIVE), '%Y/%m/%d')
    return root


def prepare_canary_baseline(staging: Path, channel: str, mirror_url: str, cache: Path) -> str:
    """Pin the candidate and materialize the last passing pair, if available."""
    from cybexos import trust

    target = archive_snapshot(mirror_url)
    fetcher = trust.Fetcher(staging / 'fetch', user_agent=CANARY_USER_AGENT)
    prefix = f'{trust.ARCH_BASE}/channels/{channel}'
    raw = fetcher.get(prefix + '.json')
    candidate = trust.verify_arch_manifest(raw, channel=channel, keys=dict(trust.TRUSTED_KEYS))
    if candidate['hold']:
        raise HarnessError('Offline repository hold is active')
    (staging / 'candidate.json').write_bytes(raw)
    try:
        history = fetcher.get(prefix + '-hold.json')
    except trust.EndpointNotFound:
        return ''
    # Even after a prolonged outage the signature authenticates history.
    # Never present an expired or held record to the installer as a clearance.
    hold = trust._arch_hold_publication(history, channel=channel, keys=dict(trust.ARCH_CANARY_KEYS))
    previous = hold['testedSnapshotUrl'] or hold.get('lastTestedSnapshotUrl')
    if not previous:
        return ''
    if archive_snapshot(previous) > target:
        raise HarnessError('Requested snapshot predates the last passing canary')

    passed_repo = hold.get('lastTestedRepoUrl' if hold['hold'] else 'testedRepoUrl')
    if (archive_snapshot(previous) == target
            and passed_repo
            and passed_repo.rstrip('/') == candidate['repoUrl'].rstrip('/')):
        return ''
    try:
        _materialize_baseline(staging, channel, cache, previous, passed_repo, candidate, raw, fetcher)
    except BaselineError:
        raise
    except Exception as error:
        raise BaselineError(f'Cannot reconstruct the passing Arch baseline: {error}') from error
    return archive_snapshot(previous)


def _materialize_baseline(staging, channel, cache, previous, passed_repo, candidate, raw, fetcher):
    from cybexos import trust

    # A same-day rerun may have passed a different generation since the cache
    # was saved. The signed pair takes precedence over that stale cache.
    # Use `_arch_publication` (signature + schema + hashes without wall-clock expiry)
    # so a hold streak longer than 90 days can still reconstruct the last passing baseline.
    cached = cache / f'{trust.arch_snapshot_date(previous)}.json'
    manifest = None
    if cached.is_file():
        cached_raw = cached.read_bytes()
        cached_manifest = trust._arch_publication(
            cached_raw, channel=channel, keys=dict(trust.TRUSTED_KEYS),
        )
        if not passed_repo or cached_manifest['repoUrl'].rstrip('/') == passed_repo.rstrip('/'):
            manifest, raw = cached_manifest, cached_raw
    if manifest is None:
        if not passed_repo:
            raise BaselineError('Missing repository identity for the last passing Arch snapshot')
        repo_url = passed_repo.rstrip('/')
        if repo_url == candidate['repoUrl'].rstrip('/'):
            manifest = candidate
        else:
            # build-manifest.json is unsigned. Only the archived offline
            # envelope can authenticate the old database and package hashes.
            raw = fetcher.get(repo_url + '/manifest.json')
            manifest = trust._arch_publication(
                raw, channel=channel, keys=dict(trust.TRUSTED_KEYS),
            )
            if manifest['repoUrl'].rstrip('/') != repo_url:
                raise BaselineError('Archived generation differs from the last passing repository')
    if manifest['hold'] or manifest['serial'] > candidate['serial']:
        raise BaselineError('Invalid baseline repository generation')
    baseline = staging / 'baseline'
    repo = baseline / 'repo'
    repo.mkdir(parents=True)
    hashes = {'cybexos.db': manifest['dbSha256'], 'cybexos.db.sig': manifest['dbSigSha256']}
    hashes.update({name: item['sha256'] for name, item in manifest['packages'].items()})
    # pacman also downloads each package's detached signature. The manifest has no hash for those: the package
    # itself is checked here, and pacman checks its signature against cybexos-keyring, as on a real machine.
    hashes.update({name + '.sig': None for name in manifest['packages']})
    for name, expected in hashes.items():
        url = manifest['repoUrl'].rstrip('/') + '/' + name
        path = repo / name
        request = urllib.request.Request(url, headers={'User-Agent': CANARY_USER_AGENT})
        with urllib.request.urlopen(request, timeout=120) as response, path.open('xb') as dest:
            trust.https(response.url, trust.HOSTS)
            shutil.copyfileobj(response, dest)
        if expected is None:
            continue
        with path.open('rb') as src:
            if hashlib.file_digest(src, 'sha256').hexdigest() != expected:
                raise BaselineError(f'Baseline digest mismatch for {name}')
    create_canary_trial(baseline, channel, previous)
    if trust._arch_timestamp(manifest['expiresAt']) <= time.time() + 6 * 3600:
        # Historical baseline passed offline signature & hash checks on the host,
        # but its 90-day expiresAt has elapsed (or is within 6h of expiring during
        # installation). Re-sign a disposable VM-only envelope with identical
        # generation identity & hashes so cybexos-install keeps strict freshness
        # checks intact; real TRUSTED_KEYS are restored on next boot.
        import sys
        sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'release'))
        from r2_manifest import build_arch_manifest, sign_arch_manifest

        rel_key = baseline / 'baseline-rel.key'
        try:
            subprocess.run(['openssl', 'genpkey', '-algorithm', 'ED25519', '-out', rel_key], check=True)
            rel_pub = subprocess.check_output(['openssl', 'pkey', '-in', rel_key, '-pubout'], text=True)
            trust_keys_path = baseline / 'trust-keys.json'
            vm_keys = json.loads(trust_keys_path.read_text(encoding='utf-8'))
            vm_keys['baseline-rel-1'] = rel_pub
            refreshed = build_arch_manifest(
                channel=channel,
                serial=manifest['serial'],
                db_sha256=manifest['dbSha256'],
                db_sig_sha256=manifest['dbSigSha256'],
                packages=manifest['packages'],
                repo_url=manifest['repoUrl'],
                hold=False,
                hold_reason=None,
            )
            raw = sign_arch_manifest(
                refreshed, key_id='baseline-rel-1', private_key_path=rel_key, keys=vm_keys,
            )
            trust_keys_path.write_text(json.dumps(vm_keys), encoding='utf-8')
        finally:
            rel_key.unlink(missing_ok=True)
    (baseline / 'channels' / f'{channel}.json').write_bytes(raw)


def create_canary_trial(output: Path, channel: str, mirror_url: str, *, serial: int = 1) -> None:
    """Let an isolated trial test the requested mirror even when yesterday's is held.

    The guest still authenticates the real offline generation. Only its daily
    hold is local, pinned to the exact snapshot the workflow will advertise.
    """
    import sys
    sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'release'))
    from r2_manifest import TRUSTED_KEYS, build_arch_hold, sign_arch_hold

    snapshot = archive_snapshot(mirror_url) + MIRROR_SUFFIX
    key = output / 'trial.key'
    try:
        subprocess.run(['openssl', 'genpkey', '-algorithm', 'ED25519', '-out', key], check=True)
        public = subprocess.check_output(['openssl', 'pkey', '-in', key, '-pubout'], text=True)
        keys = TRUSTED_KEYS | {'arch-canary-1': public}
        record = build_arch_hold(channel=channel, serial=serial, hold=False, tested_snapshot_url=snapshot)
        signed = sign_arch_hold(record, keys=keys, private_key_path=key)
    finally:
        key.unlink(missing_ok=True)
    (output / 'trust-keys.json').write_text(json.dumps(keys))
    (output / 'channels').mkdir()
    (output / 'channels' / f'{channel}-hold.json').write_bytes(signed)


def create_test_repo(bundle: Path, keyring: Path, output: Path, gpg_key: str, *,
                     serial: int = 2, mirror_url: str | None = None) -> None:
    """Sign the exact CI artifacts with disposable keys inside the VM job's Arch container."""
    root = Path(__file__).resolve().parents[2]
    publisher = runpy.run_path(str(root / 'arch/repo/publish-repo'))
    from r2_manifest import build_arch_hold, build_arch_manifest, sign_arch_hold, sign_arch_manifest

    repo = output / 'repo'
    channels = output / 'channels'
    repo.mkdir()
    channels.mkdir()
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        # Recheck the downloaded inventory before adding the test-only public keyring.
        publisher['snapshot'](bundle, work)
        shutil.copyfile(keyring, work / keyring.name)
        inventory = publisher['builder']['inspect_bundle'](work)
        (work / 'build-manifest.json').write_text(json.dumps(inventory))
        # Keep the signing directory outside the inventory being checked.
        with tempfile.TemporaryDirectory() as directory:
            metadata, objects = publisher['prepare'](work, Path(directory), gpg_key)
            for name, path in objects.items():
                shutil.copyfile(path, repo / name)
        keys = {}
        for name in ('arch-vm-test', 'arch-canary-1'):
            key = work / name
            subprocess.run(['openssl', 'genpkey', '-algorithm', 'ED25519', '-out', key], check=True)
            keys[name] = subprocess.check_output(['openssl', 'pkey', '-in', key, '-pubout'], text=True)
        (output / 'trust-keys.json').write_text(json.dumps(keys))
        snapshot = archive_snapshot(mirror_url) + MIRROR_SUFFIX
        for channel in ('stable', 'beta'):
            manifest = build_arch_manifest(channel=channel, serial=serial, **metadata)
            data = sign_arch_manifest(manifest, key_id='arch-vm-test', keys=keys,
                                      private_key_path=work / 'arch-vm-test')
            (channels / f'{channel}.json').write_bytes(data)
            hold = build_arch_hold(channel=channel, serial=serial, hold=False, tested_snapshot_url=snapshot)
            data = sign_arch_hold(hold, keys=keys, private_key_path=work / 'arch-canary-1')
            (channels / f'{channel}-hold.json').write_bytes(data)


class LocalArchRepoServer(ThreadingHTTPServer):
    """Local HTTPS server for pre-publish `[cybexos]` staging repos and Arch mirror proxying.

    Listens on `127.0.0.1:0` so QEMU user-mode networking reaches it at
    `https://10.0.2.2:<port>`. Only the disposable guest trusts the temporary CA.
    """

    daemon_threads = True

    def __init__(
        self,
        *,
        repo_dir: str | Path | None = None,
        baseline_repo_dir: str | Path | None = None,
        baseline_snapshot_url: str | None = None,
        channels_dir: str | Path | None = None,
        mirror_url: str | None = None,
        bind_host: str = '127.0.0.1',
        bind_port: int = 0,
        tls: bool = True,
        canary_channel: str | None = None,
        work_dir: Path | None = None,
    ) -> None:
        self.repo_dir = Path(repo_dir).resolve() if repo_dir is not None else None
        if (baseline_repo_dir is None) != (baseline_snapshot_url is None):
            raise ValueError('Supply --baseline-repo-dir and --baseline-snapshot-url together')
        if baseline_repo_dir is not None and self.repo_dir is None and not canary_channel:
            raise ValueError('A baseline repository requires a candidate --repo-dir')
        self.baseline_repo_dir = Path(baseline_repo_dir).resolve() if baseline_repo_dir else None
        self.channels_dir = Path(channels_dir).resolve() if channels_dir is not None else None
        # CI signs the target before building the ISO. Keep that day even if
        # the VM starts after midnight. The guest authenticates the record.
        if self.channels_dir and not mirror_url:
            targets = set()
            for hold in self.channels_dir.glob('*-hold.json'):
                envelope = json.loads(hold.read_bytes())
                snapshot = json.loads(envelope['payload'])['testedSnapshotUrl']
                if snapshot:
                    targets.add(archive_snapshot(snapshot))
            if len(targets) > 1:
                raise ValueError('Channels use different archive dates. Specify --mirror-url')
            mirror_url = next(iter(targets), None)
        self.mirror_url = mirror_url.rstrip('/').removesuffix(MIRROR_SUFFIX) if mirror_url else None
        # A different Hyprland build requires its own matching titlebars plugin.
        if self.baseline_repo_dir:
            if not baseline_snapshot_url:
                raise ValueError('A baseline needs a dated Arch Linux Archive snapshot')
            self.baseline_url = archive_snapshot(baseline_snapshot_url)
            self.mirror_url = archive_snapshot(self.mirror_url)
            if self.baseline_url > self.mirror_url:
                raise ValueError('Baseline snapshot is newer than the target')
        else:
            self.baseline_url = self.mirror_url or archive_snapshot()
        self.canary_channel = canary_channel
        self._own_cache = None if work_dir is not None else tempfile.TemporaryDirectory(prefix='arch-relay-')
        self.cache_dir = Path(work_dir or self._own_cache.name) / 'mirror-cache'
        self.cache_dir.mkdir(parents=True, exist_ok=True)
        self._fetches: dict[str, _Fetch] = {}
        # Files that kept a guest waiting in silence until it hung up.
        self.silences: list[str] = []
        self.ca_path = None
        self._cert_dir = None
        self.requests: list[dict[str, Any]] = []
        self._lock = threading.Lock()
        super().__init__((bind_host, bind_port), _RepoProxyHandler)
        if tls:
            try:
                self._cert_dir = tempfile.TemporaryDirectory(dir=work_dir, prefix='arch-tls-')
                directory = Path(self._cert_dir.name)
                self.ca_path = directory / 'ca.pem'
                key = directory / 'server.key'
                subprocess.run([
                    'openssl', 'req', '-new', '-x509', '-newkey', 'rsa:2048', '-nodes',
                    '-keyout', str(key), '-out', str(self.ca_path), '-days', '2',
                    '-subj', '/CN=Arch VM mirror',
                    '-addext', 'subjectAltName=IP:127.0.0.1,IP:10.0.2.2,DNS:download.cybex.net',
                    '-addext', 'basicConstraints=critical,CA:TRUE',
                ], capture_output=True, check=True)
                context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
                context.load_cert_chain(self.ca_path, key)
                key.unlink()
                self.socket = context.wrap_socket(self.socket, server_side=True)
            except BaseException:
                self.server_close()
                raise
        self._thread = threading.Thread(target=self.serve_forever, daemon=True)

    def server_close(self) -> None:
        super().server_close()
        if self._cert_dir is not None:
            self._cert_dir.cleanup()
        if self._own_cache is not None:
            self._own_cache.cleanup()

    def fetch(self, mirror: str, rel_path: str) -> _Fetch | Path:
        """A mirror's file from the cache, or the download that brings it there."""
        sources, key = [mirror], f'{mirror}|{rel_path}'
        if mirror.startswith(ARCHIVE) and PACKAGE.search(rel_path):
            # A package is the same file on every mirror and every day, and
            # pacman checks its signature and the archive's checksum: the fast
            # mirror goes first.
            sources, key = [FAST_MIRROR, mirror], f'package|{rel_path}'
        name = hashlib.sha256(key.encode()).hexdigest()
        with self._lock:
            if (file := self.cache_dir / name).is_file():
                return file
            if name not in self._fetches or self._fetches[name].over:
                self._fetches[name] = _Fetch(sources, rel_path, file)
            return self._fetches[name]

    def prepare(self, wanted: list[tuple[str, str]], *, timeout: float = 1800) -> None:
        """Have these (mirror, path) files here before a guest asks for them."""
        deadline = time.monotonic() + timeout
        with ThreadPoolExecutor(max_workers=6) as pool:
            def bring(item: tuple[str, str]) -> str:
                found = self.fetch(*item)
                if isinstance(found, _Fetch):
                    found.thread.join(max(0, deadline - time.monotonic()))
                    found = found.file
                return '' if found.is_file() else item[1]
            missing = [path for path in pool.map(bring, wanted) if path]
        if missing:
            raise InfraError(f'Arch did not deliver {len(missing)} files in time, such as {missing[0]}')

    def prepare_databases(self) -> None:
        self.prepare([(mirror, f'{repo}/os/x86_64/{repo}.db')
                      for mirror in dict.fromkeys(filter(None, (self.baseline_url, self.mirror_url)))
                      for repo in ('core', 'extra')])

    def prepare_update(self, installed: dict[str, str]) -> int:
        """Fetch the packages the target day has newer than `installed` (name: version)."""
        wanted = []
        for repo in ('core', 'extra'):
            database = self.fetch(self.mirror_url, f'{repo}/os/x86_64/{repo}.db')
            if isinstance(database, _Fetch):
                database.thread.join(600)
                database = database.file
            for name, version, filename in database_packages(database):
                if installed.get(name) not in (None, version):
                    wanted += [(self.mirror_url, f'{repo}/os/x86_64/{filename}{suffix}') for suffix in ('', '.sig')]
        self.prepare(wanted)
        return len(wanted) // 2

    @property
    def scheme(self) -> str:
        return 'https' if self.ca_path else 'http'

    @property
    def port(self) -> int:
        return int(self.server_address[1])

    @property
    def host_url(self) -> str:
        return f'{self.scheme}://127.0.0.1:{self.port}'

    @property
    def guest_url(self) -> str:
        return f'{self.scheme}://10.0.2.2:{self.port}'

    @property
    def guest_repo_url(self) -> str:
        return f'{self.guest_url}/repo'

    @property
    def guest_baseline_repo_url(self) -> str:
        return f'{self.guest_url}/baseline-repo' if self.baseline_repo_dir else self.guest_repo_url

    @contextmanager
    def baseline_channels(self):
        """Serve the matching signed manifests for every installer read, then restore the candidate."""
        candidate = self.channels_dir
        if self.baseline_repo_dir:
            self.channels_dir = self.baseline_repo_dir.parent / 'channels'
        try:
            yield
        finally:
            self.channels_dir = candidate

    @property
    def guest_mirror_url(self) -> str:
        return f'{self.guest_url}/mirror/$repo/os/$arch'

    @property
    def guest_baseline_url(self) -> str:
        return f'{self.guest_url}/baseline/$repo/os/$arch'

    def record(self, method: str, path: str, route: str, status: int) -> None:
        with self._lock:
            self.requests.append({
                'method': method, 'path': path, 'route': route, 'status': status,
            })

    def summary(self) -> list[dict[str, Any]]:
        with self._lock:
            grouped: dict[tuple[str, str, str], dict[str, Any]] = {}
            for entry in self.requests:
                key = (entry['method'], entry['path'], entry['route'])
                row = grouped.setdefault(key, {**entry, 'count': 0, 'statuses': []})
                row['count'] += 1
                if entry['status'] not in row['statuses']:
                    row['statuses'].append(entry['status'])
            return list(grouped.values())

    def start(self) -> LocalArchRepoServer:
        self._thread.start()
        return self

    def stop(self) -> None:
        self.shutdown()
        self.server_close()

    def __enter__(self) -> LocalArchRepoServer:
        return self.start()

    def __exit__(self, *_exc: object) -> None:
        self.stop()


class ArchVM:
    """Lifecycle controller for a disposable UEFI Arch Linux QEMU/KVM VM."""

    def __init__(
        self,
        workspace: VMWorkspace,
        disk: Path,
        *,
        iso: Path | None = None,
        ovmf_dir: str | Path | None = None,
        memory_mib: int = 8192,
        cpus: int = 4,
        display: tuple[int, int] = (1280, 800),
        disk_serial: str = 'CYBEXOS-ARCH-QA',
        shared_dir: Path | None = None,
        shared_tag: str = 'cybexos-share',
        require_kvm: bool = False,
        extra_qemu_args: tuple[str, ...] = (),
        serial_timeout: int = 600,
        test_server: LocalArchRepoServer | None = None,
        test_keys: Path | None = None,
    ) -> None:
        self.workspace = workspace
        self.disk = Path(disk)
        self.iso = Path(iso) if iso is not None else None
        self.fresh_install = iso is not None
        self.memory_mib = memory_mib
        self.cpus = cpus
        self.display = display
        self.disk_serial = disk_serial
        self.shared_dir = Path(shared_dir) if shared_dir is not None else None
        self.shared_tag = shared_tag
        self.require_kvm = require_kvm
        self.extra_qemu_args = tuple(extra_qemu_args)
        self.serial_timeout = serial_timeout
        self.test_server = test_server
        self.test_keys = test_keys

        self.ovmf_code, template_vars = find_ovmf(ovmf_dir)
        self.ovmf_vars = self.workspace.prepare_ovmf_vars(template_vars)
        self.serial_log_path = self.workspace.logs_dir / 'serial.log'

        self.process: Any = None
        self._log_file: Any = None
        self.command_ready = False

    def config(self) -> VMConfig:
        return VMConfig(
            disk=self.disk,
            ovmf_code=self.ovmf_code,
            ovmf_vars=self.ovmf_vars,
            qmp_socket=self.workspace.qmp_socket,
            iso=self.iso,
            memory_mib=self.memory_mib,
            cpus=self.cpus,
            display=self.display,
            disk_serial=self.disk_serial,
            shared_dir=self.shared_dir,
            shared_tag=self.shared_tag,
            require_kvm=self.require_kvm,
            extra_qemu_args=self.extra_qemu_args,
        )

    def start(self) -> None:
        try:
            self._spawn()
        except Exception as error:
            raise InfraError(f'Cannot start QEMU: {error}') from error

    def _spawn(self) -> None:
        if pexpect is None:
            raise HarnessError('pexpect is required to spawn QEMU VMs (run inside nix develop)')
        if self.process is not None:
            raise HarnessError('VM is already running')
        self.command_ready = False
        self.workspace.qmp_socket.unlink(missing_ok=True)
        qmp_raw = str(self.workspace.qmp_socket)
        use_relative = len(qmp_raw.encode('utf-8')) > UNIX_PATH_SAFE_LIMIT
        qmp_bind = self.workspace.qmp_socket.name if use_relative else qmp_raw
        cmd = build_qemu_command(self.config(), qmp_bind_path=qmp_bind)
        self._log_file = self.serial_log_path.open('a', encoding='utf-8')
        self.process = pexpect.spawn(
            cmd[0],
            cmd[1:],
            cwd=str(self.workspace.root),
            env=self.workspace.child_env(),
            encoding='utf-8',
            timeout=self.serial_timeout,
            maxread=65536,
        )
        self.process.delaybeforesend = 0.05
        self.process.logfile_read = self._log_file

    def qmp(self, *, timeout: float = 30.0) -> QMPClient:
        return QMPClient(self.workspace.qmp_socket, timeout=timeout)

    def login(
        self,
        *,
        live: bool = False,
        encrypted: bool = False,
        username: str = DEFAULT_USERNAME,
        password: str = DEFAULT_PASSWORD,
        timeout: int = 600,
    ) -> None:
        if self.process is None:
            raise HarnessError('VM is not started')
        if encrypted and not live:
            self.process.expect(r'(?i)(passphrase for|enter passphrase|password for)',
                                timeout=timeout)
            self.process.sendline(password)
        if live:
            self.process.expect(r'root@cybexos-installer', timeout=timeout)
            time.sleep(3)
        else:
            self.process.expect(r'login:', timeout=timeout)
            self.process.sendline(username)
            self.process.expect(r'Password:', timeout=60)
            self.process.sendline(password)
            time.sleep(2)
            self.process.sendline('sudo -i')
            idx = self.process.expect([r'password for ' + re.escape(username) + r':', r'root@'],
                                      timeout=60)
            if idx == 0:
                self.process.sendline(password)
                self.process.expect(r'root@', timeout=60)
        self.process.sendline('export TERM=dumb; export PS1="CYBEXOS_ARCH_ROOT> "; stty -echo')
        self.process.expect('CYBEXOS_ARCH_ROOT> ', timeout=30)
        self.command('true')
        if self.test_server is not None:
            self.trust_test_server(self.test_server, live=live)

    def trust_test_server(self, server: LocalArchRepoServer, *, live: bool) -> None:
        """Restore the disposable guest's trust after every boot, including rollback."""
        if server.ca_path is None:
            raise HarnessError('Arch installation and staging require HTTPS')
        self.upload_file('/run/qa-ca.pem', server.ca_path.read_bytes())
        if live:
            self.run_stdout("""
                cat /etc/ssl/certs/ca-certificates.crt /run/qa-ca.pem > /run/qa-bundle.pem
                mount --bind /run/qa-bundle.pem "$(realpath /etc/ssl/certs/ca-certificates.crt)"
            """)
        else:
            self.run_stdout("""
                install -Dm644 /run/qa-ca.pem /etc/ca-certificates/trust-source/anchors/qa-ca.pem
                update-ca-trust
            """)
        if live and server.canary_channel:
            self.upload_file('/run/qa-channel.json', json.dumps({'channel': server.canary_channel}))
            self.run_stdout('mount --bind /run/qa-channel.json "$(realpath /etc/cybexos/update.json)"')
        if self.test_keys is None and server.channels_dir is None:
            return
        forwarder = runpy.run_path(str(Path(__file__).resolve().parents[2] / 'scripts/qualify-upgrade'))
        self.upload_file('/run/qa-forward.py', forwarder['FORWARDER'])
        if self.test_keys is not None:
            self.upload_file('/run/cybexos/trust-keys.json', self.test_keys.read_bytes())
        self.run_stdout(f"""
            {{ grep -v 'download[.]cybex[.]net' /etc/hosts || true
               echo '127.0.0.1 download.cybex.net'
            }} > /run/qa-hosts
            rm -f /etc/hosts
            install -m644 /run/qa-hosts /etc/hosts
            py=$(command -v python3 || true)
            if [ -z "$py" ] && inst=$(command -v cybexos-install 2>/dev/null); then
                inst=$(readlink -f "$inst")
                py=$(sed -n '1s/^#![[:space:]]*//p' "$(dirname "$inst")/.cybexos-install-wrapped" 2>/dev/null | awk '{{print $1}}')
            fi
            test -x "$py"
            systemd-run --unit=qa-arch-forward --collect "$py" -I /run/qa-forward.py 10.0.2.2 {server.port}
            "$py" -I -c 'import time, urllib.request
for i in range(15):
    try:
        urllib.request.urlopen("https://download.cybex.net/health", timeout=5).read()
        raise SystemExit(0)
    except Exception:
        if i == 14:
            raise
        time.sleep(1)'
        """)

    def login_desktop(self, *, encrypted: bool, password: str) -> None:
        """Use encrypted autologin, or sign into the single-user SDDM greeter."""
        if not encrypted:
            self.run_stdout("""
                for n in {1..60}; do
                    if pgrep -u sddm -f '/sddm-greeter' >/dev/null; then
                        sleep 2
                        exit 0
                    fi
                    sleep 1
                done
                exit 1
            """, timeout=75)
            with self.qmp() as client:
                client.type_text(password, delay=0.1)
                client.send_key('ret')
        self.run_stdout("""
            for n in {1..90}; do
                cybexos-health desktop-required >/dev/null 2>&1 && exit 0
                sleep 2
            done
            echo "=== cybexos-health desktop-required ===" >&2
            cybexos-health desktop-required >&2 || true
            found_user=0
            for d in /run/user/[0-9]*; do
                [ -d "$d" ] || continue
                uid="${d##*/}"
                user="$(id -nu "$uid" 2>/dev/null || true)"
                [ -n "$user" ] || continue
                found_user=1
                echo "--- user $user ($uid) ---" >&2
                runuser -u "$user" -- env XDG_RUNTIME_DIR="$d" DBUS_SESSION_BUS_ADDRESS="unix:path=$d/bus" \
                    systemctl --user list-units --all --no-pager --no-legend \
                    'hypr*' 'graphical*' 'quickshell*' >&2 || true
                runuser -u "$user" -- env XDG_RUNTIME_DIR="$d" DBUS_SESSION_BUS_ADDRESS="unix:path=$d/bus" \
                    systemctl --user status --no-pager -n 10 hypridle.service >&2 || true
                runuser -u "$user" -- env XDG_RUNTIME_DIR="$d" DBUS_SESSION_BUS_ADDRESS="unix:path=$d/bus" \
                    journalctl --user -u hypridle.service -n 20 --no-pager >&2 || true
                runuser -u "$user" -- env XDG_RUNTIME_DIR="$d" DBUS_SESSION_BUS_ADDRESS="unix:path=$d/bus" \
                    systemctl --user show-environment 2>/dev/null | grep -E '^(WAYLAND_DISPLAY|HYPRLAND_INSTANCE_SIGNATURE|XDG_|DISPLAY=|PATH=)' >&2 || true
            done
            if [ "$found_user" -eq 0 ]; then
                systemctl status sddm.service -n 15 --no-pager >&2 || true
            fi
            exit 1
        """, timeout=300)

    def command(self, script: str, *, timeout: int = 1800, check: bool = True) -> tuple[int, str]:
        if self.process is None:
            raise HarnessError('VM is not started')
        marker = 'CYBEXOS_ARCH_QA_' + os.urandom(6).hex()
        wrapped = (
            'bash -c '
            + shlex.quote(
                f'printf "\\n{marker}_BEGIN\\n"\n'
                f'(set -e\n{script}\n)\n'
                f'qa_rc=$?\n'
                f'printf "\\n{marker}:%s\\n" "$qa_rc"'
            )
        )
        self.command_ready = False
        self.process.sendline(wrapped)
        self.process.expect(r'\r*\n' + marker + r'_BEGIN\r*\n', timeout=timeout)
        self.process.expect(r'\r*\n' + marker + r':([0-9]+)\r*\n', timeout=timeout)
        self.command_ready = True
        output = self.process.before
        rc = int(self.process.match.group(1))
        if check and rc != 0:
            raise GuestCommandError(script, rc, output)
        return rc, output

    def run_stdout(self, script: str, *, timeout: int = 1800) -> str:
        _, out = self.command(script, timeout=timeout, check=True)
        return out

    def run_json(self, script: str, *, timeout: int = 600) -> Any:
        raw = self.run_stdout(f'set -o pipefail\n(\n{script}\n) | base64 -w0', timeout=timeout).strip()
        return json.loads(base64.b64decode(raw))

    def upload_file(self, guest_path: str, content: str | bytes, *, mode: str = '0644') -> None:
        raw = content.encode('utf-8') if isinstance(content, str) else content
        encoded = base64.b64encode(raw).decode('ascii')
        self.run_stdout('rm -f /run/qa-upload.b64')
        for offset in range(0, len(encoded), 2048):
            chunk = encoded[offset:offset + 2048]
            self.run_stdout(f'printf %s {shlex.quote(chunk)} >> /run/qa-upload.b64')
        self.run_stdout(
            f'install -d "$(dirname -- {shlex.quote(guest_path)})"\n'
            f'base64 -d /run/qa-upload.b64 > {shlex.quote(guest_path)}\n'
            f'chmod {shlex.quote(mode)} {shlex.quote(guest_path)}\n'
            'rm -f /run/qa-upload.b64'
        )

    def screenshot(self, output_path: Path) -> Path:
        with self.qmp() as client:
            return client.screendump(output_path)

    def reboot(
        self,
        *,
        encrypted: bool = False,
        username: str = DEFAULT_USERNAME,
        password: str = DEFAULT_PASSWORD,
    ) -> None:
        if self.process is None or pexpect is None:
            raise HarnessError('VM is not running')
        self.command_ready = False
        self.process.sendline('systemctl reboot')
        self.process.expect(pexpect.EOF, timeout=180)
        self.stop()
        self.iso = None
        self.start()
        self.login(encrypted=encrypted, username=username, password=password)

    def poweroff(self, *, timeout: int = 120) -> None:
        if self.process is None or pexpect is None:
            return
        self.command_ready = False
        self.process.sendline('systemctl poweroff')
        self.process.expect(pexpect.EOF, timeout=timeout)
        self.stop()

    def force_power_off(self) -> None:
        """Simulate immediate power loss using QMP `quit` and wait for QEMU exit."""
        if self.process is None:
            return
        self.command_ready = False
        try:
            with self.qmp(timeout=10.0) as client:
                client.force_power_off()
        except HarnessError:
            pass
        if pexpect is not None and self.process.isalive():
            try:
                self.process.expect(pexpect.EOF, timeout=15)
            except Exception:
                self.process.terminate(force=True)
        self.stop(sync_guest=False)

    def hard_power_cycle(
        self,
        *,
        encrypted: bool = False,
        username: str = DEFAULT_USERNAME,
        password: str = DEFAULT_PASSWORD,
    ) -> None:
        """Cut power abruptly via QMP and boot fresh into the installed disk."""
        self.force_power_off()
        self.iso = None
        self.start()
        self.login(encrypted=encrypted, username=username, password=password)

    def inject_panic_and_power_cycle(
        self,
        *,
        encrypted: bool = False,
        username: str = DEFAULT_USERNAME,
        password: str = DEFAULT_PASSWORD,
        panic_wait: float = 5.0,
    ) -> None:
        """Trigger a kernel panic (SysRq-c) inside the guest, then power-cycle via QMP."""
        if self.process is None:
            raise HarnessError('VM is not running')
        self.command_ready = False
        # Enable SysRq and trigger immediate kernel panic without syncing/confirming.
        self.process.sendline('echo 1 > /proc/sys/kernel/sysrq; echo c > /proc/sysrq-trigger')
        time.sleep(panic_wait)
        self.hard_power_cycle(encrypted=encrypted, username=username, password=password)

    def stop(self, *, sync_guest: bool = True) -> None:
        if self.process is not None:
            if self.process.isalive():
                if sync_guest and self.command_ready:
                    try:
                        self.command('sync', timeout=30, check=False)
                    except Exception:
                        pass
                self.process.terminate(force=True)
            try:
                self.process.close()
            except Exception:
                pass
            self.process = None
        if self._log_file is not None:
            try:
                self._log_file.close()
            except OSError:
                pass
            self._log_file = None
        self.command_ready = False
        self.workspace.qmp_socket.unlink(missing_ok=True)

    def __enter__(self) -> ArchVM:
        return self

    def __exit__(self, *_exc: object) -> None:
        self.stop(sync_guest=False)
