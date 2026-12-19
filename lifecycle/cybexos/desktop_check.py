"""Validate the built compositor configuration in a disposable namespace."""
import os
from pathlib import Path
import re
import shutil
import subprocess

from . import paths
from .common import Failure


def _arch_compositor_command(system, check):
    if (not system.is_dir() or not (system / 'usr').is_dir()
            or not (system / 'etc/cybexos').is_dir()):
        raise Failure('Desktop validation requires a candidate Arch root filesystem')
    sandbox = shutil.which('bwrap')
    executable = ('/usr/bin/Hyprland' if (system / 'usr/bin/Hyprland').exists()
                  else shutil.which('Hyprland'))
    shell = '/usr/bin/bash' if (system / 'usr/bin/bash').exists() else shutil.which('bash')
    if not executable or not sandbox or not shell:
        raise Failure('Candidate compositor or isolated configuration checker is missing')
    args = [sandbox, '--unshare-all', '--die-with-parent', '--new-session',
            '--ro-bind', str(system / 'usr'), '/usr',
            '--ro-bind', str(system / 'etc'), '/etc']
    lib = system / 'lib'
    if lib.is_dir() and not lib.is_symlink():
        args += ['--ro-bind', str(lib), '/lib']
    elif lib.is_symlink():
        target = os.readlink(lib)
        if target.startswith('/') or '..' in target.split('/'):
            raise Failure('Candidate Arch root has an unsafe /lib symlink')
        args += ['--symlink', target, '/lib']
    elif (system / 'usr/lib').is_dir():
        args += ['--ro-bind', str(system / 'usr/lib'), '/lib']
    lib64 = system / 'lib64'
    if lib64.is_dir() and not lib64.is_symlink():
        args += ['--ro-bind', str(lib64), '/lib64']
    elif (system / 'usr/lib').is_dir():
        args += ['--symlink', 'usr/lib', '/lib64']
    bin_dir = system / 'bin'
    if bin_dir.is_dir() and not bin_dir.is_symlink():
        args += ['--ro-bind', str(bin_dir), '/bin']
    elif (system / 'usr/bin').is_dir():
        args += ['--symlink', 'usr/bin', '/bin']
    else:
        args += ['--dir', '/bin', '--symlink', shell, '/bin/sh']
    args += ['--proc', '/proc', '--dev', '/dev',
             '--tmpfs', '/tmp', '--tmpfs', '/run',
             '--dir', '/home/check/.config', '--dir', '/home/check/.local/state',
             '--dir', '/home/check/.local/share', '--perms', '0700', '--dir', '/run/check',
             '--ro-bind', str(check), '/tmp/verify.lua', '--clearenv',
             '--setenv', 'PATH', '/usr/bin',
             '--setenv', 'HOME', '/home/check', '--setenv', 'XDG_RUNTIME_DIR', '/run/check',
             '--setenv', 'XDG_CONFIG_HOME', '/home/check/.config',
             '--setenv', 'XDG_STATE_HOME', '/home/check/.local/state',
             '--setenv', 'XDG_DATA_HOME', '/home/check/.local/share',
             '--setenv', 'HYPRLAND_NO_RT', '1', '--chdir', '/tmp',
             '--remount-ro', '/', '--', executable, '--i-am-really-stupid',
             '--verify-config', '--config', '/tmp/verify.lua']
    return args


def compositor_command(system, check, *, base=None):
    system = Path(system).resolve()
    resolved_base = paths.os_base() if base is None else base
    if resolved_base == 'arch':
        return _arch_compositor_command(system, check)
    if not re.fullmatch(r'/nix/store/[a-z0-9]{32}-[^/]+', str(system)):
        raise Failure('Desktop validation requires a built NixOS system')
    executable = shutil.which('Hyprland')
    sandbox = shutil.which('bwrap')
    shell = shutil.which('bash')
    if not executable or not sandbox or not shell:
        raise Failure('Candidate compositor or isolated configuration checker is missing')
    # No host /etc, home, devices, sockets, network or persistent writes. The
    # exact candidate /etc/cybexos tree keeps absolute runtime/plugin paths
    # identical to an installed boot without changing the running machine.
    args = [sandbox, '--unshare-all', '--die-with-parent', '--new-session',
            '--ro-bind', '/nix/store', '/nix/store', '--proc', '/proc', '--dev', '/dev',
            '--tmpfs', '/tmp', '--tmpfs', '/run', '--dir', '/etc',
            '--ro-bind', str(system / 'etc/cybexos'), '/etc/cybexos',
            '--ro-bind', str(system / 'sw'), '/run/current-system/sw',
            '--dir', '/bin', '--symlink', shell, '/bin/sh',
            '--dir', '/home/check/.config', '--dir', '/home/check/.local/state',
            '--dir', '/home/check/.local/share', '--perms', '0700', '--dir', '/run/check',
            '--ro-bind', str(check), '/tmp/verify.lua', '--clearenv',
            '--setenv', 'PATH', os.environ.get('PATH', ''),
            '--setenv', 'HOME', '/home/check', '--setenv', 'XDG_RUNTIME_DIR', '/run/check',
            '--setenv', 'XDG_CONFIG_HOME', '/home/check/.config',
            '--setenv', 'XDG_STATE_HOME', '/home/check/.local/state',
            '--setenv', 'XDG_DATA_HOME', '/home/check/.local/share',
            '--setenv', 'HYPRLAND_NO_RT', '1', '--chdir', '/tmp',
            # Config verification needs no writable filesystem root or IPC.
            # Hyprland 0.57 attempts /.socket2.sock before creating an event
            # loop; denying that bind keeps its native verifier operational.
            '--remount-ro', '/',
            '--', executable, '--i-am-really-stupid', '--verify-config', '--config', '/tmp/verify.lua']
    return args


def verify_compositor(system, directory, run=subprocess.run, *, base=None):
    check = Path(directory) / 'verify.lua'
    check.write_text('''dofile("/etc/cybexos/runtime/hypr/hyprland.lua")
assert(not __cybexos_displays_error, "vendor display module failed")
assert(not __cybexos_input_error, "vendor input module failed")
assert(not __cybexos_workspaces_error, "vendor workspace module failed")
assert(type(__cybexos_workspaces) == "table", "vendor workspace module is absent")
assert(__cybexos_workspaces.error == "", "vendor workspace/plugin setup failed")
''')
    result = run(compositor_command(system, check, base=base),
                 capture_output=True, text=True, timeout=60)
    if result.returncode:
        raise Failure('Candidate Hyprland configuration validation failed in its isolated namespace. '
                      'Inspect the private transaction log; namespace restrictions or Lua/plugin errors must be corrected.\n'
                      + (result.stdout + result.stderr)[-3000:])
