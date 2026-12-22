#!/usr/bin/env python3
"""Run tests/qml-motion/shell.qml in the real `qs` engine, with movement on.

It drives the pieces the shell's movements are made of (Spring, SurfaceMotion,
RollingText)
on a private copy of desktop/quickshell, offscreen, with a home, runtime
directory and session bus of its own. The harness logs MOTION_FAIL lines and
one MOTION_RESULT. What a movement looks like, only a film can tell:
nix/tests/screen-cover.nix makes some.

    nix develop -c python3 -B tests/shell-motion.py [FOLDER FOR PICTURES]
"""
from __future__ import annotations

import importlib.util
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import tempfile

import shell_fonts

ROOT = Path(__file__).resolve().parents[1]
TIMEOUT = 40
_spec = importlib.util.spec_from_file_location('user_plugins', Path(__file__).with_name('user-plugins.py'))
PLUGINS = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(PLUGINS)
QML_ERRORS = re.compile(r'(?:Type|Reference|Range)Error|Binding loop|Failed to load configuration'
                        r'|is not a type|Type \w+ unavailable|Cannot assign|Unable to assign')


def main():
    if not shutil.which('qs'):
        raise SystemExit('qs is required; use nix develop')
    pictures = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else None
    if pictures:
        pictures.mkdir(parents=True, exist_ok=True)
    # A short path: the socket below XDG_RUNTIME_DIR must fit 108 bytes.
    with tempfile.TemporaryDirectory(prefix='cxm-', dir='/tmp') as temporary:
        base = Path(temporary)
        (base / 'run').mkdir(mode=0o700)
        shutil.copytree(ROOT / 'desktop/quickshell', base / 'shell')
        shutil.copy2(ROOT / 'tests/qml-motion/shell.qml', base / 'shell/shell.qml')
        env = {**os.environ, 'HOME': str(base / 'home'), 'XDG_CONFIG_HOME': str(base / 'config'),
               'XDG_DATA_HOME': str(base / 'data'), 'XDG_STATE_HOME': str(base / 'state'),
               'XDG_CACHE_HOME': str(base / 'cache'), 'XDG_RUNTIME_DIR': str(base / 'run'),
               'QT_QPA_PLATFORM': 'offscreen', 'QT_QUICK_BACKEND': 'software',
               'CYBEXOS_MOTION_PICTURES': str(pictures or ''), **shell_fonts.fontconfig(base)}
        for key in ('WAYLAND_DISPLAY', 'DISPLAY', 'HYPRLAND_INSTANCE_SIGNATURE', 'QS_REDUCED_MOTION',
                    'CYBEXOS_USER_CONFIG_ROOT', 'CYBEXOS_PLUGIN_ROOT'):
            env.pop(key, None)
        process = subprocess.Popen([*PLUGINS.DBUS, 'qs', '--no-color', '-p', str(base / 'shell')], env=env,
                                   stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, start_new_session=True)
        try:
            output, _ = process.communicate(timeout=TIMEOUT)
        except subprocess.TimeoutExpired:
            os.killpg(process.pid, signal.SIGTERM)
            output, _ = process.communicate(timeout=3)
            raise AssertionError(output + f'\nshell motion: no result within {TIMEOUT}s') from None
        finally:
            PLUGINS.end_session(process)
    wrong = [line for line in output.splitlines() if 'MOTION_FAIL' in line or QML_ERRORS.search(line)]
    if 'MOTION_RESULT pass' not in output or wrong:
        print('\n'.join(output.splitlines()[-60:]))
        raise SystemExit('shell motion: the harness did not pass')
    print('Shell motion: springs, surfaces and numbers move, turn back and come to rest whole')


if __name__ == '__main__':
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    main()
