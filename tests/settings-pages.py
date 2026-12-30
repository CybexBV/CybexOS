#!/usr/bin/env python3
"""Exercise the redesigned Settings window (2026-10) in the real shell, under a
private headless Sway. Never touches a session, the user's config or the host.

Run through nix develop with grim and wtype on PATH, e.g.
  nix develop -c nix shell nixpkgs#grim nixpkgs#wtype -c python3 -B tests/settings-pages.py

It opens every page and tab, follows legacy page ids (shortcuts, storage,
about), drives Back, the palette (Enter jumps and highlights, Ctrl+Enter
flips a switch in place), Home's Recently changed with Undo, and drafts on
two pages reviewed and applied from the header's Changes sheet. Appearance's
Pointer group lists stand-in themes and one of the person's own, applies a
size and hand through recording gsettings and activation-environment fakes,
and shows a failed download (nix-store is a fake that cannot reach the
cache). `cybex` is a
fake that records every call and answers the doctor, so the regional change
the sheet prepares is checked as the one combined `cybex config region` call
it sends, and nothing reaches pkexec. Online accounts opens its Add an account
picker with this GNOME Online Accounts build's provider kinds (and GOA's own
logos when CYBEXOS_GOA_ICONS names them), and a stand-in cybexos-goa-account
shows that choosing one closes Settings and brings it back with the result. Only the PNG screenshots survive, and
only in CYBEXOS_SETTINGS_SCREENSHOTS when it is set.
"""
from __future__ import annotations
import atexit
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import shell_native
import tempfile
import time

import shell_fonts

ROOT = Path(__file__).resolve().parents[1]
KEEP = os.environ.get('CYBEXOS_SETTINGS_SCREENSHOTS')
OUTPUT = Path(KEEP) if KEEP else Path(tempfile.mkdtemp(prefix='cybexos-settings-'))
if not KEEP:
    atexit.register(shutil.rmtree, OUTPUT, True)
QML_ERRORS = re.compile(r'TypeError|ReferenceError|Binding loop|is not a type|Type \w+ unavailable'
                        r'|Cannot assign|Unable to assign|Illegal method name|Failed to load configuration'
                        r'|Cannot anchor|Cannot specify anchors|Duplicate|non-existent')

# The shortcut editor's fake hyprctl (real bindings.lua through the Node
# tests' Lua stub) and its guard against touching a live desktop.
_spec = importlib.util.spec_from_file_location('shortcut_editor', Path(__file__).with_name('shortcut-editor.py'))
EDITOR = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(EDITOR)

DOCTOR = {'version': 1, 'checkedAt': '2026-10-28T12:00:00Z', 'overall': 'suggestion',
          'counts': {'problem': 0, 'suggestion': 1, 'ok': 9, 'info': 1, 'unknown': 0},
          'scope': 'Read-only checks of this computer. They do not qualify hardware or change anything.',
          'checks': [{'id': check, 'state': state, 'title': check, 'summary': '', 'detail': '', 'facts': {}}
                     for check, state in (('graphics', 'ok'), ('drivers', 'ok'), ('firmware-files', 'info'),
                                          ('services', 'ok'), ('audio', 'ok'), ('secure-boot', 'ok'),
                                          ('firmware-updates', 'suggestion'), ('storage', 'ok'), ('battery', 'ok'),
                                          ('time', 'ok'), ('desktop', 'ok'))]}
MAINTENANCE = {'schema': 1, 'state': 'idle', 'policy': {'automatic': True, 'keepConfirmed': 5, 'keepDays': 30},
               'desiredPolicy': {'automatic': True, 'keepConfirmed': 5, 'keepDays': 30},
               'configurationError': '', 'configurationChanged': False, 'recoveryPending': False,
               'space': {'total': 1000 * 1024**3, 'available': 214 * 1024**3, 'low': False},
               'deployments': [{'id': 'a' * 32, 'confirmed': True, 'retired': False, 'eligible': False,
                                'pinned': False, 'reasons': ['Running system']}]}
# Records every call; answers what Settings reads. Anything that would ask
# for authorization succeeds here without doing anything.
FAKE_CYBEX = r'''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
home = Path(os.environ["HOME"])
args = sys.argv[1:]
with (home / "cybex-calls").open("a") as log:
    log.write(json.dumps(args) + "\n")
if args == ["doctor", "--json"]:
    sys.stdout.write((home / "doctor.json").read_text()); sys.exit(0)
if args[:2] == ["maintenance", "status"]:
    sys.stdout.write((home / "maintenance.json").read_text()); sys.exit(0)
if args[:2] == ["config", "region"]:
    sys.exit(0)
sys.exit(127)
'''
# Exercise the real session file and commands under Sway. Only capture and
# placement need a Hyprland session (covered by nix/tests/desktop-sessions.nix).
SESSION_HELPER = r'''#!/usr/bin/env python3
import json, os, runpy, sys
from pathlib import Path
session = runpy.run_path(os.environ["CYBEXOS_TEST_SESSIONS"])
def capture(result):
    rows = [dict(desktop=app + ".desktop", app=app, cwd="", workspace=number,
                 monitor="DP-1", layout="dwindle", floating=False, fullscreen=0,
                 fullscreenClient=0, focused=False, visible=False, box=[0, 0, 1, 1])
            for app, number in (("Kitty", 1), ("Firefox", 2), ("Folio", 2))]
    return {"savedAt": 1000, "windows": rows}
def restore(saved, result):
    result["reused"] = len(saved["windows"])
    Path.home().joinpath("opened-desktop").write_text(sys.argv[-1])
session["run"].__globals__.update(capture=capture, restore=restore)
print(json.dumps(session["run"](sys.argv[1:])))
'''
# Every pointer helper call that would reach the desktop or Nix, recorded.
# Settings' bridge to GNOME Online Accounts (desktop/goa-account): the real
# one's provider list; a dialog the person closes without adding anything;
# for Microsoft 365, one that stays open until Settings cancels it; for
# Exchange, one that ignores Cancel until Settings kills it; and Nextcloud,
# WebDAV and IMAP answers: added, added unverified, refused.
FAKE_GOA_ACCOUNT = r'''#!/usr/bin/env python3
import json, os, signal, sys, time
from pathlib import Path
args = sys.argv[1:]
with (Path(os.environ["HOME"]) / "goa-calls").open("a") as log:
    log.write(json.dumps(args) + "\n")
if args == ["list"]:
    names = [("google", "Google"), ("webdav", "WebDAV"), ("owncloud", "Nextcloud"),
             ("exchange", "Microsoft Exchange"), ("imap_smtp", "IMAP and SMTP"),
             ("kerberos", "Kerberos"), ("ms_graph", "Microsoft 365")]
    print(json.dumps({"providers": [{"type": t, "name": n} for t, n in names]})); sys.exit(0)
def cancelled(*_):
    print(json.dumps({"result": "cancelled"}), flush=True); sys.exit(3)
if args == ["add", "ms_graph"]:
    signal.signal(signal.SIGTERM, cancelled)
    (Path(os.environ["HOME"]) / "ms_graph-ready").touch()
    while True:
        time.sleep(0.2)
if args == ["add", "exchange"]:
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
    (Path(os.environ["HOME"]) / "exchange-ready").touch()
    while True:
        time.sleep(0.2)
answers = {"owncloud": ({"result": "added", "id": "account_9"}, 0),
           "webdav": ({"result": "added", "id": "account_8", "reason": "unverified"}, 0),
           "imap_smtp": ({"result": "failed", "reason": "denied"}, 1)}
if args[:1] == ["add"] and args[1] in answers:
    answer, code = answers[args[1]]
    print(json.dumps(answer)); sys.exit(code)
cancelled()
'''

FAKE_POINTER_TOOL = r'''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
with (Path(os.environ["HOME"]) / "pointer-calls").open("a") as log:
    log.write(json.dumps([os.path.basename(sys.argv[0])] + sys.argv[1:]) + "\n")
if os.path.basename(sys.argv[0]) == "nix-store":
    sys.stderr.write("error: unable to download 'https://cache.nixos.org/x.narinfo': Couldn't resolve host name\n")
    sys.exit(1)
'''
_pointer_spec = importlib.util.spec_from_file_location('test_pointer', ROOT / 'tests/nixos/test_pointer.py')
POINTER_FIXTURES = importlib.util.module_from_spec(_pointer_spec)
_pointer_spec.loader.exec_module(POINTER_FIXTURES)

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
    function visibleControl(item, name) {
        if (!item || !item.visible || !item.enabled) return null;
        if (item.objectName === name || (item.Accessible.name === name &&
                [Accessible.RadioButton, Accessible.CheckBox, Accessible.PageTab].includes(item.Accessible.role)))
            return item;
        for (const child of item.children || []) {
            const found = shell.visibleControl(child, name);
            if (found) return found;
        }
        return null;
    }
    function settingsView() { return shell.findNamed(pagesSettings.contentItem, "settingsView"); }
    // The window's root: its content and the overlay that dialogs open on.
    function settingsRoot() { return pagesSettings.contentItem.parent || pagesSettings.contentItem; }
    IpcHandler {
        target: "settings-test"
        // The pointer resting on a page's name, and the two places for a page.
        function point(page: string, inside: bool): void {
            const view = shell.settingsView();
            view.point(view.placeOf(page), inside);
        }
        function places(): string {
            const view = shell.settingsView();
            return JSON.stringify([view.front, view.spare].map(slot => ({ place: slot.place,
                ready: slot.status === Loader.Ready, visible: slot.visible, still: slot.leaving === false
                    && slot.x === 0 && slot.opacity === 1, made: slot.item ? String(slot.item) : "" })));
        }
        function alpine(scene: string, artOnly: bool): void { Themes.applyAlpine(scene, artOnly); }
        function undoTheme(): void { Settings.undoReset(); }
        function appearance(): string {
            return JSON.stringify([Settings.wall, Settings.theme, Settings.glassEnabled,
                Settings.iconStyle, Settings.barStyle, Settings.dock, Settings.reducedMotion, Settings.dockPinned]);
        }
        function look(): string {
            const view = shell.settingsView();
            const page = view.appearance;
            const preview = shell.findNamed(page, "settingsDesktopPreview");
            const orb = shell.findNamed(preview, "settingsAssistantOrb");
            const mini = shell.findNamed(page, "settingsMiniature");
            const picture = shell.findNamed(page, "desktopPreviewWallpaper");
            return JSON.stringify({ detail: page ? page.detail : null, mode: Settings.themeMode,
                effective: Settings.effectiveMode, glass: Settings.glassEnabled, accent: Settings.accent,
                source: Settings.paletteMode, undo: Settings.undoAvailable,
                preview: !!preview?.visible, mini: !!mini?.visible,
                orb: !!orb?.visible && orb.width > 0 && orb.height === orb.width && orb.mode === AssistantOrb.Ready,
                picture: picture?.status === Image.Ready ? String(picture.source) : "" });
        }
        function pressControl(name: string): bool {
            const item = shell.visibleControl(shell.settingsView(), name);
            if (!item) return false;
            item.forceActiveFocus();
            if (item.Accessible.role === Accessible.CheckBox) item.Accessible.toggleAction();
            else item.Accessible.pressAction();
            return true;
        }
        function state(): string {
            const view = shell.settingsView();
            const palette = view ? shell.findNamed(view, "settingsPalette") : null;
            const sheet = view ? shell.findNamed(view, "changesSheet") : null;
            const loader = view ? shell.findNamed(view, "settingsPageLoader") : null;
            return JSON.stringify({ open: Settings.panelOpen, page: Settings.page, tab: Settings.tab,
                history: Settings.pageHistory, canGoBack: view ? view.canGoBack : false,
                pageReady: !!(loader && loader.item), pageName: loader && loader.item ? String(loader.item.objectName) : "",
                changes: SettingsUi.SettingsChanges.items.map(item => item.id),
                plan: SettingsUi.SettingsChanges.plan, applying: SettingsUi.SettingsChanges.applying,
                changeError: SettingsUi.SettingsChanges.error,
                palette: palette ? { open: palette.open, choices: palette.choices.map(entry => entry.kind + ":" + entry.title) } : null,
                sheet: sheet ? sheet.open : null,
                recent: SettingsRecent.rows.map(row => row.key),
                regionLoaded: SystemSettings.region.loaded, regionDirty: SettingsUi.RegionDrafts.dirty,
                prepared: SettingsUi.RegionDrafts.prepared, highlight: Settings.highlightKey,
                shortcuts: shell.findNamed(pagesSettings.contentItem, "shortcutsPage") !== null,
                home: shell.findNamed(pagesSettings.contentItem, "settingsHomePage") !== null,
                overviewReady: Overview.open && !!pagesOverview.loadedView && pagesOverview.keyboardActive,
                searchHint: view ? view.searchHintShown : false, compactNav: view ? view.compactNav : false,
                dnd: Settings.notifDnd, clock24: Settings.clock24 });
        }
        function openPalette(text: string): void { shell.settingsView().openPalette(text); }
        function draftTouchpad(): void {
            const edit = SettingsUi.InputDrafts.touchpad;
            edit.draft = Object.assign({}, edit.draft, { tap: !edit.draft.tap });
        }
        function draftTimezone(value: string): void { SettingsUi.RegionDrafts.timezone = value; }
        function draftLocale(value: string): void { SettingsUi.RegionDrafts.locale = value; }
        function openReview(): void { shell.settingsView().openChanges(); }
        function applyChanges(): string { return String(SettingsUi.SettingsChanges.apply()); }
        function discardAll(): void { SettingsUi.SettingsChanges.discardAll(); }
        function goBack(): string { return String(shell.settingsView().goBack()); }
        function showPage(id: string): void { Settings.page = id; }
        function showTab(target: string, id: string): void { Settings.setTab(target, id); }
        function setValue(key: string, json: string): void { Settings.set(key, JSON.parse(json)); }
        function undoRecent(key: string): void { SettingsRecent.undo(SettingsRecent.rows.find(row => row.key === key)); }
        function pressEscape(): string { return String(shell.settingsView().handleEscape()); }
        function desktops(): string {
            return JSON.stringify([SavedSessions.busy, SavedSessions.sessions.length, SavedSessions.startup,
                SavedSessions.tone, !!shell.findNamed(shell.settingsView(), "desktopName")]);
        }
        function desktopControl(control: string): bool {
            const row = shell.findNamed(shell.settingsView(), control);
            if (!row || !row.visible || !row.enabled) return false;
            if (control === "desktopName") row.focusField();
            else if (control === "desktopAtLogin") row.picked("Development");
            else row.triggered();
            return true;
        }
        function accounts(): string {
            const picker = shell.findNamed(shell.settingsRoot(), "accountPicker");
            return JSON.stringify({ picker: SystemSettings.accountPickerOpen, shown: !!(picker && picker.visible),
                loaded: SystemSettings.accountProvidersLoaded,
                available: SystemSettings.accounts.snapshot.available,
                requested: SystemSettings.accountPickerRequested,
                rows: (SystemSettings.accounts.snapshot.accounts || []).length,
                leading: picker ? picker.leading.map(p => p.type) : [], others: picker ? picker.others.map(p => p.type) : [],
                running: SystemSettings.accountTaskRunning, notice: SystemSettings.accountNotice,
                tone: SystemSettings.accountNoticeTone,
                focus: picker && picker.visible ? picker.stops().findIndex(item => item.activeFocus) : -1,
                stops: picker && picker.visible ? picker.stops().length : 0 });
        }
        function openAccountPicker(): void { SystemSettings.accountPickerOpen = true; }
        function refreshAccounts(): void { SystemSettings.accounts.refresh(); }
        function startAccount(type: string, label: string): string { return String(SystemSettings.addAccount(type, label)); }
        function cancelAccount(): void { SystemSettings.cancelAccountTask(); }
        // What Tab (forward) or Shift+Tab does from the focused stop in the picker.
        function stepAccountPicker(forward: bool): void {
            const picker = shell.findNamed(shell.settingsRoot(), "accountPicker");
            const stops = picker.stops();
            picker.step(stops.find(item => item.activeFocus) || stops[0], forward);
        }
        function requestAccountPicker(): void { Calendar.addAccount(); }
        function chooseAccount(type: string): void {
            const picker = shell.findNamed(shell.settingsRoot(), "accountPicker");
            picker.choose(SystemSettings.accountProviders.find(p => p.type === type));
        }
        function mark(text: string): void { console.log("TEST-MARK " + text); }
        function pointer(): string {
            return JSON.stringify({ loaded: Pointer.loaded, applied: Pointer.applied, failure: Pointer.failure,
                failureDetail: Pointer.failureDetail,
                failedTheme: Pointer.failedTheme, downloading: Pointer.downloading, applyError: Pointer.applyError,
                resolved: { chosen: Pointer.resolved.chosen, theme: Pointer.resolved.theme, size: Pointer.resolved.size,
                    explicit: Pointer.resolved.explicit },
                themes: Pointer.themes.map(theme => [theme.id, theme.source, theme.installed, theme.downloadable]) });
        }
        function pickPointer(id: string): void { Pointer.pick(id); }
        function controlIcon(): string {
            // Widget options open in a dialog on the window's overlay.
            const group = shell.findNamed(shell.settingsRoot(), "controlIconGroup");
            const picker = group ? shell.findNamed(group, "controlIconPicker") : null;
            const preview = group ? shell.findNamed(group, "controlIconPreview") : null;
            const first = picker ? shell.findNamed(picker, "controlIconResult") : null;
            return JSON.stringify({ group: !!group, value: Settings.controlIcon, prompt: Settings.controlIconPrompt,
                picker: !!(picker && picker.visible), loaded: group ? group.catalogueLoaded : false,
                results: group ? group.results.map(result => result.name) : [],
                first: first ? first.value : "", preview: !!(preview && preview.visible) });
        }
        function chooseControlIcon(mode: string): void {
            const group = shell.findNamed(shell.settingsRoot(), "controlIconGroup");
            shell.findNamed(group, "controlIconChoice-" + mode).activate();
        }
        function pickFirstIcon(): void {
            const group = shell.findNamed(shell.settingsRoot(), "controlIconGroup");
            shell.findNamed(shell.findNamed(group, "controlIconPicker"), "controlIconResult").pick();
        }
        // What stays beside the island's clock, and one item's choice pressed.
        function beside(): string { return JSON.stringify(Settings.islandItems.map(item => item.id + ":" + item.show)); }
        function resetBeside(): void { Settings.resetKeys(["islandItems"], "Beside the clock"); }
        function chooseBeside(id: string, label: string): bool {
            const choice = shell.visibleControl(shell.findNamed(shell.settingsView(), "islandShow-" + id), label);
            if (choice) choice.Accessible.pressAction();
            return !!choice;
        }
        function popout(): string {
            return JSON.stringify({ open: Popouts.open, name: Popouts.currentName, island: Popouts.island });
        }
        function scrollTo(name: string): void {
            const item = shell.findNamed(shell.settingsRoot(), name);
            if (item) item.forceActiveFocus();
        }
        function highlight(key: string): void { Settings.highlightKey = ""; Settings.highlightKey = key; }
    }'''


def main():
    for executable in ('qs', 'sway', 'grim', 'wtype', 'cmake', 'node'):
        if not shutil.which(executable):
            raise SystemExit(f'{executable} is required; use nix develop with grim and wtype')
    lua = next((name for name in (os.environ.get('CYBEXOS_TEST_LUA'), 'lua', 'lua5.4', 'luajit')
                if name and shutil.which(name)), None)
    if not lua:
        raise SystemExit('Lua is required; use nix develop')
    EDITOR.process_guard()
    OUTPUT.mkdir(parents=True, exist_ok=True)
    processes = []
    with tempfile.TemporaryDirectory(prefix='private-', dir=OUTPUT) as temporary, \
            tempfile.TemporaryDirectory(prefix='cxg-', dir='/tmp') as runtime_directory:
        base = Path(temporary)
        # Sway and Quickshell put their sockets below this path. Nix's TMPDIR
        # plus the screenshot directory can exceed AF_UNIX's limit.
        runtime, home = Path(runtime_directory), base / 'home'
        (runtime / 'cybexos').mkdir()
        (home / '.config/cybexos/hypr').mkdir(parents=True)
        # An older desktop with another bar style: the island replaces it.
        (home / '.config/cybexos/shell.json').write_text(json.dumps({'v': 31, 'wall': '', 'barStyle': 'attached'}))
        (home / 'doctor.json').write_text(json.dumps(DOCTOR))
        (home / 'maintenance.json').write_text(json.dumps(MAINTENANCE))
        shell = base / 'runtime/quickshell'
        shutil.copytree(ROOT / 'desktop/quickshell', shell)
        imports = shell_native.imports(base)
        entry = shell / 'shell.qml'
        source = entry.read_text().replace('SettingsWindow {}', 'SettingsWindow { id: pagesSettings }')
        source = source.replace('OverviewWindow {}', 'OverviewWindow { id: pagesOverview }')
        source = source.replace('import "Common"\n', 'import "Common"\nimport "Settings" as SettingsUi\n', 1)
        assert 'pagesSettings' in source and 'pagesOverview' in source and 'SettingsUi' in source
        source = source.replace('    id: shell', '    id: shell' + TEST_IPC, 1)
        entry.write_text(source)

        stub = subprocess.run(['node', '-e', "process.stdout.write(require(process.argv[1]).stub)",
                               str(ROOT / 'tests/quickshell/keybindings-support.cjs')],
                              capture_output=True, text=True, check=True).stdout
        resolver = base / 'resolve.lua'
        resolver.write_text(f'package.path = {json.dumps(str(ROOT / "desktop/hypr/?.lua"))} .. ";" .. package.path\n'
                            'package.preload.features = function() return {} end\n'
                            + stub + "\nrequire('bindings')\nrequire('keybinding_preferences')\n")
        # Pointer themes: stand-ins for the installed catalogue ones, one of
        # the person's own, and a machine record of downloadable store paths.
        icons = base / 'icons'
        catalogue = json.loads((ROOT / 'desktop/quickshell/assets/pointers/catalogue.json').read_text())
        for theme in catalogue['themes']:
            if theme.get('bundled'):
                for name in filter(None, (theme['id'], theme.get('left'))):
                    POINTER_FIXTURES.theme(icons, name, shapes=('default',))
        POINTER_FIXTURES.theme(home / '.local/share/icons', 'MyPointer', index='[Icon Theme]\nName=My Pointer\n')
        machine = base / 'pointers.json'
        machine.write_text(json.dumps({'v': 1, 'default': {'theme': 'Adwaita', 'size': 24},
            'downloads': {theme['package']: '/nix/store/' + 'a' * 32 + '-' + theme['package'].replace('.', '-')
                          for theme in catalogue['themes'] if not theme.get('bundled')}}))
        (base / 'bin').mkdir()
        for name in ('gsettings', 'dbus-update-activation-environment', 'nix-store', 'systemctl', 'xrdb', 'xsetroot'):
            path = base / 'bin' / name
            path.write_text(FAKE_POINTER_TOOL)
            path.chmod(0o700)
        for name, program in (('hyprctl', EDITOR.FAKE_HYPRCTL), ('cybex', FAKE_CYBEX),
                              ('cybexos-sessions', SESSION_HELPER),
                              ('cybexos-goa-account', FAKE_GOA_ACCOUNT)):
            path = base / 'bin' / name
            path.write_text(program)
            path.chmod(0o700)

        env = {**os.environ, 'HOME': str(home), 'XDG_RUNTIME_DIR': str(runtime),
               'XDG_CONFIG_HOME': str(home / '.config'), 'XDG_DATA_HOME': str(home / '.local/share'),
               'XDG_STATE_HOME': str(home / '.local/state'), 'XDG_CACHE_HOME': str(home / '.cache'),
               'QT_QPA_PLATFORM': 'wayland', 'QT_QUICK_BACKEND': 'software', 'WLR_BACKENDS': 'headless',
               'WLR_RENDERER': 'pixman', 'WLR_LIBINPUT_NO_DEVICES': '1', 'CYBEXOS_ASSISTANT': '0',
               'CYBEXOS_CONNECTED_WIDGETS': '0', 'CYBEXOS_DEVELOPER_TOOLS': '0', 'CYBEXOS_WELCOME': '0',
               'CYBEXOS_LANG': os.environ.get('CYBEXOS_LANG', 'en'),
               'CYBEXOS_TEST_SESSIONS': str(ROOT / 'assets/scripts/cybexos-sessions'),
               'CYBEXOS_TEST_LUA': shutil.which(lua), 'CYBEXOS_TEST_RESOLVER': str(resolver),
               'PATH': str(base / 'bin') + os.pathsep + os.environ['PATH'],
               'QT_PLUGIN_PATH': subprocess.check_output(['qtpaths', '--query', 'QT_INSTALL_PLUGINS'], text=True).strip(),
               'QML_IMPORT_PATH': str(imports) + ':' + os.environ.get('CYBEXOS_QML_IMPORT_PATH', ''),
               'PYTHONDONTWRITEBYTECODE': '1', 'XCURSOR_PATH': f'~/.icons:~/.local/share/icons:{icons}',
               'CYBEXOS_POINTER_MACHINE': str(machine), 'GSETTINGS_BACKEND': 'memory',
               **shell_fonts.fontconfig(base)}
        # GOA's provider marks, as the desktop wrapper adds them: its icons
        # only, never its applications folder (which would hide the system's
        # MIME index for GOA's OAuth2 handler).
        if os.environ.get('CYBEXOS_GOA_ICONS'):
            (base / 'goa-data').mkdir()
            (base / 'goa-data/icons').symlink_to(os.environ['CYBEXOS_GOA_ICONS'])
            env['XDG_DATA_DIRS'] = str(base / 'goa-data') + ':' + os.environ.get('XDG_DATA_DIRS', '/usr/local/share:/usr/share')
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

        def ipc(target, method, *args):
            try:
                result = subprocess.run(['qs', 'ipc', '-p', str(shell), 'call', target, method, *args],
                                        env=env, capture_output=True, text=True, timeout=10)
            except subprocess.TimeoutExpired:
                return 'ipc-timeout'
            return result.stdout.strip() if result.returncode == 0 else 'ipc-unavailable'

        def state():
            try:
                return json.loads(ipc('settings-test', 'state'))
            except json.JSONDecodeError:
                return {}

        def wait(predicate, label, seconds=25):
            until = time.monotonic() + seconds
            while time.monotonic() < until:
                value = predicate()
                if value:
                    return value
                time.sleep(0.15)
            raise AssertionError(f'Timeout: {label}\n{json.dumps(state(), indent=1)[:4000]}')

        def screenshot(name, settle=0.8):
            ipc('settings-test', 'mark', name)
            if not KEEP:
                return
            if settle:
                time.sleep(settle)
            target = OUTPUT / name
            subprocess.run(['grim', str(target)], env=env, check=True, timeout=10)
            print(target)

        def focus_settings():
            subprocess.run(['swaymsg', '[title="Cybex OS Settings"]', 'focus'], env=env, check=True, capture_output=True)

        def keys(*argv):
            focus_settings()
            subprocess.run(['wtype', *argv], env=env, check=True, timeout=10)
            time.sleep(0.4)

        def show(page, tab=None):
            ipc('settings', 'open', page)
            expect = tab or ''
            return wait(lambda: (s := state()).get('pageReady') and s.get('tab', '') == expect and s, f'page {page}/{tab}')

        def pointer():
            try:
                return json.loads(ipc('settings-test', 'pointer'))
            except json.JSONDecodeError:
                return {}

        def pointer_calls():
            path = home / 'pointer-calls'
            return [json.loads(line) for line in path.read_text().splitlines()] if path.exists() else []

        def calls():
            path = home / 'cybex-calls'
            return [json.loads(line) for line in path.read_text().splitlines()] if path.exists() else []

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
            start(['wtype', '-s', '600000'], 'seat-keyboard.log')

            # Settings starts on Home, which replaced About.
            wait(lambda: ipc('settings', 'open', '') == '', 'Settings IPC')
            first = wait(lambda: (s := state()).get('home') and s, 'Home')
            assert first['page'] == 'home' and not first['canGoBack'], first
            screenshot('01-home.png', settle=2.8)
            assert not first['searchHint'], 'the full rail shows its own "/" key cap'

            # The compact strip says once that "/" searches. Using it retires the tip.
            subprocess.run(['swaymsg', '[title="Cybex OS Settings"]', 'resize', 'set', '640', '620'],
                           env=env, check=True, capture_output=True)
            wait(lambda: (s := state()).get('compactNav') and s.get('searchHint'), 'the compact search tip')
            screenshot('01b-narrow-home.png')
            keys('/')
            wait(lambda: ((s := state()).get('palette') or {}).get('open') and not s.get('searchHint'),
                 '"/" opens the palette and retires the tip')
            assert ipc('settings-test', 'pressEscape') == 'true'
            subprocess.run(['swaymsg', '[title="Cybex OS Settings"]', 'resize', 'set', '1120', '816'],
                           env=env, check=True, capture_output=True)
            wait(lambda: not state().get('compactNav'), 'the full rail again')

            def desktops(count, startup=''):
                wait(lambda: json.loads(ipc('settings-test', 'desktops')) == [False, count, startup, 'info', True],
                     'saved desktop list')

            def control(name):
                assert ipc('settings-test', 'desktopControl', name) == 'true', name

            ipc('settings', 'close')
            wait(lambda: not json.loads(ipc('settings', 'status'))['open'], 'Settings closed')
            assert ipc('overview', 'open') == ''
            wait(lambda: state().get('overviewReady'), 'Overview active')
            screenshot('saved-desktops-overview.png', settle=1.8)
            subprocess.run(['wtype', '-M', 'ctrl', '-k', 's', '-m', 'ctrl'], env=env, check=True, timeout=10)
            wait(lambda: state().get('page') == 'workspaces' and state().get('pageReady'), 'Ctrl+S in Overview')
            desktops(0)
            control('desktopName')
            keys('Development', '-k', 'Return')
            desktops(1)
            control('desktopAtLogin')
            desktops(1, 'Development')
            screenshot('saved-desktops.png')
            control('replaceDesktop')
            control('confirmDesktop')
            desktops(1, 'Development')
            control('openDesktop')
            wait(lambda: (home / 'opened-desktop').exists(), 'desktop reopened')
            assert (home / 'opened-desktop').read_text() == 'Development'
            desktops(1, 'Development')
            control('removeDesktop')
            control('cancelDesktop')
            desktops(1, 'Development')
            control('removeDesktop')
            control('confirmDesktop')
            desktops(0)

            # Every page and tab loads; the tabbed pages keep their tab.
            for page, tab in (('appearance', None), ('wallpaper', None), ('bar', None), ('control', None), ('workspaces', None),
                              ('notifications', None), ('plugins', None), ('displays', None), ('sound', None),
                              ('network', None), ('touchpad', None), ('keyboard', 'layouts'), ('power', None),
                              ('security', None), ('accounts', None), ('assistant', 'ask'), ('applications', None),
                              ('region', None), ('backup', 'backups')):
                show(page, tab)

            # The Bar page with the island: each item has its own choice, and
            # the keyboard moves one past the clock, which stays the middle.
            def beside():
                return json.loads(ipc('settings-test', 'beside'))
            def index(name):
                return next(at for at, item in enumerate(beside()) if item.startswith(name + ':'))
            assert json.loads(ipc('settings', 'values'))['barStyle'] == 'island', 'the style from before the island'
            show('bar')
            usual = beside()
            screenshot('19-bar-island.png', settle=1.8)
            assert ipc('settings-test', 'chooseBeside', 'batt', 'Always') == 'true'
            wait(lambda: 'batt:always' in beside(), 'the battery stays')
            assert ipc('settings-test', 'chooseBeside', 'clock', 'When needed') == 'false', 'the clock is there or not'
            assert ipc('settings-test', 'chooseBeside', 'clock', 'When open') == 'true'
            wait(lambda: 'clock:open' in beside(), 'the clock goes')
            ipc('settings-test', 'scrollTo', 'islandItem-weather')
            keys('-k', 'space', '-k', 'Up')
            screenshot('20-bar-island-moving.png')
            keys('-k', 'space')
            wait(lambda: index('weather') == index('clock') - 1, 'the weather is left of the clock')
            assert index('date') == index('clock') + 1, beside()
            ipc('settings-test', 'scrollTo', 'islandItem-weather')
            keys('-k', 'space', '-k', 'Down', '-k', 'Escape')
            assert index('weather') == index('clock') - 1, 'Escape leaves it where it was'
            screenshot('21-bar-island-changed.png')
            ipc('settings-test', 'scrollTo', 'islandShow-modes')
            subprocess.run(['swaymsg', '[title="Cybex OS Settings"]', 'resize', 'set', '640', '720'],
                           env=env, check=True, capture_output=True)
            ipc('settings-test', 'scrollTo', 'islandItem-date')
            screenshot('22-bar-island-narrow.png')
            subprocess.run(['swaymsg', '[title="Cybex OS Settings"]', 'resize', 'set', '1120', '816'],
                           env=env, check=True, capture_output=True)
            show('control')
            screenshot('23-control-center-island.png', settle=1.8)
            # Another style keeps its own lanes, and the island its own list.
            kept = beside()
            ipc('settings-test', 'setValue', 'barStyle', json.dumps('hug'))
            show('bar')
            screenshot('24-bar-full.png', settle=1.8)
            assert beside() == kept, 'the full bar leaves the island its choices'
            show('control')
            screenshot('25-control-center-full.png', settle=1.8)
            ipc('settings-test', 'setValue', 'barStyle', json.dumps('island'))
            ipc('settings-test', 'resetBeside')
            wait(lambda: beside() == usual, 'the usual list again')

            # The page whose name the pointer rests on is made out of sight,
            # and is the very one that comes when it is clicked. Until it is
            # ready the page on show stays.
            def places():
                return json.loads(ipc('settings-test', 'places'))
            show('appearance')
            wait(lambda: [p['place'] for p in places()] == ['appearance/', ''] and places()[0]['still'],
                 'the page before it is taken apart')
            ipc('settings-test', 'point', 'network', 'true')
            made = wait(lambda: (p := places())[1]['place'] == 'network/' and p[1]['ready'] and p, 'a page made ahead')
            assert made[0]['place'] == 'appearance/' and made[0]['visible'] and not made[1]['visible'], made
            show('network')
            after = wait(lambda: (p := places())[0]['still'] and p, 'the page has slid in')
            assert after[0]['made'] == made[1]['made'] and after[0]['visible'], (made, after)
            # Passing over a name makes nothing.
            wait(lambda: places()[1]['place'] == '', 'only one page is left')
            ipc('settings-test', 'point', 'network', 'false')
            ipc('settings-test', 'point', 'sound', 'true')
            ipc('settings-test', 'point', 'sound', 'false')
            time.sleep(0.4)
            assert places()[1]['place'] == '', places()
            # Going on before a page has come ends on the last one asked for.
            for page in ('sound', 'displays', 'power'):
                ipc('settings', 'open', page)
            wait(lambda: (p := places())[0]['place'] == 'power/' and p[0]['still'] and p[1]['place'] == '',
                 'the last page asked for, and only that')
            # Online accounts: Settings' own picker, then GOA's dialog for the
            # chosen kind with Settings out of the way, then the result.
            show('accounts')
            def accounts():
                return json.loads(ipc('settings-test', 'accounts'))
            ipc('settings-test', 'openAccountPicker')
            picked = wait(lambda: (a := accounts())['shown'] and a['loaded'] and a, 'the Add an account picker')
            assert picked['leading'] == ['google', 'ms_graph', 'owncloud'], picked
            assert picked['others'] == ['imap_smtp', 'webdav', 'exchange', 'kerberos'], picked
            # The keyboard starts on Google and goes round the sheet: from
            # Google back to Cancel, and from Cancel on to Google again.
            wait(lambda: accounts()['focus'] == 0, 'focus on the first account kind')
            ipc('settings-test', 'stepAccountPicker', 'false')
            wait(lambda: (a := accounts())['focus'] == a['stops'] - 1, 'Shift+Tab from Google reaches Cancel')
            ipc('settings-test', 'stepAccountPicker', 'true')
            wait(lambda: accounts()['focus'] == 0, 'Tab from Cancel stays in the sheet')
            screenshot('19-account-picker.png')
            assert ipc('settings-test', 'pressEscape') == 'true'
            wait(lambda: not accounts()['picker'] and state()['open'], 'Escape closes only the picker')
            # The calendar's Add account opens the picker only where online
            # accounts are installed; here they are not, so the page's own
            # message stays in view.
            show('plugins')
            ipc('settings-test', 'requestAccountPicker')
            wait(lambda: state()['page'] == 'accounts', 'the calendar request lands on Online accounts')
            wait(lambda: (a := accounts()).get('available') is False and not a['requested'],
                 'account request answered without GOA')
            assert not accounts()['picker'], accounts()
            ipc('settings-test', 'openAccountPicker')
            wait(lambda: accounts()['shown'], 'the picker again')
            ipc('settings-test', 'chooseAccount', 'google')
            goa_calls = home / 'goa-calls'
            wait(lambda: goa_calls.exists() and '["add", "google"]' in goa_calls.read_text(), 'the helper opened for Google')
            back = wait(lambda: (s := state())['open'] and s['page'] == 'accounts' and (a := accounts())['notice'] and a,
                        'Settings back with the result')
            assert back['notice'] == 'The sign-in was cancelled.' and not back['picker'], back
            screenshot('20-account-result.png')
            # Accounts on the page: the provider's logo, Reconnect for one that
            # needs attention, the calendar switch.
            # Supply GOA's answer at the backend boundary. A refresh from
            # returning to Settings used to overwrite a direct QML assignment.
            rows = [
                {'id': 'a1', 'path': '/a1', 'provider': 'Google', 'providerType': 'google', 'identity': 'person@example.com',
                 'attention': False, 'locked': False, 'calendar': True, 'calendarDisabled': False},
                {'id': 'a2', 'path': '/a2', 'provider': 'Microsoft 365', 'providerType': 'ms_graph', 'identity': 'work@example.com',
                 'attention': True, 'locked': False, 'calendar': True, 'calendarDisabled': True},
                {'id': 'a3', 'path': '/a3', 'provider': 'IMAP and SMTP', 'providerType': 'imap_smtp', 'identity': 'mail@example.com',
                 'attention': False, 'locked': True, 'calendar': False, 'calendarDisabled': True}]
            backend = shell / 'scripts/system_settings_accounts.py'
            staged = backend.with_suffix('.tmp')
            staged.write_text(backend.read_text() + f'\nAccountSettings.accounts = lambda self: {rows!r}\n')
            staged.replace(backend)
            ipc('settings-test', 'refreshAccounts')
            wait(lambda: accounts()['rows'] == len(rows), 'account list refreshed')
            screenshot('21-account-rows.png')
            # On the open page, with accounts available, the calendar's Add
            # account opens the picker straight away.
            ipc('settings-test', 'requestAccountPicker')
            wait(lambda: accounts()['shown'], 'the calendar request opening the picker on an open page')
            assert ipc('settings-test', 'pressEscape') == 'true'
            wait(lambda: not accounts()['picker'], 'the picker closed again')
            # Settings reopened while GOA's dialog is open offers Cancel, and
            # cancelling closes the dialog and says so.
            assert ipc('settings-test', 'startAccount', 'ms_graph', 'Microsoft 365') == 'true'
            wait(lambda: not state()['open'] and accounts()['running'], 'Settings out of the way')
            show('accounts')
            wait(lambda: accounts()['running'], 'the sign-in still running')
            screenshot('22-account-signing-in.png')
            wait(lambda: (home / 'ms_graph-ready').exists(), 'ms_graph cancellation handler ready')
            ipc('settings-test', 'cancelAccount')
            cancelled = wait(lambda: (a := accounts())['notice'] and not a['running'] and a, 'Cancel answered')
            assert cancelled['notice'] == 'The sign-in was cancelled.', cancelled
            # The notice is for that visit: leaving the page clears it.
            show('plugins')
            wait(lambda: accounts()['notice'] == '', 'the notice cleared on leaving the page')
            show('accounts')
            # A helper that ignores Cancel is stopped by Settings itself.
            assert ipc('settings-test', 'startAccount', 'exchange', 'Microsoft Exchange') == 'true'
            wait(lambda: not state()['open'] and accounts()['running'], 'Settings out of the way for Exchange')
            wait(lambda: (home / 'exchange-ready').exists(), 'exchange cancellation handler ready')
            ipc('settings-test', 'cancelAccount')
            stopped = wait(lambda: (a := accounts())['notice'] and not a['running'] and a,
                           'Settings ended a helper that ignored Cancel', seconds=30)
            assert stopped['notice'] == 'The sign-in was cancelled.', stopped
            # Results the helper words by kind, never with GOA's own text.
            for kind, label, notice, tone in (
                    ('owncloud', 'Nextcloud', 'Nextcloud account added.', 'active'),
                    ('webdav', 'Calendar and contacts (WebDAV)', 'could not confirm its sign-in', 'warning'),
                    ('imap_smtp', 'Email (IMAP and SMTP)', 'The sign-in was refused.', 'error')):
                assert ipc('settings-test', 'startAccount', kind, label) == 'true'
                result = wait(lambda: state()['open'] and (a := accounts())['notice'] and not a['running'] and a,
                              f'the {kind} result')
                assert notice in result['notice'] and result['tone'] == tone, result
            screenshot('23-account-refused.png')
            # A helper that cannot start brings Settings back with a reason.
            helper = base / 'bin/cybexos-goa-account'
            helper.rename(base / 'cybexos-goa-account.away')
            try:
                assert ipc('settings-test', 'startAccount', 'google', 'Google') == 'true'
                failed = wait(lambda: state()['open'] and (a := accounts())['notice'] and not a['running'] and a,
                              'Settings back after a helper that could not start')
                assert failed['tone'] == 'error' and 'could not open' in failed['notice'], failed
            finally:
                (base / 'cybexos-goa-account.away').rename(helper)
            show('plugins')
            screenshot('16-plugins.png')
            show('keyboard', 'layouts')
            ipc('settings-test', 'showTab', 'keyboard', 'shortcuts')
            wait(lambda: state().get('shortcuts'), 'Keyboard › Shortcuts')
            show('backup', 'backups')
            ipc('settings-test', 'showTab', 'backup', 'recovery')
            wait(lambda: state().get('tab') == 'recovery', 'Recovery points tab')
            screenshot('02-backup-recovery.png')
            ipc('settings-test', 'showTab', 'backup', 'storage')
            wait(lambda: state().get('tab') == 'storage', 'Disk space tab')
            screenshot('03-backup-disk.png')

            # Assistant holds Ask Cybex and Dictation; the old dictation link opens its tab.
            show('assistant', 'ask')
            screenshot('assistant-ask-cybex.png')
            ipc('settings-test', 'showTab', 'assistant', 'dictation')
            wait(lambda: state().get('tab') == 'dictation', 'Assistant › Dictation tab')
            screenshot('assistant-dictation.png')
            show('dictation', 'dictation')
            assert state()['page'] == 'assistant', state()

            # Legacy ids land on the merged pages and their tabs.
            show('shortcuts', 'shortcuts')
            assert state()['page'] == 'keyboard' and state()['shortcuts']
            screenshot('04-keyboard-shortcuts.png')
            show('storage', 'storage')
            assert state()['page'] == 'backup'
            show('about')
            assert state()['page'] == 'home'
            show('appearance')
            screenshot('05-appearance.png', settle=1.8)

            # Exercise the actual settings transaction and wallpaper decoder.
            def appearance():
                return json.loads(ipc('settings-test', 'appearance'))
            def look():
                return json.loads(ipc('settings-test', 'look'))

            def press(name):
                assert ipc('settings-test', 'pressControl', name) == 'true', name

            previous = appearance()
            assert previous[4] == 'island', previous
            ipc('settings-test', 'alpine', 'lake', 'true')
            wait(lambda: appearance() == ['theme-alpine-lake.jpg', *previous[1:]], 'wallpaper alone')
            wait(lambda: look()['picture'].endswith('/theme-alpine-lake.jpg'), 'Island wallpaper preview')
            screenshot('05-island-lake.png')
            ipc('settings-test', 'undoTheme')
            wait(lambda: appearance() == previous, 'undo wallpaper')
            ipc('settings-test', 'alpine', 'aurora', 'false')
            wait(lambda: appearance() == ['theme-alpine-aurora.jpg', 'alpine-aurora', True,
                                          'system', 'attached', *previous[5:]], 'Alpine desktop')
            wait(lambda: look()['picture'].endswith('/theme-alpine-aurora.jpg'), 'live preview of the new wallpaper')
            wait(lambda: look()['orb'], 'the Ask Cybex orb on the miniature bar')
            screenshot('05-alpine.png')
            ipc('settings-test', 'undoTheme')
            wait(lambda: appearance() == previous, 'undo entire desktop preset')
            assert not any('Error decoding' in line and 'alpine' in line.lower()
                           for line in (base / 'qs.log').read_text().splitlines())

            # The overview and its details are one entry in page history.
            initial = look()
            assert initial['preview'] and not initial['mini'] and initial['detail'] == '', initial
            for detail in ('alpine', 'colours', 'themes', 'text', 'effects', 'access', 'pointer'):
                press('appearanceLink-' + detail)
                wait(lambda: look()['detail'] == detail and not look()['preview'], 'open ' + detail)
                if detail == 'pointer':
                    keys('-M', 'alt', '-k', 'Left', '-m', 'alt')
                else:
                    assert ipc('settings-test', 'pressEscape') == 'true'
                wait(lambda: look()['detail'] == '' and look()['preview'], 'back from ' + detail)

            press('Auto')
            wait(lambda: look()['mode'] == 'auto' and look()['effective'] in ('light', 'dark')
                 and look()['undo'], 'follow the system scheme')
            ipc('settings-test', 'undoTheme')
            wait(lambda: look()['mode'] == initial['mode'], 'undo Auto')
            press('Glass effect')
            wait(lambda: look()['glass'] != initial['glass'] and look()['undo'], 'preview glass')
            ipc('settings-test', 'undoTheme')
            wait(lambda: look()['glass'] == initial['glass'], 'undo glass')
            press('appearanceSwatch-wallpaper')
            wait(lambda: look()['source'] == 'wallpaper', 'match wallpaper')
            press('appearanceSwatch-#79b88b')
            wait(lambda: look()['source'] == 'fixed' and look()['accent'] == '#79b88b', 'pick a fixed accent')
            ipc('settings-test', 'undoTheme')
            wait(lambda: look()['source'] == 'wallpaper' and look()['accent'] == initial['accent'],
                 'undo accent and source together')
            press('appearanceSwatch-' + initial['accent'])
            keys('-k', 'Right')
            wait(lambda: look()['accent'] != initial['accent'] and look()['undo'], 'keyboard accent choice')
            ipc('settings-test', 'undoTheme')
            wait(lambda: look()['accent'] == initial['accent'] and look()['source'] == initial['source'],
                 'restore original colours')

            subprocess.run(['swaymsg', '[title="Cybex OS Settings"]', 'resize', 'set', '640', '620'],
                           env=env, check=True, capture_output=True)
            wait(lambda: look()['mini'] and not look()['preview'], 'miniature on the Mode row')
            press('appearanceLink-text')
            press('settingsBrowse')
            wait(lambda: 'page:Appearance' in state()['palette']['choices'], 'All settings includes Appearance')
            keys('-k', 'Down', '-k', 'Return')
            wait(lambda: look()['detail'] == '' and not state()['palette']['open'], 'return to Style from All settings')
            ipc('settings-test', 'openPalette', 'Base font size')
            keys('-k', 'Return')
            wait(lambda: look()['detail'] == 'text' and state()['highlight'] == 'shellFontSize',
                 'open a nested setting from search')
            press('Style')
            wait(lambda: look()['detail'] == '', 'Style tab returns to overview')
            subprocess.run(['swaymsg', '[title="Cybex OS Settings"]', 'resize', 'set', '1120', '816'],
                           env=env, check=True, capture_output=True)
            wait(lambda: look()['preview'] and not look()['mini'], 'full preview again')

            # Pointer: the gallery lists what is installed (the person's own
            # theme too) and what can be downloaded, and the pointer the
            # settings ask for reaches GTK, the environment and the next login.
            listed = wait(lambda: (p := pointer()).get('loaded') and p, 'pointer list')
            themes = {row[0]: row[1:] for row in listed['themes']}
            assert themes['Bibata-Modern-Classic'] == ['bundled', True, False], themes
            assert themes['MyPointer'] == ['yours', True, False], themes
            assert themes['WhiteSur-cursors'] == ['download', False, True], themes
            # The session started without one, so the installation's pointer is applied once.
            wait(lambda: pointer().get('applied') == 'Adwaita 24', 'the default pointer applied')
            ipc('settings-test', 'highlight', 'pointerTheme')
            screenshot('13-pointer-adwaita.png', settle=2.3)
            ipc('settings-test', 'pickPointer', 'Bibata-Modern-Classic')
            wait(lambda: pointer().get('applied') == 'Bibata-Modern-Classic 24 explicit', 'previous default selected')
            screenshot('13-pointer-bibata.png')
            ipc('settings-test', 'setValue', 'pointerSize', json.dumps('largest'))
            ipc('settings-test', 'setValue', 'pointerLeftHanded', json.dumps(True))
            wait(lambda: pointer().get('applied') == 'Bibata-Modern-Classic-Right 64 explicit', 'left-handed, largest')
            applied = pointer_calls()
            assert ['gsettings', 'set', 'org.gnome.desktop.interface', 'cursor-theme', 'Bibata-Modern-Classic-Right'] in applied, applied
            assert ['dbus-update-activation-environment', '--systemd', 'XCURSOR_THEME=Bibata-Modern-Classic-Right',
                    'XCURSOR_SIZE=64'] in applied, applied
            record = home / '.local/state/cybexos/pointer/session.env'
            assert record.read_text() == 'XCURSOR_THEME=Bibata-Modern-Classic-Right\nXCURSOR_SIZE=64\n'
            # X11 applications: xsettingsd's file, reloaded. No X display here.
            assert ['systemctl', '--user', 'reload', 'cybexos-xsettings.service'] in applied, applied
            assert not [call for call in applied if call[0] in ('xrdb', 'xsetroot')], applied
            assert (home / '.local/state/cybexos/pointer/xsettings.conf').read_text() == \
                'Gtk/CursorThemeName "Bibata-Modern-Classic-Right"\nGtk/CursorThemeSize 64\n'
            # A download that cannot reach the cache says so and changes nothing.
            ipc('settings-test', 'pickPointer', 'WhiteSur-cursors')
            failed = wait(lambda: (p := pointer()).get('failure') and p, 'the failed download')
            assert failed['failure'].startswith('Could not download WhiteSur.'), failed
            assert "Couldn't resolve host name" in failed['failureDetail'], failed
            assert failed['resolved']['chosen'] == 'Bibata-Modern-Classic', failed
            assert any(call[:2] == ['nix-store', '--realise'] for call in pointer_calls())
            ipc('settings-test', 'highlight', 'pointerTheme')
            screenshot('14-pointer-download-failed.png', settle=2.3)
            ipc('settings-test', 'pickPointer', 'MyPointer')
            wait(lambda: pointer().get('applied') == 'MyPointer 64 explicit', 'the person\'s own theme, without a left hand')
            ipc('settings-test', 'highlight', 'pointerLeftHanded')
            screenshot('15-pointer-yours.png', settle=2.3)
            for key, value in (('pointerTheme', ''), ('pointerSize', 'default'), ('pointerLeftHanded', False)):
                ipc('settings-test', 'setValue', key, json.dumps(value))
            wait(lambda: pointer().get('applied') == 'Adwaita 24', 'back to the default pointer')
            assert not record.exists(), 'the installation default needs no record'

            wait(lambda: look()['detail'] == 'pointer', 'a search jump reveals the pointer settings')
            assert ipc('settings-test', 'goBack') == 'true'
            wait(lambda: look()['detail'] == '', 'Back leaves Pointer before walking page history')

            # Back walks the pages visited since Settings opened.
            history = state()['history']
            assert history[-2:] == ['backup', 'home'], history
            assert ipc('settings-test', 'goBack') == 'true'
            wait(lambda: state()['page'] == 'home', 'Back to Home')
            keys('-M', 'alt', '-k', 'Left', '-m', 'alt')
            wait(lambda: state()['page'] == 'backup', 'Alt+Left back to Backup & storage')

            # The palette: "/" opens it, Enter jumps to the row and highlights it.
            show('appearance')
            keys('/')
            wait(lambda: (state().get('palette') or {}).get('open'), 'palette from /')
            keys('night')
            found = wait(lambda: 'row:Night light' in (state().get('palette') or {}).get('choices', []) and state(),
                         'Night light in the palette')
            screenshot('06-palette-night.png')
            choices = found['palette']['choices']
            for _ in range(choices.index('row:Night light')):
                keys('-k', 'Down')
            keys('-k', 'Return')
            landed = wait(lambda: (s := state()).get('page') == 'displays' and s, 'jump to Displays')
            assert landed['highlight'] == 'nightLight' and not landed['palette']['open'], landed
            # Ctrl+Enter flips a switch where it stands.
            dnd = state()['dnd']
            ipc('settings-test', 'openPalette', 'Do Not Disturb')
            # The row is named Focus (2026-11); its old name still finds it.
            wait(lambda: (state().get('palette') or {}).get('choices', [])[:1] == ['row:Focus'], 'Focus row')
            keys('-M', 'ctrl', '-k', 'Return', '-m', 'ctrl')
            wait(lambda: state()['dnd'] is (not dnd), 'Ctrl+Enter toggled Do Not Disturb')
            assert state()['palette']['open'], 'the palette stays open after a toggle'
            screenshot('07-palette-toggle.png')
            assert ipc('settings-test', 'pressEscape') == 'true'
            assert not state()['palette']['open']
            ipc('settings-test', 'setValue', 'notifDnd', json.dumps(dnd))

            # Recently changed: a change in the window appears on Home with
            # its earlier value, and Undo restores it.
            clock = state()['clock24']
            ipc('settings-test', 'setValue', 'clock24', json.dumps(not clock))
            show('home')
            wait(lambda: 'clock24' in state()['recent'], 'Recently changed lists the clock')
            screenshot('08-home-recent.png')
            ipc('settings-test', 'undoRecent', 'clock24')
            wait(lambda: state()['clock24'] is clock and 'clock24' not in state()['recent'], 'Undo restored the clock')

            # Drafts on two pages: the rail marks both, the chip counts them,
            # and the sheet reviews and applies them together.
            show('region')
            region_loaded = wait(lambda: (s := state()).get('pageReady') and s, 'region page')['regionLoaded']
            ipc('settings-test', 'draftTimezone', 'Europe/Berlin')
            ipc('settings-test', 'draftTouchpad')
            pending = wait(lambda: (s := state()) and {'region.timezone', 'touchpad.tap'} <= set(s['changes']) and s,
                           'two drafts')
            assert pending['plan']['steps'] == ['touchpad', 'region'], pending['plan']
            screenshot('09-region-drafts.png')
            ipc('settings-test', 'openReview')
            wait(lambda: state()['sheet'], 'review sheet')
            screenshot('10-review-sheet.png')
            if region_loaded:
                before = len(calls())
                assert ipc('settings-test', 'applyChanges') == 'true'
                wait(lambda: not state()['applying'], 'apply finished', 40)
                staged = [call for call in calls()[before:] if call[:2] == ['config', 'region']]
                assert len(staged) == 1 and staged[0][2:4] == ['timezone', 'Europe/Berlin'], staged
                assert state()['prepared'] == {'timezone': 'Europe/Berlin'}, state()
                print('combined region staging:', staged[0])
            else:
                print('region service unavailable here: staging is covered by test_native_input_region')
                # Discard reloads the touchpad from the input service, which the
                # fake hyprctl never lets load: the draft is turned back by hand.
                ipc('settings-test', 'draftTouchpad')
                ipc('settings-test', 'discardAll')
                wait(lambda: not state()['changes'], 'discard all')
            ipc('settings-test', 'discardAll')
            if state()['sheet']:
                assert ipc('settings-test', 'pressEscape') == 'true'

            # The Control Center button's icon: the Cybex OS mark by default,
            # the operating system's logo, or a searched Nerd Font icon. The
            # fish prompt's one-line file follows each choice.
            def control_icon():
                return json.loads(ipc('settings-test', 'controlIcon'))

            prompt_file = home / '.local/state/cybexos/prompt-icon'
            ipc('settings-test', 'setValue', 'barStyle', json.dumps('hug'))
            wait(lambda: appearance()[4] == 'hug', 'the full bar with the Control Center button')
            ipc('settings', 'open', 'drawer')
            wait(lambda: control_icon()['group'], 'Control Center page with its Button icon group')
            icon = control_icon()
            assert icon['value'] == 'cybex' and icon['prompt'] and icon['preview'] and not icon['picker'], icon
            wait(lambda: prompt_file.exists() and prompt_file.read_text() == '\U001000CB\n',
                 'the prompt file holds the Cybex OS Symbols glyph')
            ipc('settings-test', 'scrollTo', 'controlIconGroup')
            screenshot('16-control-icon-default.png', settle=1.4)
            ipc('settings-test', 'chooseControlIcon', 'os')
            wait(lambda: control_icon()['value'] == 'os' and prompt_file.read_text() == 'os\n',
                 'the operating system choice leaves the prompt its own icon')
            ipc('settings-test', 'chooseControlIcon', 'custom')
            wait(lambda: (i := control_icon())['picker'] and i['loaded'] and i['results'], 'the icon search')
            assert control_icon()['value'] == 'os', 'opening the search changes nothing yet'
            focus_settings()
            keys('-d', '20', 'rocket')
            found = wait(lambda: (i := control_icon())['results'][:1] == ['md-rocket'] and i, 'search for rocket')
            assert found['first'] == 'nf:md-rocket:f0463', found
            ipc('settings-test', 'pickFirstIcon')
            wait(lambda: control_icon()['value'] == 'nf:md-rocket:f0463'
                 and prompt_file.read_text() == '\U000F0463\n', 'the rocket on the bar and in the prompt')
            screenshot('17-control-icon-custom.png', settle=1.4)
            ipc('settings-test', 'setValue', 'controlIconPrompt', 'false')
            wait(lambda: prompt_file.read_text() == 'os\n', 'the prompt switch off keeps the OS icon')
            ipc('settings-test', 'setValue', 'controlIconPrompt', 'true')
            ipc('settings-test', 'chooseControlIcon', 'cybex')
            wait(lambda: control_icon()['value'] == 'cybex' and not control_icon()['picker']
                 and prompt_file.read_text() == '\U001000CB\n', 'back to the Cybex OS mark')
            def saved_icon():
                saved = json.loads((home / '.config/cybexos/shell.json').read_text())
                return saved['v'], saved.get('controlIcon', 'cybex'), saved.get('controlIconPrompt', True)
            wait(lambda: saved_icon() == (37, 'cybex', True), 'the choice saved in schema 37')

            # The narrow window: icon rail, compact chip.
            subprocess.run(['swaymsg', '[title="Cybex OS Settings"]', 'resize', 'set', '640', '620'],
                           env=env, check=True, capture_output=True)
            show('keyboard', 'layouts')
            screenshot('11-narrow.png', settle=1.8)
            subprocess.run(['swaymsg', '[title="Cybex OS Settings"]', 'resize', 'set', '1120', '816'],
                           env=env, check=True, capture_output=True)
            ipc('settings-test', 'setValue', 'themeMode', json.dumps('light'))
            show('home')
            screenshot('12-home-light.png', settle=2.3)
            ipc('settings-test', 'setValue', 'themeMode', json.dumps('dark'))

            ipc('settings', 'close')
            wait(lambda: not state()['open'] and not state()['history'], 'closing forgets the trail')

            # The Control Center opens by its button at the far right, also
            # from IPC and the keyboard, which name no section; its
            # pages keep it there.
            def popout():
                return json.loads(ipc('settings-test', 'popout'))
            ipc('popouts', 'toggle', 'control')
            wait(lambda: popout() == {'open': True, 'name': 'control', 'island': 'right'},
                 'the Control Center on the right')
            screenshot('18-control-center-right.png', settle=1.8)
            ipc('popouts', 'toggle', 'control')
            wait(lambda: not popout()['open'], 'the Control Center closed')
            log = (base / 'qs.log').read_text()
            problems = [line for line in log.splitlines() if QML_ERRORS.search(line)]
            assert not problems, '\n'.join(problems[:40])
            print('settings pages: all checks passed')
        except BaseException:
            for name in ('qs.log', 'sway.log'):
                path = base / name
                if path.exists():
                    print(f'--- {name}\n' + path.read_text()[-12000:])
            raise
        finally:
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
    EDITOR.process_guard(runtime)


if __name__ == '__main__':
    main()
