"""Unprivileged Settings bridge; Polkit owns the passwordless sudo authorization."""
import json
import os
import subprocess


def _base():
    """The installation's base from /etc/cybexos/release.json; NixOS by default."""
    try:
        with open('/etc/cybexos/release.json', encoding='utf-8') as stream:
            release = json.load(stream)
    except (OSError, ValueError):
        return 'nixos'
    return 'arch' if isinstance(release, dict) and release.get('base') == 'arch' else 'nixos'


def _system_path(nixos, arch):
    """The NixOS path when present or not on Arch Linux; else Arch's /usr/bin path."""
    return nixos if os.path.exists(nixos) or _base() != 'arch' else arch


HELPER = _system_path('/run/current-system/sw/bin/cybexos-passwordless-sudo', '/usr/bin/cybexos-passwordless-sudo')
PKEXEC = _system_path('/run/wrappers/bin/pkexec', '/usr/bin/pkexec')


class SudoSettings:
    def dispatch(self, request):
        action = request.get('action')
        if action == 'snapshot' and set(request) == {'action'}:
            command = [HELPER, 'status']
        elif action == 'set-enabled' and set(request) == {'action', 'enabled'} and type(request['enabled']) is bool:
            command = [PKEXEC, os.path.realpath(HELPER), 'enable' if request['enabled'] else 'disable']
        else:
            raise ValueError('Invalid sudo request')
        result = subprocess.run(command, capture_output=True, text=True, timeout=180)
        if result.returncode in (126, 127):
            raise ValueError('Sudo authorization was cancelled or denied.')
        try:
            value = json.loads(result.stdout)
        except ValueError:
            raise ValueError('The sudo setting did not return its status. Retry.') from None
        if result.returncode or value.get('success') is not True:
            raise ValueError(value.get('error') or 'Could not change the sudo setting.')
        return value
