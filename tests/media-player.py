#!/usr/bin/env python3
"""Exercise the menubar music player in the real shell, under a private
headless Sway and D-Bus session. Never touches a session, the user's config or
the host.

Run through nix develop, e.g.
  nix develop -c python3 -B tests/media-player.py

Three fake MPRIS players share the session bus with the shell: a music app
that plays (with covers), a browser YouTube web app that is paused on a live
stream (no length, no seeking, no shuffle or repeat), and a video player with
no cover. The test has no PipeWire: the players' own volume goes over MPRIS,
and stand-ins hold the outputs and the headphones' charge (control-center.py).
Real pointer input drives the chip's play button, a middle click, the wheel,
and the panel's seek bar, volume, shuffle, repeat, outputs and other players;
the keyboard drives the panel's shortcuts. Every action is checked against
what the fake player received. Only the PNG screenshots survive, and only in
CYBEXOS_MEDIA_SCREENSHOTS when it is set.
"""
from __future__ import annotations
import atexit
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import shell_native
import tempfile
import time

from PIL import Image, ImageDraw

import menubar_panels
import shell_fonts

ROOT = Path(__file__).resolve().parents[1]
KEEP = os.environ.get('CYBEXOS_MEDIA_SCREENSHOTS')
OUTPUT = Path(KEEP) if KEEP else Path(tempfile.mkdtemp(prefix='cxm-'))
if not KEEP:
    atexit.register(shutil.rmtree, OUTPUT, True)
QML_ERRORS = re.compile(r'TypeError|ReferenceError|Binding loop|is not a type|Type \w+ unavailable'
                        r'|Cannot assign|Unable to assign|Illegal method name|Failed to load configuration'
                        r'|Cannot anchor|Cannot specify anchors|Duplicate|non-existent')

_spec = importlib.util.spec_from_file_location('shortcut_editor', Path(__file__).with_name('shortcut-editor.py'))
EDITOR = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(EDITOR)
_spec = importlib.util.spec_from_file_location('assistant_overlay', Path(__file__).with_name('assistant-overlay.py'))
OVERLAY = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(OVERLAY)


class Pointer(OVERLAY.VirtualPointer):
    """The overlay test's virtual pointer, with any button and the wheel."""
    BUTTONS = {'left': 0x110, 'right': 0x111, 'middle': 0x112}

    def press(self, name, pressed):
        self.send(5, 2, int(time.monotonic() * 1000) & 0xffffffff, self.BUTTONS[name], int(pressed))
        self.send(5, 4)
        time.sleep(0.04)

    def scroll(self, steps):
        # axis_source(wheel), axis_discrete(vertical, 15 units and one step
        # per notch; negative is up), frame. Qt reports this pointer with no
        # device type, which a WheelHandler's default filter drops.
        stamp = int(time.monotonic() * 1000) & 0xffffffff
        self.send(5, 5, 0)
        self.frame(5, 7, struct.pack('IIii', stamp, 0, round(15 * steps * 256), steps))
        self.send(5, 4)
        time.sleep(0.04)

TEST_IPC = '''
    IpcHandler {
        target: "media-test"
        function state(): string {
            const p = Media.player;
            const a = Popouts.anchorRect;
            return JSON.stringify({ player: p ? p.identity : "", playing: Media.playing,
                pinned: Media.pinnedKey, others: Media.others.map(o => o.identity),
                volume: Media.volume, volumeAvailable: Media.volumeAvailable,
                position: Media.position, length: Media.length, title: p ? p.trackTitle : "",
                shuffle: p ? p.shuffle : false, loop: p ? p.loopState : -1,
                output: Audio.outputName, muted: Media.muted, drawerWidth: Theme.drawerWidth,
                popout: Popouts.open ? Popouts.currentName : "", anchor: [a.x, a.y, a.width, a.height],
                art: p ? p.trackArtUrl : "",
                osd: Osd.active ? Osd.kind : "" });
        }
        function sound(on: bool): void { Audio.ready = on; }
        function network(on: bool): void { Audio.network = on; }
    }
'''
PHONES = '88:C9:E8:11:22:33'
# The Control Center's outputs, with one on the network, headphones named the
# way BlueZ names them, and a sound service that can stop.
AUDIO = (menubar_panels.control_center.STAND_INS['Audio']
         .replace('name: "bluez_output.1"; description: "WH-1000XM6 headphones"',
                  f'name: "bluez_output.{PHONES.replace(":", "_")}.1"; description: "WH-1000XM6"\n'
                  '        properties: ({ "device.icon-name": "audio-headphones-bluetooth" })')
         .replace('fakeNodes: [phones, speakers, display]',
                  'fakeNodes: network ? [phones, speakers, display, kitchen] : [phones, speakers, display]')
         .replace('readonly property bool ready: true', 'property bool ready: true\n    property bool network: false\n'
                  '    Sink { id: kitchen; name: "raop_sink.kitchen"; description: "Kitchen" }'))
BLUETOOTH = menubar_panels.control_center.STAND_INS['BluetoothState'].replace('address: "1"', f'address: "{PHONES}"')
ICONS = {
    'spotify': '<circle cx="24" cy="24" r="24" fill="#1ed760"/><g fill="none" stroke="#0b1a10" stroke-width="4" stroke-linecap="round">'
               '<path d="M11 17c9-3 18-2 26 3M13 25c8-2 15-1 21 3M15 32c6-1 12-1 17 2"/></g>',
    'google-chrome': '<circle cx="24" cy="24" r="24" fill="#34a853"/><path d="M24 24 3 12A24 24 0 0 1 45 12z" fill="#ea4335"/>'
                     '<path d="M24 24 45 12A24 24 0 0 1 24 48z" fill="#fbbc05"/><circle cx="24" cy="24" r="12" fill="#fff"/>'
                     '<circle cx="24" cy="24" r="9" fill="#1a73e8"/>',
}

# A minimal MPRIS player per bus name. Every call the shell makes is logged
# as one JSON line, so the test checks what the player was actually asked.
FAKE_PLAYERS = r'''
import json, sys, time
import dbus, dbus.service, dbus.mainloop.glib
from gi.repository import GLib

dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
LOG = sys.argv[1]
SPECS = json.loads(sys.argv[2])
ROOT_IFACE = "org.mpris.MediaPlayer2"
PLAYER_IFACE = "org.mpris.MediaPlayer2.Player"
PROPS = "org.freedesktop.DBus.Properties"


class Player(dbus.service.Object):
    def __init__(self, bus, spec):
        self.spec = spec
        self.bus_name = dbus.service.BusName("org.mpris.MediaPlayer2." + spec["bus"], bus)
        super().__init__(self.bus_name, "/org/mpris/MediaPlayer2")
        self.status = spec["status"]
        self.track = 0
        self.volume = spec.get("volume", 0.6)
        self.shuffle = False
        self.loop = "None"
        self.pos = spec.get("position", 0) * 1_000_000
        self.stamp = time.monotonic()

    def log(self, call, **extra):
        with open(LOG, "a") as handle:
            handle.write(json.dumps({"player": self.spec["bus"], "call": call, **extra}) + "\n")

    def position(self):
        if self.status == "Playing":
            return int(self.pos + (time.monotonic() - self.stamp) * 1_000_000)
        return int(self.pos)

    def settle(self, to=None):
        self.pos = self.position() if to is None else max(0, to)
        self.stamp = time.monotonic()

    def metadata(self):
        track = self.spec["tracks"][self.track]
        data = {"mpris:trackid": dbus.ObjectPath("/track/%d" % self.track),
                "xesam:title": track["title"],
                "xesam:artist": dbus.Array(track.get("artist", []), signature="s"),
                "xesam:album": track.get("album", "")}
        if track.get("length"):
            data["mpris:length"] = dbus.Int64(track["length"] * 1_000_000)
        if track.get("art"):
            data["mpris:artUrl"] = track["art"]
        if track.get("url"):
            data["xesam:url"] = track["url"]
        return dbus.Dictionary(data, signature="sv")

    def player_props(self):
        props = {"PlaybackStatus": self.status, "Rate": dbus.Double(1.0), "Metadata": self.metadata(),
                 "Volume": dbus.Double(self.volume), "Position": dbus.Int64(self.position()),
                 "MinimumRate": dbus.Double(1.0), "MaximumRate": dbus.Double(1.0),
                 "CanGoNext": True, "CanGoPrevious": True, "CanPlay": True, "CanPause": True,
                 "CanSeek": self.spec.get("seek", True), "CanControl": True}
        if self.spec.get("modifiers", True):
            props["Shuffle"] = self.shuffle
            props["LoopStatus"] = self.loop
        return props

    def root_props(self):
        return {"CanQuit": False, "CanRaise": False, "HasTrackList": False,
                "Identity": self.spec["identity"], "DesktopEntry": self.spec.get("entry", ""),
                "SupportedUriSchemes": dbus.Array([], signature="s"),
                "SupportedMimeTypes": dbus.Array([], signature="s")}

    @dbus.service.method(PROPS, in_signature="ss", out_signature="v")
    def Get(self, interface, name):
        return self.GetAll(interface)[name]

    @dbus.service.method(PROPS, in_signature="s", out_signature="a{sv}")
    def GetAll(self, interface):
        return dbus.Dictionary(self.root_props() if interface == ROOT_IFACE else self.player_props(),
                               signature="sv")

    @dbus.service.method(PROPS, in_signature="ssv")
    def Set(self, interface, name, value):
        if name == "Volume":
            self.volume = float(value)
            value = round(float(value), 3)
        elif name == "Shuffle":
            self.shuffle = bool(value)
            value = bool(value)
        elif name == "LoopStatus":
            self.loop = str(value)
            value = str(value)
        self.log("Set", name=name, value=value)
        self.changed(name)

    @dbus.service.signal(PROPS, signature="sa{sv}as")
    def PropertiesChanged(self, interface, changed, invalidated):
        pass

    @dbus.service.signal(PLAYER_IFACE, signature="x")
    def Seeked(self, position):
        pass

    def changed(self, *names):
        props = self.player_props()
        self.PropertiesChanged(PLAYER_IFACE, dbus.Dictionary({n: props[n] for n in names}, signature="sv"),
                               dbus.Array([], signature="s"))

    def set_status(self, status):
        self.settle()
        self.status = status
        self.changed("PlaybackStatus")

    @dbus.service.method(PLAYER_IFACE)
    def PlayPause(self):
        self.log("PlayPause")
        self.set_status("Paused" if self.status == "Playing" else "Playing")

    @dbus.service.method(PLAYER_IFACE)
    def Play(self):
        self.log("Play")
        self.set_status("Playing")

    @dbus.service.method(PLAYER_IFACE)
    def Pause(self):
        self.log("Pause")
        self.set_status("Paused")

    @dbus.service.method(PLAYER_IFACE)
    def Stop(self):
        self.log("Stop")
        self.set_status("Stopped")

    def skip(self, step):
        self.track = (self.track + step) % len(self.spec["tracks"])
        self.settle(0)
        self.status = "Playing"
        self.changed("Metadata", "PlaybackStatus")
        self.Seeked(dbus.Int64(0))

    @dbus.service.method(PLAYER_IFACE)
    def Next(self):
        self.log("Next")
        self.skip(1)

    @dbus.service.method(PLAYER_IFACE)
    def Previous(self):
        self.log("Previous")
        self.skip(-1)

    @dbus.service.method(PLAYER_IFACE, in_signature="x")
    def Seek(self, offset):
        self.log("Seek", offset=int(offset) // 1_000_000)
        self.settle(self.position() + int(offset))
        self.Seeked(dbus.Int64(self.position()))

    @dbus.service.method(PLAYER_IFACE, in_signature="ox")
    def SetPosition(self, track, position):
        self.log("SetPosition", position=int(position) // 1_000_000)
        self.settle(int(position))
        self.Seeked(dbus.Int64(self.position()))

    @dbus.service.method(PLAYER_IFACE, in_signature="s")
    def OpenUri(self, uri):
        pass

    @dbus.service.method(ROOT_IFACE)
    def Raise(self):
        self.log("Raise")

    @dbus.service.method(ROOT_IFACE)
    def Quit(self):
        self.connection.release_name(self.bus_name.get_name())


# One connection each: a connection serves one object per path.
players = [Player(dbus.SessionBus(private=True), spec) for spec in SPECS]
GLib.MainLoop().run()
'''


def cover(path: Path, top: tuple, bottom: tuple):
    image = Image.new('RGB', (256, 256))
    draw = ImageDraw.Draw(image)
    for y in range(256):
        t = y / 255
        draw.line([(0, y), (255, y)], fill=tuple(round(a + (b - a) * t) for a, b in zip(top, bottom)))
    image.save(path)
    return 'file://' + str(path)


def main():
    for executable in ('qs', 'sway', 'grim', 'wtype', 'cmake', 'node', 'dbus-send', 'swaymsg'):
        if not shutil.which(executable):
            raise SystemExit(f'{executable} is required; use nix develop')
    lua = next((name for name in (os.environ.get('CYBEXOS_TEST_LUA'), 'lua', 'lua5.4', 'luajit')
                if name and shutil.which(name)), None)
    if not lua:
        raise SystemExit('Lua is required; use nix develop')
    EDITOR.process_guard()
    OUTPUT.mkdir(parents=True, exist_ok=True)
    processes = []
    with tempfile.TemporaryDirectory(prefix='p-', dir=OUTPUT) as temporary, \
            tempfile.TemporaryDirectory(prefix='cxn-', dir='/tmp') as runtime_directory:
        base = Path(temporary)
        # Sway and Quickshell put their sockets below this path. Nix's TMPDIR
        # plus the screenshot directory can exceed AF_UNIX's limit.
        runtime, home = Path(runtime_directory), base / 'home'
        (runtime / 'cybexos').mkdir()
        (home / '.config/cybexos/hypr').mkdir(parents=True)
        # CYBEXOS_MEDIA_THEME=light takes the same screenshots in the light theme.
        (home / '.config/cybexos/shell.json').write_text(json.dumps({
            'v': 33, 'wall': '',
            'themeMode': os.environ.get('CYBEXOS_MEDIA_THEME', 'dark')}))
        shell = base / 'runtime/quickshell'
        shutil.copytree(ROOT / 'desktop/quickshell', shell)
        imports = shell_native.imports(base)
        entry = shell / 'shell.qml'
        source = entry.read_text()
        source = source.replace('    id: shell', '    id: shell' + TEST_IPC, 1)
        assert 'media-test' in source
        entry.write_text(source)
        patch = menubar_panels.control_center.ControlCenter.patch
        patch(shell / 'Bar/PopoutHost.qml', ('import QtQuick.Effects\n', 'import QtQuick.Effects\nimport Quickshell.Io\n'),
              ('    // The layer-shell input region.', menubar_panels.PROBE + '\n    // The layer-shell input region.'))
        for name, body in (('Audio', AUDIO), ('BluetoothState', BLUETOOTH)):
            (shell / f'Common/{name}.qml').write_text(menubar_panels.control_center.SINGLETON % body)
        patch(shell / 'Popovers/Drawer/DrawerPopover.qml', ('        node: Audio.outputSink\n', '        node: null\n'))
        patch(shell / 'Popovers/Drawer/OutputList.qml', ('Pipewire.nodes ? Pipewire.nodes.values : []', 'Audio.fakeNodes'))
        applications = home / '.local/share/applications'
        applications.mkdir(parents=True)
        for name, drawing in ICONS.items():
            (applications / f'{name}.svg').write_text(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48">{drawing}</svg>')
            (applications / f'{name}.desktop').write_text(
                f'[Desktop Entry]\nType=Application\nName={name}\nExec={name}\nIcon={applications / name}.svg\n')

        stub = subprocess.run(['node', '-e', "process.stdout.write(require(process.argv[1]).stub)",
                               str(ROOT / 'tests/quickshell/keybindings-support.cjs')],
                              capture_output=True, text=True, check=True).stdout
        resolver = base / 'resolve.lua'
        resolver.write_text(f'package.path = {json.dumps(str(ROOT / "desktop/hypr/?.lua"))} .. ";" .. package.path\n'
                            'package.preload.features = function() return {} end\n'
                            + stub + "\nrequire('bindings')\nrequire('keybinding_preferences')\n")
        (base / 'bin').mkdir()
        hyprctl = base / 'bin/hyprctl'
        hyprctl.write_text(EDITOR.FAKE_HYPRCTL)
        hyprctl.chmod(0o700)

        covers = base / 'covers'
        covers.mkdir()
        specs = [
            {'bus': 'spotify', 'identity': 'Spotify', 'entry': 'spotify', 'status': 'Playing', 'volume': 0.6,
             'position': 78, 'tracks': [
                 {'title': 'Slow Harbour', 'artist': ['Nordlys'], 'album': 'Coast', 'length': 233,
                  'art': f'file://{ROOT}/tests/fixtures/control-center/cover.svg'},
                 {'title': 'Paper Satellites Over the Old Observatory', 'artist': ['Mira Okonkwo'],
                  'album': 'Field Recordings, Vol. 2', 'length': 301,
                  'art': cover(covers / 'c2.png', (127, 209, 255), (27, 31, 58))},
                 {'title': 'Salt Road', 'artist': ['Hollis Fern'], 'album': 'Shoreline', 'length': 196,
                  'art': cover(covers / 'c3.png', (232, 226, 208), (150, 140, 110))}]},
            {'bus': 'chromium.instance4242', 'identity': 'Google Chrome', 'entry': 'google-chrome', 'status': 'Paused',
             'seek': False, 'modifiers': False, 'volume': 1.0, 'tracks': [
                 {'title': 'Lo-fi beats to refactor to (24/7 stream)', 'artist': ['Quiet Desk'],
                  'url': 'https://www.youtube.com/watch?v=live',
                  'art': cover(covers / 'c4.png', (159, 216, 200), (22, 60, 67))}]},
            {'bus': 'mpv', 'identity': 'mpv', 'entry': 'mpv', 'status': 'Paused', 'modifiers': False,
             'position': 1290, 'tracks': [
                 {'title': 'lecture-03-distributed-systems.mkv', 'length': 3412}]},
        ]
        calls_log = base / 'calls.jsonl'
        players = base / 'players.py'
        players.write_text(FAKE_PLAYERS)

        env = {**os.environ, 'HOME': str(home), 'XDG_RUNTIME_DIR': str(runtime),
               'XDG_CONFIG_HOME': str(home / '.config'), 'XDG_DATA_HOME': str(home / '.local/share'),
               'XDG_STATE_HOME': str(home / '.local/state'), 'XDG_CACHE_HOME': str(home / '.cache'),
               'QT_QPA_PLATFORM': 'wayland', 'WLR_BACKENDS': 'headless',
               'WLR_RENDERER': 'pixman', 'WLR_LIBINPUT_NO_DEVICES': '1', 'CYBEXOS_ASSISTANT': '0',
               'CYBEXOS_CONNECTED_WIDGETS': '0', 'CYBEXOS_DEVELOPER_TOOLS': '0', 'CYBEXOS_WELCOME': '0',
               'CYBEXOS_LANG': os.environ.get('CYBEXOS_LANG', 'en'),
               'CYBEXOS_TEST_LUA': shutil.which(lua), 'CYBEXOS_TEST_RESOLVER': str(resolver),
               'PATH': str(base / 'bin') + os.pathsep + os.environ['PATH'],
               'QT_PLUGIN_PATH': subprocess.check_output(['qtpaths', '--query', 'QT_INSTALL_PLUGINS'], text=True).strip(),
               'QML_IMPORT_PATH': str(imports) + ':' + os.environ.get('CYBEXOS_QML_IMPORT_PATH', ''),
               'PYTHONDONTWRITEBYTECODE': '1', 'GSETTINGS_BACKEND': 'memory',
               **shell_fonts.fontconfig(base),
               # OpenGL on llvmpipe: the software backend draws no MultiEffect,
               # which is what rounds and tints every cover.
               **OVERLAY.opengl()}
        for name in ('DISPLAY', 'WAYLAND_DISPLAY', 'HYPRLAND_INSTANCE_SIGNATURE', 'SWAYSOCK',
                     'DBUS_SESSION_BUS_ADDRESS', 'XCURSOR_THEME', 'XCURSOR_SIZE', 'QT_QUICK_BACKEND'):
            env.pop(name, None)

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
                return json.loads(ipc('media-test', 'state'))
            except json.JSONDecodeError:
                return {}

        def wait(predicate, label, seconds=20):
            until = time.monotonic() + seconds
            while time.monotonic() < until:
                value = predicate()
                if value:
                    return value
                time.sleep(0.15)
            raise AssertionError(f'Timeout: {label}\n{json.dumps(state(), indent=1)}\n{calls()[-12:]}')

        def calls():
            if not calls_log.exists():
                return []
            return [json.loads(line) for line in calls_log.read_text().splitlines()]

        def called(player, call, **extra):
            return any(c['player'] == player and c['call'] == call
                       and all(c.get(k) == v for k, v in extra.items()) for c in calls())

        pointer = None

        def click(x, y, button='left'):
            pointer.move(x, y)
            time.sleep(0.25)
            pointer.press(button, True)
            pointer.press(button, False)
            time.sleep(0.4)

        def hover(x, y):
            pointer.move(x, y)
            time.sleep(0.6)

        def keys(*argv):
            subprocess.run(['wtype', *argv], env=env, check=True, capture_output=True)
            time.sleep(0.4)

        def grab(name, region=None):
            argv = ['grim'] + (['-g', region] if region else []) + [str(OUTPUT / name)]
            subprocess.run(argv, env=env, check=True, timeout=10)

        # What the open panel shows, by the names of what is in it.
        def ask(question, *args):
            try:
                return json.loads(ipc('panel', question, *args).splitlines()[-1])
            except (IndexError, json.JSONDecodeError):
                return {}

        def place(name):
            return ask('item', name)

        def value(name, wanted):
            return ask('value', name, wanted)

        def rest():
            last = None
            while (now := [ask('look').get(key) for key in ('height', 'width')] + [value('musicOutputs', 'settling')]) != last:
                last = now
                time.sleep(0.2)
            time.sleep(0.4)

        def spot(name, x=0.5, y=0.5):
            item = wait(lambda: place(name), f'{name} to be there')
            return item['x'] + item['width'] * x, item['y'] + item['height'] * y

        def tap(name, x=0.5, y=0.5):
            click(*spot(name, x, y))

        def drag(name, start, end):
            (x, y), (to_x, to_y) = spot(name, *start), spot(name, *end)
            pointer.move(x, y)
            pointer.press('left', True)
            for step in range(1, 9):
                pointer.move(x + (to_x - x) * step / 8, y + (to_y - y) * step / 8)
            pointer.press('left', False)
            time.sleep(0.3)

        def open_panel():
            tab = wait(lambda: state()['anchor'], 'where the chip is')
            click(tab[0] + 40, tab[1] + tab[3] / 2)
            wait(lambda: state()['popout'] == 'media', 'the panel from the chip')
            rest()

        def panel(name):
            """A picture of the panel, with the menubar above it."""
            if KEEP:
                grab(name, f'0,0 640x{min(900, round(ask("look")["height"]) + 60)}')

        try:
            (base / 'sway.conf').write_text('output HEADLESS-1 mode 1440x900\nseat seat0 fallback true\n'
                                            'output * bg #3a3550 solid_color\n')
            sway_binary = base / 'sway'
            shutil.copyfile(os.environ.get('CYBEXOS_SWAY_BINARY') or shutil.which('sway'), sway_binary)
            sway_binary.chmod(0o700)
            start([str(sway_binary), '-c', str(base / 'sway.conf')], 'sway.log')
            sockets = wait(lambda: [p for p in runtime.glob('wayland-*') if p.is_socket()], 'Sway')
            env['WAYLAND_DISPLAY'] = sockets[0].name
            env['SWAYSOCK'] = str(wait(lambda: next(runtime.glob('sway-ipc.*.sock'), None), 'Sway IPC'))
            bus_file = base / 'bus'
            dbus = ['dbus-run-session']
            if env.get('CYBEXOS_DBUS_SESSION_CONFIG'):
                dbus += ['--config-file', env['CYBEXOS_DBUS_SESSION_CONFIG']]
            start([*dbus, '--', 'sh', '-c',
                   'printf %s "$DBUS_SESSION_BUS_ADDRESS" > "$1"; python3 "$2" "$3" "$4" & exec qs --no-color -p "$5"',
                   'sh', str(bus_file), str(players), str(calls_log), json.dumps(specs), str(shell)], 'qs.log')
            start(['wtype', '-s', '600000'], 'seat-keyboard.log')
            bus = wait(lambda: bus_file.exists() and bus_file.read_text(), 'the session bus')
            pointer = Pointer(env, 1440, 900)

            def player_call(name, method, interface='org.mpris.MediaPlayer2.Player'):
                subprocess.run(['dbus-send', '--session', '--type=method_call',
                                '--dest=org.mpris.MediaPlayer2.' + name, '/org/mpris/MediaPlayer2',
                                interface + '.' + method],
                               env={**env, 'DBUS_SESSION_BUS_ADDRESS': bus}, check=True, capture_output=True)

            # The playing app is the shell's player; the others wait in the list.
            first = wait(lambda: (s := state()).get('player') == 'Spotify' and len(s['others']) == 2 and s,
                         'the playing player and two others')
            assert first['playing'] and sorted(first['others']) == ['Google Chrome', 'mpv'], first
            assert first['volumeAvailable'] and abs(first['volume'] - 0.6) < 0.01, first
            # The position moves on its own while playing.
            before = first['position']
            wait(lambda: state()['position'] >= before + 1.5, 'the position advancing')

            # Where the chip is: the panel's anchor.
            ipc('popouts', 'open', 'media')
            opened = wait(lambda: (s := state())['popout'] == 'media' and s['anchor'][2] > 0 and s, 'the panel')
            rest()
            panel('06-panel.png')
            ipc('popouts', 'close')
            wait(lambda: state()['popout'] == '', 'the panel closed')
            ax, ay, aw, ah = opened['anchor']
            chip_y = ay + ah / 2
            play = (ax + aw - 3 - 12, chip_y)
            body = (ax + 40, chip_y)
            hover(700, 600)
            if KEEP:
                time.sleep(1)
                grab('01-chip-playing.png', f'0,0 {round(ax + aw + 80)}x40')
            # The chip never changes width under the pointer.
            hover(*body)
            ipc('popouts', 'close')
            if KEEP:
                time.sleep(0.6)
                grab('02-chip-hover.png', f'0,0 {round(ax + aw + 80)}x40')
            hover(700, 600)

            # Its button plays and pauses without opening the panel.
            click(*play)
            wait(lambda: called('spotify', 'Pause') and not state()['playing'], 'paused from the chip')
            assert state()['popout'] == '', 'the play button opened the panel'
            hover(700, 600)
            if KEEP:
                time.sleep(1)
                grab('03-chip-paused.png', f'0,0 {round(ax + aw + 80)}x40')
            # A middle click skips, and the next track plays.
            click(*body, button='middle')
            wait(lambda: called('spotify', 'Next') and state()['title'].startswith('Paper Satellites'),
                 'next track from a middle click')
            assert state()['playing'] and state()['popout'] == ''
            if KEEP:
                time.sleep(0.8)
                grab('04-chip-next-long-title.png', f'0,0 {round(ax + aw + 160)}x40')
            # The wheel sets this player's own volume and shows whose it is.
            hover(*body)
            pointer.scroll(-1)
            wait(lambda: called('spotify', 'Set', name='Volume', value=0.65), 'volume up from the wheel')
            wait(lambda: state()['osd'] == 'player', 'the player volume OSD')
            if KEEP:
                grab('05-osd-player-volume.png')

            # A click on the chip opens the panel, as wide as the Control Center.
            hover(700, 600)
            open_panel()
            assert ask('look')['width'] == state()['drawerWidth'], ask('look')

            # Seek: hovering shows the time, a press goes there, and a drag
            # asks once, where it ends.
            def seeks():
                return [c['position'] for c in calls() if c['call'] == 'SetPosition']
            hover(*spot('musicSeek'))
            assert place('musicSeekTime'), 'no time under the pointer'
            panel('07-panel-seek-hover.png')
            tap('musicSeek')
            wait(lambda: seeks() and abs(seeks()[-1] - 150) <= 4, 'a seek to the middle of the track')
            before = len(seeks())
            drag('musicSeek', (0.5, 0.5), (0.2, 0.5))
            wait(lambda: len(seeks()) > before and abs(seeks()[-1] - 60) <= 4, 'a seek to where the drag ended')
            assert len(seeks()) == before + 1, f'a drag asked more than once: {seeks()}'
            # The time tells the length, or what is left once it is pressed.
            assert value('musicTime', 'text').endswith(' / 5:01'), value('musicTime', 'text')
            tap('musicTime')
            wait(lambda: ' / -3:' in value('musicTime', 'text') or ' / -4:' in value('musicTime', 'text'), 'the time remaining')
            tap('musicTime')
            wait(lambda: value('musicTime', 'text').endswith(' / 5:01'), 'the length again')

            tap('musicShuffle')
            wait(lambda: called('spotify', 'Set', name='Shuffle', value=True) and state()['shuffle'], 'shuffle on')
            tap('musicRepeat')
            wait(lambda: called('spotify', 'Set', name='LoopStatus', value='Playlist'), 'repeat')
            assert value('musicRepeat', 'glyph') == 'repeat'
            tap('musicRepeat')
            wait(lambda: called('spotify', 'Set', name='LoopStatus', value='Track') and value('musicRepeat', 'glyph') == 'repeat_one',
                 'repeat one track, with its own mark')
            panel('08-panel-modifiers.png')

            # The volume is this player's: a press, a drag, the wheel, and the
            # speaker at its foot, which mutes and gives the level back.
            def loud(level, label):
                wait(lambda: abs(state()['volume'] - level) <= 0.03, label)
            tap('musicVolume', y=0.5)
            loud(0.5, 'the volume where it was pressed')
            drag('musicVolume', (0.5, 0.5), (0.5, 0.2))
            loud(0.8, 'the volume where it was let go')
            hover(*spot('musicVolume'))
            pointer.scroll(1)
            loud(0.75, 'one step of the wheel down')
            tap('musicVolume', x=0.22, y=0.91)
            wait(lambda: state()['muted'] and value('musicVolume', 'off'), 'mute')
            panel('09-panel-muted.png')
            tap('musicVolume', x=0.22, y=0.91)
            loud(0.75, 'the level from before')

            # The keyboard: the fader has the focus and keeps its own arrows.
            tap('musicVolume', y=0.5)
            keys('-k', 'Up')
            loud(0.55, 'one key up')
            # Elsewhere the arrows seek and Shift skips.
            tap('musicSeek')
            wait(lambda: abs(seeks()[-1] - 150) <= 4, 'the middle again')
            keys('-k', 'Right')
            wait(lambda: abs(seeks()[-1] - 161) <= 4, 'Right seeks ten seconds forward')
            keys('-M', 'shift', '-k', 'Right', '-m', 'shift')
            wait(lambda: state()['title'] == 'Salt Road', 'Shift+Right skips')
            keys('-k', 'Down')
            loud(0.5, 'Down turns it down')
            panel('10-panel-light-cover.png')

            # Where it plays: the row opens what there is to choose from.
            assert value('musicOutput', 'detail') == 'Plays here · 74% charged', value('musicOutput', 'detail')
            tap('musicOutput')
            wait(lambda: value('', 'tray') == 'outputs' and place('output-Speakers'), 'the outputs')
            rest()
            panel('11-panel-outputs.png')
            tap('output-Speakers')
            wait(lambda: state()['output'] == 'Speakers' and value('musicOutput', 'title') == 'Speakers', 'another output')
            assert value('musicOutput', 'detail') == 'Plays here', 'speakers without a charge'
            ipc('media-test', 'network', 'true')
            wait(lambda: place('outputsNetwork'), 'outputs on the network')
            assert not place('output-Kitchen'), 'a network output that was not asked for'
            rest()
            tap('outputsNetwork')
            wait(lambda: place('output-Kitchen'), 'the network outputs')
            # Escape closes the tray first, then the panel.
            keys('-k', 'Escape')
            wait(lambda: value('', 'tray') == '' and place('musicOutput')['focus'], 'Escape closes the tray, with the focus on its row')
            assert state()['popout'] == 'media', 'Escape closed the panel with its tray'
            keys('-k', 'space')
            wait(lambda: value('', 'tray') == 'outputs', 'Space opens it again')
            rest()
            keys('-k', 'Tab', '-k', 'Return')
            wait(lambda: value('', 'tray') == 'outputs' and state()['playing'], 'Enter on the output in use')
            keys('-k', 'Escape', '-s', '200', '-k', 'Escape')
            wait(lambda: state()['popout'] == '', 'Escape twice closes the panel')
            open_panel()
            assert value('', 'tray') == '' and not place('output-Speakers'), 'the tray was still out'
            # Without a sound service there is no such row, and no tray of it
            # for Escape to close.
            tap('musicOutput')
            wait(lambda: place('output-Speakers'), 'the outputs once more')
            ipc('media-test', 'sound', 'false')
            wait(lambda: not place('musicOutput') and not place('output-Speakers'), 'no output without a sound service')
            keys('-k', 'Escape')
            wait(lambda: state()['popout'] == '', 'one Escape closes the panel')
            ipc('media-test', 'sound', 'true')
            open_panel()

            # A panel opens with the focus on play: Space pauses and plays.
            assert place('musicPlay')['focus'], place('musicPlay')
            keys('-k', 'space')
            wait(lambda: not state()['playing'], 'Space pauses the player on top')
            if KEEP:
                time.sleep(0.6)
            panel('12-panel-paused.png')
            keys('-k', 'space')
            wait(lambda: state()['playing'], 'Space plays it again')

            # Another player plays where it is, from its button and with Space:
            # the player on top keeps its place while it plays.
            tap('other-mpv-play')
            wait(lambda: called('mpv', 'Play'), 'the row plays its player')
            time.sleep(1)
            assert state()['player'] == 'Spotify' and state()['playing'], state()
            keys('-k', 'space')
            wait(lambda: called('mpv', 'Pause'), 'Space pauses it again')
            # A click brings one to the top: it is pinned while Spotify plays on.
            tap('other-Google Chrome', x=0.4)
            wait(lambda: (s := state())['player'] == 'Google Chrome' and s['pinned'] != '', 'the browser picked')
            time.sleep(1.5)
            assert state()['player'] == 'Google Chrome', 'the pick did not hold while Spotify played'
            assert state()['others'][0] == 'Spotify', state()
            # It is a stream without shuffle or repeat.
            assert value('musicTime', 'text') == 'Live' and not place('musicShuffle') and not place('musicRepeat')
            asked = len(calls())
            tap('musicSeek')
            assert len(calls()) == asked, calls()[asked:]
            panel('13-panel-live-pinned.png')

            # A player that starts playing takes over from the pick.
            player_call('mpv', 'Play')
            wait(lambda: state()['pinned'] == '', 'a newly started player clears the pick')
            assert state()['player'] in ('Spotify', 'mpv'), state()
            keys('-k', 'Escape')
            wait(lambda: state()['popout'] == '', 'Escape closes the panel')

            # Pause everything except mpv, which has no cover: the chip and the
            # panel show its mark.
            player_call('spotify', 'Pause')
            wait(lambda: (s := state())['player'] == 'mpv' and s['playing'], 'the video player alone playing')
            if KEEP:
                time.sleep(1)
                grab('14-chip-no-cover-two-players.png', f'0,0 {round(ax + aw + 160)}x40')
            open_panel()
            panel('15-panel-no-cover.png')

            # On a screen too short for everything the stage stays, and what the
            # keyboard goes to is brought into view.
            keys('-k', 'Escape')
            subprocess.run(['swaymsg', 'output', 'HEADLESS-1', 'mode', '1440x460'], env=env, check=True, capture_output=True)
            time.sleep(1)
            ipc('popouts', 'open', 'media')
            wait(lambda: state()['popout'] == 'media' and ask('look').get('open'), 'the panel on a short screen')
            rest()
            wait(lambda: value('', 'rowsHeight') < value('', 'rowsFull') - 20, 'less room than there is to show')
            keys('-k', 'Tab', '-k', 'Tab', '-k', 'Tab', '-k', 'Tab', '-k', 'Tab', '-k', 'Tab', '-k', 'Tab', '-k', 'Tab')
            focused = wait(lambda: next((item for name in ask('names', 'other-') if (item := place(name)) and item['focus']), None),
                           'the keyboard on another player')
            wait(lambda: place('musicQuiet') == {} and focused['y'] + focused['height'] <= 460, 'it to come into view')
            panel('16-panel-short-screen.png')
            keys('-k', 'Escape')
            subprocess.run(['swaymsg', 'output', 'HEADLESS-1', 'mode', '1440x900'], env=env, check=True, capture_output=True)
            time.sleep(1)
            open_panel()
            wait(lambda: value('', 'rowsHeight') == value('', 'rowsFull'), 'room again')

            # The players quit while the panel is open: it says so, in place.
            for name in ('spotify', 'chromium.instance4242', 'mpv'):
                player_call(name, 'Quit', 'org.mpris.MediaPlayer2')
            wait(lambda: state()['player'] == '' and place('musicQuiet'), 'nothing playing')
            assert state()['popout'] == 'media' and not place('musicVolume'), state()
            rest()
            panel('17-panel-nothing.png')
            keys('-k', 'Escape')
            wait(lambda: state()['popout'] == '', 'Escape closes the panel')

            log = (base / 'qs.log').read_text()
            problems = [line for line in log.splitlines() if QML_ERRORS.search(line)]
            assert not problems, '\n'.join(problems[:40])
            print('media player: all checks passed')
        except BaseException:
            for name in ('qs.log', 'sway.log'):
                path = base / name
                if path.exists():
                    print(f'--- {name}\n' + path.read_text()[-12000:])
            raise
        finally:
            if pointer is not None:
                pointer.close()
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
