#!/usr/bin/env python3
"""Drive the real Control Center, the menubar icons' panels and the key-press bar with clicks, the wheel and typed keys.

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
import zipfile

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
PLAYER = """component TestPlayer: QtObject {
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
        property bool canTogglePlaying: true
        property bool shuffleSupported: true
        property bool shuffle: false
        property bool loopSupported: true
        property int loopState: 0
        property bool isPlaying: true
        property int playbackState: isPlaying ? 1 : 2
        property bool lengthSupported: true
        property bool positionSupported: true
        property bool volumeSupported: true
        property real length: 233
        property real position: 84
        property real volume: 1
        property var metadata: ({})
        function togglePlaying() { isPlaying = !isPlaying; }
        function next() {}
        function previous() {}
    }
    TestPlayer { id: fakePlayer }
    TestPlayer {
        id: browser
        identity: "Google Chrome"
        desktopEntry: "google-chrome"
        dbusName: "org.mpris.MediaPlayer2.chromium.instance42"
        trackTitle: "Live at the observatory"
        trackArtist: "Night radio"
        trackArtUrl: ""
        shuffleSupported: false
        loopSupported: false
        canSeek: false
        length: 0
        volume: 0.6
    }
    property bool browserOpen: false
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
# What the open panel shows and where it is, added to the private copy of its host.
LOOK = """
    readonly property var panelRoot: activePanel
    property var samples: null
    property string replied: ""
    Connections {
        target: host.Window.window
        enabled: host.samples !== null
        function onFrameSwapped() {
            if (host.island && host.samples !== null)
                host.samples.push([host.island.progress, host.Window.window.width, host.Window.window.height]);
        }
    }
    IpcHandler {
        target: "control-center"

        function frames(record: bool): string {
            const result = JSON.stringify(host.samples || []);
            host.samples = record ? [] : null;
            return result;
        }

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
            walk(host.island || (Popouts.open ? host.panelRoot : host.bar.contentItem));
            if (!found)
                return "{}";
            const at = found.mapToItem(null, 0, 0);
            const offset = host.island ? (host.bar.screen.width - host.width) / 2 : 0;
            return JSON.stringify({ x: at.x + offset, y: at.y + (host.bottomBar ? host.bar.screen.height - host.height : 0), width: found.width, height: found.height, focus: found.activeFocus,
                text: found.text === undefined ? "" : String(found.text), note: found.note || "", noteShown: found.noteShown });
        }
        // The squares of a blocked bar: where each is, how large, and which are lit.
        function blocks(name: string): string {
            const seen = [];
            const walk = (node, inside) => {
                if (!node || !node.visible)
                    return;
                const here = inside || node.objectName === name;
                if (here && node.objectName === "levelBlock") {
                    const at = node.mapToItem(null, 0, 0);
                    seen.push([at.x, node.width, node.height, node.radius, node.on]);
                }
                const kids = node.children || [];
                for (let i = 0; i < kids.length; i++)
                    walk(kids[i], here);
            };
            walk(host.panelRoot, false);
            return JSON.stringify(seen);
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
            walk(host.panelRoot, "");
            return JSON.stringify(names);
        }
        function look(): string {
            const panel = host.panelRoot;
            return JSON.stringify({ open: Popouts.open && panel !== null, name: Popouts.currentName,
                authenticating: Island.authenticating(host.bar.outputName),
                island: !!host.island, pinned: !!host.island && host.island.pinned,
                shown: host.frontSlot < 0 ? "" : host.nameFor(host.frontSlot),
                phase: Dictation.phase, voice: Island.dictationScreen,
                settled: !!host.island && host.island.settled, flashing: !!host.island && host.island.flashing,
                awakeEffective: SysInfo.idleInhibitEffective, surface: [host.width, host.height],
                source: Media.player ? Media.player.identity : "", playerVolume: Media.volume,
                sourcesOpen: panel && panel.sourcesOpen === true,
                depth: host.island ? host.island.drawnHeight : 0, position: Media.position,
                hitWidth: host.island ? host.island.hitRegion.width : 0,
                hitHeight: host.island ? host.island.hitRegion.height : 0,
                cardBusy: Island.busyCardScreen === host.bar.outputName,
                page: panel && panel.page !== undefined ? panel.page : "", x: host.targetX, width: host.targetW, height: host.targetH,
                tiles: Settings.shownTiles, wifi: WifiState.enabled, volume: Audio.volume, muted: Audio.muted,
                brightness: SysInfo.brightness, output: Audio.outputName, profile: PowerProfileState.profile, dnd: Notifs.dnd,
                night: SysInfo.nightLight, awake: SysInfo.idleInhibitMode, playing: Media.playing, busiest: DrawerViewState.busiest,
                notes: Notifs.count, toasts: Notifs.toasts.length, dark: Theme.dark, settings: Settings.panelOpen === true,
                level: Popouts.levelsInView, key: Osd.active, kind: Osd.kind, carrying: Shelf.dragging,
                micOff: Audio.sourceMuted, typing: host.bar.islandTyping, replied: host.replied, missed: Notifs.missed.length, sound: Audio.sinkAudio.volume,
                still: Math.abs(cardH.value - renderedH) < 0.5 && Math.abs(cardX.value - renderedX) < 0.5 && openProgress > 0.99 });
        }
        function workspace(number: int): void {
            const output = host.bar.outputName;
            DesktopWorkspaces.snapshot = WorkspaceHelpers.parseSnapshot(JSON.stringify({
                v: 1, mode: "shared", minimized: [], monitors: [{ name: output, activeWorkspace: number, workspaces: [1, 2, 3, 4, 5] }],
                workspaces: [1, 2, 3, 4, 5].map(id => ({ id: id, monitor: output }))
            }));
        }
        // Fifteen places, a window put away on each of these.
        function battery(laptop: bool, percent: real, plugged: bool): void {
            Battery.isLaptop = laptop;
            Battery.percent = percent;
            Battery.pluggedIn = plugged;
        }
        function song(title: string, artist: string): void {
            Media.player.trackTitle = title;
            Media.player.trackArtist = artist;
        }
        function dictate(phase: string, words: string, live: bool): void {
            DictationTarget.address = "1234";
            DictationTarget.title = "Notes";
            Settings.setModuleOption("indicators", "dictationLiveText", live);
            Dictation.phase = phase;
            Dictation.liveText = words;
        }
        function exercise(what: string): void {
            if (what === "share" || what === "stop") {
                Privacy.demo = what === "share";
            } else if (what === "agenda") {
                const now = WallClock.date.getTime();
                Calendar.todayEvents = [{uid: "one", summary: "Call with Sam", location: "Office",
                    startMs: now + 240000, endMs: now + 1800000, conference: "https://meet.google.com/abc-defg-hij"}];
            } else if (what === "start") {
                Backup.backupNow();
            }
        }
        function sing(on: bool): void { Media.someoneSings = on; }
        function browser(on: bool): void { Media.browserOpen = on; }
        function set(key: string, value: string): void { Settings.set(key, JSON.parse(value)); }
        function drop(batch: string): int { return Shelf.put(JSON.parse(batch).urls); }
        function resetStyle(): void { Settings.resetKeys(["barStyle", "gap", "barRadius"]); }
        function level(volume: real, muted: bool): void { Audio.level = Audio.sinkAudio.volume = volume; Audio.muted = Audio.sinkAudio.muted = muted; }
        function press(kind: string): void {
            Osd.settled = true;
            kind === "brightness" ? Osd.brightnessChanged() : Osd.show(kind);
        }
        function note(app: string, summary: string, text: string): void {
            Notifs.send({ appName: app, desktopEntry: app.toLowerCase(), summary: summary, body: text, expireTimeout: 30 });
        }
        // One whose sender takes an answer.
        function question(app: string, summary: string, text: string): void {
            Notifs.publish({ appName: app, desktopEntry: app.toLowerCase(), summary: summary, body: text, expireTimeout: 30 }, {
                hasInlineReply: true, inlineReplyPlaceholder: "", actions: [], transient: false, lastGeneration: false,
                sendInlineReply: words => host.replied = words, dismiss: () => {}, expire: () => {} });
        }
        function output(name: string): void { Audio.setDefaultSink(Audio.fakeNodes.find(node => node.description === name)); }
        function update(kind: string): void { Updates.fake(kind); }
        function record(on: bool): void { Recorder.active = on; }
        // A forecast without asking anyone for it: a place, and the sky there.
        function forecast(temp: int, code: int): void {
            Settings.setModuleOption("weather", "lat", 52.1);
            Weather.temp = temp;
            Weather.code = code;
            Weather.ready = true;
        }
        function noWeather(): void { Settings.setModuleOption("weather", "lat", 0); }
        function weatherLocation(): string {
            return JSON.stringify(Weather.locationSet ? [Weather.place, Number(Weather.latitude), Number(Weather.longitude)] : []);
        }
        function weatherReport(text: string): void {
            Weather.fetchedUrl = Weather.url;
            Weather.settle(0, text, "");
        }
        function choose(id: string, show: string): void { Settings.showIslandItem(id, show); }
        function put(id: string, before: string): void {
            const items = Settings.islandItems;
            Settings.moveIslandItem(id, items.findIndex(item => item.id === before) - (items.findIndex(item => item.id === id) < items.findIndex(item => item.id === before) ? 1 : 0));
        }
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
                    PLAYER.replace("COVER", str(cover)) + "    readonly property var players: !someoneSings ? []"
                    " : browserOpen ? [fakePlayer, browser] : [fakePlayer]\n"),
                   ("    property string pinnedKey", "    property list<QtObject> kept: [fakePlayer, browser]\n    property string pinnedKey"))
        text = (common / "NetworkDetails.qml").read_text()
        text, count = re.subn(r"(readonly property var groupedNetworks:)[^\n]*\n(?:        [^\n]*\n)*", lambda m: f"{m[1]} {NETWORKS}\n", text)
        assert count == 1
        (common / "NetworkDetails.qml").write_text(text)
        drawer = self.shell / "Popovers/Drawer"
        self.patch(drawer / "DrawerSound.qml", ("Pipewire.nodes ? Pipewire.nodes.values : []", "Audio.fakeNodes"),
                   ('!Pipewire.ready ? "service"', 'false ? "service"'))
        self.patch(drawer / "OutputList.qml", ("Pipewire.nodes ? Pipewire.nodes.values : []", "Audio.fakeNodes"))
        self.patch(self.shell / "Bar/PopoutHost.qml", ("import QtQuick.Effects\n", "import QtQuick.Effects\nimport Quickshell.Io\nimport \"../Popovers/Drawer\"\nimport \"../Common/WorkspaceHelpers.js\" as WorkspaceHelpers\n"),
                   ("    // ---- the card -----", LOOK + "\n    // ---- the card -----"))
        self.done = base / "done.txt"
        self.at = (720, 450)
        (self.shell / "scripts/bluetooth-tool.py").write_text(BLUETOOTH)
        for name in ("cybexos-session-action", "screenshot", "color-picker", "screen-ocr", "screen-record"):
            self.script(name, f"import sys\nopen({str(self.done)!r}, 'a').write({name!r} + ' ' + ' '.join(sys.argv[1:]) + '\\n')\n")
        self.script("systemd-inhibit", "import time\ntime.sleep(120)\n")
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
        const restart = kind === "restart";
        if (kind === "available")
            sources = { upstream: { state: "current" }, cybexos: { state: "available", version: "9.9.9" } };
        sourcesLoaded = statusLoaded = kind !== "";
        checkedAt = new Date();
        deployment = kind === "ready" ? { state: "ready", scope: "cybexos" }
            : restart ? { state: "awaiting-boot", scope: "cybexos", availableVersion: "9.9.9", available: true } : { state: "idle" };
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

    def answer(self, question, *args):
        return json.loads(self.ask("control-center", question, *args).splitlines()[-1])

    def answer_blocks(self, name):
        try:
            return self.answer("blocks", name)
        except (IndexError, json.JSONDecodeError):
            return []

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
        """The card has stopped moving, and so has the page on it."""
        self.until("the panel to rest", still=True)
        time.sleep(0.35)

    def travel(self, x, y):
        """The pointer goes there the way a hand moves it, past what lies between."""
        start = self.at
        for step in range(1, 7):
            self.pointer.move(*(a + (b - a) * step / 6 for a, b in zip(start, (x, y))), pause=0.015)
        self.at = (x, y)

    def tap(self, name):
        """A click in the closed island, which has no panel to wait for."""
        self.over(name)
        self.pointer.button(True)
        self.pointer.button(False)

    def over(self, name):
        item = self.place(name)
        self.travel(item["x"] + item["width"] / 2, item["y"] + item["height"] / 2)
        return item

    def away(self):
        self.travel(60, 500)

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
        self.wait(lambda: self.done.exists() and line in map(str.strip, self.done.read_text().splitlines()), f"{line!r} to run", timeout=10)


def squares(session, name, lit, scale=1):
    """The bar is twenty exact squares with sharp corners, in whole pixels of the screen, and this many are lit."""
    def right():
        seen = session.answer_blocks(name)
        return len(seen) == 20 and sum(on for *_, on in seen) == lit and seen
    seen = session.wait(right, f"{lit} squares of {name}", timeout=10)
    for _, width, height, radius, _ in seen:
        pixels = width * scale
        assert width == height and radius == 0 and abs(pixels - round(pixels)) < 0.01, (name, scale, seen)
    pitch = [(b[0] - a[0]) * scale for a, b in zip(seen, seen[1:])]
    assert all(abs(step - round(pitch[0])) < 0.01 for step in pitch), (name, scale, pitch)


def front(session):
    # What is on it, and that only what is under the pointer is lit.
    session.open()
    session.until("its front page", page="main")
    session.screenshot("home.png")
    for name in ("tile-focus", "tile-focus", "tile-awake", "footPower"):
        item = session.place(name)
        session.travel(item["x"] + item["width"] / 2, item["y"] + item["height"] / 2)
        session.wait(lambda: session.answer("lit") == [name], f"only {name} to be lit", timeout=10)

    # The music.
    session.click("nowPlay")
    session.until("the music to pause", playing=False)
    session.click("nowPlay")
    session.until("the music to play", playing=True)

    # The two bars: a press, a drag, the wheel, the keys and the mark.
    session.click("levelVolume", x=0.6)
    seen = session.until("the volume where it was pressed", volume=lambda value: 60 <= value <= 85)
    squares(session, "levelVolume", round(seen["volume"] / 5))
    session.drag("levelBrightness", (0.6, 0.5), (0.35, 0.5))
    session.until("the brightness where it was let go", brightness=lambda value: 25 <= value <= 45)
    session.press("-k", "End")
    session.until("all of it", brightness=100)
    squares(session, "levelBrightness", 20)
    session.press("-k", "Left")
    session.until("one key down", brightness=95)
    session.wheel("levelVolume", -1)
    before = session.look()["volume"]
    session.wheel("levelVolume", -1)
    session.until("one step of the wheel down", volume=before - 5)
    session.click("levelMark")
    session.until("mute", muted=True)
    session.screenshot("muted.png")
    session.click("levelVolume", x=0.4)
    session.until("sound again at a new level", muted=False)
    assert not session.look()["key"], "the key-press bar showed under the Control Center's own"

    # The readings, and what is behind them.
    session.click("controlReadings")
    session.until("the busiest apps", busiest=True)
    session.screenshot("busiest.png")
    session.click("controlReadings")
    session.until("no apps", busiest=False)


def pages(session):
    session.open()
    # The round button switches; the words open what is behind it.
    session.click("linkNetworkSwitch")
    session.until("Wi-Fi off", wifi=False, page="main")
    session.click("linkNetworkSwitch")
    session.until("Wi-Fi on", wifi=True)
    session.click("linkNetworkPage")
    session.until("the networks, in the same panel", page="network", name="control")
    session.place("network-Studio")
    session.screenshot("page-network.png")
    session.click("network-KPN-4F21")
    session.screenshot("page-network-password.png")
    session.click("pageBack")
    session.until("the front again", page="main", open=True)
    session.click("linkBluetoothPage")
    session.until("the devices", page="bluetooth")
    session.screenshot("page-bluetooth.png")
    session.press("-k", "Escape")
    session.until("Escape to go back first", page="main", open=True)
    session.click("levelMore")
    session.until("the sound", page="sound")
    session.screenshot("page-sound.png")
    session.click("output-Speakers")
    session.until("the speakers", output="Speakers")
    session.press("-k", "Escape")
    session.until("the front", page="main")
    session.click("footPower", x=0.3)
    session.until("the battery", page="power")
    session.screenshot("page-battery.png")
    session.press("-k", "Escape", "-s", "300", "-k", "Escape")
    session.until("Escape to go back, then to close", open=False)
    session.open()
    session.until("the front at the next opening", page="main")


def tiles(session):
    session.open()
    session.click("tile-focus")
    session.until("Focus", dnd=True)
    session.click("tile-focus")
    session.until("Focus off", dnd=False)
    session.click("tile-screenshot")
    session.ran("screenshot region")
    session.until("the Control Center to make way", open=False)
    # Which there are is for Settings to say.
    session.ask("control-center", "set", "controlTiles", " " + json.dumps(["dark", "ocr", "shortcuts"]))  # qs reads a bare [ as a list of its own
    session.until("three tiles", tiles=["dark", "ocr", "shortcuts"])
    session.open()
    session.click("tile-ocr")
    session.ran("screen-ocr")
    session.ask("control-center", "set", "controlTiles", " []")
    session.open()
    session.screenshot("no-tiles.png")


def ending(session):
    """The session: a press does nothing that can't be taken back."""
    session.open()
    session.click("footSession")
    session.until("the session page", page="session")
    session.screenshot("page-session.png")
    session.click("session-reboot")
    session.place("sessionQuestion")
    session.screenshot("page-session-question.png")
    session.press("-k", "Escape")
    session.until("Escape to answer the question", page="session", open=True)
    assert not session.answer("item", "sessionQuestion"), "the question stayed"
    session.click("session-shutdown")
    time.sleep(1.2)
    assert session.look()["open"] and not session.done.exists(), "a click shut the computer down"
    session.click("session-shutdown", hold=1.3)
    session.ran("cybexos-session-action shutdown")
    session.open()
    session.click("footSession")
    session.click("session-reboot")
    session.click("sessionConfirm")
    session.ran("cybexos-session-action reboot")
    session.open()
    session.click("footLock")
    session.ran("cybexos-session-action lock")


def notes(session):
    # What arrives while a panel is open shows on it, not over it.
    session.open()
    session.ask("control-center", "note", "Slack", "Eva in #release", "The new build is up. Can you try it?")
    session.until("a strip and no toast", notes=1, toasts=0)
    session.still()
    session.screenshot("arrival.png")
    for app, summary, text in (("Thunderbird", "Invoice 2026-118", "Van Dijk Interiors"), ("Backup", "Backup finished", "Every file is safe.")):
        session.ask("control-center", "note", app, summary, text)
    session.open("notifications")
    session.until("all of them under the bell", notes=3, page="notifications")
    session.screenshot("icon-notifications.png")
    session.click("notificationsClear")
    session.until("none", notes=0)
    session.screenshot("icon-notifications-none.png")


def states(session):
    # An update waits for a restart; an empty battery for Saver.
    session.ask("control-center", "update", "restart")
    session.open()
    session.screenshot("update.png")
    session.click("controlNoticeAction")
    session.until("the session page for the update", page="session")
    session.screenshot("update-session.png")
    session.ask("control-center", "update", "")
    session.ask("control-center", "battery", "true", 9, "false")
    session.open()
    session.screenshot("battery-low.png")
    session.click("controlNoticeAction")
    session.until("Saver", profile=0)

    # A computer without a battery, and with nothing playing.
    session.ask("control-center", "battery", "false", 0, "true")
    session.ask("control-center", "sing", "false")
    session.open()
    session.screenshot("desktop-quiet.png")
    session.click("footPower", x=0.3)
    session.until("its power mode", page="power")
    session.screenshot("desktop-power.png")


def icons(session):
    # Every status icon opens its own small panel, under itself, and never the Control Center.
    session.open()
    centre = session.look()
    seen = {}
    for name, page in (("audio", "sound"), ("wifi", "network"), ("bluetooth", "bluetooth"), ("battery", "power")):
        session.open(name)
        seen[name] = session.until(f"{name} with its own page", page=page, name=name)
        session.screenshot(f"icon-{name}.png")
        assert seen[name]["width"] < centre["width"], (name, seen[name], centre)
    # The keyboard's first stop on the battery's panel is the power profile.
    session.press("-k", "Tab", "-s", "150", "-k", "Right")
    session.until("Performance", profile=2)
    session.open("audio")
    squares(session, "soundLevel", round(session.look()["volume"] / 5))
    session.press("-k", "Escape")
    session.until("Escape to close it", open=False)


def daylight(session):
    session.open()
    session.click("tile-dark")
    session.until("light", dark=False)
    time.sleep(0.6)
    session.screenshot("light.png")
    for name in ("audio", "battery"):
        session.open(name)
        session.screenshot(f"light-{name}.png")
    session.ask("control-center", "set", "shellFontSize", "18")
    session.open()
    session.screenshot("large-text.png")


def keys(session):
    # The bar that answers the volume and brightness keys.
    session.ask("popouts", "close")
    session.until("no panel", open=False)
    for name, volume, muted, kind in (("key-volume", 0.45, "false", "volume"), ("key-muted", 0.45, "true", "volume"), ("key-brightness", 1.0, "false", "brightness")):
        session.ask("control-center", "level", volume, muted)
        session.ask("control-center", "press", kind)
        session.until("the bar", key=True, kind=kind)
        time.sleep(0.5)
        session.ask("control-center", "press", kind)
        session.screenshot(f"{name}.png")
    session.wait(lambda: not session.look()["key"], "the bar to go by itself", timeout=10)


def fraction(session):
    """On a screen that draws at 150 %: the shell stays up while a song and a battery share a full menubar (a picture
    that loads again while its window learns the scale crashed it), and the squares are still whole pixels."""
    session.open()
    squares(session, "levelVolume", round(session.look()["volume"] / 5), 1.5)
    session.screenshot("scaled.png")
    session.click("levelMore")
    session.until("the sound", page="sound")
    squares(session, "soundLevel", round(session.look()["volume"] / 5), 1.5)


def island(session):
    """The clock owns the hover, not its neighbours. The layer never resizes."""
    def over(name):
        item = session.place(name)
        session.travel(item["x"] + item["width"] / 2, item["y"] + item["height"] / 2)

    def tap(button=0x110):
        session.pointer.button(True, button)
        session.pointer.button(False, button)

    def away():
        session.travel(60, 350)

    def shown(name, **more):
        state = session.until(name, open=True, shown=name, settled=True, **more)
        assert state["surface"] == rest["surface"], state
        return state

    session.until("island by default", island=True, open=False, playing=True)
    # A shipped background gives the shoulders and hairline a visible edge.
    session.ask("control-center", "set", "wallDir", json.dumps(str(session.shell / "assets/alpine")))
    session.ask("control-center", "set", "wall", '"aurora.jpg"')
    session.ask("control-center", "set", "barStyle", '"hug"')
    session.until("the full bar", island=False)
    session.screenshot("before.png")
    session.ask("control-center", "workspace", 1)
    session.ask("control-center", "resetStyle")
    session.until("reset to Island", island=True, open=False, playing=True)
    time.sleep(0.5)
    rest = session.until("the clock to settle", settled=True)
    clock = session.place("islandClock")
    assert abs(clock["x"] + clock["width"] / 2 - session.pointer.width / 2) <= 1, clock
    assert not session.answer("item", "islandAwake")
    assert not session.answer("item", "islandMusic"), "a song that plays leaves the clock alone"
    session.screenshot("clock.png")
    over("islandClock")
    away()
    time.sleep(0.32)
    assert not session.look()["open"], "a passing pointer must not open the clock"
    session.answer("frames", "true")
    over("islandClock")
    shown("media", pinned=False)
    session.screenshot("player.png")
    opening = session.answer("frames", "false")
    assert opening and all(frame[1:] == rest["surface"] for frame in opening), opening
    progress = [frame[0] for frame in opening]
    assert progress == sorted(progress) and max(progress) > 0.95, progress
    print(f"island: {sum(0 < value < 1 for value in progress)} intermediate frames, one fixed layer size")
    tap()
    away()
    time.sleep(0.45)
    shown("media", pinned=True)
    # Two sources are playing. Picking one must not stop either, and
    # volume, play and seek must all follow the selection.
    cover = session.place("mediaCover")
    seek = session.place("mediaSeek")
    volume = session.place("mediaVolume")
    play = session.place("mediaPlay")
    assert cover["x"] + cover["width"] < seek["x"] and cover["width"] >= 160, (cover, seek)
    assert abs(volume["y"] + volume["height"] / 2 - play["y"] - play["height"] / 2) <= 1, (volume, play)
    session.ask("control-center", "browser", "true")
    shown("media", source="Spotify", sourcesOpen=False)
    session.click("mediaSource")
    shown("media", sourcesOpen=True)
    session.screenshot("player-sources.png")
    session.click("mediaOther-org.mpris.MediaPlayer2.chromium.instance42")
    shown("media", sourcesOpen=False, source="Google Chrome", playing=True, playerVolume=0.6)
    session.click("mediaVolume", x=0.3)
    shown("media", playerVolume=lambda v: v is not None and 0.25 < v < 0.35)
    session.click("mediaMute")
    shown("media", playerVolume=0)
    session.click("mediaSource")
    session.click("mediaOther-org.mpris.MediaPlayer2.spotify")
    shown("media", sourcesOpen=False, source="Spotify", playing=True, playerVolume=1)
    session.click("mediaMute")
    shown("media", playerVolume=0)
    session.click("mediaMute")
    shown("media", playerVolume=1)
    session.click("mediaSource")
    session.click("mediaOther-org.mpris.MediaPlayer2.chromium.instance42")
    shown("media", source="Google Chrome", playing=True, playerVolume=0)
    session.click("mediaMute")
    shown("media", playerVolume=lambda v: v is not None and 0.25 < v < 0.35)
    session.click("mediaPlay")
    shown("media", source="Google Chrome", playing=False)
    session.ask("control-center", "browser", "false")
    shown("media", source="Spotify", playing=True, sourcesOpen=False)
    session.click("mediaSeek", 0.75)
    session.until("seek", position=lambda value: value and value > 150)
    session.click("mediaPlay")
    shown("media", playing=False)
    session.click("islandCalendar")
    shown("calendar")
    session.click("islandMusic")
    shown("media", playing=False)
    session.click("islandClock")
    session.until("second tap closes", open=False, settled=True)
    time.sleep(0.4)
    assert not session.look()["open"], "a resting pointer reopened a dismissed clock"
    away()
    over("islandClock")
    shown("calendar", pinned=False)
    session.screenshot("calendar.png")
    session.click("islandCalendar")
    shown("calendar", pinned=True)
    away()
    time.sleep(0.4)
    session.screenshot("schedule.png")
    session.click("islandClock")
    session.until("closed again", open=False, settled=True)
    away()
    over("islandClock")
    shown("calendar", pinned=False)
    away()
    session.until("hover ended", open=False, settled=True)
    over("islandClock")
    tap()
    shown("calendar", pinned=True)
    session.click("islandAwake")
    session.until("inhibitor confirmed", awakeEffective=True)
    session.click("islandFocus")
    session.until("focus enabled", dnd=True)
    session.ask("control-center", "update", "available")
    session.place("islandUpdate")
    session.click("islandControl")
    shown("control", page="main")
    away()
    session.screenshot("controls.png")
    for dark in (False, True):
        session.click("tile-dark")
        shown("control", page="main", dark=dark)
    session.press("-k", "Escape")
    session.until("clock with active indicators", open=False, settled=True)
    away()
    assert session.place("islandClock")["x"] == clock["x"]
    session.screenshot("active.png")
    over("islandAwake")
    time.sleep(0.36)
    assert not session.look()["open"], "hovering the cup opened a panel"
    tap()
    session.until("allow sleep", awakeEffective=False)
    away()
    session.ask("control-center", "workspace", 2)
    flash = session.until("workspace feedback", flashing=True, open=False)
    assert flash["depth"] == rest["depth"], flash
    session.screenshot("workspace.png")
    session.until("date restored", flashing=False)
    session.ask("control-center", "set", "reducedMotion", "true")
    over("islandClock")
    tap(0x112)
    session.until("middle click resumes", playing=True, open=False)
    session.answer("frames", "true")
    tap()
    shown("media", pinned=True)
    session.click("islandRecord")
    session.until("closed before capture", open=False, settled=True)
    reduced = session.answer("frames", "false")
    assert reduced and all(frame[0] in (0, 1) for frame in reduced), reduced
    session.wait(lambda: session.done.exists() and "screen-record region" in session.done.read_text(), "a region recording")
    session.ask("control-center", "set", "barStyle", '"hug"')
    session.until("return to the standard bar", island=False)
    session.open()


def at_rest(session):
    """The closed island with a picture behind it. Gives how tall it is."""
    session.ask("control-center", "set", "wallDir", json.dumps(str(session.shell / "assets/alpine")))
    session.ask("control-center", "set", "wall", '"aurora.jpg"')
    session.ask("control-center", "set", "notifDuration", "3")
    session.until("the island at rest", island=True, open=False, playing=True, settled=True)
    time.sleep(1)
    return session.look()["depth"]


def everyday(session):
    """Drive the Island with keys and simulate its background signals."""
    at_rest(session)
    session.away()
    session.ask("island", "keyboard")
    session.until("keyboard entry", pinned=True, shown="media", settled=True)
    session.press("-M", "ctrl", "-k", "Tab", "-m", "ctrl")
    session.until("keyboard page change", pinned=True, shown="calendar", settled=True)
    session.press("-k", "Escape")
    session.until("close keyboard page", open=False, settled=True)

    def exercise(what):
        session.ask("control-center", "exercise", what)

    # Drive the actual manual backup owner while Settings stays closed.
    status = session.base / "backup.json"
    session.script("systemd-run", "import sys\nassert 'cybexos-backup' in sys.argv and 'now' in sys.argv\n")
    session.script("cybexos-backup", f"import sys\nassert sys.argv[1:] == ['status', '--json']\nprint(open({str(status)!r}).read())\n")

    def backup(result):
        temporary = status.with_suffix(".tmp")
        temporary.write_text(json.dumps({"configured": True, "running": result == "running",
                                         "progress": {"percent": 0.62}, "lastResult": result}))
        temporary.replace(status)
        if result == "running":
            exercise("start")
        label = {"running": "62%", "ok": "Done", "failed": "Failed"}[result]
        session.wait(lambda: label in session.place("islandJobs")["note"], f"backup shows {label}")

    session.ask("control-center", "set", "islandHoverMs", "0")
    exercise("agenda")
    backup("running")
    session.until("the clock with a countdown", settled=True)
    assert session.place("islandJobs")["note"] == "62%"
    assert "Sam" in session.place("islandUpcoming")["note"]
    session.over("islandUpcoming")
    time.sleep(0.5)
    assert not session.look()["open"]
    session.away()
    session.screenshot("countdown.png")
    session.ask("control-center", "set", "islandHoverMs", "215")
    session.over("islandUpcoming")
    session.until("peek at event", shown="activity", pinned=False, settled=True)
    session.over("activityItem0")
    session.still()
    session.screenshot("activities.png")
    session.click("activityItem2")
    session.away()
    if session.look()["pinned"]:
        session.press("-k", "Escape")
    session.until("closed after event dismissal", open=False, settled=True)
    assert not session.answer("item", "islandUpcoming")
    backup("failed")
    backup("running")
    backup("ok")
    session.wait(lambda: not session.answer("item", "islandJobs"), "success to go away")
    exercise("share")
    session.until("capture indicators", settled=True)
    session.tap("islandListening")
    session.until("one click mutes", micOff=True)
    session.tap("islandListening")
    session.until("one click unmutes", micOff=False)
    session.away()
    session.ask("control-center", "question", "Signal", "Sam", "A private message")
    session.until("a masked message", toasts=1, settled=True)
    for mark in ("islandCamera", "islandListening", "islandSharing"):
        session.place(mark)
    assert not session.answer("item", "notifAction-reply")
    session.screenshot("sharing.png")
    exercise("stop")
    session.place("notifAction-reply")
    session.ask("island", "keyboard")
    session.place("islandCardKeys")
    session.until("choose a card action", settled=True)
    session.screenshot("keyboard.png")
    # Keep one virtual keyboard attached for the key and text. Sway can
    # deactivate an on-demand window when wtype disconnects.
    session.press("-k", "r", "-s", "350", "Yes")
    session.until("reply by keyboard", typing=True)
    assert session.place("replyField")["text"] == "Yes"
    exercise("share")
    session.until("hide an open draft", typing=False)
    assert not session.answer("item", "replyField")
    exercise("stop")
    session.ask("island", "keyboard")
    session.place("islandCardKeys")
    session.press("-k", "r", "-s", "350", " indeed", "-k", "Return")
    session.until("reply sent", typing=False, replied="Yes indeed", toasts=0, settled=True)
    session.ask("control-center", "question", "Signal", "Sam", "Another message")
    session.until("next card", toasts=1, settled=True)
    session.ask("island", "keyboard")
    session.place("islandCardKeys")
    session.press("-k", "d")
    session.until("dismiss by keyboard", toasts=0, settled=True)
    session.place("islandUndo")


def weather(session):
    """A winter morning. Drive the real weather page with a local Open-Meteo reply."""
    session.script("curl", "import time\ntime.sleep(300)\n")
    at_rest(session)

    def expect(name, value):
        session.wait(lambda: session.place(name)["text"] == value, f"{name} to read {value}")

    # First use. The cloud opens a focused city search without leaving the Island.
    assert session.place("islandWeather")["note"] == ""
    session.tap("islandWeather")
    session.until("city prompt", open=True, shown="weather", pinned=True, settled=True)
    session.away()
    session.still()
    session.screenshot("weather-setup.png")
    assert session.place("weatherSearch")["focus"]
    session.press("A")
    expect("weatherSearch", "A")
    session.over("islandCalendar")
    assert session.look()["name"] == "weather", "a passing pointer dismissed the first city search"
    session.press("-k", "Escape")
    session.until("cancel setup", open=False, settled=True, settings=False)
    assert session.answer("weatherLocation") == []
    session.tap("islandWeather")
    session.until("restart setup", open=True, shown="weather", settled=True)
    expect("weatherSearch", "")
    session.press("Erica")
    expect("weatherSearch", "Erica")
    session.place("weatherMatch1")
    session.press("-k", "Down")
    session.still()
    session.screenshot("weather-results.png")
    assert session.answer("weatherLocation") == []
    session.press("-k", "Return")
    expect("weatherCity", "Erica")
    assert session.answer("weatherLocation") == ["Erica", 52.7, 6.9]
    expect("weatherReading", "—")
    session.until("loading the forecast in place", open=True, shown="weather", settings=False)

    dates = ["2026-12-31"] + [f"2027-01-0{d}" for d in range(1, 7)]
    hourly = {
        "time": [f"{date}T{h:02d}:00" for date in dates for h in range(24)],
        "temperature_2m": [6] * 7 + [6, 6, 6, 5, 5, 5, 5, 6] + [4] * 9 + [3, 2, 1, 2, 4, 4, 3, 2] * 3 + [-2] * 120,
        "weather_code": [51] * 12 + [3, 3, 0] + [3] * 9 + [61] * 24 + [45] * 120,
        "is_day": [int(9 <= h < 17) for _ in dates for h in range(24)],
        "precipitation_probability": [90] * 8 + [86, 73, 59, 40, 18, 12, 6] + [5] * 9 + [86] * 24 + [20] * 120,
        "wind_speed_10m": [13] * 168, "wind_direction_10m": [225] * 168,
        "relative_humidity_2m": [78] * 168, "apparent_temperature": [3] * 168,
    }
    report = {
        "current": {"time": dates[0] + "T07:30", "temperature_2m": 6, "apparent_temperature": 2,
                    "relative_humidity_2m": 95, "wind_speed_10m": 19, "wind_direction_10m": 225,
                    "weather_code": 51, "is_day": 0},
        "hourly": hourly,
        "daily": {"time": dates, "temperature_2m_min": [3, 2, 0, 0, -2, -3, -4],
                  "temperature_2m_max": [7, 4, 4, 5, 1, 2, 3], "weather_code": [51, 61, 61, 3, 45, 3, 61],
                  "precipitation_probability_max": [90, 86, 69, 20, 5, 37, 45],
                  "sunrise": [d + "T08:44" for d in dates], "sunset": [d + "T16:26" for d in dates]},
    }
    session.ask("control-center", "weatherReport", json.dumps(report))
    expect("weatherReading", "6°")
    expect("weatherCity", "Erica")
    session.ask("popouts", "close")
    session.until("close after setup", open=False, settled=True)
    session.away()

    def beside_clock():
        clock = session.place("islandClock")
        weather = session.place("islandWeather")
        shelf = session.place("islandShelf")
        assert clock["x"] + clock["width"] <= weather["x"] + 0.5, (clock, weather)
        assert abs(clock["y"] - weather["y"]) <= 0.5, (clock, weather)
        if shelf["y"] < weather["y"] + weather["height"] - 0.5:
            assert weather["x"] + weather["width"] <= shelf["x"] + 0.5, (weather, shelf)
        assert weather["note"] == "6°", weather
        return weather["noteShown"]

    session.over("islandClock")
    session.until("preview the player", open=True, shown="media", pinned=False, settled=True)
    assert beside_clock() == 1
    session.screenshot("weather-player.png")

    # The opening delay only applies to the folded Island. A header hover
    # requests its page immediately, even if the page still needs to load.
    session.ask("control-center", "set", "islandHoverMs", "800")
    for button, page in (("Calendar", "calendar"), ("Weather", "weather"), ("Music", "media")):
        session.over("island" + button)
        assert session.look()["name"] == page, f"header did not request {page} on entry"
        session.until("preview " + page, open=True, shown=page, pinned=False, settled=True)
        session.screenshot("hover-" + page + ".png")
    session.ask("control-center", "set", "islandHoverMs", "215")
    session.away()
    session.until("close the player", open=False, settled=True)
    session.ask("control-center", "sing", "false")
    session.over("islandClock")
    session.until("preview the calendar", open=True, shown="calendar", pinned=False, settled=True)
    assert beside_clock() == 1
    session.screenshot("weather-calendar.png")
    session.ask("control-center", "record", "true")
    session.until("recording timer", settled=True)
    beside_clock()
    session.screenshot("weather-recording.png")
    session.ask("control-center", "record", "false")
    session.click("islandWeather")
    session.until("forecast pinned from a hover", open=True, shown="weather", pinned=True, settled=True)
    assert beside_clock() == 1
    home = session.place("weatherReading")
    session.travel(home["x"], home["y"])
    session.still()
    session.screenshot("weather.png")

    expect("weatherReading", "6°")
    expect("weatherLow4", "−2°")
    expect("weatherStat2", "08:44")
    expect("weatherPlotValue0", "90%")
    session.over("weatherHour5")
    expect("weatherReading", "5°")
    expect("weatherStat0", "13")
    session.click("weatherHour5")
    session.travel(home["x"], home["y"])
    expect("weatherReading", "5°")
    session.press("-k", "End")
    expect("weatherReading", "6°")
    expect("weatherStat0", "13")
    session.press("-k", "Escape")
    expect("weatherStat0", "19")
    session.click("weatherTemp")
    expect("weatherPlotValue5", "5°")
    session.click("weatherDay4")
    expect("weatherReading", "−2°")
    expect("weatherPlotValue4", "−2°")
    session.screenshot("weather-monday.png")
    session.click("weatherDay0")
    expect("weatherReading", "6°")
    expect("weatherStat0", "19")
    session.click("weatherRain")
    expect("weatherPlotValue0", "90%")
    session.click("weatherPlace")
    session.place("weatherSearch")
    session.press("-k", "Escape")
    expect("weatherCity", "Erica")
    session.ask("control-center", "set", "themeMode", '"light"')
    session.until("light weather", dark=False)
    session.click("weatherPlace")
    session.place("weatherSearch")
    session.press("Assen")
    expect("weatherSearch", "Assen")
    session.over("islandCalendar")
    assert session.look()["name"] == "weather", "a passing pointer dismissed a city search"
    session.place("weatherMatch0")
    session.screenshot("weather-search.png")
    session.press("-k", "Down", "-k", "Return")
    expect("weatherCity", "Assen")
    # The next fetch hasn't returned, so Erica's reading must be gone.
    expect("weatherReading", "—")


def beside(session):
    """What stays beside the clock is the person's choice, one item at a time."""
    # Were this computer online, the forecast would still come from here.
    session.script("curl", "import time\ntime.sleep(300)\n")
    at_rest(session)
    middle = session.pointer.width / 2
    ask = lambda *args: session.ask("control-center", *args)  # noqa: E731
    gone = lambda name: session.wait(lambda: not session.answer("item", name), f"{name} to be gone", timeout=10)  # noqa: E731

    def row(*names):
        """These are in the closed island, in this order, none on another and the clock in the middle."""
        time.sleep(0.3)
        session.until("the island to rest", settled=True, open=False)
        places = [session.place(name) for name in names]
        for (left, one), (right, other) in zip(zip(names, places), list(zip(names, places))[1:]):
            assert one["x"] + one["width"] <= other["x"] + 0.5, (left, one, right, other)
        clock = places[names.index("islandClock")]
        assert abs(clock["x"] + clock["width"] / 2 - middle) <= 1, clock

    # Without a place the cloud leads to setup. There is no invented reading.
    row("islandClock", "islandWeather")
    assert session.place("islandWeather")["note"] == ""
    for name in ("islandBattery", "islandVolume", "islandNetwork", "islandBluetooth"):
        assert not session.answer("item", name), name
    session.screenshot("beside-clock.png")

    # Playback decides what the whole clock opens, even without the cover.
    gone("islandMusic")
    session.over("islandDate")
    session.until("date without cover", open=True, shown="media", pinned=False, settled=True)
    session.screenshot("playing-date.png")
    session.click("islandCalendar")
    session.until("calendar still available", shown="calendar", pinned=True, playing=True, settled=True)
    session.over("islandWeather")
    session.until("city prompt from pinned calendar", shown="weather", pinned=True, settled=True)
    session.place("weatherSearch")
    session.click("islandWeather")
    session.until("click after hover keeps weather open", open=True, shown="weather", pinned=True, settled=True)
    session.over("islandCalendar")
    session.until("back to pinned calendar", shown="calendar", pinned=True, settled=True)
    session.away()
    session.ask("popouts", "close")
    session.until("calendar closed", open=False, settled=True)

    # The cover beside the clock previews the player on its own.
    ask("choose", "media", "needed")
    row("islandMusic", "islandClock", "islandWeather")
    session.over("islandMusic")
    session.until("hover on music", open=True, shown="media", pinned=False, settled=True)
    session.place("mediaPlay")
    session.away()
    session.until("leave music preview", open=False, settled=True)

    # A click-only setup still opens the player on a deliberate click.
    ask("set", "islandHoverMs", "0")
    session.over("islandMusic")
    time.sleep(0.45)
    assert not session.look()["open"], "click-only music opened on hover"
    session.tap("islandMusic")
    session.away()
    session.until("click keeps music open", open=True, shown="media", pinned=True, settled=True)
    session.over("islandCalendar")
    time.sleep(0.35)
    assert session.look()["name"] == "media", "click-only switched pages on hover"
    session.away()
    session.ask("popouts", "close")
    session.until("player closed", open=False, settled=True)
    session.tap("islandDate")
    session.until("date with cover", open=True, shown="media", pinned=True, settled=True)
    session.away()
    session.ask("popouts", "close")
    session.until("closed after date click", open=False, settled=True)
    ask("choose", "media", "open")
    ask("set", "islandHoverMs", "215")
    gone("islandMusic")

    ask("forecast", 12, 2)
    row("islandClock", "islandWeather")
    assert session.place("islandWeather")["note"] == "12°"
    session.screenshot("beside-weather.png")

    # Always: with its own value, whether or not there is anything to tell.
    for item in ("batt", "vol", "wifi", "bt"):
        ask("choose", item, "always")
    row("islandClock", "islandWeather", "islandVolume", "islandNetwork", "islandBluetooth", "islandBattery")
    assert session.place("islandBattery")["note"] == "78%"
    # What passes by doesn't push those away.
    ask("choose", "notifications", "always")
    row("islandBell", "islandClock", "islandWeather", "islandVolume", "islandNetwork", "islandBluetooth", "islandBattery")
    session.screenshot("beside-everything.png")

    # The order is the person's too: before the clock is left of it.
    ask("put", "weather", "clock")
    row("islandBell", "islandWeather", "islandClock", "islandVolume", "islandBattery")
    ask("put", "weather", "vol")
    row("islandClock", "islandWeather", "islandVolume")

    # A click goes to what it is about.
    session.tap("islandWeather")
    session.until("the weather's page", open=True, shown="weather")
    session.ask("popouts", "close")
    session.until("closed again", open=False, settled=True)
    session.tap("islandBattery")
    session.until("the battery's page", open=True, page="power")
    session.ask("popouts", "close")
    session.until("closed once more", open=False, settled=True)
    session.away()

    # When needed: it comes and goes by itself.
    for item in ("batt", "vol", "wifi", "bt", "notifications"):
        ask("choose", item, "needed")
    for name in ("islandBattery", "islandVolume", "islandNetwork", "islandBell"):
        gone(name)
    ask("level", 0.46, "true")
    session.place("islandVolume")
    ask("level", 0.46, "false")
    gone("islandVolume")
    ask("battery", "true", 12, "false")
    assert session.place("islandBattery")["note"] == "12%"
    # When open: not even then.
    ask("choose", "batt", "open")
    gone("islandBattery")
    ask("battery", "true", 78, "false")
    ask("choose", "bt", "open")
    gone("islandBluetooth")

    # The date and the time apart, and neither: something to point at stays.
    session.place("islandDate")
    ask("choose", "date", "open")
    gone("islandDate")
    session.place("islandTime")
    row("islandClock", "islandWeather")
    session.screenshot("beside-time.png")
    ask("choose", "clock", "open")
    gone("islandTime")
    session.place("islandMark")
    row("islandClock", "islandWeather")
    session.screenshot("beside-mark.png")
    ask("noWeather")
    assert session.place("islandWeather")["note"] == ""
    ask("choose", "weather", "open")
    gone("islandWeather")
    session.tap("islandClock")
    session.until("the mark opens the player", open=True, shown="media", settled=True)
    session.place("islandWeather")
    session.place("islandTime")
    session.screenshot("beside-mark-open.png")
    session.ask("popouts", "close")
    session.until("closed at last", open=False, settled=True)
    session.away()

    # A recording shows whatever was chosen.
    ask("record", "true")
    row("islandClock", "islandRecord")
    ask("record", "false")


def takeovers(session):
    depth = at_rest(session)
    assert not session.answer("item", "islandTrack"), "already playing at login"
    session.ask("control-center", "workspace", 2)
    session.ask("control-center", "workspace", 4)
    session.until("all the places", flashing=True)
    session.screenshot("journey.png")
    assert [session.place(f"islandPlace{i}")["text"] for i in range(5)] == list("12345")
    session.until("the marker to land", settled=True)
    for name, slot in (("islandDeparted", 1), ("islandArrived", 3)):
        mark = session.place(name)
        number = session.place(f"islandPlace{slot}")
        assert abs(mark["x"] + mark["width"] / 2 - number["x"] - number["width"] / 2) < 1
    session.until("rest", flashing=False)
    session.ask("control-center", "song", "Tidal Lines", "June Vale")
    session.place("islandTrack")
    session.until("track in the clock's line", settled=True, depth=depth)
    assert session.place("islandTitle")["text"] == "Tidal Lines"
    assert session.place("islandArtist")["text"] == "June Vale"
    assert not session.answer("item", "islandClock")
    session.screenshot("track.png")
    session.ask("control-center", "song", "Skip this one", "Someone")
    session.ask("control-center", "song", "Northern Lights", "Aster Lane")
    session.wait(lambda: session.place("islandTitle")["text"] == "Northern Lights", "the latest track")
    assert session.place("islandArtist")["text"] == "Aster Lane"
    session.wait(lambda: not session.answer("item", "islandTrack"), "the clock to come back", timeout=5)
    session.ask("control-center", "sing", "false")
    session.until("player disconnected", playing=False)
    session.ask("control-center", "sing", "true")
    session.until("player back", playing=True)
    time.sleep(0.2)
    assert not session.answer("item", "islandTrack"), "reconnected player"
    session.ask("control-center", "song", "New Morning", "Nordlys")
    session.place("islandTrack")
    session.until("new track", settled=True)
    session.tap("islandTrack")
    session.until("the song opens the player", open=True, shown="media", pinned=True, settled=True)
    session.away()
    session.ask("control-center", "set", "islandTracks", "false")
    session.ask("popouts", "close")
    session.until("back to the clock", open=False, settled=True)
    session.ask("control-center", "song", "Quiet", "Nordlys")
    time.sleep(0.2)
    assert not session.answer("item", "islandTrack"), "disabled track notice"

    phrase = "Let’s meet by the lake at sunset."
    session.ask("control-center", "dictate", "listening", phrase, "false")
    session.place("islandMeter")
    session.until("meter only", depth=depth, settled=True, typing=False, voice=bool)
    assert not session.answer("item", "islandClock")
    assert not session.answer("item", "islandWords"), "Live text is off"
    session.place("islandVoiceTarget")
    session.ask("control-center", "dictate", "listening", phrase, "true")
    session.until("live words", depth=lambda h: h > depth, settled=True)
    assert session.place("islandWords")["text"] == phrase
    session.wait(lambda: session.place("islandElapsed")["text"] != "0:00", "dictation clock")
    session.screenshot("voice.png")
    session.ask("popouts", "open", "media")
    session.until("orb takes over with a page open", open=True, voice="", settled=True)
    assert not session.answer("item", "islandMeter")
    session.ask("popouts", "close")
    session.until("voice back in the island", open=False, voice=bool, settled=True)
    assert session.place("islandWords")["text"] == phrase
    session.ask("control-center", "workspace", 3)
    session.until("voice still has the line", flashing=True, typing=False)
    assert not session.answer("item", "islandJourney")
    session.tap("islandMeter")
    session.until("tap ends recording", phase="finishing")
    session.away()
    session.ask("control-center", "dictate", "done", "", "true")
    assert session.place("islandVoiceStatus")["text"] == "Dictation complete"
    session.ask("control-center", "dictate", "held", "", "true")
    assert session.place("islandWords")["text"] == "Open history"
    session.ask("control-center", "dictate", "", "", "false")
    session.until("clock restored", settled=True, depth=depth, flashing=False)
    session.place("islandClock")

    # An instant resize must not unload a card while measuring it. A message
    # arriving behind a meter waits, then survives another interruption.
    session.ask("control-center", "set", "reducedMotion", "true")
    session.ask("control-center", "press", "brightness")
    session.ask("control-center", "note", "Signal", "Sam", "Lunch at 12:30?")
    session.until("queued behind brightness", depth=depth, key=True, toasts=1, settled=True)
    assert not session.answer("item", "islandNotice")
    session.place("islandNotice")
    card = session.until("message comes through", key=False, toasts=1, depth=lambda h: h > depth, settled=True)
    session.ask("control-center", "workspace", 4)
    session.until("switch during a message", depth=depth, flashing=True, toasts=1, settled=True)
    assert session.answer("item", "islandJourney") and not session.answer("item", "islandNotice")
    session.until("message comes back", flashing=False, toasts=1, depth=card["depth"], settled=True)
    session.place("islandNotice")
    session.until("message finished", depth=depth, toasts=0, settled=True)


def moments(session):
    """What happens now, in the island: a message, everything that is on, and files on the shelf."""
    rest = at_rest(session)

    def closed(what):
        session.until(what, open=False, settled=True, depth=rest)

    session.ask("control-center", "update", "available")
    session.place("islandUpdate")
    session.until("update icon", settled=True)
    icon_width = session.place("islandUpdate")["width"]
    session.ask("control-center", "update", "ready")
    session.until("staged update", settled=True)
    icon = session.place("islandUpdate")
    assert not icon["note"] and icon["width"] == icon_width
    session.screenshot("ready.png")

    session.ask("control-center", "note", "Signal", "Sam", "Still on for lunch at 12:30?")
    session.place("islandNotice")
    message = session.until("room for the message", settled=True, depth=lambda depth: depth > 2 * rest)
    tray = session.place("islandTray")
    assert tray["height"] == message["depth"] == message["hitHeight"]
    assert tray["width"] == message["hitWidth"]
    assert not session.answer("item", "islandClock") and not session.answer("item", "islandUpdate")
    session.screenshot("notice.png")
    # A key press borrows the whole island. The message waits and comes back.
    session.ask("control-center", "press", "volume")
    session.place("islandLevel")
    session.until("the level alone", key=True, settled=True, depth=rest, toasts=1)
    assert not session.answer("item", "islandNotice") and not session.answer("item", "islandUpdate")
    session.screenshot("notice-level.png")
    session.until("message restored", key=False, settled=True, depth=message["depth"], toasts=1)
    session.place("islandNotice")
    session.place("islandFlyer")
    closed("the message folds away")
    assert session.place("islandUpdate")["width"] == icon_width
    session.ask("control-center", "update", "")
    session.wait(lambda: not session.answer("item", "islandUpdate"), "the update to leave the activity list")
    assert session.place("islandBell")["width"] > 0, "it waits under the bell"
    session.ask("control-center", "battery", "true", "12", "false")
    session.place("islandBattery")
    time.sleep(0.5)
    session.screenshot("busy.png")

    # A page in use is never pushed away.
    session.tap("islandBell")
    session.until("the list", open=True, shown="notifications", settled=True)
    session.ask("control-center", "note", "Mail", "Second", "With a page open.")
    session.until("it joins the list", toasts=0, notes=2, open=True)
    session.ask("popouts", "close")
    session.away()
    closed("the list closes")

    session.ask("popouts", "open", "activity")
    session.until("everything that is on", open=True, shown="activity", settled=True)
    session.tap("activityItem0")
    session.until("the song's own page", open=True, shown="media", settled=True)
    session.ask("popouts", "close")
    session.away()
    closed("the player closes")

    shots = Path(session.env["HOME"]) / "Pictures/Screenshots"
    session.ask("control-center", "set", "islandShots", "true")
    for number in (1, 2):
        shutil.copyfile(session.shell / "assets/alpine/aurora.jpg", shots / f"screenshot-{number}.jpg")
        time.sleep(0.1)
    session.place("islandShelf")
    session.tap("islandShelf")
    session.until("the shelf", open=True, shown="shelf", settled=True)
    session.place("shelfFile1")
    first = session.over("shelfFile0")
    session.place("shelfRemove0")
    time.sleep(0.6)
    session.screenshot("shelf.png")
    # The page goes away while a file is on its way out of it: the island must
    # not wait for the end of that drag, or no click beside it closes anything.
    session.pointer.button(True)
    session.travel(first["x"] + 40, 500)
    session.until("a file on its way", carrying=True)
    session.ask("popouts", "close")
    session.until("the page to be gone", open=False, settled=True, carrying=False)
    session.pointer.button(False)
    session.away()
    session.tap("islandShelf")
    session.until("the shelf again", open=True, shown="shelf", settled=True)
    session.over("shelfFile0")
    session.tap("shelfRemove0")
    session.wait(lambda: not session.answer("item", "shelfFile1"), "one of them to leave")
    assert session.answer("item", "shelfFile0") and len(list(shots.iterdir())) == 2, "the file itself stays"
    (shots / "screenshot-1.jpg").unlink()
    (shots / "screenshot-2.jpg").unlink()
    session.wait(lambda: not session.answer("item", "shelfFile0"), "a file that is gone to leave the shelf")
    session.tap("islandClock")
    closed("the shelf closes")


def shelf(session):
    """Drop files at the shelf's boundary, then use the real controls and helper."""
    at_rest(session)
    home = Path(session.env["HOME"])
    downloads = home / "Downloads"
    first, second = home / "Aurora.jpg", home / "Meeting notes.txt"
    shutil.copyfile(session.shell / "assets/alpine/aurora.jpg", first)
    second.write_text("Notes")

    def drop(*paths):
        # qs ipc treats a bare [...] argument as a list of arguments.
        batch = json.dumps({"urls": [path.as_uri() for path in paths]})
        assert session.answer("drop", batch) == len(paths)

    def target(text):
        session.wait(lambda: session.answer("item", "shelfTarget").get("text") == text, text)
        session.until("the shelf settles", open=True, shown="shelf", settled=True)

    drop(first, second)
    session.tap("islandShelf")
    target("2 selected")
    assert not session.answer("item", "shelfAction-smaller")
    session.tap("shelfAction-zip")
    target("Saved Archive.zip in Downloads")
    with zipfile.ZipFile(downloads / "Archive.zip") as bundle:
        assert bundle.namelist() == [first.name, second.name]
        assert bundle.read(second.name) == second.read_bytes()

    session.tap("shelfSelect1")
    target(first.name)
    session.wait(lambda: "×" in session.answer("item", "shelfFacts1").get("text", ""), "file dimensions")
    session.place("shelfDetail")
    session.place("shelfAction-strip")
    assert not session.answer("item", "shelfAction-jpg")
    session.over("shelfFile1")
    time.sleep(0.5)
    session.screenshot("actions.png")
    session.tap("shelfAction-webp")
    target("Saved Aurora.webp in Downloads")
    assert (downloads / "Aurora.webp").read_bytes().startswith(b"RIFF")
    session.place("shelfPreview0")
    session.place("shelfFile3")
    session.over("shelfFile0")
    time.sleep(0.5)
    session.screenshot("saved.png")
    session.tap("shelfClear")
    session.wait(lambda: not session.answer("item", "shelfFile0"), "empty shelf")
    assert first.is_file() and (downloads / "Aurora.webp").is_file()
    broken = home / "broken.jpg"
    broken.write_text("not a picture")
    drop(broken)
    target(broken.name)
    session.tap("shelfAction-png")
    session.place("shelfProblem")
    assert not (downloads / "broken.png").exists()

    # Hold the encoder at the point where it has a partial file. The job
    # outlives the panel, and Cancel must remove that file and stop the encoder.
    session.script("ffmpeg", """import sys, time
from pathlib import Path
Path(sys.argv[-1]).write_bytes(b"unfinished")
time.sleep(30)
""")
    video = home / "Recording.mp4"
    video.touch()
    drop(video)
    target(video.name)
    session.tap("shelfAction-mp3")
    session.wait(lambda: list(downloads.glob(".shelf-*/result.mp3")), "audio encoding to start")
    session.ask("popouts", "close")
    session.away()
    session.until("the shelf closes", open=False, settled=True)
    session.tap("islandShelf")
    session.until("the shelf reopens", open=True, shown="shelf", settled=True)
    session.tap("shelfCancel")
    target(video.name)
    assert not list(downloads.glob(".shelf-*")) and not (downloads / "Recording.mp3").exists()
    assert not session.answer("item", "shelfProblem")


def lines(session):
    """The volume, brightness and device changes fill the closed island."""
    rest = at_rest(session)
    clock = session.place("islandClock")["width"]
    session.ask("control-center", "battery", "true", "12", "false")
    session.place("islandBattery")

    def over_with():
        session.until("the time again", key=False, open=False, settled=True, depth=rest)
        session.wait(lambda: not session.answer("item", "islandLevel") and not session.answer("item", "islandNews"), "the line to be empty")

    session.ask("control-center", "level", "0.6", "false")
    session.ask("control-center", "press", "volume")
    session.place("islandLevel")
    # Nothing gets taller. The clock makes room for the rail and percentage.
    level = session.until("the volume alone", key=True, depth=rest, settled=True)
    assert level["hitWidth"] == session.place("islandClock")["width"] > clock
    assert not session.answer("item", "islandBattery")
    assert session.place("levelReading")["text"] == "60%"
    assert session.place("islandRail")["width"] > session.place("islandRail")["height"] * 10
    assert not session.answer("item", "osdBlocks")
    session.screenshot("level.png")
    # The wheel over it goes on with the level, and changes no workspace.
    session.over("islandClock")
    session.ask("control-center", "press", "volume")
    session.pointer.scroll(-1)
    session.until("one step of the wheel", sound=lambda level: abs(level - 0.55) < 0.01, flashing=False)
    session.away()
    session.ask("control-center", "level", "0.6", "true")
    session.ask("control-center", "press", "volume")
    session.until("muted", key=True, settled=True)
    session.screenshot("level-muted.png")
    over_with()
    session.until("its own width", settled=True)
    assert session.place("islandClock")["width"] == clock
    session.place("islandBattery")

    # Over an open page the clock keeps its width, and the page its place.
    session.ask("popouts", "open", "calendar")
    page = session.until("a page", open=True, shown="calendar", settled=True)
    session.ask("control-center", "press", "brightness")
    session.place("islandLevel")
    assert session.until("the brightness above it", key=True, open=True, settled=True)["depth"] == page["depth"]
    session.screenshot("level-page.png")
    session.ask("popouts", "close")
    over_with()

    # Headphones that were there from the start are no news; another output is.
    time.sleep(max(0, 9 - (time.monotonic() - session.began)))
    assert not session.answer("item", "islandNews")
    session.ask("control-center", "output", "Studio Display")
    session.wait(lambda: session.place("islandNewsText")["text"] == "Studio Display", "where the sound goes")
    session.until("it in its place", settled=True, depth=rest)
    assert not session.answer("item", "islandBattery")
    session.screenshot("news-output.png")
    over_with()
    session.ask("control-center", "battery", "true", "64", "true")
    session.wait(lambda: session.place("islandNewsText")["text"] == "Charging", "the charger")
    session.until("it in its place", settled=True, depth=rest)
    session.screenshot("news-charger.png")
    # A click goes to what it is about.
    session.tap("islandClock")
    session.until("the battery's page", open=True, name="battery", settled=True)
    session.ask("popouts", "close")
    session.away()
    over_with()

    # The same without the devices. A level goes first, and the news after it.
    assert "headphones" in session.ask("island", "play", "nothing")
    session.ask("island", "play", "headphones")
    session.wait(lambda: session.place("islandNewsText")["text"] == "WH-1000XM6", "the headphones")
    session.until("them in their place", settled=True, depth=rest)
    session.screenshot("news-headphones.png")
    session.ask("island", "play", "volume")
    session.place("islandLevel")
    session.wait(lambda: not session.answer("item", "islandNews"), "the level to go first")
    session.wait(lambda: session.answer("item", "islandNews"), "the news again", timeout=5)
    over_with()


def details(session):
    at_rest(session)
    for name in ("wifi", "bluetooth", "audio", "battery", "control"):
        session.open(name)
        session.away()
        time.sleep(0.6)
        session.screenshot(f"{name}.png")
    for button, page in (("displayMore", "display"), ("controlReadings", "activity"), ("footSession", "session")):
        session.click(button)
        session.until(page, page=page, settled=True)
        session.away()
        time.sleep(0.4)
        session.screenshot(f"{page}.png")
        if page == "session":
            session.click("session-logout")
            session.place("sessionCancel")
            session.click("sessionCancel")
            assert not session.answer("item", "sessionQuestion")
        session.click("pageBack")
        session.until("back to controls", page="main", settled=True)


def screen_samples(session):
    state = session.home / ".local/state/cybexos/shell"
    reminders = state / "reminders"
    reminders.mkdir(parents=True, exist_ok=True)
    now = int(time.time())
    for name, message, minutes in (("oven", "Check the oven", 15), ("bread", "Leave for the bakery", 33),
                                   ("call", "Prepare for Sam’s call", 128), ("table", "Set the table", 513)):
        (reminders / f"{name}.json").write_text(json.dumps({
            "id": name, "minutes": minutes + 15, "message": message,
            "created": now - 900, "due": now + minutes * 60,
        }))
    notes = []
    for name, title, body, age in (
        ("party", "New Year’s Eve", "Dinner at home · 19:00\n\nShopping list\n– Oliebollen and powdered sugar\n– Sparkling apple juice\n– Fresh bread and olives\n\nMeet Mila by the bridge at eight.", 480),
        ("walk", "Walk around the lake", "Start at the old boathouse.", 86400),
        ("ideas", "Island ideas", "Use the width we already have.", 172800),
        ("music", "Studio playlist", "Slow Harbour – Nordlys", 259200),
    ):
        notes.append({"id": name, "title": title, "body": body, "createdAt": (now - age) * 1000, "updatedAt": (now - age) * 1000})
    (state / "notes.json").write_text(json.dumps({"v": 2, "notes": notes}))


def screens(session):
    """The Island keeps the list and the item being worked on in view together."""
    at_rest(session)
    session.open("notes")
    session.place("noteCard3")
    session.tap("notePin")
    session.away()
    time.sleep(0.5)
    session.screenshot("notes.png")
    session.tap("noteSearch")
    session.wait(lambda: session.answer("item", "noteSearch")["focus"], "search field focus")
    session.press("boathouse")
    session.wait(lambda: not session.answer("item", "noteCard1"), "one matching note")
    session.tap("editPreview")
    session.press("-k", "Escape")
    session.place("notePin")
    session.open("reminders")
    session.away()
    time.sleep(0.5)
    session.screenshot("reminders.png")
    oven = session.home / ".local/state/cybexos/shell/reminders/oven.json"
    due = json.loads(oven.read_text())["due"]
    session.tap("reminderLater")
    session.wait(lambda: json.loads(oven.read_text())["due"] // 60 == due // 60 + 5, "five more minutes")
    session.tap("reminderDone")
    session.wait(lambda: not oven.exists(), "completing the reminder")

    session.open("control")
    session.ask("control-center", "question", "Calendar", "Pick up oliebollen", "Bakery on Main Street")
    session.ask("control-center", "note", "Backup", "Backup complete", "All files are safe.")
    session.ask("control-center", "question", "Messages", "Mila de Vries", "Shall we meet by the bridge at eight?")
    session.open("notifications")
    session.place("inboxRow2")
    session.away()
    time.sleep(0.5)
    session.screenshot("notifications.png")
    session.tap("replyField")
    session.press("A draft")
    session.wait(lambda: session.place("replyField")["text"] == "A draft", "a private draft")
    session.tap("inboxRow1")
    session.wait(lambda: not session.answer("item", "replyField"), "a sender without replies")
    session.tap("inboxRow0")
    assert session.place("replyField")["text"] == "A draft", "returning to the same message restores its draft"
    session.tap("inboxRow2")
    session.wait(lambda: session.place("replyField")["text"] == "", "a different sender gets no draft")
    session.tap("inboxRow0")
    assert session.place("replyField")["text"] == "A draft", "separate drafts by message"
    session.until("opening keeps the count", missed=3)
    session.tap("inboxMark")
    session.until("reading updates the bell", missed=2)
    box = session.place("inboxFilter")
    session.pointer.move(round(box["x"] + box["width"] * 0.75), round(box["y"] + box["height"] / 2))
    session.pointer.button(True)
    session.pointer.button(False)
    session.wait(lambda: not session.answer("item", "inboxRow2"), "only two unread notifications")
    session.tap("inboxRow1")
    session.tap("inboxDismiss")
    session.until("dismiss one", missed=1)
    session.tap("inboxUndo")
    session.until("undo restores the unread message", missed=2)
    session.tap("inboxReadAll")
    session.until("all read", missed=0)
    session.tap("notificationsClear")
    session.until("all notifications dismissed", notes=0)


def cards(session):
    """What one does with a card: go through them, put one away, answer, snooze, and work on a screenshot."""
    rest = at_rest(session)
    kept = session.home / ".local/state/cybexos/shell/reminders"
    shots = Path(session.env["HOME"]) / "Pictures/Screenshots"

    def closed(what):
        session.until(what, open=False, settled=True, depth=rest)

    def swipe(dx, dy):
        item = session.over("islandNotice")
        # Start far enough inside the card to keep the full swipe on screen.
        x, y = item["x"] + item["width"] * 0.6, item["y"] + max(50, -dy)
        session.travel(x, y)
        session.pointer.button(True)
        for step in range(1, 9):
            session.pointer.move(x + dx * step / 8, y + dy * step / 8)
        session.pointer.button(False)

    def said():
        return session.place("islandCount")["text"]

    # Three wait. The wheel goes through them, and what it went past is seen.
    for app, summary in (("Mail", "Invoice 2041"), ("Calendar", "Stand-up"), ("Signal", "Sam")):
        session.ask("control-center", "note", app, summary, "Nothing else to do.")
    session.place("islandNotice")
    session.over("islandNotice")
    session.until("three of them", toasts=3, settled=True)
    assert said() == "+2 more", said()
    session.pointer.scroll(-1)
    session.wait(lambda: said() == "2 of 3", "the next one")
    time.sleep(0.6)
    session.screenshot("pile.png")
    session.pointer.scroll(1)
    session.wait(lambda: said() == "1 of 3", "back again")
    time.sleep(0.6)
    session.pointer.scroll(-1)
    session.wait(lambda: said() == "2 of 3", "on to the next")
    # Hold the pointer past the two seconds each sender gets. The next
    # sender must wait for us to leave, then gets its full eight seconds.
    time.sleep(2.1)
    assert said() == "2 of 3", "the stack advanced under the pointer"
    assert session.look()["toasts"] == 3
    session.away()
    session.until("all of them put away", toasts=0)
    closed("the pile folds away")

    # Towards the edge puts it away unread; aside is gone.
    notes = session.look()
    session.ask("control-center", "note", "Signal", "Robin", "Later is fine.")
    session.until("the message", toasts=1, settled=True)
    swipe(0, -60)
    session.until("put away unread", toasts=0, notes=notes["notes"] + 1, missed=notes["missed"] + 1)
    session.away()
    closed("the room closes")
    session.ask("control-center", "note", "Signal", "Robin", "Never mind.")
    session.until("the message", toasts=1, settled=True)
    swipe(300, 0)
    session.until("gone", toasts=0, notes=notes["notes"] + 1)
    session.away()
    closed("the room closes again")

    # An answer, in the island.
    session.ask("island", "play", "question")
    session.until("one that takes an answer", toasts=1, settled=True)
    session.place("notifAction-reply")
    swipe(300, 0)
    session.until("gone too", toasts=0)
    session.away()
    closed("the room closes once more")
    session.ask("control-center", "question", "Signal", "Sam", "Still on for lunch at 12:30?")
    session.until("the question", toasts=1, settled=True)
    session.tap("notifAction-reply")
    session.until("the keyboard", typing=True, settled=True)
    session.wait(lambda: session.place("replyField")["focus"], "the field to have it")
    session.ask("control-center", "press", "volume")
    session.until("the reply keeps the keyboard", key=True, typing=True, cardBusy=True, settled=True)
    assert not session.answer("item", "islandLevel")
    assert session.place("replyField")["focus"]
    session.press("Yes, see you there")
    session.screenshot("reply.png")
    session.until("the level outside the island is gone", key=False)
    session.press("-k", "Escape")
    session.until("no answer after all", typing=False, cardBusy=False, replied="")
    session.tap("notifAction-reply")
    session.until("the keyboard again", typing=True, settled=True)
    session.wait(lambda: session.place("replyField")["focus"], "the field to have it again")
    session.press("Yes, see")
    session.ask("control-center", "press", "volume")
    session.until("volume during a draft", key=True, typing=True, cardBusy=True)
    assert session.place("replyField")["text"] == "Yes, see"
    session.press(" you there")
    session.press("-k", "Return")
    session.until("the answer sent", replied="Yes, see you there", typing=False, toasts=0)
    session.away()
    closed("it is done with")

    # A reminder: a ring in its last hour, then a card until it is answered.
    kept.mkdir(parents=True, exist_ok=True)
    now = int(time.time())

    def record():
        return json.loads((kept / "garage.json").read_text()) if (kept / "garage.json").exists() else None

    def write(**fields):
        (kept / "garage.json").write_text(json.dumps({"id": "garage", "minutes": 60, "message": "Call the garage", "created": now, **fields}))
        session.ask("reminders", "refresh")

    write(due=now + 5 * 3600)
    time.sleep(0.5)
    assert not session.answer("item", "islandReminder"), "far off it only waits"
    write(due=now + 24 * 60)
    session.place("islandReminder")
    session.until("its ring", settled=True)
    time.sleep(0.3)
    session.screenshot("reminder-ring.png")
    subprocess.run([session.base / "bin/quickshell-reminder", "fire", "garage"], env=session.env, check=True, timeout=10)
    session.place("islandNotice")
    session.until("the reminder", toasts=1, settled=True)
    assert not session.answer("item", "islandClock")
    session.screenshot("reminder.png")
    swipe(300, 0)
    session.away()
    time.sleep(4)
    session.until("it stays", toasts=1, settled=True, depth=lambda depth: depth > 2 * rest)
    session.tap("notifAction-reminder-later")
    session.until("ten more minutes", toasts=0)
    session.wait(lambda: record() and "fired" not in record() and record()["minutes"] == 10, "the helper to know")
    subprocess.run([session.base / "bin/quickshell-reminder", "fire", "garage"], env=session.env, check=True, timeout=10)
    session.until("the reminder again", toasts=1, settled=True)
    session.tap("notifAction-reminder-done")
    session.until("done", toasts=0)
    session.wait(lambda: record() is None, "the reminder to be gone")
    session.away()
    closed("nothing left")

    # A screenshot that was just made.
    def shoot(name):
        shutil.copyfile(session.shell / "assets/alpine/aurora.jpg", shots / name)
        session.place("islandShotCard")
        session.until("room for the picture", settled=True, depth=lambda depth: depth > 2 * rest)
        assert not session.answer("item", "islandClock")
        return shots / name

    shot = shoot("screenshot-1.jpg")
    assert not session.answer("item", "islandShelf"), "not on the shelf while its card is there"
    time.sleep(0.4)
    session.screenshot("shot.png")
    session.tap("shotText")
    session.ran(f"screen-ocr --file {shot}")
    session.wait(lambda: session.place("shotAnswer")["text"] == "Text copied", "its text")
    session.tap("shotDelete")
    session.wait(lambda: not shot.exists(), "the file to be gone")
    session.away()
    closed("the card closes")
    shot = shoot("screenshot-2.jpg")
    session.tap("shotEdit")
    session.ran(f"omasnap --file {shot}")
    session.away()
    closed("the card closes again")
    assert session.place("islandShelf"), "it lies on the shelf"


def install_widget(session):
    """Start the shell with a personal widget enabled, as on a reboot."""
    for key in ("CYBEXOS_PLUGIN_ROOT", "CYBEXOS_USER_CONFIG_ROOT"):
        session.env.pop(key, None)
    package = session.home / ".local/share/cybexos/plugins/personal.qualification"
    package.mkdir(parents=True)
    (package / "manifest.json").write_text(json.dumps({
        "id": package.name, "name": "Qualification", "version": "1.0.0", "apiVersion": 1, "entrypoint": "Widget.qml",
    }))
    (package / "Widget.qml").write_text("""import QtQuick
Text {
    id: root
    objectName: "testPersonalWidget"
    required property var pluginApi
    property int clicks: 0
    text: pluginApi.settings.label + " " + clicks
    Component.onCompleted: console.log("ISLAND_WIDGET_START:" + pluginApi.version + ":" + pluginApi.settings.label)
    MouseArea { anchors.fill: parent; onClicked: root.clicks++ }
}
""")
    session.preferences.with_name("plugins.json").write_text(json.dumps({"v": 1, "plugins": {package.name: {
        "enabled": True, "section": "right", "order": 2, "width": 120, "settings": {"label": "persistent-widget"},
    }}}))


def widgets(session):
    """The same widget starts at login and survives page eviction and style changes."""
    marker = "ISLAND_WIDGET_START:1:persistent-widget"
    session.until("island by default", island=True, open=False)
    session.wait(lambda: marker in session.log(), "the personal widget to start at login", timeout=10)
    assert not session.answer("item", "testPersonalWidget")
    session.open()
    assert session.place("testPersonalWidget")["text"] == "persistent-widget 0"
    session.click("testPersonalWidget")
    session.wait(lambda: session.place("testPersonalWidget")["text"] == "persistent-widget 1", "the widget to count the click")
    session.click("linkNetworkPage")
    session.until("a page deeper", page="network")
    session.open("calendar")
    session.open("control")
    assert session.place("testPersonalWidget")["text"] == "persistent-widget 1"
    session.ask("popouts", "close")
    session.until("the clock to settle", open=False, settled=True)
    session.ask("control-center", "set", "barStyle", '"hug"')
    session.until("the full bar", island=False)
    assert session.place("testPersonalWidget")["text"] == "persistent-widget 1"
    session.ask("control-center", "resetStyle")
    session.until("reset to Island", island=True, open=False)
    session.open()
    assert session.place("testPersonalWidget")["text"] == "persistent-widget 1"
    assert session.log().count(marker) == 1


def desktop(session):
    """Hyprland's side of the workspaces: the file it keeps for the shell, and the two commands that change it here."""
    ids = range(1, 16)
    kept = session.runtime / "cybexos/workspaces.json"
    kept.parent.mkdir(mode=0o700, exist_ok=True)
    kept.write_text(json.dumps({
        "v": 1, "mode": "shared", "capabilities": {"scrolling": True},
        "monitors": [{"name": "HEADLESS-1", "activeWorkspace": 2, "workspaces": [*ids]}],
        "workspaces": [{"id": number, "monitor": "HEADLESS-1", "layout": "scrolling" if number == 12 else "dwindle"} for number in ids],
        "minimized": [{"address": f"a{number}", "workspace": number, "monitor": "HEADLESS-1", "order": number} for number in (2, 12, 15)]}))
    session.script("hyprctl", f"""import json, pathlib, re, sys
kept = pathlib.Path({str(kept)!r})
state = json.loads(kept.read_text())
if sys.argv[1:2] == ["eval"]:
    open({str(session.done)!r}, "a").write(sys.argv[2] + "\\n")
    if there := re.search(r"focus_id\\((\\d+)\\)", sys.argv[2]):
        state["monitors"][0]["activeWorkspace"] = int(there[1])
    if way := re.search(r'set_layout\\((\\d+), "(\\w+)"\\)', sys.argv[2]):
        state["workspaces"][int(way[1]) - 1]["layout"] = way[2]
    kept.write_text(json.dumps(state))
print("ok")
""")


def spaces(session):
    """The open island: the workspaces in its header, and what has its only place in its Control Center."""
    log = session.base / "app.log"
    session.start([sys.executable, str(ROOT / "tests/fixtures/tray-app.py"), str(log), "signal", "Signal"], "tray-app.log",
                  {"DBUS_SESSION_BUS_ADDRESS": session.bus()})
    said = lambda: log.read_text().splitlines() if log.exists() else []  # noqa: E731
    session.wait(lambda: "registered" in said(), "the app to be in the tray", timeout=10)
    at_rest(session)
    session.ask("control-center", "set", "clock24", "true")
    assert not session.answer("item", "islandSpaces"), "the closed island keeps to the time"
    wide = session.pointer.width > 900

    def header(*more):
        """Everything in the header, from left to right: none on top of another, all of it on the island."""
        names = ["islandSpaces", "islandMusic", "islandCalendar", *more, "islandShelf", "islandBell", "islandAwake", "islandFocus",
                 "islandRecord", "islandControl"]
        if wide:
            names.insert(names.index("islandShelf"), "islandClock")
        row = [session.place(name) for name in names]
        for (left, one), (right, other) in zip(zip(names, row), list(zip(names, row))[1:]):
            assert one["x"] + one["width"] <= other["x"] + 0.5, (left, one, right, other)
        state = session.look()
        middle, half = session.pointer.width / 2, state["hitWidth"] / 2
        assert middle - half < row[0]["x"] and row[-1]["x"] + row[-1]["width"] < middle + half, (state, row)
        clock = session.place("islandClock")
        assert abs(clock["x"] + clock["width"] / 2 - middle) <= 1, clock
        return state

    # A hover shows them, whichever page comes up, and a click there goes.
    session.over("islandClock")
    session.until("the player", open=True, shown="media", pinned=False, settled=True)
    width = header()["hitWidth"]
    for number in (1, 2, 3, 12, 15):
        session.place(f"place-{number}")
    assert not session.answer("item", "place-4"), "five of them"
    session.click("place-12")
    session.ran('require("workspaces").focus_id(12)')
    assert session.look()["pinned"] is False, "going there keeps nothing open"
    session.away()
    session.until("it closes behind the pointer", open=False, settled=True)

    # An update has its place already: nothing moves, and the shelf and the bell are right of the time.
    session.ask("control-center", "update", "available")
    session.open()
    session.until("the Control Center", settled=True)
    assert header("islandUpdate")["hitWidth"] == width
    session.away()
    session.screenshot("center.png")
    for tile in ("dark", "night", "game", "shortcuts", "screenshot", "ocr", "colour"):
        session.place(f"tile-{tile}")
    for tile in ("focus", "awake", "record"):
        assert not session.answer("item", f"tile-{tile}"), f"{tile} is in the header"

    # How the windows are arranged: three ways side by side, of which it scrolled.
    for x, way in ((0.84, "floating"), (0.5, "scrolling"), (0.16, "dwindle")):
        session.click("windowLayout", x=x)
        session.ran(f'require("workspaces").set_layout(12, "{way}")')

    # The app in the tray, and the menu it has.
    session.click("tray-signal")
    session.wait(lambda: "Activate" in said(), "a click to reach the app", timeout=5)
    session.click("tray-signal", button=0x111)
    session.until("its menu", shown="traymenu", settled=True)
    session.place("trayMenu")
    for index, page in ((3, "notes"), (4, "reminders"), (5, "weather")):
        session.open()
        session.click(f"tool{index}")
        session.until(page, open=True, shown=page, settled=True)
        header("islandUpdate")
        # It stepped aside for that page, and is back in the middle the next time.
        session.open()
        row = session.place("controlGroups")
        assert abs(row["x"] + row["width"] / 2 - session.pointer.width / 2) <= 1, (page, row)
        layout = session.place("windowLayout")
        tile = session.place("tile-dark")
        if wide:
            assert layout["x"] + layout["width"] < tile["x"], (layout, tile)
        else:
            assert abs(layout["x"] + layout["width"] / 2 - session.pointer.width / 2) <= 1, layout
            assert layout["y"] + layout["height"] < tile["y"], (layout, tile)
    log.with_suffix(".quit").touch()
    session.open()
    session.wait(lambda: not session.answer("item", "controlTray"), "the line to go with the last app", timeout=10)

    # A recording's time pushes the rest aside, not over each other.
    session.ask("control-center", "record", "true")
    session.until("room for the time it takes", settled=True)
    header("islandUpdate")
    session.screenshot("recording.png")
    session.ask("control-center", "record", "false")


def narrow(session):
    """The same on a screen too narrow for the header in one row."""
    spaces(session)


def authentication(session):
    def step(name):
        session.ask("test-request", "step", name)

    def state():
        return json.loads(session.ask("test-request", "state"))

    def focused():
        return json.loads(session.ask("polkit", "status"))["responseFocused"]

    session.ask("control-center", "set", "wallDir", json.dumps(str(session.shell / "assets/alpine")))
    session.ask("control-center", "set", "wall", '"aurora.jpg"')
    # Keep a keyboard on the seat between wtype calls so Sway does not
    # withdraw focus as soon as the virtual keyboard disconnects.
    session.start(["wtype", "-s", "600000"], "seat-keyboard.log")
    session.until("the clock", island=True, settled=True)
    step("start")
    session.until("the request to take the clock's place", authenticating=True)
    session.wait(lambda: 0 < state()["top"] < 35, "the prompt at the top")
    assert state()["cue"] == "fingerprint" and not focused()
    session.screenshot("fingerprint.png")
    prompt_height = state()["height"]
    step("retry")
    assert state()["retry"] and not focused()
    session.screenshot("retry.png")
    step("key")
    assert state()["cue"] == "securityKey" and not state()["retry"] and not focused()
    session.screenshot("key.png")
    step("password")
    session.wait(focused, "password focus")
    session.press("wrong", "-k", "Return")
    session.wait(lambda: state()["failed"] and focused(), "another try after a wrong password")
    session.screenshot("wrong.png")
    session.press("-k", "Escape")
    assert state()["cancelled"] and not state()["visible"] and not focused()

    step("start")
    step("password")
    session.wait(focused, "a fresh password request")
    session.screenshot("password.png")
    session.press("example", "-k", "Return")
    confirmation = state()
    assert confirmation["visible"] and not confirmation["prompt"] and not focused(), confirmation
    session.screenshot("approved.png")
    session.until("the clock after success", authenticating=False)
    assert not state()["visible"]

    # A new request interrupts the confirmation, even when the previous
    # conversation disappeared immediately. No timeout may dismiss it.
    session.ask("control-center", "set", "position", '"bottom"')
    step("start")
    step("success")
    assert state()["visible"] and not state()["active"]
    step("start")
    session.wait(lambda: state()["top"] > state()["screen"] / 2, "the prompt at the bottom")
    session.screenshot("bottom.png")
    # This message normally disappears after four seconds. Its time
    # shouldn't start until the authentication prompt leaves.
    session.ask("control-center", "set", "notifDuration", "4")
    session.ask("island", "play", "message")
    session.until("a waiting message", toasts=1)
    time.sleep(4.5)
    bottom = state()
    assert bottom["prompt"] and abs(bottom["height"] - prompt_height) < 2, bottom
    assert session.look()["toasts"] == 1
    step("cancel")
    assert not state()["visible"]
    session.until("the message coming back", authenticating=False, toasts=1, settled=True, depth=lambda n: n > 60)
    session.until("the message timing out", toasts=0)

    session.ask("control-center", "set", "barStyle", '"hug"')
    session.until("the full bar", island=False)
    step("start")
    session.wait(lambda: state()["prompt"] and state()["height"] > 0, "the normal dialog")
    centered = state()
    assert abs(centered["top"] * 2 + centered["height"] - centered["screen"]) < 3, centered
    step("success")
    assert not state()["visible"]


# The morning of the calendar part: always the same one, whenever it runs.
CALENDAR_NOW = "new Date(2026, 11, 31, 8, 29)"
CALENDAR_EVENTS = """
        const at = (day, hour, minute) => new Date(2026, 11, day, hour || 0, minute || 0).getTime();
        const sources = { family: ["Family", "#ffd75e"], own: ["Personal", "#92e1e0"], work: ["Work", "#c3a6ff"],
            birthdays: ["Birthdays", "#ffb26b"], en: ["Holidays in the Netherlands", "#16a765"], nl: ["Feestdagen in Nederland", "#16a765"] };
        calendars = Object.keys(sources).map(uid => CalendarHelpers.normalizeCalendar({ uid: uid, name: sources[uid][0], color: sources[uid][1],
            readonly: !["family", "own", "work"].includes(uid), isDefault: uid === "own",
            holidayLanguage: uid.length === 2 ? uid : "", holidayRegion: uid.length === 2 ? "dutch" : "" }));
        const all = [];
        const add = (uid, summary, start, end, more) => all.push(CalendarHelpers.normalizeEvent(Object.assign({ id: summary + start, uid: summary,
            calendarUid: uid, calendar: sources[uid][0], color: sources[uid][1], summary: summary, startMs: start, endMs: end }, more)));
        const whole = (uid, summary, day, days) => add(uid, summary, at(day), at(day + (days || 1)), { allDay: true, readonly: uid.length === 2 });
        const timed = (uid, summary, day, from, to, location, more) => add(uid, summary, at(day, ...from), at(day, ...to), Object.assign({ location: location }, more));
        whole("family", "School holiday", 19, 16);
        whole("family", "Weekend in Ghent", 12, 2);
        for (let day = 1; day <= 41; day++)
            timed("own", "Vitamins", day, [8, 0], [8, 5], "", { recurrenceRule: "FREQ=DAILY" });
        for (const [english, dutch, day] of [["Sinterklaas", "Sinterklaasavond", 5], ["Christmas Eve", "Kerstavond", 24], ["Christmas Day", "Eerste kerstdag", 25],
                ["Second Day of Christmas", "Tweede kerstdag", 26], ["New Year’s Eve", "Oudejaarsavond", 31], ["New Year’s Day", "Nieuwjaarsdag", 32]]) {
            whole("en", english, day);
            whole("nl", dutch, day);
        }
        whole("birthdays", "Noor’s birthday", 10);
        for (const day of [2, 9, 16])
            timed("family", "Swimming lesson", day, [16, 0], [16, 45], "Pool");
        timed("work", "Design review", 3, [14, 0], [15, 0], "Room 2");
        timed("work", "Quarter planning", 8, [10, 0], [12, 0], "Room 1");
        timed("own", "Dentist", 15, [9, 20], [9, 50], "Station Road 12");
        timed("work", "Team lunch", 17, [12, 30], [13, 30], "Canteen");
        timed("own", "Run with Sam", 29, [9, 30], [10, 30], "City park");
        timed("family", "Pick up oliebollen", 31, [10, 0], [10, 30], "Bakery on Main Street");
        timed("own", "Call with Sam", 31, [11, 30], [12, 0], "", { conference: "https://meet.google.com/abc-defg-hij" });
        timed("family", "Dinner with friends", 31, [19, 0], [25, 0], "Home");
        timed("own", "New Year’s dive", 32, [12, 0], [13, 0], "Scheveningen beach");
        timed("family", "Brunch", 33, [11, 0], [13, 0], "Grandma’s");
        timed("work", "Week planning", 36, [9, 0], [9, 30], "Room 1");
        events = all;
        rangeStartMs = requestStartMs;
        rangeEndMs = requestEndMs;
        loading = false;
        ready = true;"""


def fixed_calendar(session):
    """The calendar on New Year's Eve with made-up events, without Evolution Data Server."""
    calendar = session.shell / "Common/Calendar.qml"
    session.patch(calendar, ("        fetchProc.running = true;", CALENDAR_EVENTS))
    sheet = session.shell / "Popovers/DaySheetPopover.qml"
    text, count = re.subn(r"SystemClock \{\n        id: clock\n[^}]*\}", f"QtObject {{ id: clock; property date date: {CALENDAR_NOW} }}", sheet.read_text())
    assert count == 1
    sheet.write_text(text)
    for path in (calendar, sheet):
        path.write_text(path.read_text().replace("new Date()", CALENDAR_NOW).replace("WallClock.resync(clock);", ""))


def calendar(session):
    """New Year's Eve: the month and the schedule of the day, and how they move together."""
    at_rest(session)

    def show():
        session.ask("popouts", "open", "calendar")
        session.until("the calendar", open=True, shown="calendar", settled=True)
        session.away()
        session.still()

    def reads(name, value):
        session.wait(lambda: session.place(name)["text"] == value, f"{name} to read {value}, not {session.place(name)['text']}", timeout=10)

    show()
    session.screenshot("today.png")
    reads("calendarDayName", "Today")
    reads("calendarCountdown", "in 1 h 31 min")
    today = session.place("calendarAgendaList")
    now = session.place("calendarNow")
    assert today["y"] < now["y"] < session.place("calendarCountdown")["y"], now

    # Reading on moves the name above the list, and Today comes back to it.
    for _ in range(12):
        session.wheel("calendarAgendaList", -1)
        time.sleep(0.3)
        if session.place("calendarDayName")["text"] == "Tomorrow":
            break
    reads("calendarDayName", "Tomorrow")
    session.away()
    time.sleep(0.5)
    session.screenshot("tomorrow.png")
    session.click("calendarToday")
    reads("calendarDayName", "Today")
    session.click("calendarNextMonth")
    reads("calendarDayName", "Tomorrow")
    session.away()
    session.still()
    session.screenshot("january.png")
    session.click("calendarToday")
    reads("calendarDayName", "Today")

    # Something long opens from the day it was read on, and goes back to it.
    session.click("calendarChip")
    session.place("calendarDetailLoader")
    session.press("-k", "Escape")
    reads("calendarDayName", "Today")
    session.click("calendarNewEvent")
    session.place("calendarEditorLoader")
    session.over("islandWeather")
    assert session.look()["name"] == "calendar", "a passing pointer dismissed an event draft"
    session.away()
    session.still()
    session.screenshot("new-event.png")
    session.press("-k", "Escape")
    reads("calendarDayName", "Today")

    session.ask("control-center", "set", "themeMode", '"light"')
    session.until("the light theme", dark=False)
    session.away()
    time.sleep(1)
    session.screenshot("light.png")
    session.ask("control-center", "set", "themeMode", '"dark"')
    session.click("calendarJoin")
    session.until("closed for the call", open=False)
    session.ran("launch https://meet.google.com/abc-defg-hij")


# Each in a session of its own, so they run side by side (main).
PARTS = {part.__name__: part for part in (front, pages, tiles, ending, notes, states, icons, daylight, keys, fraction, island, everyday, beside, weather, calendar, moments, shelf, lines, details, screens, cards, widgets, spaces, narrow, takeovers, authentication)}


def _worker_limit():
    for key in ("FAST_TEST_CPUS", "CYBEXOS_TESTS_RUN_JOBS"):
        value = os.environ.get(key, "").strip()
        if value.isdigit() and int(value) > 0:
            return max(1, min(6, int(value)))
    return max(1, min(6, os.cpu_count() or 4))


def main(parts=PARTS, session_type=ControlCenter, script=__file__, about=__doc__):
    name = Path(script).stem
    parser = argparse.ArgumentParser(description=about.split("\n")[0])
    parser.add_argument("--screenshots", type=Path, help="save each state here")
    parser.add_argument("--size", default="1440x900", help="the screen's size (default %(default)s)")
    parser.add_argument("--scale", default="1", help="how much larger the screen draws everything (default %(default)s; 1.5 for the part about that)")
    parser.add_argument("--part", choices=parts, help="only this part (default: all of them, side by side)")
    options = parser.parse_args()
    for executable in ("qs", "wtype", *(("grim",) if options.screenshots else ())):
        if not shutil.which(executable):
            raise SystemExit(f"{executable} is required; use nix develop")
    if options.part is None:
        import shell_fonts
        # Read once for all of them: working out where it is takes as long as a part.
        env = {**os.environ, **({"CYBEXOS_TEST_FONTS_ETC": str(shell_fonts.installed_fonts_etc())} if options.screenshots else {})}
        run_part = lambda part: subprocess.run([sys.executable, "-B", script, *sys.argv[1:], "--part", part], env=env, check=False).returncode
        workers = _worker_limit()
        # At most six at a time (a compositor draws in shared memory, and fast-test's
        # container has 64 MB of it) and never more than the available CPUs.
        with ThreadPoolExecutor(workers) as several:
            codes = list(several.map(run_part, parts))
            failed = [part for part, code in zip(parts, codes) if code != 0]
        if failed and len(failed) < len(parts):
            still_failed = []
            for part in failed:
                print(f"{name}: retrying failed part alone: {part}", flush=True)
                if run_part(part) != 0:
                    still_failed.append(part)
            failed = still_failed
        raise SystemExit(f"{name}: failed: {', '.join(failed)}" if failed else 0)
    if options.part == "fraction":
        options.scale = "1.5"
    if options.part == "narrow":
        options.size = "620x1000"
    width, height = map(int, options.size.split("x"))
    with tempfile.TemporaryDirectory(prefix="cxo-", dir="/tmp") as temporary:
        cover = Path(temporary) / "cover.svg"
        shutil.copyfile(ROOT / "tests/fixtures/control-center/cover.svg", cover)
        session = session_type(Path(temporary), cover)
        if options.part in ("shelf", "weather", "calendar", "everyday", "screens", "spaces", "narrow", "beside"):
            # The installed wrapper provides Qt's WebP decoder.
            session.env["QT_PLUGIN_PATH"] = os.environ.get("CYBEXOS_QT_PLUGIN_PATH", "")
        if options.part == "weather":
            # Run the real city search and parser without using the network.
            session.patch(session.shell / "Common/Location/LocationSearch.qml", ("new XMLHttpRequest()", """({
                open: () => {}, abort: () => {}, readyState: 4, status: 200,
                responseText: JSON.stringify({ results: root.query === "Erica" ? [
                    { name: "Erica", latitude: 52.7, longitude: 6.9, admin1: "Drenthe", country: "Netherlands" },
                    { name: "Erica", latitude: -37.98, longitude: 146.37, admin1: "Victoria", country: "Australia" }
                ] : [
                    { name: "Assen", latitude: 52.99, longitude: 6.56, admin1: "Drenthe", country: "Netherlands" },
                    { name: "Assenheim", latitude: 50.3, longitude: 8.8, country: "Germany" }
                ] }),
                send: function() { this.onreadystatechange(); }
            })"""))
        if options.part == "widgets":
            install_widget(session)
        if options.part in ("spaces", "narrow"):
            desktop(session)
        if options.part == "takeovers":
            session.script("voxtype", "")
            # Simulated speech at the PipeWire boundary. The actual level
            # calibration, silence timer and both displays still run.
            session.patch(session.shell / "Common/DictationFeedback.qml",
                          ("microphone.enabled ? microphone.peak : 0",
                           "0.29 + 0.13 * Math.sin(Date.now() / 55) + 0.09 * Math.sin(Date.now() / 14)"))
        if options.part in ("moments", "cards"):
            (Path(session.env["HOME"]) / "Pictures/Screenshots").mkdir(parents=True, exist_ok=True)
        if options.part == "screens":
            screen_samples(session)
        if options.part in ("cards", "screens"):
            # The real helper, with its timers left out and this shell to tell.
            (session.base / "bin/quickshell-reminder").symlink_to(ROOT / "assets/scripts/quickshell-reminder")
            session.script("systemctl", "")
            session.script("systemd-run", "")
            session.script("cybexos-runtime", f"import os, sys\nif sys.argv[1:2] == ['ipc']:\n    os.execvp('qs', ['qs', 'ipc', '-p', {str(session.shell)!r}, 'call', *sys.argv[2:]])\nsys.exit(1)\n")
            session.script("omasnap", f"import sys\nopen({str(session.done)!r}, 'a').write('omasnap ' + ' '.join(sys.argv[1:]) + '\\n')\n")
            session.script("gio", "import os, sys\nif sys.argv[1:3] == ['trash', '--']:\n    os.unlink(sys.argv[3])\n")
        if options.part == "authentication":
            shutil.copyfile(ROOT / "tests/fixtures/control-center/PolkitFixture.qml", session.shell / "PolkitFixture.qml")
            with (session.shell / "qmldir").open("a") as types:
                types.write("\nPolkitFixture PolkitFixture.qml\n")
            session.patch(session.shell / "PolkitWindow.qml",
                          ("    PolkitAgent {", "    PolkitFixture {\n        panel: root"),
                          ('Qt.binding(() => Updates.deployment.changeKind || "")', '"update"'),
                          ('Quickshell.env("USER") || ""', '"john"'))
        if session_type is ControlCenter and options.part not in ("island", "everyday", "beside", "weather", "calendar", "moments", "shelf", "lines", "details", "screens", "cards", "widgets", "spaces", "narrow", "takeovers", "authentication"):
            # These parts drive the full bar's icons and their anchored panels.
            session.preferences.write_text(json.dumps({"v": 37, "barStyle": "hug"}) + "\n")
        if options.part == "everyday":
            session.patch(session.shell / "Common/Calendar.qml", ("        fetchProc.running = true;", "        loading = false;"))
            session.patch(session.shell / "Common/Privacy.qml",
                          ("readonly property bool sharing: video.some", "property bool demo: false\n    readonly property bool sharing: demo || video.some"),
                          ("readonly property bool watching: watchers", "readonly property bool watching: demo || watchers"),
                          ("readonly property bool listening: listeners", "readonly property bool listening: demo || listeners"))
        if options.part == "calendar":
            fixed_calendar(session)
            # What the shell would start, here only written down.
            session.script("cybexos-launch", f"import sys\nopen({str(session.done)!r}, 'a').write('launch ' + sys.argv[-1] + '\\n')\n")
        if options.part == "island":
            # Use local events in place of GNOME Online Accounts in the private home.
            session.patch(session.shell / "Common/Calendar.qml", ("        fetchProc.running = true;", """
        const today = new Date();
        events = [[9, "Stand-up"], [13, "Design review"], [16, "Coffee"]].map(([hour, title]) => {
            const start = new Date(today.getFullYear(), today.getMonth(), today.getDate(), hour).getTime();
            return CalendarHelpers.normalizeEvent({ id: title, summary: title, startMs: start, endMs: start + 1800000 });
        });
        rangeStartMs = requestStartMs;
        rangeEndMs = requestEndMs;
        loading = false;
        ready = true;"""))
        try:
            if options.screenshots:
                import shell_fonts
                options.screenshots.mkdir(parents=True, exist_ok=True)
                session.screenshots = options.screenshots
                session.env.update(shell_fonts.fontconfig(session.base))
                del session.env["QT_QUICK_BACKEND"]
                session.env.update(overlay.opengl())
            (session.base / "sway.conf").write_text(f"output HEADLESS-1 mode {options.size} scale {options.scale}\nseat seat0 fallback true\n")
            sway = session.base / "sway"
            shutil.copyfile(os.environ.get("CYBEXOS_SWAY_BINARY") or shutil.which("sway"), sway)
            sway.chmod(0o700)
            session.start([str(sway), "-c", str(session.base / "sway.conf")], "sway.log")
            sockets = session.wait(lambda: [path for path in session.runtime.glob("wayland-*") if path.is_socket()], "the compositor")
            session.env["WAYLAND_DISPLAY"] = sockets[0].name
            session.pointer = overlay.VirtualPointer(session.env, round(width / float(options.scale)), round(height / float(options.scale)))
            session.start([*overlay.DBUS, "qs", "--no-color", "-p", str(session.shell)], "qs.log")
            session.wait(session.look, "the shell to start", timeout=60)
            session.began = time.monotonic()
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
