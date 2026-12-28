#!/usr/bin/env python3
"""Drive the real Capture and Dictations windows with clicks and typed keys.

The session is the Control Center's (control-center.py). Captures are files in
its home; a recording is a process with the recorder's name and the state files
assets/scripts/screen-record keeps, which the stand-in script of that name ends
as the real one does. Dictations are in the shell's own history file, and its
own helper (scripts/dictation.py) changes them there; only typing and the
clipboard are written down instead of done.
"""
from __future__ import annotations

import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
_spec = importlib.util.spec_from_file_location("control_center", ROOT / "tests/control-center.py")
control_center = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(control_center)

# Added to shell.qml: what a window shows and where it is on the screen.
PROBE = """
    IpcHandler {
        target: "desk"

        function top(name: string): var {
            return name === "capture" ? captureStudioLoader.item : name === "history" ? dictations : offer;
        }
        function walk(node, visit): bool {
            if (!node || !node.visible)
                return false;
            if (visit(node))
                return true;
            const kids = node.children || [];
            for (let i = 0; i < kids.length; i++)
                if (walk(kids[i], visit))
                    return true;
            return false;
        }
        function find(where: string, name: string): var {
            let found = null;
            if (top(where) && top(where).visible)
                walk(top(where).contentItem, node => {
                    if (node.objectName === name)
                        found = node;
                    return found !== null;
                });
            return found;
        }
        function item(where: string, name: string): string {
            const found = find(where, name);
            if (!found)
                return "{}";
            const window = top(where);
            const at = found.mapToItem(null, 0, 0);
            // Where the layer lies: Capture's is the whole screen, the
            // history hangs in a corner and the offer stands at the bottom.
            const x = where === "capture" ? 0 : where === "history" ? 1440 - window.width - window.margins.right : (1440 - window.width) / 2;
            const y = where === "capture" ? 0 : where === "history" ? window.margins.top : 900 - window.height - window.margins.bottom;
            return JSON.stringify({ x: at.x + x, y: at.y + y, width: found.width, height: found.height, focus: found.activeFocus,
                text: found.text === undefined ? "" : String(found.text), shown: found.opacity });
        }
        function value(where: string, name: string, property: string): string {
            const found = find(where, name);
            const held = found ? found[property] : undefined;
            return JSON.stringify(held === undefined ? null : held);
        }
        // The dictations drawn, from top to bottom.
        function drawn(): string {
            const seen = [];
            if (dictations.visible)
                walk(dictations.contentItem, node => {
                    if (/^dictation-[a-z0-9]+$/.test(node.objectName) && node.height > 0)
                        seen.push([node.mapToItem(null, 0, 0).y, node.objectName.slice(10)]);
                    return false;
                });
            return JSON.stringify(seen.sort((a, b) => a[0] - b[0]).map(row => row[1]));
        }
        function set(key: string, value: string): void { Settings.set(key, JSON.parse(value)); }
        function offer(on: bool): void { Dictation.offerShown = on; }
        function state(): string {
            return JSON.stringify({ capture: CaptureStudio.open, leaving: CaptureStudio.leaving, recording: Recorder.active, history: Dictation.historyOpen,
                offer: Dictation.offerShown, corrections: Settings.modOpts.indicators.dictationCorrections,
                second: Settings.modOpts.indicators.dictationSecondaryLanguage });
        }
    }
"""
RECORDER = """
import ctypes, signal, sys, time
ctypes.CDLL(None).prctl(15, b"wf-recorder", 0, 0, 0)
signal.signal(signal.SIGINT, lambda *_: sys.exit(0))
until = time.time() + 90
while time.time() < until:
    busy = time.time() + 0.03
    while time.time() < busy:
        pass
    time.sleep(0.02)
"""
# As the real one ends a recording.
STOP = """
import os, signal, sys
from pathlib import Path
state = Path(os.environ["XDG_RUNTIME_DIR"]) / "screen-record"
with open(%r, "a") as done:
    done.write("screen-record " + " ".join(sys.argv[1:]) + "\\n")
if sys.argv[1:] == ["--encoder"]:
    print("wf-recorder software")
elif (state / "wf-recorder.pid").exists():
    os.kill(int((state / "wf-recorder.pid").read_text()), signal.SIGINT)
    for name in state.iterdir():
        name.unlink()
"""
FFMPEG = """
import shutil, sys
print("  Duration: 00:01:05.20, start: 0.000000", file=sys.stderr)
shutil.copyfile(%r, sys.argv[-1])
"""


def dictation(identifier, days, clock, app, app_class, text, status="typed", **more):
    now = time.localtime(time.time())
    hour, minute = clock
    at = time.mktime((now.tm_year, now.tm_mon, now.tm_mday - days, hour, minute, 0, 0, 0, -1))
    return {"id": identifier, "time": at, "app": app, "appClass": app_class, "text": text, "original": text,
            "words": len(text.split()), "tidy": "off", "status": status, "audio": False, **more}


MANY = 2000
HELD = "The new build works here, I'll release it tonight."
LONG = " ".join(["This one went on for a while, because I was thinking out loud."] * 12)
KEPT = [dictation("invoice", 0, (0, 2), "Thunderbird", "thunderbird", "The invoice is right, but could you deliver on Friday?"),
        dictation("build", 0, (0, 1), "Slack", "slack", HELD, "failed"),
        dictation("hours", 1, (12, 16), "Visual Studio Code", "code", "Fade the hours at their edges."),
        dictation("speakers", 1, (9, 41), "Firefox", "firefox", "Best small speakers for a studio"),
        dictation("long", 3, (16, 20), "", "", LONG)]


class Desk(control_center.ControlCenter):
    def __init__(self, base, cover):
        super().__init__(base, cover)
        entry = self.shell / "shell.qml"
        self.patch(entry, ('    IpcHandler {\n        target: "software"\n', PROBE + '    IpcHandler {\n        target: "software"\n'),
                   ("    DictationOffer {}\n", "    DictationOffer { id: offer }\n"), ("    DictationHistory {}\n", "    DictationHistory { id: dictations }\n"))
        self.patch(self.shell / "Common/Dictation.qml", ("    readonly property bool available: Settings.developerToolsConfigured && cpuSupported\n",
                                                         "    readonly property bool available: true\n"))
        self.script("screen-record", STOP % str(self.done))
        for name in ("omasnap", "wl-copy", "gio", "xdg-open"):
            self.script(name, f"""
import os, sys
from pathlib import Path
with open({str(self.done)!r}, "a") as done:
    done.write({name!r} + " " + " ".join(sys.argv[1:]) + "\\n")
if sys.argv[1:3] == ["trash", "--"]:
    for path in sys.argv[3:]:
        os.unlink(path)
""")
        picture = base / "picture.png"
        shutil.copyfile(ROOT / "docs/measurements/settings-2026-12-27/compact-after.png", picture)
        self.script("ffmpeg", FFMPEG % str(picture))
        self.shots, self.films = self.home / "Pictures/Screenshots", self.home / "Videos/Screen Recordings"
        for number, path in enumerate((self.shots / "newest.png", self.films / "film.mp4", self.shots / "older.png")):
            path.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(picture, path)
            os.utime(path, (time.time() - 60 * (number + 1),) * 2)
        self.file = self.home / ".local/state/cybexos/dictation/history.json"
        self.file.parent.mkdir(parents=True)
        entries = KEPT if sys.argv[sys.argv.index("--part") + 1] != "many" else [
            dictation(f"n{number}", 1 + number // 80, (23 - number % 80 // 4, 59 - number % 4), "Notes", "", f"This is number {number}.") for number in range(MANY)]
        self.file.write_text(json.dumps({"version": 1, "entries": entries}))
        (self.file.parent / "learned.json").write_text(json.dumps({"counts": {"cyber\0Cybex": 2}}))
        self.where = ""
        if sys.argv[sys.argv.index("--part") + 1] == "early":
            self.patch(entry, ("        _warmComponents = compiled;\n", "        _warmComponents = compiled;\n        CaptureStudio.show();\n"))

    def look(self):
        # Asked for by the rig to know that the shell runs.
        try:
            return json.loads(self.ask("desk", "state").splitlines()[-1])
        except (IndexError, json.JSONDecodeError, subprocess.TimeoutExpired):
            return {}

    def still(self):
        """What is asked about has stopped moving."""
        last = []

        def there():
            now = [self.item(name).get("y") for name in ("captureHead", "dictationsHead", "offerGo")]
            same = now == last
            last[:] = now
            return same
        self.wait(there, "the window to rest", timeout=10)
        time.sleep(0.25)

    def item(self, name):
        try:
            return json.loads(self.ask("desk", "item", self.where, name).splitlines()[-1])
        except (IndexError, json.JSONDecodeError):
            return {}

    def place(self, name):
        return self.wait(lambda: self.item(name), f"{name} to be there", timeout=10)

    def gone(self, name):
        self.wait(lambda: not self.item(name), f"{name} to go", timeout=10)

    def says(self, name, value, wanted):
        seen = []

        def there():
            seen[:] = [json.loads(self.ask("desk", "value", self.where, name, value).splitlines()[-1])]
            return seen[0] is not None and wanted(seen[0]) if callable(wanted) else seen[0] == wanted
        try:
            self.wait(there, "", timeout=10)
        except AssertionError:
            raise AssertionError(f"{name}.{value}: wanted {wanted}, saw {seen}") from None

    def focused(self, name):
        self.wait(lambda: self.item(name).get("focus"), f"{name} to have the keyboard", timeout=10)

    def over(self, name):
        self.still()
        item = self.place(name)
        self.travel(item["x"] + item["width"] / 2, item["y"] + item["height"] / 2)

    def show(self, where):
        # Without a keyboard on the seat no window ever has it, and each wtype
        # takes its own away again: one that only waits stays plugged in.
        if not self.where:
            self.start(["wtype", "-s", "600000"], "keyboard.log")
        self.where = where
        self.travel(720, 890)
        self.ask(*{"capture": ("capture", "open"), "history": ("dictation", "history"), "offer": ("desk", "offer", "true")}[where])
        self.until(f"{where} to open", **{where: True})
        self.still()

    def drawn(self, *wanted):
        seen = []

        def there():
            seen[:] = json.loads(self.ask("desk", "drawn").splitlines()[-1])
            return seen == list(wanted)
        try:
            self.wait(there, "", timeout=10)
        except AssertionError:
            raise AssertionError(f"wanted {wanted}, saw {seen}") from None

    def kept(self, what, wanted):
        seen = []

        def there():
            seen[:] = json.loads(self.file.read_text())["entries"]
            return wanted({entry["id"]: entry for entry in seen})
        try:
            self.wait(there, "", timeout=10)
        except AssertionError:
            raise AssertionError(f"{what}: {json.dumps(seen, indent=1)}") from None

    def record(self, mode, seconds):
        recorder = subprocess.Popen([sys.executable, "-c", RECORDER], start_new_session=True)
        self.processes.append(recorder)
        self.wait(lambda: Path(f"/proc/{recorder.pid}/comm").read_text().strip() == "wf-recorder", "the recorder")
        state = self.runtime / "screen-record"
        state.mkdir(mode=0o700, exist_ok=True)
        film = self.films / "now.mp4"
        film.write_bytes(b"not a film yet")
        ticks = Path(f"/proc/{recorder.pid}/stat").read_text().rsplit(") ", 1)[1].split()[19]
        for name, value in (("output-file", film), ("mode", mode), ("started-at", int(time.time()) - seconds),
                            ("wf-recorder.start-ticks", ticks), ("wf-recorder.pid", recorder.pid)):
            (state / f"{name}.tmp").write_text(f"{value}\n")
            (state / f"{name}.tmp").rename(state / name)
        self.until("the recording", recording=True)


def early(session):
    """Asked for while the shell still compiles that window in the background, right after signing in."""
    session.where = "capture"
    session.says("captureHead", "detail", "Kept in Pictures › Screenshots")


def capturing(session):
    # What there is to capture with, and where it goes.
    session.show("capture")
    session.says("captureHead", "detail", "Kept in Pictures › Screenshots")
    session.says("capture-screenshot-fullscreen", "keys", ["Shift", "Print"])
    session.says("capture-screen-record-webcam", "note", "From your camera")
    # Software encoding is said where filming starts, in plain words.
    session.says("capture-screen-record", "caution", lambda words: "processor" in words)
    session.screenshot("capture.png")

    # The arrows go through the tiles to what was captured, and back.
    session.focused("capture-screenshot-region")
    session.press("-k", "Right", "-k", "Down")
    session.focused("capture-screen-record-webcam")
    session.press("-k", "Right", "-k", "Down")
    session.focused("captured-0")
    session.press("-k", "Right", "-k", "Tab")
    session.focused("captured-1-copy")
    session.screenshot("capture-keys.png")
    session.press("-k", "Escape")
    session.until("Escape to close it", capture=False, leaving=False)

    # A tile starts its tool once the window is gone.
    session.show("capture")
    session.click("capture-screen-ocr")
    session.until("the window to make way", capture=False)
    session.ran("screen-ocr ")
    session.show("capture")
    session.press("-k", "Return")
    session.ran("screenshot region")


def lately(session):
    session.show("capture")
    # The film brings its still and its length, a moment after the list.
    session.says("captured-1", "length", "1:05")
    session.says("captured-1", "picture", lambda url: url.endswith(".65.jpg"))
    assert session.item("captured-3") == {}, "only what there is"
    session.over("captured-0")
    session.screenshot("capture-hover.png")
    session.click("captured-0-copy")
    session.says("captureHead", "detail", "Copied")
    session.ran("wl-copy --type image/png")
    session.click("captured-1-copy")
    session.ran(f"wl-copy --type text/uri-list -- file://{str(session.films).replace(' ', '%20')}/film.mp4")
    session.says("captureHead", "detail", "Kept in Pictures › Screenshots")

    session.click("captured-0-bin")
    session.says("captureHead", "detail", "In the bin")
    session.says("captured-0", "length", "1:05")
    session.wait(lambda: not (session.shots / "newest.png").exists(), "the picture to be in the bin", timeout=10)
    session.gone("captured-2")

    # A press anywhere on it opens it: a picture in the editor.
    session.click("captured-1", y=0.9)
    session.until("the window to make way", capture=False)
    session.ran(f"omasnap {session.shots}/older.png")
    session.show("capture")
    session.click("captured-0-open")
    session.ran(f"gio open -- {session.films}/film.mp4")


def recording(session):
    session.show("capture")
    tall = session.place("captureHead")["y"]
    session.record("screen", 754)
    session.says("captureHead", "detail", "Recording the whole screen, without sound")
    session.says("captureTime", "text", lambda text: text.startswith("12:3"))
    assert session.place("captureHead")["y"] < tall, "it makes room above the tiles"
    # The film being made is not among the finished ones.
    session.says("captured-0", "name", lambda name: name.startswith("Screenshot"))
    session.screenshot("capture-recording.png")
    session.click("captureStop")
    session.until("the recording to end", recording=False, capture=True)
    session.ran("screen-record ")
    session.gone("captureTime")
    session.says("captured-0", "length", "1:05")
    session.says("captureHead", "detail", "Kept in Pictures › Screenshots")


def dictations(session):
    session.show("history")
    session.drawn("invoice", "build", "hours", "speakers", "long")
    session.says("dictation-build", "untyped", True)
    session.place("dictation-build-untyped")
    session.screenshot("dictations.png")

    # The suggestion, answered once.
    session.click("dictationYes")
    session.until("the correction", corrections=[{"heard": "cyber", "write": "Cybex"}])
    session.gone("dictationSuggestion")

    # Changed where it is.
    session.over("dictation-invoice")
    session.screenshot("dictations-hover.png")
    session.click("dictation-invoice-change")
    session.focused("dictation-invoice-editor")
    session.press("-M", "ctrl", "a", "-m", "ctrl", "Deliver on Friday, please")
    session.screenshot("dictations-change.png")
    session.press("-k", "Escape")
    session.gone("dictation-invoice-editor")
    session.kept("nothing changed", lambda entries: entries["invoice"]["text"].startswith("The invoice"))
    session.click("dictation-invoice-change")
    session.focused("dictation-invoice-editor")
    session.press("-M", "ctrl", "a", "-m", "ctrl", "Deliver on Friday, please", "-k", "Return")
    session.kept("the new words", lambda entries: entries["invoice"]["text"] == "Deliver on Friday, please" and entries["invoice"]["words"] == 4)

    # Deleted, and back again; then for good once the panel has closed.
    session.click("dictation-hours-delete")
    session.click("dictation-hours-undo")
    session.gone("dictation-hours-undo")
    session.click("dictation-hours-delete")
    session.place("dictation-hours-undo")
    session.screenshot("dictations-deleted.png")
    session.kept("not gone yet", lambda entries: "hours" in entries)
    session.click("dictation-build-copy")
    session.ran("wl-copy ")
    session.press("-k", "Escape")
    session.until("the panel to close", history=False)
    session.kept("gone for good", lambda entries: list(entries) == ["invoice", "build", "speakers", "long"])


def reading(session):
    # The keyboard alone: down the list, into a long one, and Clear at the end.
    session.show("history")
    session.press("-k", "Down", "-k", "Down")
    session.focused("dictation-build")
    session.press("-k", "End")
    session.focused("dictation-long")
    short = session.place("dictation-long")["height"]
    session.press("-k", "Return")
    session.says("dictation-long", "height", lambda height: height > short + 60)
    session.press("-k", "Return")
    session.says("dictation-long", "height", short)

    # Typing searches; Escape takes back the search first.
    session.press("spea")
    session.drawn("speakers")
    session.says("dictationQuery", "text", "spea")
    session.screenshot("dictations-search.png")
    session.press("xx")
    session.says("dictationsQuiet", "text", "No dictation has “speaxx” in it")
    session.press("-k", "Escape")
    session.gone("dictationQuery")
    session.until("the panel to stay", history=True)

    session.press("-k", "End")
    session.focused("dictation-long")
    session.press("-k", "Down")
    session.click("dictationsClear")
    session.press("-k", "Escape")
    session.gone("dictationsKeep")
    session.click("dictationsClear")
    session.screenshot("dictations-clear.png")
    session.click("dictationsClear")
    session.kept("all gone", lambda entries: entries == {})
    session.says("dictationsQuiet", "text", lambda text: text.startswith("No dictations yet"))

    # The offer, in the same family: a second language, then not now.
    session.press("-k", "Escape")
    session.show("offer")
    session.click("offer-language-nl")
    session.until("Dutch as well", second="nl")
    session.screenshot("offer.png")
    session.click("offerLater")
    session.until("the offer to go", offer=False)


def many(session):
    # Two thousand of them: only those in view are made, and all are in reach.
    session.show("history")
    drawn = json.loads(session.ask("desk", "drawn").splitlines()[-1])
    assert drawn[0] == "n0" and len(drawn) < 40, drawn
    session.press("-k", "End")
    session.focused(f"dictation-n{MANY - 1}")
    session.click("dictationsClear")
    session.press("-k", "Escape")
    session.press("-k", "Home")
    session.focused("dictation-n0")
    session.press(f"number {MANY - 7}")
    session.drawn(f"n{MANY - 7}")
    session.press("-k", "Return")
    session.focused(f"dictation-n{MANY - 7}")


PARTS = {part.__name__: part for part in (early, capturing, lately, recording, dictations, reading, many)}

if __name__ == "__main__":
    control_center.main(PARTS, Desk, __file__, __doc__)
