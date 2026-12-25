#!/usr/bin/env python3
"""Exercise the real shell/picker under private headless Sway, never a session.

Run in nix develop with grim on PATH. Only screenshots are retained in the
requested output directory; every process, copied runtime and HOME is private
and removed in finally. By default Qt fetches a local listing, details and
thumbnail. CYBEXOS_WALLHAVEN_LIVE=1 exercises the public service instead.
"""
from __future__ import annotations
import atexit
from contextlib import ExitStack
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import shell_native
from shell_guard import process_guard
import tempfile
import threading
import time
from urllib.parse import parse_qs, urlsplit

import shell_fonts
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
# Screenshots are kept only in a requested directory; otherwise the run
# uses a short private directory under the system temp dir and removes it.
KEEP = os.environ.get('CYBEXOS_WALLPAPER_SCREENSHOTS')
OUTPUT = Path(KEEP) if KEEP else Path(tempfile.mkdtemp(prefix='cybexos-wallpaper-'))
if not KEEP:
    atexit.register(shutil.rmtree, OUTPUT, True)
QML_ERRORS = re.compile(r'TypeError|ReferenceError|Binding loop|is not a type|Type \w+ unavailable'
                        r'|Cannot assign|Unable to assign|Illegal method name|Failed to load configuration')


def owned_shells(runtime):
    """Whether a Quickshell of this test's own session is still alive."""
    own = ('XDG_RUNTIME_DIR=' + str(runtime)).encode()
    for name in ('qs', '.quickshell-wra'):
        result = subprocess.run(['pgrep', '-u', str(os.getuid()), '-x', name], capture_output=True, text=True)
        for pid in result.stdout.split():
            try:
                if own in (Path('/proc') / pid / 'environ').read_bytes().split(b'\0'):
                    return True
            except OSError:
                pass  # exited meanwhile
    return False


def wallhaven(shell, thumbnail, stack):
    """Serve the real Qt HTTP client. Keep URL validation and both parsers intact."""
    item = {'id': 'ab1234', 'purity': 'sfw', 'category': 'general', 'file_type': 'image/png',
            'dimension_x': 1920, 'dimension_y': 1080, 'file_size': 12345,
            'path': 'https://w.wallhaven.cc/full/ab/wallhaven-ab1234.png',
            'thumbs': {'large': 'https://th.wallhaven.cc/lg/ab/ab1234.jpg'}}
    listing = {'data': [item, dict(item, purity='nsfw', id='cd5678',
                path='https://w.wallhaven.cc/full/cd/wallhaven-cd5678.png',
                thumbs={'large': 'https://th.wallhaven.cc/lg/cd/cd5678.jpg'})],
               'meta': {'current_page': 1, 'last_page': 1}}
    detail = {'data': dict(item, uploader={'username': 'fixture'})}
    requests = []

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            url = urlsplit(self.path)
            if url.path == '/thumbnail.png':
                content, kind = thumbnail.read_bytes(), 'image/png'
            else:
                requests.append(url)
                if url.path == '/api/v1/search':
                    body = listing
                elif url.path == '/api/v1/w/ab1234':
                    body = detail
                else:
                    self.send_error(404)
                    return
                content, kind = json.dumps(body).encode(), 'application/json'
            self.send_response(200)
            self.send_header('Content-Type', kind)
            self.send_header('Content-Length', str(len(content)))
            self.end_headers()
            self.wfile.write(content)

    server = stack.enter_context(ThreadingHTTPServer(('127.0.0.1', 0), Handler))
    thread = threading.Thread(target=server.serve_forever, args=(.05,), daemon=True)
    thread.start()
    stack.callback(thread.join)
    stack.callback(server.shutdown)
    origin = f'http://127.0.0.1:{server.server_port}'
    helper = shell / 'Common/WallhavenHelpers.js'
    source = helper.read_text()
    assert source.count('https://wallhaven.cc/api/v1/') == 2 and source.count('thumb: thumb,') == 1
    # Redirect the thumbnail only after the provider URL passed parseItem.
    helper.write_text(source.replace('https://wallhaven.cc/api/v1/', origin + '/api/v1/')
                      .replace('thumb: thumb,', f'thumb: "{origin}/thumbnail.png",'))
    return requests


def main():
    process_guard()
    OUTPUT.mkdir(parents=True, exist_ok=True)
    processes = []
    with tempfile.TemporaryDirectory(prefix='private-', dir=OUTPUT) as temporary, \
            tempfile.TemporaryDirectory(prefix='cxp-', dir='/tmp') as runtime_directory, ExitStack() as stack:
        base = Path(temporary)
        # Sway and Quickshell put their sockets below this path. Nix's TMPDIR
        # plus the screenshot directory can exceed AF_UNIX's limit.
        runtime, home = Path(runtime_directory), base / 'home'
        (home / '.config/cybexos').mkdir(parents=True)
        (home / '.config/cybexos/shell.json').write_text(json.dumps({'v': 30, 'wall': ''}))
        shell = base / 'runtime/quickshell'
        shutil.copytree(ROOT / 'desktop/quickshell', shell)
        pictures = home / 'Pictures/Wallpapers'
        pictures.mkdir(parents=True)
        Image.new('RGB', (640, 360), '#304c70').save(pictures / 'first.png')
        Image.new('RGB', (640, 360), '#487c65').save(pictures / 'second.png')
        requests = None
        if os.environ.get('CYBEXOS_WALLHAVEN_LIVE') != '1':
            requests = wallhaven(shell, pictures / 'first.png', stack)
        imports = shell_native.imports(base)
        entry = shell / 'shell.qml'
        source = entry.read_text().replace('import "Common"', 'import "Common"\nimport "Common" as TestCommon\nimport "Popovers/Drawer" as TestDrawer').replace('SettingsWindow {}', 'SettingsWindow { id: wallpaperSettings }')
        source = source.replace('    id: shell', '''    id: shell
    // The session row moved out of the Overview into the drawer's pinned
    // footer (2026-11); its three labelled buttons (Lock, Power, More) must
    // still fit at every scale.
    TestDrawer.DrawerSessionFooter {
        id: drawerProbe
        width: Theme.drawerWidth - Theme.panelPadding * 2
        visible: false
    }
    function focusNames(item) {
        let names = item.activeFocus ? [String(item)] : [];
        for (const child of item.children || []) names = names.concat(focusNames(child));
        return names;
    }
    function findPicker(item) {
        if (item.objectName === "wallpaperPicker") return item;
        for (const child of item.children || []) {
            const found = findPicker(child);
            if (found) return found;
        }
        return null;
    }
    IpcHandler {
        target: "wallpaper-test"
        function scale(value: int): void { Settings.set("shellScale", value); }
        function footer(): string {
            // The footer's zone: the child that holds the two button rows.
            const footer = [...drawerProbe.children].find(child =>
                [...(child.children || [])].filter(row => row.spacing !== undefined).length >= 2);
            const buttons = [];
            for (const row of footer.children) {
                // The probe is not mapped; positioners need an explicit polish.
                if (typeof row.forceLayout === "function")
                    row.forceLayout();
                for (const button of row.children || []) {
                    if (button.accessibleName !== undefined)
                        buttons.push(button);
                }
            }
            return JSON.stringify({ height: footer.height, buttons: buttons.map(button => {
                const at = button.mapToItem(footer, 0, 0);
                return {name: button.accessibleName, top: at.y, bottom: at.y + button.height};
            }) });
        }
        function tab(value: string): void { OnlineWallpapers.view = value; }
        function focusLocal(): void {
            const picker = shell.findPicker(wallpaperSettings.contentItem);
            picker.children[1].children[0].focusItem(0);
        }
        function focusRoot(): void { shell.findPicker(wallpaperSettings.contentItem).forceActiveFocus(); }
        function automatic(): void { OnlineWallpapers.ensureLoaded(true); }
        function meter(known: bool, value: bool): void {
            OnlineWallpapers.meteredKnown = known;
            OnlineWallpapers.metered = value;
        }
        function budget(): string {
            OnlineWallpapers.requestTimes = Array(45).fill(Date.now());
            return OnlineWallpapers.reserveRequest() ? "allowed" : "paused";
        }
        function selectFirst(): void {
            if (OnlineWallpapers.results.length) OnlineWallpapers.select(OnlineWallpapers.results[0].id);
        }
        function state(): string {
            const picker = shell.findPicker(wallpaperSettings.contentItem);
            return JSON.stringify({ picker: picker !== null, tab: picker ? picker.tab : "",
                selected: picker ? picker.selected : null, focus: picker ? shell.focusNames(picker) : [], wall: Settings.wall,
                paletteReady: TestCommon.Palette.ready, paletteBusy: TestCommon.Palette.busy,
                current: Wallpaper.current, identity: Wallpaper.currentIdentity,
                themeWallpaper: SystemTheme.tokens.wallpaper, results: OnlineWallpapers.results.length,
                searched: OnlineWallpapers.searched, busy: OnlineWallpapers.busy,
                detailsBusy: OnlineWallpapers.detailsBusy, details: OnlineWallpapers.details,
                requests: OnlineWallpapers.requestTimes.length,
                error: OnlineWallpapers.error, directoryError: Wallpaper.directoryError,
                files: Wallpaper.files.length,
                meteredKnown: OnlineWallpapers.meteredKnown, metered: OnlineWallpapers.metered });
        }
    }''')
        entry.write_text(source)
        picker = shell / 'Settings/WallpaperPicker.qml'
        picker.write_text(picker.read_text().replace('    id: root', '    id: root\n    objectName: "wallpaperPicker"', 1))
        env = {**os.environ, 'HOME': str(home), 'XDG_RUNTIME_DIR': str(runtime),
               'XDG_CONFIG_HOME': str(home / '.config'), 'XDG_DATA_HOME': str(home / '.local/share'),
               'XDG_STATE_HOME': str(home / '.local/state'), 'XDG_CACHE_HOME': str(home / '.cache'),
               'QT_QPA_PLATFORM': 'wayland', 'QT_QUICK_BACKEND': 'software', 'WLR_BACKENDS': 'headless',
               'WLR_RENDERER': 'pixman', 'WLR_LIBINPUT_NO_DEVICES': '1', 'CYBEXOS_ASSISTANT': '0',
               'CYBEXOS_CONNECTED_WIDGETS': '0', 'CYBEXOS_DEVELOPER_TOOLS': '0', 'CYBEXOS_WELCOME': '0',
               'QT_PLUGIN_PATH': subprocess.check_output(['qtpaths', '--query', 'QT_INSTALL_PLUGINS'], text=True).strip(),
               'SSL_CERT_FILE': '/etc/ssl/certs/ca-certificates.crt', 'CYBEXOS_LANG': os.environ.get('CYBEXOS_LANG', 'en'),
               'QML_IMPORT_PATH': str(imports) + ':' + os.environ.get('CYBEXOS_QML_IMPORT_PATH', ''),
               **shell_fonts.fontconfig(base)}
        for name in ('DISPLAY', 'WAYLAND_DISPLAY', 'HYPRLAND_INSTANCE_SIGNATURE', 'SWAYSOCK'):
            env.pop(name, None)

        def start(argv, log):
            handle = (base / log).open('w')
            proc = subprocess.Popen(argv, env=env, stdout=handle, stderr=subprocess.STDOUT, start_new_session=True)
            handle.close()
            processes.append(proc)
            return proc

        def wait(predicate, label, seconds=25):
            until = time.monotonic() + seconds
            while time.monotonic() < until:
                value = predicate()
                if value:
                    return value
                time.sleep(0.2)
            raise AssertionError(f'Timeout: {label}\n' + (base / 'qs.log').read_text(errors='replace'))

        def ipc(target, method, *args):
            result = subprocess.run(['qs', 'ipc', '-p', str(shell), 'call', target, method, *args],
                                    env=env, capture_output=True, text=True, timeout=10)
            return result.stdout.strip() if result.returncode == 0 else "ipc-unavailable"

        def state():
            try:
                return json.loads(ipc('wallpaper-test', 'state'))
            except (json.JSONDecodeError, subprocess.TimeoutExpired):
                return {}

        def screenshot(name):
            if not KEEP:
                return
            time.sleep(0.7)
            target = OUTPUT / name
            subprocess.run(['grim', str(target)], env=env, check=True, timeout=10)
            print(str(target))

        try:
            (base / 'sway.conf').write_text('output HEADLESS-1 mode 1440x900\nseat seat0 fallback true\n'
                'for_window [title="Cybex OS Settings"] floating enable, resize set 1000 740, move position center\n')
            sway = base / 'sway'
            shutil.copyfile(os.environ.get('CYBEXOS_SWAY_BINARY') or shutil.which('sway'), sway)
            sway.chmod(0o700)
            start([str(sway), '-c', str(base / 'sway.conf')], 'sway.log')
            sockets = wait(lambda: [p for p in runtime.glob('wayland-*') if p.is_socket()], 'Sway')
            env['WAYLAND_DISPLAY'] = sockets[0].name
            env['SWAYSOCK'] = str(next(runtime.glob('sway-ipc.*.sock')))
            dbus = ['dbus-run-session']
            if env.get('CYBEXOS_DBUS_SESSION_CONFIG'):
                dbus += ['--config-file', env['CYBEXOS_DBUS_SESSION_CONFIG']]
            start([*dbus, '--', 'qs', '--no-color', '-p', str(shell)], 'qs.log')
            wait(lambda: ipc('settings', 'open', 'wallpaper') == '', 'Settings IPC')
            for scale in (100, 125, 150, 200):
                ipc('wallpaper-test', 'scale', str(scale))
                bounds = json.loads(ipc('wallpaper-test', 'footer'))
                assert len(bounds['buttons']) == 3, bounds
                assert all(button['top'] >= 0 and button['bottom'] <= bounds['height'] - 1
                           for button in bounds['buttons']), (scale, bounds)
            ipc('wallpaper-test', 'scale', '100')
            initial = wait(lambda: state().get('picker') and state(), 'default Wallhaven picker')
            assert initial['wall'] == '' and not initial['paletteReady'] and not initial['paletteBusy'], initial
            assert initial['tab'] == 'online' and initial['current'] == '' and initial['themeWallpaper'] == '', initial
            requests_before = state()['requests']
            ipc('wallpaper-test', 'automatic')
            assert state()['requests'] == requests_before, 'Unknown metering auto-loaded a listing'
            ipc('wallpaper-test', 'meter', 'true', 'true')
            requests_before = state()['requests']
            ipc('wallpaper-test', 'automatic')
            assert state()['requests'] == requests_before, 'Metered connection auto-loaded a listing'
            ipc('wallpaper-test', 'meter', 'false', 'true')
            ipc('wallpaper-test', 'tab', 'library')
            wait(lambda: state().get('tab') == 'library' and state().get('selected'), 'library preview')
            # Keep one virtual keyboard attached across the whole sequence.
            # Creating/destroying it for every key changes Sway's seat focus.
            keyboard = start(['wtype', '-s', '800', '-d', '100', '-k', 'Right', '-k', 'Return',
                              '-s', '1200', '-k', 'Tab', '-k', 'Return', '-s', '200'], 'keyboard.log')
            time.sleep(0.25)
            subprocess.run(['swaymsg', '[title="Cybex OS Settings"]', 'focus'], env=env, check=True, capture_output=True)
            ipc('wallpaper-test', 'focusLocal')
            wait(lambda: state().get('selected', {}).get('fileName') == 'second.png', 'keyboard selection')
            assert state()['wall'] == '', 'Keyboard selection unexpectedly applied the wallpaper'
            keyboard.wait(timeout=5)
            chosen = wait(lambda: state().get('wall') == 'second.png' and state(), 'personal wallpaper applied')
            assert chosen['current'].endswith('/second.png'), chosen
            wait(lambda: state().get('files') == 2, 'folder model update')
            screenshot('my-pictures.png')
            if os.environ.get('CYBEXOS_WALLPAPER_KEYBOARD_ONLY') == '1':
                return
            ipc('wallpaper', 'browse')
            online = wait(lambda: state().get('searched') and not state().get('busy') and state(), 'Wallhaven listing')
            assert online['results'] > 0 and not online['error'], online
            previous = online['wall']
            ipc('wallpaper-test', 'selectFirst')
            detail = wait(lambda: not state().get('detailsBusy') and state().get('details') and state(), 'Wallhaven details')
            assert detail['wall'] == previous, 'Preview unexpectedly applied the online image'
            count = detail['requests']
            ipc('wallpaper-test', 'selectFirst')
            assert state()['requests'] == count, 'Cached selection made another API request'
            if requests is not None:
                assert online['results'] == 1 and detail['details']['uploader'] == 'fixture', detail
                assert [url.path for url in requests] == ['/api/v1/search', '/api/v1/w/ab1234'], requests
                assert parse_qs(requests[0].query)['purity'] == ['100'], requests
            screenshot('wallhaven.png')
            print(json.dumps({'initial': initial, 'selectedOnline': detail}, indent=2))
            # Selection and thumbnail loading must never save the original.
            assert len(list((home / 'Pictures/Wallpapers').glob('*'))) == 2
            assert ipc('wallpaper-test', 'budget') == 'paused', '45-request budget was exceeded'
            keyboard = start(['wtype', '-s', '500', '-k', 'Escape', '-s', '100'], 'escape.log')
            time.sleep(0.2)
            ipc('wallpaper-test', 'focusRoot')
            keyboard.wait(timeout=5)
            wait(lambda: json.loads(ipc('settings', 'status')).get('open') is False, 'Escape closes Settings')
            errors = QML_ERRORS.findall((base / 'qs.log').read_text(errors='replace'))
            assert not errors, errors
            print('PASS: Wallhaven default, plain background, personal preview/apply, online details, no full-image download or QML errors')
        except Exception:
            print((base / 'qs.log').read_text(errors='replace') if (base / 'qs.log').exists()
                  else (base / 'sway.log').read_text(errors='replace'))
            raise
        finally:
            for proc in reversed(processes):
                try: os.killpg(proc.pid, signal.SIGTERM)
                except ProcessLookupError: pass
            for proc in reversed(processes):
                try: proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    os.killpg(proc.pid, signal.SIGKILL)
                    proc.wait()
            # dbus-run-session owns qs; allow its just-exited descendant to
            # be reaped before the final comparison, with no blanket signals.
            # Only this test's own: another test's shell may stay alive.
            for _ in range(50):
                if not owned_shells(runtime):
                    break
                time.sleep(0.1)
            process_guard(runtime)


if __name__ == '__main__':
    main()
