#!/usr/bin/env python3
"""Drive the real launcher with typed keys and pointer clicks.

The whole shell runs under a private headless Sway, as in assistant-overlay.py,
whose session this uses. A few desktop entries, a scripted cliphist, fd and
qalc, and a stand-in for wtype's paste stand around it. What the launcher shows
is read from its own view; what it did is read from the files those leave.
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

APPS = [("Google Chrome", "chrome", "Web browser"), ("Clocks", "clocks", "World clocks"), ("Files", "thunar", "Browse folders"),
        ("Visual Studio Code", "vscode", "Code editor"), ("Signal", "signal", "Private messenger"), ("Slack", "slack", "Team messages"),
        ("OBS Studio", "obs", "Streaming and recording"), ("GIMP", "gimp", "Image editor")]
COPIED = ["7\tgit push origin main", "6\thttps://www.example.com/releases", "5\t#4aa8ff", "4\tNL91 ABNA 0417 1643 00"]

# What the view shows, added to the launcher's own IPC in the private copy.
STATE = '''
        function look(): string {
            const row = launcherView.selectedRow;
            return JSON.stringify({ open: Launcher.open, tab: LauncherProviders.activeProvider.id, text: launcherView.query,
                selected: row ? row.title : "", value: row ? row.value || "" : "", index: launcherView.selected, kind: row ? row.kind : "",
                sections: launcherView.rows.map(one => one.section || "").filter((one, at, all) => one !== all[at - 1]),
                titles: launcherView.rows.slice(0, 40).map(one => one.title), count: launcherView.rows.length,
                enter: launcherView.enterHint, menu: launcherView.menuOpen, removing: LauncherProviders.removing,
                loading: LauncherProviders.busy, tone: LauncherProviders.emojiUsage.tone, used: LauncherProviders.emojiUsage.used,
                width: launcherView.width, height: launcherView.height });
        }
'''


class Launcher(overlay.Session):
    def __init__(self, base):
        super().__init__(base)
        window = self.shell / "LauncherWindow.qml"
        text = window.read_text()
        mark = '        target: "launcher"\n'
        assert text.count(mark) == 1
        window.write_text(text.replace(mark, mark + STATE))
        entries = self.home / ".local/share/applications"
        entries.mkdir(parents=True)
        for name, icon, generic in APPS:
            (entries / f"{icon}.desktop").write_text(
                f"[Desktop Entry]\nType=Application\nName={name}\nGenericName={generic}\n"
                f"Exec=touch {base}/started-{icon}\nIcon={ROOT}/desktop/software/icons/{icon}.png\n")
        self.script("cliphist", f"""
import sys
from pathlib import Path
store = Path({str(base / 'cliphist.txt')!r})
lines = store.read_text().splitlines()
if sys.argv[1:] == ["list"]:
    print("\\n".join(lines))
elif sys.argv[1:] == ["decode"]:
    print(sys.stdin.read().rstrip("\\n").split("\\t", 1)[-1], end="")
elif sys.argv[1:] == ["delete"]:
    gone = sys.stdin.read()
    store.write_text("\\n".join(line for line in lines if line != gone))
""")
        self.copied = base / "cliphist.txt"
        self.copied.write_text("\n".join(COPIED))
        self.script("qalc", "import sys\nprint(eval(sys.argv[-1]))\n")
        self.script("fd", "import sys\nfor name in ('Invoice 1.txt', 'Invoices/'):\n    print('/home/' + name, end=chr(0))\n")

    def script(self, name, body):
        path = self.base / "bin" / name
        path.write_text(f"#!{sys.executable}\n{body}")
        path.chmod(0o700)

    def launcher(self, *args):
        return subprocess.run(["qs", "ipc", "-p", str(self.shell), "call", "launcher", *args], env=self.env,
                              capture_output=True, text=True, timeout=10).stdout.strip()

    def look(self):
        try:
            return json.loads(self.launcher("look") or "{}")
        except (json.JSONDecodeError, subprocess.TimeoutExpired):
            return {}

    def until(self, what, **wanted):
        seen = {}

        def there():
            seen.clear()
            seen.update(self.look())
            return all(seen.get(key) == value for key, value in wanted.items()) and seen
        try:
            return dict(self.wait(there, what, timeout=10))
        except AssertionError as error:
            raise AssertionError(f"{what}: wanted {wanted}, saw {json.dumps(seen, ensure_ascii=False)[:1500]}\n{error}") from None

    def open(self, tab="apps"):
        self.launcher("close")
        self.until("the launcher to close", open=False)
        time.sleep(0.4)
        self.launcher("open", tab)
        return self.until("the launcher to open", open=True, tab=tab, text="")

    def keys(self, *names):
        """Each of `names`, "ctrl+shift+c" with its modifiers."""
        args = []
        for name in names:
            *held, key = name.split("+") if len(name) > 1 else [name]
            args += [part for one in held for part in ("-M", one)] + ["-k", key] + [part for one in held for part in ("-m", one)]
        self.press(*args)

    def clear(self):
        self.keys("Escape")
        self.until("the text to clear", text="", open=True)


def check(session):
    names = sorted((name for name, _, _ in APPS), key=str.casefold)
    # It opens on the apps, ready to pick from.
    seen = session.open()
    wide = seen["width"]
    assert seen["sections"][-1] == "all" and set(names) <= set(seen["titles"]), seen
    first = [title for title in seen["titles"] if title in names]
    assert first[-len(names):] == names, seen
    session.keys("Right")
    session.until("the next app", index=1)
    session.keys("Left", "Down")
    session.until("the app below", index=min(6, seen["count"] - 1))

    # Whatever is typed is looked for everywhere, the best match first.
    for typed, selected, enter in [("lock", "Lock screen", "Run"), ("wifi", "Wi-Fi and network", "Open"), ("crome", "Google Chrome", "Open"),
                                   ("vsc", "Visual Studio Code", "Open"), ("settings", "Settings", "Open"), ("s", "Signal", "Open")]:
        session.open()
        session.press(typed)
        session.until(typed, text=typed, selected=selected, enter=enter, width=wide)
    session.open()
    session.press("23*8.25")
    session.until("a sum's answer", selected="189.75", enter="Copy")
    session.open()
    session.press("connect my printer")
    session.until("Ask Cybex", kind="ask", enter="Ask")

    # Another tab looks for the same words, at the same width.
    session.open()
    session.press("invoice")
    session.keys("ctrl+Tab")
    session.until("the files", tab="files", text="invoice", selected="Invoice 1.txt", width=wide)
    # The menu finds an entry as it is typed in, and Escape only closes it.
    session.keys("ctrl+k")
    session.until("the menu", menu=True)
    session.screenshot("launcher-menu.png")
    session.keys("Escape")
    session.until("the list again", menu=False, open=True, text="invoice")
    session.keys("ctrl+k")
    session.until("the menu again", menu=True)
    session.press("path", "-k", "Return")
    session.until("the launcher to close on Copy path", open=False)
    pasted = subprocess.run(["wl-paste", "--no-newline"], env=session.env, capture_output=True, text=True, timeout=10).stdout
    assert pasted == "/home/Invoice 1.txt", pasted

    # A right click opens the menu and deletes nothing.
    seen = session.open("clipboard")
    assert seen["count"] == len(COPIED) and seen["width"] == wide, seen
    session.pointer.move(720, 400)
    session.pointer.move(480, 312)
    session.pointer.button(True, 0x111)
    session.pointer.button(False, 0x111)
    session.until("the clipboard menu", menu=True)
    assert session.copied.read_text() == "\n".join(COPIED)
    session.keys("Escape")
    # Removing can be undone, and closing the launcher settles it.
    session.keys("Home", "shift+Delete")
    session.until("an entry to go", count=len(COPIED) - 1, selected="example.com/releases")
    session.keys("ctrl+z")
    session.until("it to come back", count=len(COPIED), removing="")
    session.keys("Home", "shift+Delete", "shift+Delete", "shift+Delete")
    session.until("three to go", count=len(COPIED) - 3)
    assert COPIED[2] in session.copied.read_text(), "cliphist loses the last one later"
    session.launcher("close")
    session.wait(lambda: session.copied.read_text() == "\n".join(COPIED[3:]), "cliphist to lose all three")

    # Emoji: a grid, found by meaning, in the skin tone of choice.
    seen = session.open("emoji")
    seen = session.until("the emoji", loading=False, kind="emoji")
    assert seen["sections"][0] == "popular" and "group-8" in seen["sections"] and seen["count"] > 1900, seen["sections"]
    session.screenshot("launcher-emoji.png")
    session.keys("Down")
    session.until("the emoji below", index=12)
    session.press("waving hand")
    session.until("a hand", value="👋")
    session.keys("ctrl+t", "ctrl+t")
    session.until("its skin tone", value="👋🏼", tone="🏼")
    session.keys("shift+Return")
    session.until("the launcher to close on an emoji", open=False)
    pasted = subprocess.run(["wl-paste", "--no-newline"], env=session.env, capture_output=True, text=True, timeout=10).stdout
    assert pasted == "👋🏼", pasted
    seen = session.open("emoji")
    seen = session.until("the recent ones", used=["👋"])
    assert seen["sections"][0] == "used" and seen["value"] == "👋🏼", seen

    # Escape: the text, then the tab it opened on, then the launcher.
    session.open()
    session.keys("ctrl+Tab")
    session.until("Files", tab="files")
    session.press("x")
    session.until("a letter", text="x")
    session.clear()
    session.keys("Escape")
    session.until("back on Apps", tab="apps", open=True)
    session.keys("Escape")
    session.until("closed", open=False)

    # Enter starts the app, which then has a place in the top row.
    session.open()
    session.press("gimp", "-k", "Return")
    session.wait((session.base / "started-gimp").exists, "GIMP to start")
    seen = session.open()
    assert seen["sections"] == ["frequent", "all"] and seen["selected"] == "GIMP", seen
    session.screenshot("launcher-apps.png")
    session.keys("Escape")


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--screenshots", type=Path, help="save the apps, the emoji and the menu here")
    options = parser.parse_args()
    for executable in ("qs", "wtype", "wl-paste", *(("grim",) if options.screenshots else ())):
        if not shutil.which(executable):
            raise SystemExit(f"{executable} is required; use nix develop")
    with tempfile.TemporaryDirectory(prefix="cxl-", dir="/tmp") as temporary:
        session = Launcher(Path(temporary))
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
    print("launcher: apps, search, menu, clipboard and emoji work with real keys and clicks")


if __name__ == "__main__":
    main()
