#!/usr/bin/env python3
"""Drive the window switcher, the dock's menu and the overview with pointer and keys.

The whole shell runs under a private headless Sway (control-center.py has the
session). Sway tells the shell of no windows and gives no pictures of them, so
a stand-in holds the windows and workspaces Hyprland would, and writes down
what Hyprland is asked to do. What a choice does to real windows is checked in
nix/tests/screen-cover.nix.
"""
from __future__ import annotations

import importlib.util
import json
from pathlib import Path
import re
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
_spec = importlib.util.spec_from_file_location("control_center", ROOT / "tests/control-center.py")
control_center = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(control_center)

DESK = """pragma Singleton
import QtQuick
import Quickshell
Singleton {
    property var toplevels: ({ values: [] })
    property var workspaces: ({ values: [] })
    property var activeToplevel: null
    property var focusedWorkspace: null
    property var focusedMonitor: null
    property var asked: []
    // The surfaces that are there, by name.
    property var surfaces: ({})
    function monitorFor(screen) { return focusedMonitor; }
    function dispatch(command) { asked = asked.concat([command]); }
    function show(name, surface) { surfaces[name] = surface; }
}
"""
SURFACES = {"WindowSwitcherWindow.qml": "switcher", "OverviewWindow.qml": "overview", "DockWindow.qml": "dock",
            "Windows/DockMenuWindow.qml": "menu"}
PROBE = """
    IpcHandler {
        target: "desk"

        function walk(node: var, visit: var): bool {
            if (!node || !node.visible)
                return false;
            if (visit(node))
                return true;
            for (const kid of node.children || [])
                if (walk(kid, visit))
                    return true;
            return false;
        }
        function find(surface: string, name: string): var {
            const window = Desk.surfaces[surface];
            let found = null;
            if (window && window.visible)
                walk(window.contentItem, node => {
                    if (node.objectName === name)
                        found = node;
                    return found !== null;
                });
            return found;
        }
        // Where a surface is on the screen.
        function origin(surface: string): var {
            const window = Desk.surfaces[surface];
            if (surface === "switcher" || surface === "overview")
                return { x: 0, y: 0 };
            const under = surface === "menu" && window.under === 0 ? Desk.surfaces.dock.place.exclusiveZone : 0;
            return { x: (window.screen.width - window.width) / 2, y: window.screen.height - under - window.height };
        }
        function item(surface: string, name: string): string {
            const found = find(surface, name);
            if (!found)
                return "{}";
            const at = found.mapToItem(null, 0, 0), from = origin(surface);
            return JSON.stringify({ x: from.x + at.x, y: from.y + at.y, width: found.width, height: found.height,
                focus: found.activeFocus, text: String(found.text ?? found.label ?? "") });
        }
        function names(surface: string, prefix: string): string {
            const seen = [], window = Desk.surfaces[surface];
            if (window && window.visible)
                walk(window.contentItem, node => {
                    if (String(node.objectName).startsWith(prefix))
                        seen.push(node.objectName);
                    return false;
                });
            return JSON.stringify(seen);
        }
        // A property of an item, or of a surface.
        function read(surface: string, name: string, property: string): string {
            const window = Desk.surfaces[surface];
            const held = (name === "" ? window && window.visible ? window : null : find(surface, name))?.[property];
            return JSON.stringify(held === undefined ? null : held);
        }
        function look(): string {
            const view = Desk.surfaces.overview ? Desk.surfaces.overview.loadedView : null;
            return JSON.stringify({ switching: WindowSwitcher.open, chosen: WindowSwitcher.selectedIndex, windows: WindowSwitcher.items.length,
                switcher: Desk.surfaces.switcher.visible, menu: Desk.surfaces.dock ? Desk.surfaces.dock.menuKey : "",
                menuThere: Desk.surfaces.dock ? Desk.surfaces.dock.menuThere : false, overview: Overview.open, overviewThere: Desk.surfaces.overview.visible,
                selected: view ? view.selected : "", shown: view ? view.shownAddresses : [], workspace: view ? view.previewWorkspaceId : -1,
                strip: view ? view.selectedTileIndex : -1, query: view ? view.query : "", settings: Settings.panelOpen, loaded: Settings.loaded, pins: Settings.dockPinned });
        }
        function asked(): string {
            const seen = JSON.stringify(Desk.asked);
            Desk.asked = [];
            return seen;
        }
        // What of the workspaces' own file has been read.
        function known(): string {
            const held = DesktopWorkspaces.snapshot;
            return JSON.stringify(held ? [held.workspaces.map(row => row.id), held.minimized.map(row => row.address)] : null);
        }
        function dock(pins: string): void {
            Settings.set("dockPinned", pins.split(" "));
            Settings.set("dock", true);
        }
        function windows(state: string): void {
            const { windows, workspaces, active } = JSON.parse(state), monitor = { name: Quickshell.screens[0].name };
            const spaces = workspaces.map(id => ({ id: id, name: String(id), active: id === 1, focused: id === 1, urgent: false, monitor: monitor }));
            const beside = {};
            const rows = windows.map(([address, app, title, id], index) => {
                beside[id] = (beside[id] ?? -1) + 1;
                return { address: address, title: title, activated: address === active, workspace: { id: id, name: String(id) }, wayland: { appId: app },
                    lastIpcObject: { "class": app, mapped: true, hidden: false, floating: false, fullscreen: 0, focusHistoryID: index,
                        size: [600, 800], at: [20 + 620 * beside[id], 60] } };
            });
            Desk.workspaces = { values: spaces };
            Desk.focusedWorkspace = spaces[0];
            Desk.focusedMonitor = { name: monitor.name, activeWorkspace: spaces[0], focused: true, lastIpcObject: {} };
            Desk.toplevels = { values: rows };
            Desk.activeToplevel = rows.find(row => row.address === active) || null;
            WindowSwitcher.mruOrder = rows.map(row => row.address);
        }
    }
"""


class WindowViews(control_center.ControlCenter):
    def __init__(self, base, cover):
        super().__init__(base, cover)
        common = self.shell / "Common"
        (common / "Desk.qml").write_text(DESK)
        (common / "qmldir").write_text((common / "qmldir").read_text() + "\nsingleton Desk 1.0 Desk.qml\n")
        for path in self.shell.rglob("*.qml"):
            text = path.read_text()
            new = re.sub(r"\bHyprland\.(toplevels|workspaces|activeToplevel|focusedWorkspace|focusedMonitor|monitorFor|dispatch)\b", r"Desk.\1", text)
            if new != text:
                path.write_text(new)
        for name, surface in SURFACES.items():
            self.patch(self.shell / name, ("    id: root\n", f'    id: root\n    QtObject {{ Component.onCompleted: Desk.show("{surface}", root) }}\n'))
        # What stands in for a window has no picture to capture.
        self.patch(self.shell / "Windows/WindowPicture.qml", ("captureSource: root.toplevel ? root.toplevel.wayland : null", "captureSource: null"))
        self.patch(self.shell / "shell.qml", ('    IpcHandler {\n        target: "software"\n', PROBE + '    IpcHandler {\n        target: "software"\n'))
        # Hyprland's workspaces module is asked through hyprctl.
        self.script("hyprctl", f"import json, sys\nopen({str(self.done)!r}, 'a').write(json.dumps(sys.argv[1:]) + '\\n')\nprint('ok')\n")
        self.workspaces = self.runtime / "cybexos/workspaces.json"
        self.workspaces.parent.mkdir(exist_ok=True)
        self.workspaces.write_text("{}")
        entries = self.home / ".local/share/applications"
        entries.mkdir(parents=True, exist_ok=True)
        for name, app in (("Text Editor", "editor"), ("Web Browser", "browser"), ("Files", "files")):
            (entries / f"{app}.desktop").write_text(f"[Desktop Entry]\nType=Application\nName={name}\nExec=true\nStartupWMClass={app}\n")

    def windows(self, rows, active="", minimized=()):
        """[(address, app, title, workspace)], the one used last first, beside each other on their workspace."""
        spaces = sorted({row[3] for row in rows} | {1})
        self.workspaces.write_text(json.dumps({
            "v": 1, "mode": "shared", "defaultLayout": "dwindle", "titlebarsEnabled": True, "error": "", "capabilities": {"scrolling": True, "titlebars": True},
            "monitors": [{"name": "HEADLESS-1", "activeWorkspace": 1, "workspaces": spaces}],
            "minimized": [{"address": row[0], "workspace": row[3]} for row in rows if row[0] in minimized],
            "workspaces": [{"id": space, "localNumber": space, "label": str(space), "layout": "dwindle", "monitor": "HEADLESS-1"} for space in spaces]}))
        self.wait(lambda: self.answer("known") == [spaces, [row[0] for row in rows if row[0] in minimized]], "the workspaces to be read", timeout=10)
        self.ask("desk", "windows", json.dumps({"windows": rows, "workspaces": spaces, "active": active}))

    def look(self):
        try:
            return json.loads(self.ask("desk", "look").splitlines()[-1])
        except (IndexError, json.JSONDecodeError, subprocess.TimeoutExpired):
            return {}

    def answer(self, question, *args):
        return json.loads(self.ask("desk", question, *args).splitlines()[-1])

    def spot(self, surface, name):
        return self.wait(lambda: self.answer("item", surface, name), f"{name} to be there", timeout=10)

    def rest(self, surface, name):
        """Where it is once it no longer moves."""
        last = {}

        def there():
            now, same = self.spot(surface, name), False
            same = now == last
            last.clear()
            last.update(now)
            return same
        self.wait(there, f"{name} to rest", timeout=10)
        return dict(last)

    def point(self, surface, name, x=0.5, y=0.5):
        item = self.rest(surface, name)
        self.travel(item["x"] + item["width"] * x, item["y"] + item["height"] * y)

    def press_on(self, surface, name, button=0x110, **where):
        self.point(surface, name, **where)
        self.pointer.button(True, button)
        self.pointer.button(False, button)

    def key(self, *keys):
        self.press(*(part for key in keys for part in ("-k", key)))

    def holds(self, surface, name, value, wanted):
        self.wait(lambda: self.answer("read", surface, name, value) == wanted, f"{name or surface}.{value} to be {wanted}", timeout=10)

    def told(self, what, *wanted):
        """Hyprland is asked for exactly this: [a part of the command], in order."""
        seen = []

        def there():
            seen.extend(self.answer("asked"))
            if self.done.exists():
                seen.extend(json.loads(line)[-1] for line in self.done.read_text().splitlines() if line.startswith('["eval", "require(\\"workspaces\\")'))
                self.done.unlink()
            return len(seen) >= len(wanted)
        self.wait(there, what, timeout=10)
        time.sleep(0.3)
        there()
        assert len(seen) == len(wanted) and all(part in command for part, command in zip(wanted, seen)), f"{what}: wanted {wanted}, saw {seen}"

    def quiet(self, what):
        time.sleep(0.4)
        self.told(what)


def many(count):
    return [(f"{index:x}", ("editor", "browser", "files")[(index - 1) % 3], f"Window {index}", 1 + (index - 1) // 4) for index in range(1, count + 1)]


def switcher(session):
    s = session
    s.windows(many(6), "1")
    # The pointer lies where a card will be: that chooses nothing.
    s.travel(720, 400)
    s.ask("switcher", "next")
    s.until("the switcher to open on the window before", switching=True, windows=6, chosen=1)
    grid = lambda count: (s.rest("switcher", "switcher"), [s.spot("switcher", f"card-{row[0]}") for row in many(count)])  # noqa: E731
    panel, cards = grid(6)
    assert len({card["y"] for card in cards[:3]}) == 1 and cards[3]["y"] > cards[0]["y"] and cards[3]["x"] == cards[0]["x"], "three across"
    for keys, chosen in ((("Down",), 4), (("Right",), 5), (("Down",), 2), (("Right",), 3), (("Up",), 0), (("Left",), 5), (("Tab",), 0), (("Left", "Left"), 4)):
        s.key(*keys)
        s.until(f"{keys} to choose", chosen=chosen)
    mark = s.rest("switcher", "chosen")
    assert abs(mark["x"] + 2.5 - cards[4]["x"]) < 1.5 and abs(mark["y"] + 2.5 - cards[4]["y"]) < 1.5, ("the mark is on the card", mark, cards[4])
    s.ask("switcher", "prev")
    s.until("the shortcut to go back", chosen=3)
    s.key("Escape")
    s.until("Escape to close it", switching=False, switcher=False)
    s.quiet("Escape goes nowhere")

    s.ask("switcher", "next")
    s.until("it to open", switching=True)
    s.point("switcher", "card-6")
    s.until("a moved pointer to choose", chosen=5)
    s.press_on("switcher", "card-4")
    s.until("a click to close it", switching=False, switcher=False)
    s.told("a click goes to the window", 'focus({ window = "address:0x4"')
    s.ask("switcher", "next")
    s.until("it to open", switching=True)
    s.key("Return")
    s.told("Enter goes to the window", 'focus({ window = "address:0x2"')

    # Alt goes up: what a quick Alt+Tab ends with.
    s.until("it to be gone", switcher=False)
    s.ask("switcher", "next")
    s.until("it to open", switching=True)
    s.press("-P", "Alt_L", "-p", "Alt_L")
    s.told("letting go goes to the window", 'focus({ window = "address:0x2"')
    s.until("it to be gone", switcher=False)

    # A minimized window comes back; one that isn't there goes nowhere.
    s.windows(many(3), "1", minimized=("2",))
    s.ask("switcher", "next")
    s.until("it to open", switching=True)
    s.key("Return")
    s.told("a minimized window comes back", 'require("workspaces").activate("0x2")')
    s.until("it to be gone", switcher=False)

    for count in (1, 2, 9, 23, 60):
        s.windows(many(count), "1")
        s.ask("switcher", "prev")
        s.until(f"{count} windows", switching=True, windows=count, chosen=count - 1)
        panel = s.rest("switcher", "switcher")
        assert panel["x"] >= 0 and panel["y"] >= 0 and panel["x"] + panel["width"] <= 1440 and panel["y"] + panel["height"] <= 900, (count, panel)
        last = s.rest("switcher", f"card-{count:x}")
        assert panel["x"] < last["x"] and panel["y"] < last["y"] and last["x"] + last["width"] < panel["x"] + panel["width"] \
            and last["y"] + last["height"] < panel["y"] + panel["height"], (f"the chosen one of {count} is seen whole", last, panel)
        s.key("Escape")
        s.until("it to close", switcher=False)
    s.quiet("nothing was chosen")


ROWS = [("1", "browser", "Hotels", 1), ("2", "editor", "notes.md", 1), ("3", "editor", "theme.qml", 2), ("4", "files", "Pictures", 1)]


def dock_menu(session):
    s = session
    s.until("the settings to be read", loaded=True)
    s.ask("desk", "dock", "browser editor")
    s.windows(ROWS, "2")
    open_menu = lambda app: s.press_on("dock", f"dockTile-app:{app}", 0x111)  # noqa: E731
    open_menu("editor")
    s.until("the menu to open", menu="app:editor")
    assert s.spot("menu", "dockMenuTitle")["text"] == "Text Editor"
    assert s.answer("names", "menu", "dockWindow-") == ["dockWindow-2", "dockWindow-3"]
    words = lambda: [s.spot("menu", name)["text"] for name in s.answer("names", "menu", "dockAction-")]  # noqa: E731
    assert words() == ["New window", "Remove from the dock", "Close both windows"], words()
    assert s.spot("menu", "dockWindow-3")["text"] == "theme.qml"
    menu, dock = s.rest("menu", "dockMenu"), s.spot("dock", "dockTile-app:editor")
    assert menu["y"] + menu["height"] < dock["y"], ("the menu stands clear of the dock", menu, dock)
    assert abs(menu["x"] + menu["width"] / 2 - dock["x"] - dock["width"] / 2) < 2, "and over its icon"

    # The keys: from the first window down and around, Escape closes. The
    # virtual keyboard leaves after each of them, and activeFocus with it.
    for name in ("dockWindow-3", "dockAction-launch", "dockAction-unpin", "dockAction-close", "dockWindow-2"):
        s.key("Down")
        s.holds("menu", name, "focus", True)
    s.key("Up")
    s.holds("menu", "dockAction-close", "focus", True)
    s.key("Escape")
    s.until("Escape to close it", menu="", menuThere=False)
    s.quiet("Escape does nothing else")

    open_menu("editor")
    s.press_on("menu", "dockWindow-3")
    s.until("a click to close it", menu="", menuThere=False)
    s.told("a click goes to that window", 'require("workspaces").activate("0x3")')
    # Minimize: a button on the window's row, for pointer and keys.
    open_menu("editor")
    s.point("menu", "dockWindow-2")
    s.press_on("menu", "dockMinimize-2")
    s.told("the row's button minimizes it", 'require("workspaces").minimize("0x2")')
    s.until("the menu to go", menuThere=False)
    open_menu("editor")
    s.until("the menu to open", menu="app:editor")
    s.key("Down", "Right", "Return")
    s.told("and so do the keys", 'require("workspaces").minimize("0x3")')
    s.until("the menu to go", menuThere=False)

    open_menu("editor")
    s.press_on("menu", "dockAction-close")
    s.told("both windows are asked to close", 'close({ window = "address:0x2"', 'close({ window = "address:0x3"')
    s.until("the menu to go", menuThere=False)
    open_menu("editor")
    s.press_on("menu", "dockAction-unpin")
    s.until("it leaves the pinned ones", pins=["browser"], menuThere=False)
    open_menu("files")
    s.until("the menu to open", menu="app:files")
    assert words() == ["New window", "Keep in the dock", "Close window"], words()
    # Another icon's menu takes its place; a minimized window says so.
    s.windows([*ROWS, ("5", "browser", "Trains", 1), ("6", "browser", "Weather", 3)], "2", minimized=("5",))
    open_menu("browser")
    s.wait(lambda: s.spot("menu", "dockMenuTitle")["text"] == "Web Browser", "the other menu", timeout=10)
    assert words() == ["New window", "Remove from the dock", "Close all 3 windows"], words()
    s.holds("menu", "dockWindow-5", "minimized", True)
    # A window that closes leaves the menu, and its app takes the menu along.
    s.windows([ROWS[1]], "2")
    s.wait(lambda: s.answer("names", "menu", "dockWindow-") == [], "its windows to leave", timeout=10)
    s.key("Escape")
    s.until("the menu to go", menuThere=False)
    s.quiet("nothing was asked")


def overview(session):
    s = session
    s.windows(ROWS, "2")
    s.ask("overview", "open")
    s.until("it to open on this workspace", overview=True, workspace=1, shown=["1", "2", "4"], selected="2")
    assert s.answer("names", "overview", "workspace-") == ["workspace-1", "workspace-2", "workspace-new"]
    # The controls are on the chosen window, and the pointer chooses.
    s.press_on("overview", "overviewMinimize")
    s.told("minimize", 'require("workspaces").minimize("0x2")')
    s.point("overview", "preview-4")
    s.until("the pointer to choose", selected="4")
    s.press_on("overview", "overviewMaximize")
    s.told("maximize", 'mode = "maximized", action = "toggle", window = "address:0x4"')
    s.press_on("overview", "overviewClose")
    s.told("close", 'close({ window = "address:0x4"')
    s.until("it stays open", overview=True)

    # After a click on a control the keys are still the search field's.
    s.press("theme")
    s.until("a search on every workspace", query="theme", shown=["3"], selected="3")
    s.key("Escape")
    s.until("Escape to clear it first", overview=True, query="", shown=["1", "2", "4"])

    # A workspace's layout is on its card, for the pointer and the keys.
    s.point("overview", "workspace-1", y=0.6)
    s.press_on("overview", "layout-1")
    s.told("the next layout", 'require("workspaces").cycle_layout(1)')
    s.press("-M", "ctrl", "-k", "l", "-m", "ctrl")
    s.told("and by its keys", 'require("workspaces").cycle_layout(1)')
    s.press_on("overview", "workspace-2", y=0.3)
    s.until("a click to show that workspace", workspace=2, shown=["3"], overview=True)
    s.key("Page_Up")
    s.until("Page Up to go back", workspace=1)

    # From a preview onto another workspace.
    start, end = s.rest("overview", "preview-1"), s.rest("overview", "workspace-2")
    s.travel(start["x"] + 200, start["y"] + 200)
    s.pointer.button(True)
    s.travel(end["x"] + end["width"] / 2, end["y"] + end["height"] * 0.35)
    s.pointer.button(False)
    s.told("a window dropped on it moves there", 'require("workspaces").move_id("0x1", 2)')
    s.until("it stays open", overview=True)

    s.press_on("overview", "preview-1", y=0.7)
    s.until("a click to go there", overview=False, overviewThere=False)
    s.told("to that window", 'require("workspaces").activate("0x1")')
    s.ask("overview", "open")
    s.press_on("overview", "workspace-new")
    s.until("it to close", overview=False)
    s.told("a new workspace", 'require("workspaces").new_workspace(')
    s.until("it to be gone", overviewThere=False)

    s.windows([])
    s.ask("overview", "open")
    s.until("it to open", overview=True, shown=[])
    s.spot("overview", "overviewOpenApp")
    s.press_on("overview", "overviewSaved")
    s.until("the saved desktops", overview=False, settings=True)


PARTS = {"switcher": switcher, "dock-menu": dock_menu, "overview": overview}

if __name__ == "__main__":
    sys.exit(control_center.main(PARTS, WindowViews, __file__, __doc__))
