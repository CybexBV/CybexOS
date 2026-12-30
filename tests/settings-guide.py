#!/usr/bin/env python3
"""Show in Settings in the real Settings window, under a private headless Sway:
Ask Cybex's settings_show tool (Common/AssistantTools.qml) opens Settings at
a row, scrolls to it and a focus ring marks it (Settings/SettingsGuide.qml).
Never touches a session, the user's config or the host.

Run through nix develop with grim and wtype on PATH, e.g.
  nix develop -c nix shell nixpkgs#grim nixpkgs#wtype -c python3 -B tests/settings-guide.py

It checks the tool's answer and its failures (a row this computer does not
show among them); that every row of the search index with a key or an
anchor is found and marked, and a row with neither opens its page and tab
without a ring; that a row on a page's second tab opens on that tab and a
row found by its search anchor is marked like a keyed one; that the ring
surrounds the row, in view, at a wide and a narrow window, for a row near
the top and the bottom of a page, inside a folded Advanced group and in a
widget's dialog; that a second call moves it; that reduced motion draws it
at once; that it holds still once settled; that a keyboard user lands on the
row's control; and that each way of ending works: changing the setting,
leaving the page, closing Settings, another jump, the row going away and the
time running out. The same fakes
as tests/settings-pages.py stand in for cybex, hyprctl and the pointer
tools. Only the PNG screenshots survive, and only in
CYBEXOS_SETTINGS_SCREENSHOTS when it is set.
"""
from __future__ import annotations
import atexit
import importlib.util
import json
import os
from pathlib import Path
import select
import shutil
import socket
import subprocess
import shell_native
import tempfile
import time

import shell_fonts

ROOT = Path(__file__).resolve().parents[1]
KEEP = os.environ.get('CYBEXOS_SETTINGS_SCREENSHOTS')
OUTPUT = Path(KEEP) if KEEP else Path(tempfile.mkdtemp(prefix='cybexos-settings-guide-'))
if not KEEP:
    atexit.register(shutil.rmtree, OUTPUT, True)

# The Settings pages test's fakes (cybex, the pointer tools, hyprctl) and its
# QML error pattern.
_spec = importlib.util.spec_from_file_location('settings_pages', Path(__file__).with_name('settings-pages.py'))
PAGES = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(PAGES)

TEST_IPC = '''
    function findNamed(item, name) {
        if (!item) return null;
        if (item.objectName === name) return item;
        for (const child of item.children || []) {
            const found = shell.findNamed(child, name);
            if (found) return found;
        }
        if (item.contentItem && item.contentItem !== item) return shell.findNamed(item.contentItem, name);
        return null;
    }
    // The window's root: its content and the overlay that dialogs (and then the guide) open on.
    function guideItem() {
        return shell.findNamed(guideSettings.contentItem.parent || guideSettings.contentItem, "settingsGuide");
    }
    function guideContains(item, ancestor) {
        for (let node = item; node; node = node.parent)
            if (node === ancestor) return true;
        return false;
    }
    property var toolAnswer: null
    IpcHandler {
        id: guideTestIpc
        target: "guide-test"
        function point(row: string): void {
            shell.toolAnswer = null;
            AssistantTools.handle("settings_show", { row: row },
                result => shell.toolAnswer = { ok: true, result: result },
                error => shell.toolAnswer = { ok: false, error: error });
        }
        function answer(): string { return JSON.stringify(shell.toolAnswer); }
        function state(): string {
            const guide = shell.guideItem();
            const frame = guide ? shell.findNamed(guide, "settingsGuideFrame") : null;
            const marker = guide ? shell.findNamed(guide, "settingsGuideMarker") : null;
            const ring = guide ? shell.findNamed(guide, "settingsGuideRing") : null;
            const measured = guide ? guide.measure() : null;
            const window = guideSettings.contentItem;
            const at = ring ? ring.mapToItem(guide, 0, 0) : null;
            const row = guide && guide.row ? guide.row : null;
            const control = guide ? guide.focusedControl : null;
            return JSON.stringify({
                timeout: Settings.guideTimeout, key: Settings.guideKey, state: Settings.guideState, ended: Settings.guideEnded,
                page: Settings.page, tab: Settings.tab, open: Settings.panelOpen,
                shown: guide ? guide.shown : false, leaving: guide ? guide.leaving : false,
                inView: guide ? guide.inView : false, inOverlay: guide ? guide.parent === guide.overlay : false,
                ring: ring && frame ? { x: at.x, y: at.y, width: ring.width, height: ring.height,
                    visible: frame.visible && ring.visible, opacity: ring.opacity * frame.opacity,
                    animating: marker.animating } : null,
                row: measured ? measured.row : null, viewport: measured ? measured.viewport : null,
                highlighted: row && row.highlighted !== undefined ? row.highlighted : null,
                rowVisible: row ? row.visible : false,
                focus: control ? { inRow: !!(row && shell.guideContains(control, row)), active: control.activeFocus,
                    focus: control.focus } : null,
                keyboard: FocusModality.keyboard, windowActive: guideSettings.active,
                windowWidth: window.width, windowHeight: window.height });
        }
        function keyboard(on: bool): void { FocusModality.keyboard = on; }
        function setValue(key: string, json: string): void { Settings.set(key, JSON.parse(json)); }
        function toggle(key: string): void { Settings.set(key, !Settings[key]); }
        function showPage(id: string): void { Settings.page = id; }
        function showTab(id: string, tab: string): void { Settings.setTab(id, tab); }
        function close(): void { Settings.closePanel(); }
        function highlight(key: string): void { Settings.highlightKey = ""; Settings.highlightKey = key; }
        function timeout(ms: int): void { Settings.guideTimeout = ms; }
        function scrollPage(y: real): void {
            const guide = shell.guideItem();
            if (guide && guide.page) guide.page.contentY = y;
        }
        function closeDialogs(): void {
            const view = shell.findNamed(guideSettings.contentItem, "settingsView");
            view.handleEscape();
        }
        function mark(text: string): void { console.log("TEST-MARK " + text); }
    }
    function guideDispatch(fn, args) {
        switch (fn) {
        case "point": guideTestIpc.point(String(args[0])); return "";
        case "answer": return guideTestIpc.answer();
        case "state": return guideTestIpc.state();
        case "keyboard": guideTestIpc.keyboard(args[0] === true || args[0] === "true"); return "";
        case "setValue": guideTestIpc.setValue(String(args[0]), String(args[1])); return "";
        case "toggle": guideTestIpc.toggle(String(args[0])); return "";
        case "showPage": guideTestIpc.showPage(String(args[0])); return "";
        case "showTab": guideTestIpc.showTab(String(args[0]), String(args[1])); return "";
        case "close": guideTestIpc.close(); return "";
        case "highlight": guideTestIpc.highlight(String(args[0])); return "";
        case "timeout": guideTestIpc.timeout(Number(args[0])); return "";
        case "scrollPage": guideTestIpc.scrollPage(Number(args[0])); return "";
        case "closeDialogs": guideTestIpc.closeDialogs(); return "";
        case "mark": guideTestIpc.mark(String(args[0])); return "";
        default: throw new Error("Unknown guide-test method: " + fn);
        }
    }
    SocketServer {
        id: guideTestSocketServer
        active: path !== ""
        path: Quickshell.env("XDG_RUNTIME_DIR") ? (Quickshell.env("XDG_RUNTIME_DIR") + "/cybexos-test-eval.sock") : ""
        handler: Socket {
            id: guideTestSocketClient
            parser: SplitParser {
                onRead: line => {
                    if (!line) return;
                    let reqId = null;
                    try {
                        const req = JSON.parse(line);
                        reqId = req && req.id !== undefined ? req.id : null;
                        const result = shell.guideDispatch(String(req.fn), Array.isArray(req.args) ? req.args : []);
                        guideTestSocketClient.write(JSON.stringify({ id: reqId, result: result }) + "\\n");
                    } catch (error) {
                        guideTestSocketClient.write(JSON.stringify({ id: reqId, error: String(error) }) + "\\n");
                    }
                    guideTestSocketClient.flush();
                }
            }
        }
    }'''


def intersects(a, b):
    return a['x'] < b['x'] + b['width'] and b['x'] < a['x'] + a['width'] \
        and a['y'] < b['y'] + b['height'] and b['y'] < a['y'] + a['height']


def main():
    for executable in ('qs', 'sway', 'grim', 'cmake', 'node'):
        if not shutil.which(executable):
            raise SystemExit(f'{executable} is required; use nix develop with grim')
    lua = next((name for name in (os.environ.get('CYBEXOS_TEST_LUA'), 'lua', 'lua5.4', 'luajit')
                if name and shutil.which(name)), None)
    if not lua:
        raise SystemExit('Lua is required; use nix develop')
    PAGES.EDITOR.process_guard()
    OUTPUT.mkdir(parents=True, exist_ok=True)
    processes = []
    with tempfile.TemporaryDirectory(prefix='private-', dir=OUTPUT) as temporary, \
            tempfile.TemporaryDirectory(prefix='cxw-', dir='/tmp') as runtime_directory:
        base = Path(temporary)
        runtime, home = Path(runtime_directory), base / 'home'
        (runtime / 'cybexos').mkdir()
        (home / '.config/cybexos/hypr').mkdir(parents=True)
        (home / '.config/cybexos/shell.json').write_text(json.dumps({'v': 31, 'wall': ''}))
        (home / 'doctor.json').write_text(json.dumps(PAGES.DOCTOR))
        (home / 'maintenance.json').write_text(json.dumps(PAGES.MAINTENANCE))
        shell = base / 'runtime/quickshell'
        shutil.copytree(ROOT / 'desktop/quickshell', shell)
        imports = shell_native.imports(base)
        entry = shell / 'shell.qml'
        source = entry.read_text().replace('SettingsWindow {}', 'SettingsWindow { id: guideSettings }')
        assert 'guideSettings' in source
        source = source.replace('    id: shell', '    id: shell' + TEST_IPC, 1)
        entry.write_text(source)
        # A computer without a battery, whatever the host's UPower says.
        battery = shell / 'Common/Battery.qml'
        laptop = 'readonly property bool isLaptop: device !== null && device.isLaptopBattery'
        assert laptop in battery.read_text()
        battery.write_text(battery.read_text().replace(laptop, 'readonly property bool isLaptop: false'))

        # The handle of every row of the search index the guide can mark.
        pointable = json.loads(subprocess.run(
            ['node', '-e', 'const { load } = require(process.argv[1]); const G = load("SettingsGuide.js");'
             ' process.stdout.write(JSON.stringify(load("SettingsSearchData.js").ROWS'
             '.filter(G.pointable).map(G.handle)))', str(ROOT / 'tests/quickshell/shell.cjs')],
            capture_output=True, text=True, check=True).stdout)
        assert len(pointable) > 80, pointable
        stub = subprocess.run(['node', '-e', "process.stdout.write(require(process.argv[1]).stub)",
                               str(ROOT / 'tests/quickshell/keybindings-support.cjs')],
                              capture_output=True, text=True, check=True).stdout
        resolver = base / 'resolve.lua'
        resolver.write_text(f'package.path = {json.dumps(str(ROOT / "desktop/hypr/?.lua"))} .. ";" .. package.path\n'
                            'package.preload.features = function() return {} end\n'
                            + stub + "\nrequire('bindings')\nrequire('keybinding_preferences')\n")
        (base / 'bin').mkdir()
        for name in ('gsettings', 'dbus-update-activation-environment', 'nix-store', 'systemctl', 'xrdb', 'xsetroot'):
            path = base / 'bin' / name
            path.write_text(PAGES.FAKE_POINTER_TOOL)
            path.chmod(0o700)
        for name, program in (('hyprctl', PAGES.EDITOR.FAKE_HYPRCTL), ('cybex', PAGES.FAKE_CYBEX)):
            path = base / 'bin' / name
            path.write_text(program)
            path.chmod(0o700)

        env = {**os.environ, 'HOME': str(home), 'XDG_RUNTIME_DIR': str(runtime),
               'XDG_CONFIG_HOME': str(home / '.config'), 'XDG_DATA_HOME': str(home / '.local/share'),
               'XDG_STATE_HOME': str(home / '.local/state'), 'XDG_CACHE_HOME': str(home / '.cache'),
               'QT_QPA_PLATFORM': 'wayland', 'QT_QUICK_BACKEND': 'software', 'WLR_BACKENDS': 'headless',
               'WLR_RENDERER': 'pixman', 'WLR_LIBINPUT_NO_DEVICES': '1', 'CYBEXOS_ASSISTANT': '0',
               'CYBEXOS_CONNECTED_WIDGETS': '0', 'CYBEXOS_DEVELOPER_TOOLS': '0', 'CYBEXOS_WELCOME': '0',
               'CYBEXOS_LANG': 'en', 'CYBEXOS_TEST_LUA': shutil.which(lua), 'CYBEXOS_TEST_RESOLVER': str(resolver),
               'PATH': str(base / 'bin') + os.pathsep + os.environ['PATH'],
               'QT_PLUGIN_PATH': subprocess.check_output(['qtpaths', '--query', 'QT_INSTALL_PLUGINS'], text=True).strip(),
               'QML_IMPORT_PATH': str(imports) + ':' + os.environ.get('CYBEXOS_QML_IMPORT_PATH', ''),
               'PYTHONDONTWRITEBYTECODE': '1', 'GSETTINGS_BACKEND': 'memory',
               **shell_fonts.fontconfig(base)}
        for name in ('DISPLAY', 'WAYLAND_DISPLAY', 'HYPRLAND_INSTANCE_SIGNATURE', 'SWAYSOCK', 'DBUS_SESSION_BUS_ADDRESS',
                     'XCURSOR_THEME', 'XCURSOR_SIZE'):
            env.pop(name, None)
        subprocess.run([str(base / 'bin/hyprctl'), 'reload'], env=env, check=True, capture_output=True)

        def start(argv, log):
            handle = (base / log).open('w')
            proc = subprocess.Popen(argv, env=env, stdout=handle, stderr=subprocess.STDOUT, start_new_session=True)
            handle.close()
            processes.append(proc)
            return proc

        sock_path = runtime / 'cybexos-test-eval.sock'
        sock_state = {'sock': None, 'file': None, 'id': 0}

        def close_socket():
            if sock_state['file'] is not None:
                try:
                    sock_state['file'].close()
                except OSError:
                    pass
                sock_state['file'] = None
            if sock_state['sock'] is not None:
                try:
                    sock_state['sock'].close()
                except OSError:
                    pass
                sock_state['sock'] = None

        def socket_ipc(method, *args):
            if sock_state['sock'] is not None:
                try:
                    if select.select([sock_state['sock']], [], [], 0)[0]:
                        close_socket()
                except OSError:
                    close_socket()
            if sock_state['sock'] is None:
                client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                client.settimeout(10)
                try:
                    client.connect(str(sock_path))
                except OSError:
                    client.close()
                    return 'ipc-unavailable'
                sock_state['sock'] = client
                sock_state['file'] = client.makefile('rwb', buffering=0)
            sock_state['id'] += 1
            req_id = sock_state['id']
            payload = (json.dumps({'id': req_id, 'fn': method, 'args': list(args)}) + '\n').encode('utf-8')
            try:
                sock_state['sock'].sendall(payload)
                line = sock_state['file'].readline()
            except TimeoutError:
                close_socket()
                return 'ipc-timeout'
            except OSError:
                close_socket()
                return 'ipc-unavailable'
            if not line:
                close_socket()
                return 'ipc-unavailable'
            reply = json.loads(line.decode('utf-8'))
            if reply.get('id') != req_id or 'error' in reply:
                return 'ipc-unavailable'
            return str(reply.get('result', '')).strip()

        def ipc(target, method, *args):
            if target == 'guide-test':
                return socket_ipc(method, *args)
            try:
                result = subprocess.run(['qs', 'ipc', '-p', str(shell), 'call', target, method, *args],
                                        env=env, capture_output=True, text=True, timeout=10)
            except subprocess.TimeoutExpired:
                return 'ipc-timeout'
            return result.stdout.strip() if result.returncode == 0 else 'ipc-unavailable'

        def state():
            try:
                return json.loads(ipc('guide-test', 'state'))
            except json.JSONDecodeError:
                return {}

        def wait(predicate, label, seconds=20):
            until = time.monotonic() + seconds
            while time.monotonic() < until:
                value = predicate()
                if value:
                    return value
                time.sleep(0.025)
            raise AssertionError(f'Timeout: {label}\n{json.dumps(state(), indent=1)[:4000]}')

        def answer():
            try:
                return json.loads(ipc('guide-test', 'answer'))
            except json.JSONDecodeError:
                return None

        def resize(width, height):
            subprocess.run(['swaymsg', '[title="Cybex OS Settings"]', 'resize', 'set', str(width), str(height)],
                           env=env, check=True, capture_output=True)
            wait(lambda: abs((s := state()).get('windowWidth', 0) - width) <= 8 and s, f'the window at {width}×{height}')

        def screenshot(name):
            ipc('guide-test', 'mark', name)
            if not KEEP:
                return
            time.sleep(0.6)
            target = OUTPUT / name
            subprocess.run(['grim', str(target)], env=env, check=True, timeout=10)
            print(target)

        def show(key):
            """settings_show for KEY, through the shell's own tool; its answer once the ring marks it."""
            ipc('guide-test', 'point', key)
            reply = wait(answer, f'settings_show {key} answered')
            return reply

        def pointing(key, label):
            """The ring settled around KEY's row, with the row in view."""
            s = wait(lambda: (s := state()).get('state') == 'pointing' and s.get('key') == key
                     and s.get('ring') and s['ring']['visible'] and s['ring']['opacity'] == 1
                     and not s['ring']['animating'] and s,
                     f'the ring settled at {key} ({label})', 12)
            ring, row, viewport = s['ring'], s['row'], s['viewport']
            assert s['inView'], (label, s)
            # Around the row, a few pixels clear of it on every side.
            assert ring['x'] < row['x'] and ring['y'] < row['y'], (label, s)
            assert ring['x'] + ring['width'] > row['x'] + row['width'], (label, s)
            assert ring['y'] + ring['height'] > row['y'] + row['height'], (label, s)
            assert row['x'] - ring['x'] <= 8 and row['y'] - ring['y'] <= 8, (label, s)
            # The row's first line is in the page's viewport: it was scrolled to.
            line = row['y'] + min(row['height'], 40) / 2
            assert viewport['y'] <= line <= viewport['y'] + viewport['height'], (label, s)
            return s

        def ended(reason):
            wait(lambda: (s := state()).get('state') != 'finding' and s.get('ended') == reason
                 and s.get('key') == '' and s, f'the guide ended: {reason}')
            # The ring goes: nothing of it is left once it has faded.
            return wait(lambda: not (s := state()).get('shown') and not (s.get('ring') or {}).get('visible') and s,
                        f'the ring gone after {reason}')

        try:
            (base / 'sway.conf').write_text('output HEADLESS-1 mode 1440x900\nseat seat0 fallback true\n'
                'for_window [title="Cybex OS Settings"] floating enable, resize set 1120 816, move position center\n')
            sway = base / 'sway'
            shutil.copyfile(os.environ.get('CYBEXOS_SWAY_BINARY') or shutil.which('sway'), sway)
            sway.chmod(0o700)
            start([str(sway), '-c', str(base / 'sway.conf')], 'sway.log')
            sockets = wait(lambda: [p for p in runtime.glob('wayland-*') if p.is_socket()], 'Sway')
            env['WAYLAND_DISPLAY'] = sockets[0].name
            env['SWAYSOCK'] = str(wait(lambda: next(runtime.glob('sway-ipc.*.sock'), None), 'Sway IPC'))
            dbus = ['dbus-run-session']
            if env.get('CYBEXOS_DBUS_SESSION_CONFIG'):
                dbus += ['--config-file', env['CYBEXOS_DBUS_SESSION_CONFIG']]
            start([*dbus, '--', 'qs', '--no-color', '-p', str(shell)], 'qs.log')
            wait(lambda: ipc('guide-test', 'answer') == 'null', 'the test IPC')

            # Failures first: an unknown key, and a setting no Settings row shows.
            ipc('guide-test', 'point', 'glass')
            failed = wait(answer, 'the unknown key refused')
            assert failed == {'ok': False, 'error': 'There is no setting called glass. Use settings_search to find one.'}, failed
            ipc('guide-test', 'point', 'idleInhibitUntilMs')
            failed = wait(answer, 'a key without a row refused')
            assert not failed['ok'] and 'Settings has no row for idleInhibitUntilMs' in failed['error'], failed
            # The retired character's state is no setting at all.
            ipc('guide-test', 'point', 'assistantShown')
            failed = wait(answer, 'a retired key refused')
            assert failed == {'ok': False, 'error': 'There is no setting called assistantShown. '
                                                    'Use settings_search to find one.'}, failed
            assert state()['open'] is False, 'nothing opened for them'
            assert state()['timeout'] == 30000, 'default guide timeout'

            # A row on a tabbed page opens on its own tab, not the page's first:
            # an anchor on Keyboard's second tab and a switch on Backup's
            # second. Then an anchor on a page without tabs.
            for key, page, tab, where in (
                    ('shortcuts-add', 'keyboard', 'shortcuts', 'Keyboard › Shortcuts › Add shortcut'),
                    ('storage-automatic', 'backup', 'recovery',
                     'Backup & storage › Recovery points › Automatic weekly cleanup'),
                    ('applications-terminal', 'applications', '', 'Applications › Terminal')):
                reply = show(key)
                assert reply['ok'] and reply['result']['where'] == where and reply['result']['shown'], reply
                s = pointing(key, f'{page} {tab}'.strip())
                assert (s['page'], s['tab']) == (page, tab), s
            # Every row of the index with a key or an anchor is found and
            # marked, on whichever page, tab or dialog holds it (the
            # Wallpaper page among them, which does not scroll).
            for handle in pointable:
                reply = show(handle)
                assert reply['ok'] and reply['result']['shown'] is True and reply['result']['row'] == handle, reply
            ipc('guide-test', 'close')
            ended('closed')
            for handle in ('wall', 'shuffle', 'notifDnd', 'controlIcon'):
                assert show(handle)['ok']
                pointing(handle, 'a row found by its anchor or in a page that does not scroll')

            # A row this computer does not show (Power's "Only on battery",
            # with no battery here and the switch off): Settings looks for
            # it, then the tool says so.
            ipc('guide-test', 'setValue', 'idleSuspendBatteryOnly', 'false')
            ipc('guide-test', 'point', 'idleSuspendBatteryOnly')
            failed = wait(answer, 'a row this computer does not show')
            assert failed == {'ok': False, 'error': 'Settings has no Only on battery row on this computer, '
                                                    'so it could not be shown.'}, failed
            assert state()['ended'] == 'missing', state()

            # A row with neither a key nor an anchor: Settings opens its page
            # and tab without a ring, and the answer says so and where to look.
            # A guide that was marking a row on that page ends.
            assert show('shortcuts-add')['ok']
            pointing('shortcuts-add', 'before a row the guide cannot mark')
            reply = show('keyboard:hand-written-shortcuts')
            assert reply['ok'], reply
            note = reply['result'].pop('note')
            assert reply['result'] == {
                'row': 'keyboard:hand-written-shortcuts', 'label': 'Hand-written shortcuts', 'page': 'Keyboard',
                'tab': 'Shortcuts', 'group': 'Keyboard shortcuts', 'widget': '',
                'where': 'Keyboard › Shortcuts › Hand-written shortcuts', 'shown': False}, reply
            assert note.startswith('Settings is open on Keyboard › Shortcuts, but ') and \
                note.endswith('Keyboard shortcuts › Hand-written shortcuts.') and 'Whiz' not in note, note
            s = ended('other')
            assert (s['open'], s['page'], s['tab'], s['state']) == (True, 'keyboard', 'shortcuts', ''), s
            # From a closed window, on a page's first tab when it is the row's.
            ipc('guide-test', 'close')
            wait(lambda: state().get('open') is False and state(), 'Settings closed')
            reply = show('keyboard:keyboard-layouts')
            assert reply['ok'] and reply['result']['shown'] is False, reply
            s = wait(lambda: (s := state()).get('open') and s, 'Settings open on Keyboard')
            assert (s['page'], s['tab'], s['key'], s['shown']) == ('keyboard', 'layouts', '', False), s
            ipc('guide-test', 'close')

            # A row near the top of a page, in a wide window: the answer says
            # where it is in Settings' words, and the ring marks the row.
            reply = show('glassEnabled')
            assert reply['ok'], reply
            result = reply['result']
            assert (result['where'], result['page'], result['label'], result['shown']) == \
                ('Appearance › Glass effect', 'Appearance', 'Glass effect', True), result
            wide = pointing('glassEnabled', 'wide, near the top')
            assert wide['page'] == 'appearance', wide
            screenshot('01-wide-glass-effect.png')

            # Changing that setting ends it; the ring fades.
            ipc('guide-test', 'toggle', 'glassEnabled')
            ended('changed')

            # Inside the folded "Advanced text options": it unfolds and the ring marks it.
            reply = show('shellFontSize')
            assert reply['ok'] and reply['result']['label'] == 'Base font size', reply
            pointing('shellFontSize', 'inside Advanced')
            # A second call moves the ring to another row of the page.
            reply = show('themeMode')
            assert reply['ok'], reply
            moved = pointing('themeMode', 'moved on the same page')
            assert moved['ended'] == '', moved

            # Near the bottom of a long page.
            reply = show('pointerHideIdle')
            assert reply['ok'], reply
            bottom = pointing('pointerHideIdle', 'near the bottom of the page')
            assert bottom['row']['y'] > bottom['viewport']['y'] + bottom['viewport']['height'] / 3, bottom

            # Leaving the page ends it.
            ipc('guide-test', 'showPage', 'wallpaper')
            ended('page')

            # Leaving the tab on the same page also ends the guide.
            assert show('shortcuts-add')['ok']
            pointing('shortcuts-add', 'before switching tabs')
            ipc('guide-test', 'showTab', 'keyboard', 'layouts')
            ended('page')

            # Another jump (the palette, a Home link) ends it too.
            assert show('notifPosition')['ok']
            pointing('notifPosition', 'notifications')
            ipc('guide-test', 'highlight', 'notifDuration')
            ended('other')

            # A narrow window, in the dark theme: the rail folds to icons and
            # rows stack; the ring still surrounds the whole row.
            ipc('guide-test', 'setValue', 'themeMode', json.dumps('dark'))
            resize(560, 640)
            for key in ('glassEnabled', 'themeMode', 'shellFontSize', 'accent', 'pointerHideIdle', 'clock24'):
                reply = show(key)
                assert reply['ok'], reply
                pointing(key, 'narrow window')
            show('glassEnabled')
            pointing('glassEnabled', 'narrow window')
            screenshot('02-narrow-dark-glass-effect.png')

            # Closing Settings ends it.
            ipc('guide-test', 'close')
            ended('closed')

            # Wide again, light: a row in a widget's dialog. The ring draws
            # over the dialog, and closing the dialog ends the guide.
            ipc('guide-test', 'setValue', 'themeMode', json.dumps('light'))
            reply = show('weather-location')
            assert reply['ok'] and reply['result']['where'] == 'Bar & island › Weather › Weather location', reply
            resize(1120, 816)
            dialog = pointing('weather-location', 'in a widget dialog')
            assert dialog['inOverlay'], dialog
            screenshot('03-dialog-weather-location.png')
            ipc('guide-test', 'closeDialogs')
            ended('gone')

            # Scrolled out of view the ring waits unseen, and comes back with the row.
            assert show('pointerHideIdle')['ok']
            pointing('pointerHideIdle', 'before scrolling')
            ipc('guide-test', 'scrollPage', '0')
            wait(lambda: not (s := state()).get('inView') and not s['ring']['visible'] and s,
                 'the ring hidden with the row scrolled away')
            assert state()['state'] == 'pointing'

            # The time runs out.
            ipc('guide-test', 'timeout', '5000')
            assert show('clock24')['ok']
            pointing('clock24', 'before the time runs out')
            ended('time')
            ipc('guide-test', 'timeout', '30000')

            # Page loading itself can change focus. Set each modality after
            # loading and move between controls on that same page.
            assert show('notifDuration')['ok']
            pointing('notifDuration', 'the page loaded')
            ipc('guide-test', 'keyboard', 'true')
            assert show('notifPosition')['ok']
            s = pointing('notifPosition', 'keyboard user')
            focus = s['focus']
            assert focus and focus['inRow'] and focus['focus'], s
            assert focus['active'] or not s['windowActive'], s
            ipc('guide-test', 'keyboard', 'false')
            assert show('notifDuration')['ok']
            s = pointing('notifDuration', 'pointer user')
            assert not s['keyboard'] and s['focus'] is None, s

            # Reduced motion: the ring is simply there, still, from the first frame.
            ipc('guide-test', 'setValue', 'reducedMotion', 'true')
            assert show('glassEnabled')['ok']
            s = wait(lambda: (s := state()).get('state') == 'pointing' and s.get('ring') and s['ring']['visible']
                     and s, 'reduced motion')
            assert s['ring']['opacity'] == 1 and not s['ring']['animating'], s
            ipc('guide-test', 'close')
            ended('closed')

            log = (base / 'qs.log').read_text()
            problems = [line for line in log.splitlines() if PAGES.QML_ERRORS.search(line)]
            assert not problems, '\n'.join(problems[:40])
            print('settings guide: all checks passed')
        except BaseException:
            for name in ('qs.log', 'sway.log'):
                path = base / name
                if path.exists():
                    print(f'--- {name}\n' + path.read_text()[-12000:])
            raise
        finally:
            close_socket()
            for proc in reversed(processes):
                try:
                    os.killpg(proc.pid, 15)
                except ProcessLookupError:
                    pass
            for proc in processes:
                try:
                    proc.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    os.killpg(proc.pid, 9)
    PAGES.EDITOR.process_guard(runtime)


if __name__ == '__main__':
    main()
