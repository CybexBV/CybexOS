#!/usr/bin/env python3
"""Drive the real Control Center with pointer clicks, the wheel and typed keys.

The whole shell runs under a private headless Sway, as in assistant-overlay.py,
whose session this uses. No machine here has a battery, a radio and a player at
once, so stand-ins take the place of the services the Control Center reads:
they hold what it asks for, and `look` says what they were left with. The
session and capture commands are scripts that write down that they ran.
"""
from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tests"))
_spec = importlib.util.spec_from_file_location("assistant_overlay", ROOT / "tests/assistant-overlay.py")
overlay = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(overlay)

SINGLETON = "pragma Singleton\nimport QtQuick\nimport Quickshell\nSingleton {\n    id: root\n%s\n}\n"
STAND_INS = {
    "WifiState": """
    property bool present: true
    readonly property var device: present ? ({ networks: { values: [] }, name: "wlan0" }) : null
    readonly property var active: ({})
    property string name: "Studio"
    readonly property bool connected: enabled && name !== ""
    readonly property int signal: 82
    property bool enabled: true
    readonly property bool hardwareEnabled: true
    readonly property bool serviceDown: false
    function ensure(): void {}
    function setEnabled(value) { enabled = value; }""",
    "EthernetState": """
    property var devices: []
    readonly property var connectedDevices: []
    property bool connected: false
    property bool known: true
    property string error: ""
    function acquire() {}
    function release() {}
    function refresh() {}""",
    "BluetoothState": """
    readonly property var adapter: ({ state: 1, enabled: enabled, dbusPath: "/none", devices: { values: devices } })
    property bool enabled: true
    readonly property bool connected: enabled
    readonly property var known: [
        { name: "WH-1000XM6", deviceName: "WH-1000XM6", connected: true, paired: true, batteryAvailable: true, battery: 0.74,
            icon: "audio-headphones", address: "1", dbusPath: "/1" },
        { name: "MX Master 4", deviceName: "MX Master 4", connected: false, paired: true, batteryAvailable: false,
            icon: "input-mouse", address: "2", dbusPath: "/2" }]
    readonly property var devices: enabled ? known : []
    function ensure(): void {}
    function setEnabled(value) { enabled = value; }
    function toggle() { enabled = !enabled; }""",
    "Audio": """
    component Sink: QtObject {
        property string name
        property string description
        property string nickname: description
        property bool isSink: true
        property bool isStream: false
        property var properties: ({})
        property QtObject audio: QtObject { property real volume: 0.5; property bool muted: false }
    }
    Sink { id: phones; name: "bluez_output.1"; description: "WH-1000XM6 headphones" }
    Sink { id: speakers; name: "alsa_output.pci"; description: "Speakers" }
    Sink { id: display; name: "alsa_output.hdmi"; description: "Studio Display" }
    property var chosen: phones
    readonly property var fakeNodes: [phones, speakers, display]
    readonly property var outputSink: chosen
    readonly property var sink: chosen
    readonly property var tuningSink: null
    readonly property var speakerSink: null
    readonly property bool tuningPresent: false
    readonly property var source: null
    readonly property string outputName: chosen.description
    readonly property QtObject sinkAudio: chosen.audio
    readonly property QtObject sourceAudio: phones.audio
    readonly property bool ready: true
    readonly property bool sourceReady: true
    property real level: 0.46
    readonly property int volume: Math.round(level * 100)
    property bool muted: false
    property real sourceLevel: 0.64
    readonly property int sourceVolume: Math.round(sourceLevel * 100)
    property bool sourceMuted: false
    function setVolume(value) { level = Math.max(0, Math.min(1, value)); }
    function stepVolume(delta) { setVolume(level + delta); }
    function toggleMuted() { muted = !muted; }
    function setMuted(value) { muted = value; }
    function setDefaultSink(node) { chosen = node; }
    function setDefaultSource(node) {}
    function setSourceVolume(value) { sourceLevel = value; }
    function toggleSourceMuted() { sourceMuted = !sourceMuted; }
    function setSourceMuted(value) { sourceMuted = value; }""",
    "Battery": """
    property bool isLaptop: true
    property real percent: 78
    property bool pluggedIn: false
    readonly property bool charging: pluggedIn
    readonly property string state: charging ? "charging" : "discharging"
    readonly property string statusText: charging ? "Charging" : "On battery"
    readonly property var device: ({ ready: true, isLaptopBattery: true, timeToEmpty: percent > 20 ? 22800 : 1500,
        timeToFull: 2520, changeRate: 6.4, energyCapacity: 74 })
    function ensure(): void {}""",
    "BatteryHistory": """
    readonly property bool available: true
    readonly property var levels: [71, 66, 60, 57, 51, 46, 40, 35, 31, 30, 30, 29, 29, 28, 41, 55, 68, 77, 80, 80, 80, 80, 80, 78]
    readonly property var chart: ({ hasData: true, screen: 18600, used: 49, columns: levels.map((level, index) => ({
        start: Math.floor(Date.now() / 3600000) * 3600 - (23 - index) * 3600, level: level, measured: index < 9 || index > 12,
        change: index > 0 ? level - levels[index - 1] : null, plugged: index > 13 && index < 22 ? 3600 : 0, screen: 0 })) })
    function acquire() {}
    function release() {}""",
    "BatteryHealth": """
    readonly property bool supported: true
    readonly property bool known: true
    readonly property bool busy: false
    readonly property string error: ""
    readonly property string limitText: "Stops charging at 80%"
    property bool enabled: true
    function acquire() {}
    function release() {}
    function setEnabled(value) { enabled = value; }""",
    "PowerProfileState": """
    readonly property int powerSaverValue: 0
    readonly property int balancedValue: 1
    readonly property int performanceValue: 2
    readonly property bool ready: true
    readonly property bool hasPerformanceProfile: true
    property int profile: 1
    readonly property bool powerSaver: profile === 0
    function ensure(): void {}
    function setProfile(value) { profile = value; }""",
}
PLAYER = """QtObject {
        id: fakePlayer
        property string trackTitle: "Slow Harbour"
        property string trackArtist: "Nordlys"
        property string trackAlbum: "Coast"
        property string trackArtUrl: "file://COVER"
        property string identity: "Spotify"
        property string desktopEntry: "spotify"
        property string dbusName: "org.mpris.MediaPlayer2.spotify"
        property bool canGoPrevious: true
        property bool canGoNext: true
        property bool canSeek: true
        property bool canRaise: false
        property bool canControl: true
        property bool isPlaying: true
        property int playbackState: isPlaying ? 1 : 2
        property bool lengthSupported: true
        property bool positionSupported: true
        property bool volumeSupported: false
        property real length: 233
        property real position: 84
        property real volume: 1
        property var metadata: ({})
        function togglePlaying() { isPlaying = !isPlaying; }
        function next() {}
        function previous() {}
    }
    property bool someoneSings: true
"""
NETWORKS = """({ all: [["Studio", 82, true, "WPA2"], ["Studio Guest", 74, false, ""], ["KPN-4F21", 48, false, "WPA2"],
        ["Van Dijk Interiors", 22, false, "WPA2"]].map(row => ({ ssid: row[0], signal: row[1], connected: row[2], known: row[2],
        security: row[3], frequency: 5180, profileUuid: "", bssids: [] })) })"""
BLUETOOTH = '''
import json, sys
print(json.dumps({"ready": True, "scanning": False, "scanBusy": False}), flush=True)
for line in sys.stdin:
    if json.loads(line)["action"] == "scan":
        print(json.dumps({"scanning": json.loads(line)["enabled"], "scanBusy": False}), flush=True)
'''
# What the Control Center shows and where it is, added to the private copy.
LOOK = """
    IpcHandler {
        target: "control-center"

        // The first shown item of this objectName, in output coordinates.
        function item(name: string): string {
            let found = null;
            const walk = node => {
                if (!node || found)
                    return;
                if (node.objectName === name && node.visible) {
                    found = node;
                    return;
                }
                const kids = node.children || [];
                for (let i = 0; i < kids.length; i++)
                    walk(kids[i]);
            };
            walk(root);
            if (!found)
                return "{}";
            const at = found.mapToItem(null, 0, 0);
            return JSON.stringify({ x: at.x, y: at.y, width: found.width, height: found.height, focus: found.activeFocus,
                text: found.text === undefined ? "" : String(found.text) });
        }
        // What the pointer lights up, by the nearest name above it.
        function lit(): string {
            const names = [];
            const walk = (node, name) => {
                if (!node || !node.visible)
                    return;
                const mine = node.objectName || name;
                if (node.containsMouse === true)
                    names.push(mine);
                const kids = node.children || [];
                for (let i = 0; i < kids.length; i++)
                    walk(kids[i], mine);
            };
            walk(root, "");
            return JSON.stringify(names);
        }
        // The colour each tile is drawn in.
        function colours(): string {
            const seen = {};
            const walk = node => {
                if (String(node.objectName).startsWith("tile-"))
                    seen[node.objectName] = node.color.toString();
                for (let i = 0; i < (node.children || []).length; i++)
                    walk(node.children[i]);
            };
            walk(root);
            return JSON.stringify(seen);
        }
        function look(): string {
            return JSON.stringify({ open: Popouts.open && root.visible, name: Popouts.currentName, tray: root.tray, editing: root.editing,
                tiles: Settings.controlTiles, wifi: WifiState.enabled, volume: Audio.volume, muted: Audio.muted,
                brightness: SysInfo.brightness, output: Audio.outputName, profile: PowerProfileState.profile, dnd: Notifs.dnd,
                dndUntil: Settings.notifDndUntilMs, night: SysInfo.nightLight, schedule: Settings.nightLightSchedule,
                awake: SysInfo.idleInhibitMode, playing: Media.playing, headline: head.headline, detail: head.detail,
                notes: Notifs.count, notesInView: Popouts.notesInView, toasts: Notifs.toasts.length, dark: Theme.dark,
                colour: root.coverColour.toString(), body: [root.bodyFull, root.bodyHeight, bodyFlick.contentY],
                settling: body.settling, height: root.implicitHeight });
        }
        function battery(laptop: bool, percent: real, plugged: bool): void {
            Battery.isLaptop = laptop;
            Battery.percent = percent;
            Battery.pluggedIn = plugged;
        }
        function sing(on: bool): void { Media.someoneSings = on; }
        function set(key: string, value: string): void { Settings.set(key, JSON.parse(value)); }
        function note(app: string, summary: string, text: string): void {
            Notifs.send({ appName: app, desktopEntry: app.toLowerCase(), summary: summary, body: text, expireTimeout: 30 });
        }
        function update(kind: string): void { Updates.fake(kind); }
    }
"""


class ControlCenter(overlay.Session):
    def __init__(self, base, cover):
        super().__init__(base)
        common = self.shell / "Common"
        for name, body in STAND_INS.items():
            (common / f"{name}.qml").write_text(SINGLETON % body)
        self.patch(common / "Media.qml",
                   ("    readonly property var players: Mpris.players.values\n",
                    PLAYER.replace("COVER", str(cover)) + "    readonly property var players: someoneSings ? [fakePlayer] : []\n"),
                   ("    property string pinnedKey", "    property list<QtObject> kept: [fakePlayer]\n    property string pinnedKey"))
        text = (common / "NetworkDetails.qml").read_text()
        text, count = re.subn(r"(readonly property var groupedNetworks:)[^\n]*\n(?:        [^\n]*\n)*", lambda m: f"{m[1]} {NETWORKS}\n", text)
        assert count == 1
        (common / "NetworkDetails.qml").write_text(text)
        drawer = self.shell / "Popovers/Drawer"
        self.patch(drawer / "DrawerSound.qml", ("Pipewire.nodes ? Pipewire.nodes.values : []", "Audio.fakeNodes"),
                   ('!Pipewire.ready ? "service"', 'false ? "service"'))
        self.patch(drawer / "DrawerPopover.qml", ("        node: Audio.outputSink\n", "        node: null\n"))
        self.patch(drawer / "OutputList.qml", ("Pipewire.nodes ? Pipewire.nodes.values : []", "Audio.fakeNodes"))
        self.patch(drawer / "DrawerPopover.qml", ("import QtQuick\n", "import QtQuick\nimport Quickshell.Io\n"),
                   ("    // ---- the trays ----", LOOK + "\n    // ---- the trays ----"))
        self.done = base / "done.txt"
        self.at = (720, 450)
        (self.shell / "scripts/bluetooth-tool.py").write_text(BLUETOOTH)
        for name in ("cybexos-session-action", "screenshot", "color-picker", "screen-ocr", "screen-record"):
            self.script(name, f"import sys\nopen({str(self.done)!r}, 'a').write({name!r} + ' ' + ' '.join(sys.argv[1:]) + '\\n')\n")
        self.script("brightness-control", f"""
import sys
from pathlib import Path
kept = Path({str(base / 'brightness')!r})
if sys.argv[1:2] == ["set"]:
    kept.write_text(sys.argv[2].strip("%"))
print(kept.read_text() if kept.exists() else 72)
""")
        sysinfo = common / "SysInfo.qml"
        text, count = re.subn(r"readonly property string brightnessTool:[^\n]*\n(?:        [^\n]*\n)*",
                              lambda _: f'readonly property string brightnessTool: "{base}/bin/brightness-control"\n', sysinfo.read_text())
        assert count == 1
        sysinfo.write_text(text)
        text, count = re.subn(r"(readonly property string error:)[^\n]*\n(?:        [^\n]*\n)*", r'\1 ""\n', (common / "Updates.qml").read_text())
        assert count == 1
        (common / "Updates.qml").write_text(text)
        self.patch(common / "Updates.qml", ("    function show() {", """    function fake(kind) {
        const ready = kind === "restart";
        sourcesLoaded = statusLoaded = kind !== "";
        checkedAt = new Date();
        deployment = ready ? { state: "awaiting-boot", scope: "cybexos", availableVersion: "9.9.9", available: true } : { state: "idle" };
    }

    function show() {"""))

    @staticmethod
    def patch(path, *pairs):
        text = path.read_text()
        for before, after in pairs:
            assert text.count(before) == 1, (path.name, before, text.count(before))
            text = text.replace(before, after)
        path.write_text(text)

    def script(self, name, body):
        path = self.base / "bin" / name
        path.write_text(f"#!{sys.executable}\n{body}")
        path.chmod(0o700)

    def ask(self, target, *args):
        return subprocess.run(["qs", "ipc", "-p", str(self.shell), "call", target, *map(str, args)], env=self.env,
                              capture_output=True, text=True, timeout=10).stdout.strip()

    def look(self):
        try:
            return json.loads(self.ask("control-center", "look").splitlines()[-1])
        except (IndexError, json.JSONDecodeError, subprocess.TimeoutExpired):
            return {}

    def answer(self, question):
        return json.loads(self.ask("control-center", question).splitlines()[-1])

    def until(self, what, **wanted):
        seen = {}

        def there():
            seen.clear()
            seen.update(self.look())
            return all(value(seen.get(key)) if callable(value) else seen.get(key) == value for key, value in wanted.items()) and seen
        try:
            return dict(self.wait(there, what, timeout=10))
        except AssertionError as error:
            raise AssertionError(f"{what}: wanted {wanted}, saw {json.dumps(seen, ensure_ascii=False)}\n{error}") from None

    def place(self, name):
        def there():
            try:
                return json.loads(self.ask("control-center", "item", name).splitlines()[-1])
            except (IndexError, json.JSONDecodeError):
                return {}
        return self.wait(there, f"{name} to be there", timeout=10)

    def still(self):
        """Trays and the card have stopped moving."""
        self.until("the trays to rest", settling=lambda value: value is not None and abs(value) < 0.5)
        time.sleep(0.35)

    def travel(self, x, y):
        """The pointer goes there the way a hand moves it, past what lies between."""
        start = self.at
        for step in range(1, 7):
            self.pointer.move(*(a + (b - a) * step / 6 for a, b in zip(start, (x, y))), pause=0.015)
        self.at = (x, y)

    def click(self, name, x=0.5, y=0.5, hold=0.0, button=0x110):
        self.still()
        item = self.place(name)
        self.travel(item["x"] + item["width"] * x, item["y"] + item["height"] * y)
        self.pointer.button(True, button)
        time.sleep(hold)
        self.pointer.button(False, button)

    def drag(self, name, start, end):
        self.still()
        item = self.place(name)
        at = [(item["x"] + item["width"] * x, item["y"] + item["height"] * y) for x, y in (start, end)]
        self.travel(*at[0])
        self.pointer.button(True)
        for step in range(1, 9):
            self.pointer.move(*(a + (b - a) * step / 8 for a, b in zip(*at)))
        self.pointer.button(False)

    def wheel(self, name, clicks):
        self.still()
        item = self.place(name)
        self.travel(item["x"] + item["width"] / 2, item["y"] + item["height"] / 2)
        for _ in range(abs(clicks)):
            self.pointer.scroll(1 if clicks > 0 else -1)

    def open(self, name="control"):
        self.ask("popouts", "close")
        self.until("the Control Center to close", open=False)
        time.sleep(0.4)
        self.ask("popouts", "open", name)
        self.until("the Control Center to open", open=True, name=name)
        self.still()

    def ran(self, line):
        self.wait(lambda: self.done.exists() and line in self.done.read_text().splitlines(), f"{line!r} to run", timeout=10)


def lighting(session):
    """Only what is under the pointer is lit, also after a press."""
    session.open()
    for name, x, y in (("tile-focus", 0.4, 0.8), ("tile-focus", 0.4, 0.8), ("tile-night", 0.86, 0.2), ("tile-night", 0.86, 0.2), ("linkBluetooth", 0.6, 0.5)):
        session.click(name, x=x, y=y)
        item = session.place("controlSystem")
        session.travel(item["x"] + 20, item["y"] + 10)
        seen = []

        def settled():
            # Drawn so too, once its colour has settled; one that is on, or
            # has its tray out, keeps a colour of its own.
            now, colours = session.look(), session.answer("colours")
            seen[:] = [session.answer("lit"), colours]
            resting = now["dnd"] or now["tray"] or colours["tile-focus"] == colours["tile-night"] == colours["tile-awake"]
            return seen[0] == ["controlSystem"] and resting
        try:
            session.wait(settled, "the light to follow the pointer", timeout=10)
        except AssertionError:
            raise AssertionError(f"after a press on {name}, away from it, still lit: {seen}") from None
    session.screenshot("lighting.png")


def faders(session):
    # What it says and what each part of it does.
    session.open()
    seen = session.until("the headline", headline="6 h 20 min left", detail="78% · Balanced", tray="")
    assert seen["notesInView"], seen
    session.until("the cover's colour", colour=lambda value: value not in ("#000000", "#52b4ff"))
    session.click("controlPlay")
    session.until("the music to pause", playing=False)
    session.click("controlPlay")
    session.until("the music to play", playing=True)

    # The faders: a press, a drag, the wheel and the keys.
    session.click("faderVolume", y=0.25)
    session.until("the volume where it was pressed", volume=lambda value: 72 <= value <= 78)
    session.drag("faderBrightness", (0.5, 0.3), (0.5, 0.6))
    session.until("the brightness where it was let go", brightness=lambda value: 37 <= value <= 43)
    before = session.look()["volume"]
    session.wheel("faderVolume", -1)
    session.until("one step of the wheel down", volume=before - 5)
    session.click("faderVolume", y=0.5)
    session.until("half", volume=lambda value: 48 <= value <= 52)
    before = session.look()["volume"]
    session.press("-k", "Up")
    session.until("one key up", volume=before + 5)
    session.click("faderVolume", x=0.2, y=0.91)
    session.until("mute", muted=True)
    session.click("faderVolume", y=0.54)
    session.until("sound again at a new level", muted=False, volume=lambda value: 44 <= value <= 48)


def trays(session):
    session.open()
    # The mark switches; the rest of the tile opens what is behind it.
    session.click("linkNetwork", x=0.12)
    session.until("Wi-Fi off", wifi=False, tray="")
    session.click("linkNetwork", x=0.12)
    session.until("Wi-Fi on", wifi=True)
    session.click("linkNetwork", x=0.6)
    session.until("the networks", tray="network", name="wifi", notesInView=False)
    session.screenshot("network.png")
    session.click("linkBluetooth", x=0.6)
    session.until("one tray at a time", tray="bluetooth", name="bluetooth")
    session.screenshot("bluetooth.png")
    session.press("-k", "Escape")
    session.until("Escape to close the tray first", tray="", open=True, name="control")

    # The volume's own tray, and another output.
    session.click("faderVolume", x=0.8, y=0.91)
    session.until("the outputs", tray="sound", name="audio")
    session.screenshot("sound.png")
    session.press("-k", "Escape")


def switches(session):
    session.open()
    # A switch, and how long it lasts.
    session.click("tile-focus", y=0.8)
    session.until("Focus", dnd=True, dndUntil=0, tray="")
    session.click("tile-focus", x=0.86, y=0.2)
    session.until("Focus's choices", tray="focus")
    session.screenshot("focus.png")
    session.click("tile-focus", y=0.8)
    session.until("Focus off", dnd=False)
    session.click("tile-night", x=0.86, y=0.2)
    session.until("Night light's choices", tray="night")
    session.screenshot("night.png")

    # Editing: off, on again at the end, and into place.
    session.click("controlEdit")
    session.until("editing", editing=True, tray="add")
    session.screenshot("edit.png")
    session.click("tile-awake", x=0.86, y=0.15)
    session.until("a tile to go", tiles=["dark", "focus", "night"])
    session.click("add-screenshot")
    session.until("a tile to come", tiles=["dark", "focus", "night", "screenshot"])
    session.drag("tile-screenshot", (0.4, 0.6), (-2.6, 0.6))
    session.until("a tile to move", tiles=["screenshot", "dark", "focus", "night"])
    session.click("controlEdit")
    session.until("done", editing=False, tray="")
    session.click("tile-screenshot", y=0.8)
    session.ran("screenshot region")
    session.until("the Control Center to make way", open=False)


def notes(session):
    # Notifications: what arrives while it is open is on it, not over it.
    session.open()
    for app, summary, text in (("Slack", "Eva in #release", "The new build is up. Can you try it?"),
                               ("Thunderbird", "Invoice 2026-118", "Van Dijk Interiors"), ("Backup", "Backup finished", "Every file is safe.")):
        session.ask("control-center", "note", app, summary, text)
    session.until("three notifications and no toast", notes=3, toasts=0)
    session.screenshot("home.png")
    session.click("notesMore")
    session.until("all of them", name="notifications", tray="")
    session.screenshot("notifications.png")
    session.click("notesClear")
    session.until("none", notes=0)

    # The session: a click does nothing, holding does.
    session.open()
    session.click("controlSession")
    session.until("the session tray", tray="session")
    session.screenshot("session.png")
    session.click("session-reboot")
    time.sleep(1.2)
    assert session.look()["open"] and not (session.done.exists() and "reboot" in session.done.read_text()), "a click restarted the computer"
    session.click("session-reboot", hold=1.2)
    session.ran("cybexos-session-action reboot")


def states(session):
    # An update waits for that same button; an empty battery for Saver.
    session.ask("control-center", "update", "restart")
    session.open()
    session.screenshot("update.png")
    session.click("controlNoticeAction")
    session.until("the session tray for the update", tray="session")
    assert "9.9.9" in session.place("sessionHint")["text"], session.place("sessionHint")
    session.ask("control-center", "update", "")
    session.ask("control-center", "battery", "true", 9, "false")
    session.open()
    session.until("a warning", headline="25 min left", detail="9% · Balanced")
    session.screenshot("battery-low.png")
    session.click("controlNoticeAction")
    session.until("Saver", profile=0)

    # A computer without a battery, and with nothing playing.
    session.ask("control-center", "battery", "false", 0, "true")
    session.ask("control-center", "sing", "false")
    session.open()
    session.until("a computer that is fine", headline=lambda value: "left" not in value)
    session.screenshot("desktop-quiet.png")
    session.click("controlSystem")
    session.until("its readings", tray="system")
    session.screenshot("system.png")
    session.ask("control-center", "battery", "true", 78, "false")
    session.ask("control-center", "sing", "true")


def glyphs(session):
    # Each menubar glyph opens it with its own tray out.
    for name, tray in (("audio", "sound"), ("wifi", "network"), ("bluetooth", "bluetooth"), ("battery", "power")):
        session.open(name)
        session.until(f"{name} with its tray", tray=tray)
        session.screenshot(f"open-{name}.png")
    session.press("-k", "Escape", "-s", "200", "-k", "Escape")
    session.until("Escape to close the tray, then the Control Center", open=False)

    # In daylight, and with larger text.
    session.ask("control-center", "note", "Slack", "Eva in #release", "The new build is up. Can you try it?")
    session.open()
    session.click("tile-dark", y=0.8)
    session.until("light", dark=False)
    session.screenshot("light.png")
    session.ask("control-center", "set", "shellFontSize", "18")
    session.open()
    session.screenshot("large-text.png")


# Each in a session of its own, so they run side by side (main).
PARTS = {part.__name__: part for part in (lighting, faders, trays, switches, notes, states, glyphs)}


def main(parts=PARTS, session_type=ControlCenter, script=__file__, about=__doc__):
    name = Path(script).stem
    parser = argparse.ArgumentParser(description=about.split("\n")[0])
    parser.add_argument("--screenshots", type=Path, help="save each state here")
    parser.add_argument("--size", default="1440x900", help="the screen's size (default %(default)s)")
    parser.add_argument("--part", choices=parts, help="only this part (default: all of them, side by side)")
    options = parser.parse_args()
    for executable in ("qs", "wtype", *(("grim",) if options.screenshots else ())):
        if not shutil.which(executable):
            raise SystemExit(f"{executable} is required; use nix develop")
    if options.part is None:
        import shell_fonts
        # Read once for all of them: working out where it is takes as long as a part.
        env = {**os.environ, **({"CYBEXOS_TEST_FONTS_ETC": str(shell_fonts.installed_fonts_etc())} if options.screenshots else {})}
        # Six at a time: a compositor draws in shared memory, and fast-test's container has 64 MB of it. One that finds none is gone at once.
        with ThreadPoolExecutor(6) as several:
            codes = several.map(lambda part: subprocess.run([sys.executable, "-B", script, *sys.argv[1:], "--part", part], env=env, check=False).returncode, parts)
            failed = [part for part, code in zip(parts, codes) if code != 0]
        raise SystemExit(f"{name}: failed: {', '.join(failed)}" if failed else 0)
    width, height = map(int, options.size.split("x"))
    with tempfile.TemporaryDirectory(prefix="cxo-", dir="/tmp") as temporary:
        cover = Path(temporary) / "cover.svg"
        shutil.copyfile(ROOT / "tests/fixtures/control-center/cover.svg", cover)
        session = session_type(Path(temporary), cover)
        try:
            if options.screenshots:
                import shell_fonts
                options.screenshots.mkdir(parents=True, exist_ok=True)
                session.screenshots = options.screenshots
                session.env.update(shell_fonts.fontconfig(session.base))
                del session.env["QT_QUICK_BACKEND"]
                session.env.update(overlay.opengl())
            (session.base / "sway.conf").write_text(f"output HEADLESS-1 mode {options.size}\nseat seat0 fallback true\n")
            sway = session.base / "sway"
            shutil.copyfile(os.environ.get("CYBEXOS_SWAY_BINARY") or shutil.which("sway"), sway)
            sway.chmod(0o700)
            session.start([str(sway), "-c", str(session.base / "sway.conf")], "sway.log")
            sockets = session.wait(lambda: [path for path in session.runtime.glob("wayland-*") if path.is_socket()], "the compositor")
            session.env["WAYLAND_DISPLAY"] = sockets[0].name
            session.pointer = overlay.VirtualPointer(session.env, width, height)
            session.start([*overlay.DBUS, "qs", "--no-color", "-p", str(session.shell)], "qs.log")
            session.wait(session.look, "the shell to start", timeout=60)
            parts[options.part](session)
            errors = [line for line in session.log().splitlines() if overlay.QML_ERRORS.search(line)]
            assert not errors, "\n".join(errors[:20])
        except BaseException:
            print((session.base / "sway.log").read_text()[-2000:], file=sys.stderr)
            print(session.log()[-6000:], file=sys.stderr)
            if session.screenshots is not None:
                session.screenshot(f"failed-{options.part}.png")
            raise
        finally:
            session.stop()
    print(f"{name}: {options.part} work with real clicks and keys")


if __name__ == "__main__":
    main()
