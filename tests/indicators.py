#!/usr/bin/env python3
"""The on-screen indicators and the tray's menus in the real shell, under private headless Sways, with a real pointer and keys.

Run through nix develop: tests/indicators.py [--part NAME] [--screenshots DIR]. Outputs, players and the network are the Control
Center test's stand-ins; the apps in the tray are real ones on the session's bus (fixtures/tray-app.py). Hyprland's part, the keys
themselves, is the VM test hyprland-pointer's.
"""
from __future__ import annotations

import json
from pathlib import Path
import subprocess
import sys
import time

import menubar_panels

ROOT = menubar_panels.ROOT
WALK = """
        function find(top: var, name: string): var {
            let found = null;
            const walk = node => {
                if (!node || !node.visible || found)
                    return;
                if (node.objectName === name)
                    found = node;
                for (const kid of node.children || [])
                    walk(kid);
            };
            walk(top);
            return found;
        }
"""
# Where a part of the indicator is on the screen (it is centred on its edge), and what it says.
OSD = """
    IpcHandler {
        target: "osdtest"
""" + WALK + """
        function item(name: string): string {
            const found = find(root.contentItem, name);
            if (!found || !Osd.active || pill.opacity < 1 || root.slide !== 0)
                return "{}";
            const at = found.mapToItem(null, 0, 0);
            return JSON.stringify({ x: (root.screen.width - root.width) / 2 + at.x, y: (root.atTop ? Theme.barTopMargin + Theme.barHeight : root.screen.height - root.height) + at.y,
                width: found.width, height: found.height, pill: pill.width, name: found.name ?? found.title ?? "", number: found.number ?? "",
                detail: found.detail ?? "", off: found.off ?? false, tint: String(found.tint ?? "") });
        }
        function reveal(kind: string): void { Osd.settled = true; Osd.show(kind); }
        function board(devices: string, asked: string): void { Osd[asked] = true; Osd.boardSeen(JSON.parse(devices)); }
        function microphone(muted: bool): void { Audio.sourceMuted = muted; Osd.settled = true; Osd.show("microphone"); }
        function mediaKey(): void { Osd.settled = true; Osd.mediaKey(); }
        function song(title: string, playing: bool): void { Media.player.trackTitle = title; Media.player.isPlaying = playing; }
        function volume(): string { return JSON.stringify({ level: Audio.level, muted: Audio.muted, brightness: SysInfo.brightness, player: Media.volume }); }
        function night(on: bool): void { SysInfo.nightLightEffective = on; }
    }
"""
BAR = """
    IpcHandler {
        target: "bartest"
""" + WALK + """
        function item(name: string): string {
            const found = find(barWindow.contentItem, name);
            if (!found)
                return "{}";
            const at = found.mapToItem(null, 0, 0);
            return JSON.stringify({ x: at.x, y: at.y, width: found.width, height: found.height });
        }
        function module(id: string, on: bool): void { Settings.setModuleEnabled(id, on); }
        function room(): string { return JSON.stringify({ window: barWindow.height, tip: Theme.barTopMargin + Theme.barHeight + 5 + Theme.tooltipHeight }); }
    }
"""


def devices(**state):
    return json.dumps({"keyboards": [{"name": "keyboard", "layout": "us,nl", "variant": ",", "main": True, "capsLock": False,
                                      "active_layout_index": 0, "active_keymap": "English (US)", **state}]})


class Indicators(menubar_panels.Panels):
    def __init__(self, base, cover):
        super().__init__(base, cover)
        # A loaded computer needs longer to look than a person does.
        self.patch(self.shell / "Common/Osd.qml", ("level ? 1400 : 2000", "4000"))
        self.patch(self.shell / "OsdWindow.qml", ("import Quickshell.Wayland\n", "import Quickshell.Io\nimport Quickshell.Wayland\n"),
                   ("    // The menubar's own cover has", OSD + "\n    // The menubar's own cover has"))
        self.patch(self.shell / "Bar/Bar.qml", ("import Quickshell\n", "import Quickshell\nimport Quickshell.Io\n"),
                   ("    id: barWindow\n", "    id: barWindow\n" + BAR))

    def shown(self, part, **wanted):
        seen = {}

        def there():
            now = json.loads(self.ask("osdtest", "item", part) or "{}")
            if now:
                seen.clear()
                seen.update(now)
            return now and all(value(seen.get(key)) if callable(value) else seen.get(key) == value for key, value in wanted.items()) and seen
        try:
            return self.wait(there, "", timeout=5)
        except AssertionError:
            raise AssertionError(f"{part}: wanted {wanted}, saw {seen}") from None

    def ready(self):
        """The indicators are made once the menubar is up."""
        self.wait(lambda: self.ask("osdtest", "item", "osdFader") == "{}", "the indicators", timeout=20)

    def gone_by_itself(self):
        self.wait(lambda: json.loads(self.ask("osd", "status"))["shown"] is False, "the indicator to go", timeout=9)

    def levels(self):
        return json.loads(self.ask("osdtest", "volume"))

    def at_bar(self, name):
        """Where it is on the menubar, once the menubar has made room for it."""
        last = [None]

        def there():
            now = json.loads(self.ask("bartest", "item", name).splitlines()[-1])
            same = now and now == last[0]
            last[0] = now
            time.sleep(0.15)
            return same and now
        return self.wait(there, f"{name} on the menubar", timeout=10)

    def press_at(self, item, x=0.5, y=0.5, button=0x110):
        self.travel(item["x"] + item["width"] * x, item["y"] + item["height"] * y)
        self.pointer.button(True, button)
        self.pointer.button(False, button)

    def picture(self, name):
        if self.screenshots:
            self.screenshot(f"{name}.png")


def levels(session):
    """A level is a fader the pointer can drag and step, and stays while it is held."""
    session.ready()
    session.ask("osdtest", "reveal", "volume")
    fader = session.shown("osdFader", number="46", off=False)
    assert fader["name"] and fader["tint"] != "#52b4ff", f"the volume wears the playing cover's colour: {fader}"
    session.picture("volume")
    # A press puts the level where it is, and holding it keeps the indicator.
    session.travel(fader["x"] + fader["width"] * 0.3, fader["y"] + fader["height"] / 2)
    session.pointer.button(True)
    session.shown("osdFader", number="30")
    time.sleep(4.5)
    session.pointer.move(fader["x"] + fader["width"] * 0.8, fader["y"] + 20)
    session.shown("osdFader", number="80")
    session.pointer.button(False)
    assert abs(session.levels()["level"] - 0.8) < 0.01, session.levels()
    session.pointer.scroll(-1)
    session.shown("osdFader", number="75")
    session.gone_by_itself()
    # Muted, it keeps its place and says so; the wheel over it is the volume again.
    session.ask("osd", "brightness")
    session.shown("osdFader", name="Brightness", number="72", tint="#ffe9b8")
    session.travel(fader["x"] + fader["width"] / 2, fader["y"] + 20)
    session.pointer.scroll(1)
    session.shown("osdFader", number="77")
    assert session.levels()["brightness"] == 77, session.levels()
    session.ask("osdtest", "night", "true")
    session.shown("osdFader", name="Night light", tint="#ffb765")
    session.picture("night-light")


def words(session):
    """What a key switched, in words: the microphone, Caps Lock, the layout and the song."""
    session.ready()
    session.ask("osdtest", "microphone", "true")
    session.shown("osdWord", name="Microphone off", detail="Nobody can hear you")
    session.picture("microphone-off")
    session.ask("osdtest", "microphone", "false")
    session.shown("osdWord", name="Microphone on", detail="No app is listening")
    session.ask("osdtest", "board", devices(capsLock=True), "capsAsked")
    session.shown("osdWord", name="Caps Lock on", detail="")
    session.picture("caps-lock")
    session.ask("osdtest", "board", devices(), "capsAsked")
    session.shown("osdWord", name="Caps Lock off")
    session.gone_by_itself()
    # Hyprland repeats the layout after a reload: no news.
    session.ask("osdtest", "board", devices(), "layoutAsked")
    time.sleep(0.4)
    assert json.loads(session.ask("osd", "status"))["shown"] is False
    session.ask("osdtest", "board", devices(active_layout_index=1, active_keymap="Dutch"), "layoutAsked")
    session.shown("osdChoice")
    state = json.loads(session.ask("osd", "status"))
    assert state["kind"] == "layout" and state["layouts"][1] == {"label": "Dutch", "on": True}, state
    session.picture("layout")
    # The media keys show what they came to, whoever answers.
    session.ask("osdtest", "mediaKey")
    session.ask("osdtest", "song", "Paper Boats", "true")
    session.shown("osdWord", name="Paper Boats", detail="Nordlys")
    session.picture("song")
    session.gone_by_itself()
    # With the Control Center open, which says all of this itself, nothing doubles it.
    session.ask("popouts", "open", "control")
    time.sleep(0.6)
    session.ask("osdtest", "reveal", "volume")
    session.ask("osdtest", "mediaKey")
    time.sleep(0.8)
    assert json.loads(session.ask("osd", "status"))["shown"] is False


def tray(session):
    """A tray icon's menu is a panel: it opens, folds out its submenu, ticks and tells the app."""
    log = session.base / "app.log"
    session.ask("panel", "option", "tray", "expanded", "true")
    session.ask("bartest", "module", "tray", "true")
    session.start([sys.executable, str(ROOT / "tests/fixtures/tray-app.py"), str(log), "signal", "Signal"], "tray-app.log",
                  {"DBUS_SESSION_BUS_ADDRESS": session_bus(session)})
    said = lambda: log.read_text().splitlines() if log.exists() else []  # noqa: E731
    session.wait(lambda: "registered" in said(), "the app to be in the tray", timeout=10)
    icon = session.at_bar("tray-signal")
    room = json.loads(session.ask("bartest", "room"))
    assert room["window"] > room["tip"], f"a tooltip is drawn whole: {room}"
    session.travel(icon["x"] + 13, icon["y"] + 13)
    time.sleep(1.4)
    session.picture("tray-tooltip")
    session.press_at(icon)
    session.wait(lambda: "Activate" in said(), "a click to reach the app", timeout=5)
    session.press_at(icon, button=0x111)
    session.place("menu-Open Signal")
    session.still()
    session.picture("tray-menu")
    assert session.answer("names", "menu-")[:5] == ["menu-Open Signal", "menu-Start in the background", "menu-Status",
                                                    "menu-Check for updates", "menu-Quit"], session.answer("names", "menu-")
    # Its submenu opens under its own row.
    session.press_at(session.place("menu-Status"))
    session.place("menu-Away")
    session.still()
    session.picture("tray-submenu")
    session.press_at(session.place("menu-Away"))
    session.wait(lambda: "Event 42 clicked" in said(), "the app to hear of Away", timeout=5)
    session.wait(lambda: session.look().get("open") is False, "the menu to close after a choice", timeout=5)
    # The keyboard: down to the second row, Enter.
    session.press_at(icon, button=0x111)
    session.place("menu-Open Signal")
    session.still()
    session.press("-k", "Down", "-k", "Down", "-k", "Return")
    session.wait(lambda: "Event 3 clicked" in said(), "the app to hear of the tick", timeout=5)
    # One that can't be used does nothing; the same icon again closes it.
    time.sleep(0.5)
    session.press_at(icon, button=0x111)
    session.press_at(session.place("menu-Check for updates"))
    time.sleep(0.4)
    assert not any(line.startswith("Event 5") for line in said()), said()
    assert session.look()["open"]
    session.press_at(icon, button=0x111)
    session.wait(lambda: session.look().get("open") is False, "the icon to close its menu", timeout=5)
    # The app goes away under its open menu.
    session.press_at(icon, button=0x111)
    session.place("menu-Quit")
    log.with_suffix(".quit").touch()
    session.wait(lambda: session.look().get("open") is False, "the menu to go with its app", timeout=5)


def session_bus(session):
    """The address of the shell's own bus, which only what runs on it knows."""
    parent = next(process.pid for process in session.processes if process.args[-1] == str(session.shell))
    for pid in subprocess.run(["pgrep", "-g", str(parent)], capture_output=True, text=True, check=True).stdout.split():
        for line in Path(f"/proc/{pid}/environ").read_text(errors="replace").split("\0"):
            if line.startswith("DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp"):
                return line.split("=", 1)[1]
    raise AssertionError("the shell's bus has no address")


PARTS = {part.__name__: part for part in (levels, words, tray)}

if __name__ == "__main__":
    menubar_panels.control_center.main(PARTS, Indicators, __file__, __doc__)
