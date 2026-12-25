"""Protect the live desktop and check teardown of private Quickshell sessions."""
import os
from pathlib import Path
import select
import subprocess


def exited(pid):
    """The IPC client may exit between pgrep and reading its environment."""
    fd = os.pidfd_open(int(pid))
    try:
        poll = select.poll()
        poll.register(fd, select.POLLIN)
        # A shell can already have released its environment while the
        # compositor and its worker threads are still winding down.
        return any(events & select.POLLIN for _, events in poll.poll(5000))
    finally:
        os.close(fd)


def process_guard(owned_runtime=None):
    main = subprocess.run(['systemctl', '--user', 'show', 'quickshell.service', '-p', 'MainPID', '--value'],
                          capture_output=True, text=True).stdout.strip()
    assert main in ('', '0'), 'Run private shell tests on a host without an active managed desktop'
    for name in ('qs', '.quickshell-wra'):
        result = subprocess.run(['pgrep', '-u', str(os.getuid()), '-x', name], capture_output=True, text=True)
        assert result.returncode in (0, 1), result.stderr
        for pid in result.stdout.split():
            proc = Path('/proc') / pid
            try:
                print('Quickshell', pid, 'MainPID', main, (proc / 'cmdline').read_bytes(),
                      (proc / 'cgroup').read_text())
                try:
                    raw = (proc / 'environ').read_bytes()
                except PermissionError:
                    # In a PID namespace /proc can deny access once the
                    # process is a zombie. A live, unreadable shell must fail.
                    raw = b''
                if not raw:
                    if exited(pid):
                        continue
                    # A live process may have been in exec. Check its current
                    # environment and fail closed if it is still unreadable.
                    raw = (proc / 'environ').read_bytes()
            except (FileNotFoundError, ProcessLookupError):
                continue
            env = dict(part.split(b'=', 1) for part in raw.split(b'\0') if b'=' in part)
            runtime = os.fsdecode(env.get(b'XDG_RUNTIME_DIR', b'')).rstrip('/')
            assert runtime not in ('', f'/run/user/{os.getuid()}'), f'Desktop Quickshell {pid} is active'
            if owned_runtime and runtime == str(owned_runtime).rstrip('/'):
                # dbus-run-session may return before its child finishes Qt teardown.
                try:
                    assert exited(pid), f'Quickshell {pid} survived teardown'
                except ProcessLookupError:
                    continue
