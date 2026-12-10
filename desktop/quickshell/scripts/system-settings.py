#!/usr/bin/env python3
"""Bounded, unprivileged system settings requests. No credentials cross this API."""
import importlib
import json
import sys


def _lazy(module, name):
    # Import only the requested domain: every page reads through a fresh
    # interpreter, and the other domains' imports (libnm, Gio, XML) would
    # otherwise dominate its start-up.
    def create():
        return getattr(importlib.import_module(module), name)()
    create.__name__ = name
    return create


AudioSettings = _lazy('system_settings_audio', 'AudioSettings')
NetworkSettings = _lazy('system_settings_network', 'NetworkSettings')
AccountSettings = _lazy('system_settings_accounts', 'AccountSettings')
InputSettings = _lazy('system_settings_input', 'InputSettings')
KeybindingsSettings = _lazy('system_settings_keybindings', 'KeybindingsSettings')
RegionSettings = _lazy('system_settings_region', 'RegionSettings')
SecuritySettings = _lazy('system_settings_security', 'SecuritySettings')
SshSettings = _lazy('system_settings_ssh', 'SshSettings')
SudoSettings = _lazy('system_settings_sudo', 'SudoSettings')


def main():
    try:
        if len(sys.argv) != 2 or sys.argv[1] not in ('sound', 'network', 'accounts', 'input', 'keybindings', 'region',
                                                     'security', 'ssh-server', 'passwordless-sudo'):
            raise ValueError('Unknown settings service')
        raw = sys.stdin.buffer.readline(65537)
        if len(raw) > 65536:
            raise ValueError('Settings request is too large')
        hook = None
        if sys.argv[1] == 'keybindings':
            from system_settings_keybindings import reject_duplicates
            hook = reject_duplicates
        request = json.loads(raw, object_pairs_hook=hook)
        if not isinstance(request, dict):
            raise ValueError('Invalid settings request')
        service = {'sound': AudioSettings, 'network': NetworkSettings,
                   'accounts': AccountSettings, 'input': InputSettings, 'keybindings': KeybindingsSettings,
                   'region': RegionSettings, 'security': SecuritySettings, 'ssh-server': SshSettings,
                   'passwordless-sudo': SudoSettings}[sys.argv[1]]()
        result = service.dispatch(request)
        print(json.dumps({'success': True, **result}), flush=True)
    except ValueError as error:
        print(json.dumps({'success': False, 'error': str(error)}), flush=True)
    except Exception:
        # Backend errors may contain account identities or connection secrets.
        # Never forward arbitrary subprocess/GError text to the shell journal.
        print(json.dumps({'success': False, 'error':
                         'The service could not complete the request. Check its availability and permissions, then retry.'}), flush=True)
    return 0


if __name__ == '__main__':
    sys.exit(main())
