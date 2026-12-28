#!/usr/bin/env python3
"""Drive the dialogs over the desktop with pointer clicks and typed keys: the
Wi-Fi's code, the speed test, Tailscale, the shortcuts, changing your password
and More widgets.

The session is the Control Center's (menubar_panels.py). Scripts take the place
of what needs a radio, the internet, Hyprland or polkit: they answer as the
real ones do, and keep what they were asked.
"""
from __future__ import annotations

import json
from pathlib import Path
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
import menubar_panels  # noqa: E402

PROBE = """
    // What the dialog that is open shows, by objectName, and where on screen.
    IpcHandler {
        target: "dialog"

        function top(): var {
            return [networkOverlayLoader.item, shortcutsOverlayLoader.item, passwordLoader.item].find(one => one && one.open) ?? null;
        }
        function find(name: string): var {
            let found = null;
            const go = node => {
                if (!node || !node.visible || found)
                    return;
                if (node.objectName === name)
                    found = node;
                for (const kid of node.children || [])
                    go(kid);
            };
            const dialog = top();
            if (dialog)
                go(dialog.contentItem);
            return found;
        }
        function item(name: string): string {
            const found = find(name), dialog = top();
            if (!found)
                return "{}";
            const at = found.mapToItem(null, 0, 0);
            return JSON.stringify({ x: at.x + Math.round((dialog.outputWidth - dialog.implicitWidth) / 2), y: at.y,
                width: found.width, height: found.height, focus: found.activeFocus, enabled: found.enabled,
                text: found.text === undefined ? "" : String(found.text) });
        }
        // What the shortcuts on the sheet do, in the order they are drawn.
        function shown(): string {
            const seen = [];
            const go = node => {
                if (!node || !node.visible)
                    return;
                if (String(node.objectName).startsWith("shortcut-"))
                    seen.push(node.objectName.slice(9));
                for (const kid of node.children || [])
                    go(kid);
            };
            if (top())
                go(top().contentItem);
            return JSON.stringify(seen);
        }
        function value(name: string, property: string): string {
            const held = name === "" ? top() : find(name);
            return JSON.stringify(held && held[property] !== undefined ? held[property] : null);
        }
        function look(): string {
            const dialog = top();
            return JSON.stringify({ open: dialog !== null, name: dialog ? dialog.layerName : "", shown: dialog !== null && dialog.visible,
                settings: Settings.panelOpen, page: Settings.page });
        }
        function network(page: string, held: string): void {
            NetworkOverlayState.close();
            Object.assign(NetworkOverlayState, JSON.parse(held), { screen: Quickshell.screens[0], page: page });
            NetworkOverlayState.open = true;
        }
        function tailscale(held: string): void {
            NetworkOverlayState.openTailscale();
            Object.assign(Tailscale, JSON.parse(held));
        }
        function keys(): void { Session.openKeys(); }
        function away(on: bool): void { NetworkOverlayState.authenticationActive = on; }
        function widgets(held: string): void {
            Notes.records = ["a", "b", "c"].map(id => ({ id: id, title: id, body: id, createdAt: 1, updatedAt: 1, pinned: id !== "c" }));
            BarOverflow.items = JSON.parse(held).items;
            Popouts.openPanel("overflow", "right", undefined, Quickshell.screens[0].name);
        }
    }
"""
# Rows of a code as network-tool.py answers them, and what it was asked.
CODE = """
import json, sys
from pathlib import Path
asked = json.loads(sys.stdin.readline())
with Path(%r).open("a") as log:
    log.write(json.dumps(asked) + "\\n")
if asked["ssid"] == "Broken":
    print(json.dumps({"success": False, "error": "NetworkManager has no stored password for this profile"}))
    raise SystemExit(1)
print(json.dumps({"success": True, "matrix": ["".join("1" if (x * y + x) %% 3 else "0" for x in range(29)) for y in range(29)],
                  **({"password": "harbour-lights-42"} if asked["reveal"] else {})}))
"""
SPEED = """
import json, signal, sys, time
from pathlib import Path
log = Path(%r)
def note(word):
    with log.open("a") as out:
        out.write(word + " " + sys.argv[2] + "\\n")
def say(**row): print(json.dumps(row), flush=True)
def stop(*_):
    note("stopped")
    say(type="error", phase="canceled", error="Canceled")
    raise SystemExit(130)
signal.signal(signal.SIGTERM, stop)
note("started")
if sys.argv[2] == "broken0":
    say(type="error", phase="error", error="Could not reach Fast.com")
    raise SystemExit(1)
say(type="answer", ms=9.2)
for phase, top in (("download", 413.0), ("upload", 47.0)):
    say(type="phase", phase=phase)
    for step in range(1, 9):
        time.sleep(0.25 if sys.argv[2] == "slow0" else 0.05)
        say(type="sample", phase=phase, sample=step, samples=8, mbps=top * step / 8)
say(type="completion", downloadMbps=412.6, uploadMbps=46.8)
"""
# In polkit's place: it keeps what it was run with, and answers as told.
ALLOW = """
import json, os, sys, time
from pathlib import Path
kept = Path(%r)
kept.with_suffix(".asked").write_text(json.dumps({"argv": sys.argv, "env": dict(os.environ), "stdin": sys.stdin.read()}))
answer = json.loads(kept.read_text())
while not kept.with_suffix(".go").exists():
    time.sleep(0.05)
kept.with_suffix(".go").unlink()
sys.stdout.write(answer["says"])
raise SystemExit(answer["code"])
"""
BINDS = [(64, "Q", "Windows: Close"), (8, "TAB", "Windows: Switch to another"), (64, "C", "Clipboard: Copy"), (64, "SPACE", "Shell: Open anything"),
         (65, "grave", "Capture: Film the screen"), (0, "Print", "Capture: Part or window"), (64, "grave", "Capture: Part or window"),
         *((64, str(n % 10), f"Workspaces: Switch to workspace {n}") for n in range(1, 11)), (64, "N", "Mine: My notes")]
OLD, NEW = "the old wörd", "harbour lights 😀"


class Dialogs(menubar_panels.Panels):
    def __init__(self, base, cover):
        super().__init__(base, cover)
        self.keyboard = None
        mark = '    IpcHandler {\n        target: "software"\n'
        self.patch(self.shell / "shell.qml", (mark, PROBE + mark))
        self.asked, self.tests, self.polkit = base / "asked.log", base / "speed.log", base / "polkit.json"
        (self.shell / "scripts/network-tool.py").write_text(CODE % str(self.asked))
        (self.shell / "scripts/network-speedtest.py").write_text(SPEED % str(self.tests))
        self.script("pkexec", ALLOW % str(self.polkit))
        self.script("cybexos-password-worker", "")
        self.patch(self.shell / "Common/PasswordHelpers.js", ('"/run/wrappers/bin/pkexec"', json.dumps(str(base / "bin/pkexec"))),
                   ('"/run/current-system/sw/bin/cybexos-password-worker"', json.dumps(str(base / "bin/cybexos-password-worker"))))
        self.binds = base / "binds.json"
        self.binds.write_text(json.dumps([{"modmask": mask, "key": key, "keycode": 0, "description": text, "submap": ""} for mask, key, text in BINDS]))
        self.script("hyprctl", f"import sys\nfrom pathlib import Path\nif sys.argv[1:2] == ['binds']: print(Path({str(self.binds)!r}).read_text())\nelse: raise SystemExit(1)\n")
        self.script("wl-copy", f"import sys\nfrom pathlib import Path\nPath({str(base / 'copied')!r}).write_text(' '.join(sys.argv[1:]) + '|' + sys.stdin.read())\n")

    def answer(self, question, *args):
        return json.loads(self.ask("dialog", question, *args).splitlines()[-1])

    def look(self):
        try:
            return self.answer("look")
        except (IndexError, json.JSONDecodeError):
            return {}

    def still(self):
        """The dialog has come in and stopped growing."""
        last = []

        def there():
            now = [self.answer("item", "dialogCard"), self.answer("value", "", "present")]
            same = now == last
            last[:] = now
            return same
        self.wait(there, "the dialog to rest", timeout=10)
        time.sleep(0.35)

    def show(self, what, *args):
        # Without a keyboard on the seat no window ever has it, and each wtype
        # takes its own away again: one that only waits stays plugged in.
        if not self.keyboard:
            self.keyboard = self.start(["wtype", "-s", "600000"], "keyboard.log")
        self.ask("dialog", what, *args)
        self.wait(lambda: self.look().get("open"), "the dialog to open", timeout=10)
        self.still()

    def closed(self):
        self.wait(lambda: not self.look().get("open"), "the dialog to close", timeout=10)

    def focused(self, name):
        self.wait(lambda: self.answer("item", name).get("focus"), f"{name} to have the keyboard", timeout=10)

    def says(self, name, text):
        self.holds(name, "text", text)

    def lines(self, path, wanted):
        seen = []

        def there():
            seen[:] = path.read_text().splitlines() if path.exists() else []
            return seen == wanted
        try:
            self.wait(there, "", timeout=10)
        except AssertionError:
            raise AssertionError(f"wanted {wanted}, saw {seen}") from None


def network(name="Studio", security="WPA2", **more):
    return json.dumps({"qrInfo": {"ssid": name, "uuid": "u", "security": security, "hidden": False, **more}})


def sharing(session):
    # The code, and the password: hidden, shown, copied as a secret.
    session.show("network", "qr", network())
    session.wait(lambda: session.answer("value", "qrCode", "ready"), "the code", timeout=10)
    assert json.loads(session.asked.read_text())["reveal"] is True
    session.says("secretText", "•" * 12)
    session.screenshot("share.png")
    session.click("secretReveal")
    session.says("secretText", "harbour-lights-42")
    session.click("secretCopy")
    copied = session.base / "copied"
    session.wait(lambda: copied.exists() and copied.read_text() == "--sensitive|harbour-lights-42", "the password on the clipboard", timeout=10)
    # The keyboard reaches everything: from Close to the eye.
    session.press("-k", "Escape")
    session.closed()

    # The hotspot is the same card; an open network has no password to show.
    session.show("network", "qr", network("Laptop", hotspot=True))
    session.says("secretText", "•" * 12)
    session.press("-k", "Tab", "-k", "Tab", "-k", "Return")
    session.says("secretText", "harbour-lights-42")
    session.show("network", "qr", network("Cafe", ""))
    session.wait(lambda: session.answer("value", "qrCode", "ready"), "the open network's code", timeout=10)
    session.gone("secretText")

    # What can't be shared says why, and leads to Settings.
    session.show("network", "qr", network("Campus", "WPA2 802.1X"))
    session.gone("qrCode")
    assert "their own account" in session.read("qrError", "text")
    session.screenshot("share-enterprise.png")
    session.show("network", "qr", network("Broken"))
    session.holds("qrError", "reason", "NetworkManager has no stored password for this profile")
    session.show("network", "qr", network("Campus", "WPA2 802.1X"))
    session.click("networkSettings")
    session.closed()
    session.wait(lambda: session.look()["settings"], "Settings to open", timeout=10)


def speed(session):
    devices = [{"interfaceName": "wlan0", "type": "wifi", "label": "Wi-Fi", "place": "Studio, strong signal"},
               {"interfaceName": "slow0", "type": "ethernet", "label": "Cable", "place": "Cable, 1 Gbit/s"}]
    session.show("network", "speed", json.dumps({"interfaceName": "wlan0", "speedDevices": devices}))
    session.says("dialogNote", "Answers in 9 ms")
    # Every sample is a point of the line, after the one it starts from.
    for name, number in (("speedDownload", 412.6), ("speedUpload", 46.8)):
        assert session.read(name, "value") == number
        samples = session.read(name, "samples")
        assert len(samples) == 8 and samples[-1] == max(samples), samples
    session.screenshot("speed.png")

    # The other device, stopped halfway: what it measured so far stays.
    session.click("speed-slow0")
    session.wait(lambda: len(session.read("speedDownload", "samples") or []) >= 2, "the first samples", timeout=10)
    session.screenshot("speed-running.png")
    session.click("speedAgain")
    session.says("dialogNote", "Stopped")
    session.lines(session.tests, ["started wlan0", "started slow0", "stopped slow0"])
    assert session.read("speedUpload", "value") == -1
    # Again, and leaving ends it.
    session.click("speedAgain")
    session.wait(lambda: len(session.read("speedDownload", "samples") or []) >= 1, "it to run again", timeout=10)
    session.press("-k", "Escape")
    session.closed()
    ran = ["started wlan0", "started slow0", "stopped slow0", "started slow0", "stopped slow0"]
    session.lines(session.tests, ran)
    # Opened again and left at once, a few times: each test is ended by the
    # helper itself, which has transfers to stop.
    for _ in range(4):
        session.show("network", "speed", json.dumps({"interfaceName": "slow0", "speedDevices": devices}))
        session.wait(lambda: len(session.read("speedDownload", "samples") or []) >= 1, "it to run", timeout=10)
        session.press("-k", "Escape")
        session.closed()
        ran += ["started slow0", "stopped slow0"]
        session.lines(session.tests, ran)

    # One device has nothing to choose, and a failure says so in words.
    session.show("network", "speed", json.dumps({"interfaceName": "broken0", "speedDevices": [{**devices[0], "interfaceName": "broken0"}]}))
    session.holds("speedError", "reason", "Could not reach Fast.com")
    assert session.answer("item", "speed-broken0") == {}


def tailscale(session):
    session.show("tailscale", json.dumps({"missing": False, "statusError": "", "statusKnown": True, "backendState": "NeedsLogin"}))
    session.place("tailscaleSignIn")
    session.gone("tailscaleStop")
    session.screenshot("tailscale.png")
    session.show("tailscale", json.dumps({"authPending": True, "authUrl": "https://login.tailscale.com/a/example"}))
    session.place("tailscaleStop")
    session.click("tailscaleCopy")
    copied = session.base / "copied"
    session.wait(lambda: copied.exists() and "login.tailscale.com/a/example" in copied.read_text(), "the link on the clipboard", timeout=10)
    # While the password box is up the dialog is out of the way, not gone.
    session.ask("dialog", "away", "true")
    session.wait(lambda: not session.look()["shown"], "it to make way", timeout=10)
    session.ask("dialog", "away", "false")
    session.wait(lambda: session.look()["shown"], "it to come back", timeout=10)
    session.press("-k", "Escape")
    session.closed()


def shortcuts(session):
    session.show("keys")
    session.wait(lambda: len(session.answer("shown")) == 8, "every row", timeout=10)
    session.still()
    session.focused("shortcutsSearchLine")
    whole = session.place("dialogCard")
    session.screenshot("shortcuts.png")

    # It has the keyboard, finds by what a key does, by the key and by its group.
    count = lambda: len(session.answer("shown"))  # noqa: E731
    session.press("film")
    session.wait(lambda: session.answer("shown") == ["Film the screen"], "what films", timeout=10)
    session.still()
    small = session.place("dialogCard")
    assert small["height"] < whole["height"] and abs(small["y"] - whole["y"]) < 1, (whole, small)
    session.screenshot("shortcuts-found.png")
    session.press("-k", "Escape")
    session.wait(lambda: count() == 8, "all of them again", timeout=10)
    session.press("super q")
    session.wait(lambda: session.answer("shown") == ["Close"], "what Super+Q does", timeout=10)
    session.press("-k", "Escape", "teleport")
    session.place("shortcutsNone")
    assert session.answer("shown") == []
    # Escape empties the line first, then closes it.
    session.press("-k", "Escape")
    session.wait(lambda: count() == 8, "all of them again", timeout=10)
    session.press("-k", "Escape")
    session.closed()

    # The next opening reads them again; a list that can't be read keeps the
    # one there was. The button at the top leads to where they are changed.
    session.show("keys")
    session.click("shortcutsEdit")
    session.closed()
    session.wait(lambda: session.look()["settings"], "Settings to open", timeout=10)


def password(session):
    session.polkit.write_text(json.dumps({"says": json.dumps({"success": False, "error": "The current login password is incorrect. No password was changed"}), "code": 1}))
    asked, go = session.polkit.with_suffix(".asked"), session.polkit.with_suffix(".go")

    def kept():
        """Emptied as they are sent, and nowhere else since."""
        assert session.read("passwordNow", "text") in ("", None) and session.read("passwordNext", "text") in ("", None)
        for path in [session.base / "qs.log", *session.home.rglob("*"), *session.runtime.rglob("*")]:
            if path.is_file():
                held = path.read_bytes()
                assert OLD.encode() not in held and NEW.encode() not in held, path

    if not session.keyboard:
        session.keyboard = session.start(["wtype", "-s", "600000"], "keyboard.log")
    session.ask("password", "open")
    session.wait(lambda: session.look().get("name") == "qs-password", "the dialog to open", timeout=10)
    session.still()
    # Too little: it says what is missing and asks nobody anything.
    session.press("-k", "Tab", "short", "-k", "Return")
    session.says("dialogNote", "Type the one you have now as well")
    session.press(OLD, "-k", "Return")
    session.says("dialogNote", "8 letters or more")
    session.press("-k", "BackSpace", "-k", "BackSpace", "-k", "BackSpace", "-k", "BackSpace", "-k", "BackSpace", NEW)
    session.says("dialogNote", "Long enough")
    session.screenshot("password.png")
    session.click("passwordReveal")
    assert session.read("passwordNext", "text") == NEW and not asked.exists()

    # On its way: both go to the worker's stdin and nowhere else, and it stays.
    session.click("passwordChange")
    seen = json.loads(session.wait(lambda: asked.exists() and asked.read_text(), "the worker", timeout=10))
    assert json.loads(seen["stdin"]) == {"current": OLD, "new": NEW} and seen["stdin"].isascii()
    assert seen["argv"][1:] == [str(session.base / "bin/cybexos-password-worker")]
    assert not any(OLD in value or NEW in value for value in [*seen["argv"], *seen["env"].values()])
    asked.unlink()
    kept()
    session.says("dialogNote", "Changing it. This takes a moment…")
    session.press("-k", "Escape")
    time.sleep(0.4)
    assert session.look()["open"], "it left while the password was being changed"
    session.screenshot("password-working.png")
    go.touch()
    session.says("passwordAnswer", "The first one isn't the password you have now. Nothing was changed.")
    session.wait(lambda: session.answer("item", "passwordNow").get("enabled"), "the lines again", timeout=10)
    session.screenshot("password-wrong.png")

    # Turned down: no answer from the worker at all.
    session.polkit.write_text(json.dumps({"says": "", "code": 126}))
    session.press(OLD, "-k", "Return", NEW, "-k", "Return")
    session.wait(asked.exists, "the worker", timeout=10)
    go.touch()
    session.says("passwordAnswer", "It wasn't allowed, so nothing was changed.")
    asked.unlink()

    session.polkit.write_text(json.dumps({"says": json.dumps({"success": True, "message": "Your login and disk password have been changed."}), "code": 0}))
    session.press(OLD, "-k", "Return", NEW, "-k", "Return")
    session.wait(asked.exists, "the worker", timeout=10)
    asked.unlink()
    go.touch()
    session.says("passwordAnswer", "Your password is changed, for signing in and for the disk.")
    session.focused("passwordDone")
    session.screenshot("password-done.png")
    kept()
    session.press("-k", "Return")
    session.closed()


def widgets(session):
    items = [{"id": "weather", "label": "Weather", "panel": "weather"}, {"id": "notes", "label": "Notes", "panel": "notes"},
             {"id": "vol", "label": "Volume", "panel": "audio"}, {"id": "usage", "label": "Model usage", "panel": ""}]
    panel = lambda question, *args: json.loads(session.ask("panel", question, *args).splitlines()[-1])  # noqa: E731
    session.ask("panel", "weather", "true")
    session.ask("dialog", "widgets", json.dumps({"items": items}))
    session.wait(lambda: panel("look").get("name") == "overflow" and panel("item", "more-usage"), "the panel", timeout=10)
    time.sleep(0.8)
    said = {name: panel("item", f"more-{name}-says").get("text", "") for name in ("weather", "notes", "vol", "usage")}
    assert said == {"weather": "6°, rain", "notes": "2 pinned", "vol": "WH-1000XM6 headphones, 46", "usage": ""}, said
    tiles = [panel("item", f"more-{name}") for name in ("weather", "notes", "vol", "usage")]
    assert tiles[0]["y"] == tiles[1]["y"] and tiles[2]["y"] == tiles[3]["y"] > tiles[0]["y"] and tiles[0]["x"] == tiles[2]["x"], tiles
    session.screenshot("more-widgets.png")
    # A widget opens what it opens on the menubar; one without a panel, and
    # the button at the top, open the menubar's page in Settings.
    session.travel(tiles[1]["x"] + 40, tiles[1]["y"] + 20)
    session.pointer.button(True)
    session.pointer.button(False)
    session.wait(lambda: panel("look").get("name") == "notes", "Notes", timeout=10)
    session.ask("dialog", "widgets", json.dumps({"items": items}))
    session.wait(lambda: panel("item", "moreSettings"), "the panel again", timeout=10)
    time.sleep(0.8)
    button = panel("item", "moreSettings")
    session.travel(button["x"] + 10, button["y"] + 10)
    session.pointer.button(True)
    session.pointer.button(False)
    session.wait(lambda: session.look()["settings"], "Settings to open", timeout=10)
    assert session.look()["page"] == "bar"


# Each in a session of its own, so they run side by side.
PARTS = {part.__name__: part for part in (sharing, speed, tailscale, shortcuts, password, widgets)}

if __name__ == "__main__":
    menubar_panels.main(PARTS, __file__, __doc__, Dialogs)
