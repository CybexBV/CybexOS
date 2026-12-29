#!/usr/bin/env python3
"""The menus of the tray's icons in the real shell, with a real pointer, keys and an app in the tray.

The whole shell runs under a private headless Sway, as in assistant-overlay.py, whose session this uses. The app is a real one on
the session's bus (fixtures/tray-app.py), and writes down what reached it. Also: what a glass panel holds answers the pointer.
"""
from __future__ import annotations

import argparse
import importlib.util
import json
import os
from pathlib import Path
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

# Added to the private copy, to the menubar and to the window its panels open in: where an item is, by objectName. Every question has
# an answer, so the last line is never a warning of Qt's.
PROBE = """
    function testWalk(node, visit) {
        if (!node || !node.visible)
            return;
        visit(node);
        const kids = node.children || [];
        for (let i = 0; i < kids.length; i++)
            testWalk(kids[i], visit);
    }
    IpcHandler {
        target: "TARGET"

        function item(name: string): string {
            let found = null;
            ROOT.testWalk(TOP, node => {
                if (!found && node.objectName === name)
                    found = node;
            });
            if (!found)
                return "{}";
            const at = found.mapToItem(null, 0, 0);
            return JSON.stringify({ x: at.x, y: at.y, width: found.width, height: found.height, colour: String(found.color ?? "") });
        }
        function rows(): string {
            const seen = [];
            ROOT.testWalk(TOP, node => {
                if (String(node.objectName).startsWith("menu-") && node.height > 0)
                    seen.push(node.objectName.slice(5));
            });
            return JSON.stringify(seen);
        }
        function open(): string { return JSON.stringify(TrayMenu.open); }
        function put(): string {
            Settings.setModuleOption("tray", "expanded", true);
            Settings.setModuleEnabled("tray", true);
            return "true";
        }
        function room(): string { return JSON.stringify([ROOT.height, Theme.barTopMargin + Theme.barHeight + 5 + Theme.tooltipHeight]); }
    }
"""
RIGHT = 0x111


class Tray(overlay.Session):
    def __init__(self, base):
        super().__init__(base)
        self.preferences.write_text(json.dumps({"v": 30, "barStyle": "hug"}) + "\n")
        for name, root, top, target in (("Bar", "barWindow", "barWindow.contentItem", "traybar"),
                                        ("PopoutHost", "host", "host.activePanel", "traypanel")):
            path = self.shell / f"Bar/{name}.qml"
            text = path.read_text()
            probe = PROBE.replace("TARGET", target).replace("ROOT", root).replace("TOP", top)
            for before, after in (("import QtQuick.Effects\n", "import QtQuick.Effects\nimport Quickshell.Io\n"),
                                  (f"    id: {root}\n", f"    id: {root}\n{probe}")):
                assert text.count(before) == 1, (name, before)
                text = text.replace(before, after)
            path.write_text(text)

    def ask(self, *args):
        """The menu's rows are in the panel, everything else on the menubar."""
        target = "traypanel" if args[0] == "rows" or args[-1].startswith("menu-") else "traybar"
        run = subprocess.run(["qs", "ipc", "-p", str(self.shell), "call", target, *args], env=self.env,
                             capture_output=True, text=True, timeout=10)
        try:
            return json.loads(run.stdout.splitlines()[-1])
        except (IndexError, json.JSONDecodeError):
            raise AssertionError(f"{args}: {run.stdout!r} {run.stderr!r}") from None

    def place(self, name):
        """Where it is, once it has stopped moving."""
        last = []

        def there():
            now = self.ask("item", name)
            still = now and now == (last or [None])[0]
            last[:] = [now]
            return still and now
        return self.wait(there, f"{name} on the screen", timeout=10)

    def press_at(self, name, button=0x110):
        at = self.place(name)
        self.pointer.move(at["x"] + at["width"] / 2, at["y"] + at["height"] / 2)
        time.sleep(0.2)
        self.pointer.button(True, button)
        self.pointer.button(False, button)

    def closed(self, what):
        self.wait(lambda: self.ask("open") is False, what, timeout=5)

    def bus(self):
        """The address of the shell's own bus, which only what runs on it knows."""
        parent = next(process.pid for process in self.processes if process.args[-1] == str(self.shell))
        for pid in subprocess.run(["pgrep", "-g", str(parent)], capture_output=True, text=True, check=True).stdout.split():
            for line in Path(f"/proc/{pid}/environ").read_text(errors="replace").split("\0"):
                if line.startswith("DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp"):
                    return line.split("=", 1)[1]
        raise AssertionError("the shell's bus has no address")


def check(session):
    log = session.base / "app.log"
    session.ask("put")
    session.start([sys.executable, str(ROOT / "tests/fixtures/tray-app.py"), str(log), "signal", "Signal"], "tray-app.log",
                  {"DBUS_SESSION_BUS_ADDRESS": session.bus()})
    said = lambda: log.read_text().splitlines() if log.exists() else []  # noqa: E731
    session.wait(lambda: "registered" in said(), "the app to be in the tray", timeout=10)
    window, tip = session.ask("room")
    assert window > tip, f"a tooltip is drawn whole: {window} high, it ends at {tip}"
    session.press_at("tray-signal")
    session.wait(lambda: "Activate" in said(), "a click to reach the app", timeout=5)

    session.press_at("tray-signal", RIGHT)
    session.place("menu-Open Signal")
    assert session.ask("rows") == ["Open Signal", "Start in the background", "Status", "Check for updates", "Quit"], session.ask("rows")
    # A row under the panel's glass rim lights up under the pointer.
    row = session.place("menu-Open Signal")
    session.pointer.move(row["x"] + row["width"] / 2, row["y"] + row["height"] / 2)
    session.wait(lambda: session.ask("item", "menu-Open Signal")["colour"] != row["colour"], "the row to light up", timeout=5)
    session.screenshot("tray-menu.png")
    # Its submenu opens under its own row.
    session.press_at("menu-Status")
    session.place("menu-Away")
    session.screenshot("tray-submenu.png")
    session.press_at("menu-Away")
    session.wait(lambda: "Event 42 clicked" in said(), "the app to hear of Away", timeout=5)
    session.closed("the menu to close after a choice")

    # The keyboard: down to the second row, Enter.
    session.press_at("tray-signal", RIGHT)
    session.place("menu-Open Signal")
    session.press("-k", "Down", "-k", "Down", "-k", "Return")
    session.wait(lambda: "Event 3 clicked" in said(), "the app to hear of the tick", timeout=5)
    session.closed("the menu to close after Enter")

    # One that can't be used does nothing; the same icon again closes it.
    time.sleep(0.5)
    session.press_at("tray-signal", RIGHT)
    session.press_at("menu-Check for updates")
    time.sleep(0.4)
    assert not any(line.startswith("Event 5") for line in said()), said()
    assert session.ask("open")
    session.press_at("tray-signal", RIGHT)
    session.closed("the icon to close its menu")

    # The app goes away under its open menu.
    time.sleep(0.5)
    session.press_at("tray-signal", RIGHT)
    session.place("menu-Quit")
    log.with_suffix(".quit").touch()
    session.closed("the menu to go with its app")


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--screenshots", type=Path, help="save the menu and its submenu here")
    options = parser.parse_args()
    for executable in ("qs", "wtype", *(("grim",) if options.screenshots else ())):
        if not shutil.which(executable):
            raise SystemExit(f"{executable} is required; use nix develop")
    with tempfile.TemporaryDirectory(prefix="cxt-", dir="/tmp") as temporary:
        session = Tray(Path(temporary))
        try:
            if options.screenshots:
                import shell_fonts
                options.screenshots.mkdir(parents=True, exist_ok=True)
                session.screenshots = options.screenshots
                session.env.update(shell_fonts.fontconfig(session.base))
                del session.env["QT_QUICK_BACKEND"]
                session.env.update(overlay.opengl())
            (session.base / "sway.conf").write_text("output HEADLESS-1 mode 1440x900\nseat seat0 fallback true\n")
            sway = session.base / "sway"
            shutil.copyfile(os.environ.get("CYBEXOS_SWAY_BINARY") or shutil.which("sway"), sway)
            sway.chmod(0o700)
            session.start([str(sway), "-c", str(session.base / "sway.conf")], "sway.log")
            sockets = session.wait(lambda: [path for path in session.runtime.glob("wayland-*") if path.is_socket()], "the compositor")
            session.env["WAYLAND_DISPLAY"] = sockets[0].name
            session.pointer = overlay.VirtualPointer(session.env, 1440, 900)
            session.start([sys.executable, "-B", "-m", "cybexos_assistant", "serve"], "service.log", session.service_env)
            session.start([*overlay.DBUS, "qs", "--no-color", "-p", str(session.shell)], "qs.log")
            session.wait(lambda: session.shell_state().get("connected"), "the shell to start", timeout=45)
            check(session)
            errors = [line for line in session.log().splitlines() if overlay.QML_ERRORS.search(line)]
            assert not errors, "\n".join(errors[:20])
        except BaseException:
            print(session.log()[-4000:], file=sys.stderr)
            raise
        finally:
            session.stop()
    print("tray: an icon's menu, its submenu, keys and closing work with a real app")


if __name__ == "__main__":
    main()
