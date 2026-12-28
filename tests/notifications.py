#!/usr/bin/env python3
"""Drive the real messages on the desktop with notify-send, the pointer and typed keys.

The whole shell runs under a private headless Sway, in the Control Center
test's session (control-center.py), whose stand-in battery can run empty.
Messages come from the real notify-send, as an app's do, and what a click tells
the sender is read from what notify-send prints. Files a message is about lie
in the session's own home, with a bin of its own.
"""
from __future__ import annotations

import importlib.util
import json
from pathlib import Path
import shutil
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
_spec = importlib.util.spec_from_file_location("control_center", ROOT / "tests/control-center.py")
control_center = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(control_center)
ICONS = ROOT / "desktop/software/icons"

# What the messages show and where, in output coordinates.
PROBE = """
            IpcHandler {
                target: "toasts"

                function walk(node, visit): bool {
                    if (!node || !node.visible || node.opacity === 0)
                        return false;
                    if (visit(node))
                        return true;
                    const kids = node.children || [];
                    for (let i = 0; i < kids.length; i++)
                        if (walk(kids[i], visit))
                            return true;
                    return false;
                }
                // The first shown item with this name, text or label.
                function item(name: string): string {
                    let found = null;
                    walk(root.contentItem, node => {
                        if (node.objectName === name || node.text === name || node.label === name || node.accessibleName === name)
                            found = node;
                        return found !== null;
                    });
                    if (!found)
                        return "{}";
                    const at = found.mapToItem(null, 0, 0);
                    const top = root.onTop ? root.margins.top : root.outputHeight - root.margins.bottom - root.height;
                    return JSON.stringify({ x: at.x + (root.onLeft ? 0 : root.outputWidth - root.width), y: at.y + top,
                        width: found.width, height: found.height, focus: found.activeFocus });
                }
                function look(): string {
                    const words = [], cards = [];
                    walk(root.contentItem, node => {
                        if (typeof node.text === "string" && node.text !== "" && node.label === undefined)
                            words.push(node.text);
                        if (node.replyField !== undefined && !node.nested)
                            cards.push(Math.round(node.height));
                        return false;
                    });
                    return JSON.stringify({ words: words, cards: cards, toasts: Notifs.toasts.length, count: Notifs.count,
                        typing: root.typist !== null, urgent: Notifs.toasts.filter(entry => entry.urgency === 2).length,
                        profile: PowerProfileState.profile, waiting: root.overflowCount, dark: Theme.dark,
                        bus: Quickshell.env("DBUS_SESSION_BUS_ADDRESS") });
                }
                function set(key: string, value: string): void { Settings.set(key, JSON.parse(value)); }
                function clear(): void { Notifs.clearAll(); }
                function focus(on: bool): void { Notifs.setDnd(on); }
                function battery(percent: real, plugged: bool): void {
                    Battery.percent = percent;
                    Battery.pluggedIn = plugged;
                }
            }

"""


class Messages(control_center.ControlCenter):
    def __init__(self, base, cover):
        super().__init__(base, cover)
        self.patch(self.shell / "NotificationToasts.qml", ("import Quickshell.Hyprland\n", "import Quickshell.Hyprland\nimport Quickshell.Io\n"),
                   ("            property real now: Date.now()\n", PROBE + "            property real now: Date.now()\n"))
        self.senders = []
        # What the shell starts for a file; the file manager is a script that writes down what it was asked.
        self.script("cybexos-launch", "import os, sys\nwords = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]\nos.execvp(words[0], words)\n")
        self.script("gdbus", f"import sys\nopen({str(self.done)!r}, 'a').write(' '.join(sys.argv[1:]) + '\\n')\n")

    def send(self, *words):
        """An app's message; returns the running notify-send, which prints what was chosen."""
        sender = subprocess.Popen(["notify-send", *map(str, words)], env=self.bus(), stdout=subprocess.PIPE, text=True)
        self.senders.append(sender)
        return sender

    def bus(self):
        """The environment of the shell's own session bus, which it started on: never the bus this runs on."""
        address = self.look().get("bus", "")
        assert address and address != self.env.get("DBUS_SESSION_BUS_ADDRESS"), address
        return {**self.env, "DBUS_SESSION_BUS_ADDRESS": address}

    def look(self):
        try:
            return json.loads(self.ask("toasts", "look").splitlines()[-1])
        except (IndexError, json.JSONDecodeError, subprocess.TimeoutExpired):
            return {}

    def place(self, name):
        def there():
            try:
                return json.loads(self.ask("toasts", "item", name).splitlines()[-1])
            except (IndexError, json.JSONDecodeError):
                return {}
        return self.wait(there, f"{name!r} to be there", timeout=10)

    def still(self):
        """The cards have stopped moving: the same places twice in a row."""
        last = []

        def there():
            seen = self.look()
            now = [seen.get("cards"), seen.get("words")]
            same = now == last
            last[:] = now
            return same
        self.wait(there, "the cards to rest", timeout=10)
        time.sleep(0.4)

    def says(self, *words, without=()):
        """All of these are to be read, and none of `without`."""
        self.until(f"{words} without {without}", words=lambda seen: seen is not None and all(word in seen for word in words)
                   and not any(word in seen for word in without))

    def clear(self):
        self.travel(720, 899)
        self.ask("toasts", "clear")
        self.until("an empty desktop", toasts=0, count=0)
        time.sleep(0.6)

    def chosen(self, sender):
        return sender.communicate(timeout=10)[0].strip()

    def stop(self):
        for sender in self.senders:
            sender.kill()
        super().stop()


def icon(name):
    return f"--icon={ICONS}/{name}.png"


def replies(session):
    """A reply typed in the message reaches its app, and nothing else takes the keyboard."""
    monitor = session.start(["dbus-monitor", "--session", "interface='org.freedesktop.Notifications',member='NotificationReplied'"],
                            "replies.log", {"DBUS_SESSION_BUS_ADDRESS": session.bus()["DBUS_SESSION_BUS_ADDRESS"]})
    session.send("--app-name=Slack", icon("slack"), "--action=inline-reply=Reply", "Eva in #release", "The new build is up. Can you try it?")
    session.says("Eva in #release", "Slack", "Reply to Eva")
    session.still()
    session.screenshot("reply.png")
    # The pointer on it changes nothing but the time.
    before = session.look()["cards"]
    session.click("Eva in #release", button=0x112)
    session.until("the × in the time's place", cards=before)
    assert session.place("Dismiss notification from Slack")["width"] > 0
    assert not session.look()["typing"], "a message took the keyboard by itself"
    session.click("Reply to Eva")
    session.until("the field to have the keyboard", typing=True)
    session.press("Not yet")
    session.press("-k", "Escape")
    session.until("Escape to give the keyboard back", typing=False, toasts=1)
    session.click("send", x=-3)
    session.until("the field again", typing=True)
    session.press("-M", "ctrl", "a", "-m", "ctrl", "I am on it")
    if session.screenshots:
        # The keyboard is gone with wtype, and the field's edge with it: one that stays for the picture.
        keyboard = subprocess.Popen(["wtype", "-s", "2500"], env=session.env)
        session.screenshot("reply-typing.png")
        keyboard.wait(timeout=10)
    session.press("-k", "Return")
    session.until("the message to be answered and gone", toasts=0, typing=False, count=1)
    session.wait(lambda: '"I am on it"' in (session.base / "replies.log").read_text(), "the app to be told")
    monitor.terminate()


def codes(session):
    """A code is the content; Copy puts it on the clipboard, More shows the whole text."""
    session.send("--app-name=Messages", "Your GitHub code", "418206 is your verification code. It works for 10 minutes.")
    session.says("Your GitHub code", "418 206", "Messages", without=("418206 is your verification code. It works for 10 minutes.",))
    session.click("Copy")
    session.place("Copied")
    paste = subprocess.run(["wl-paste", "-n"], env=session.env, capture_output=True, text=True, timeout=10).stdout
    assert paste == "418206", paste
    session.click("Your GitHub code", button=0x112)
    session.click("More actions")
    session.says("418206 is your verification code. It works for 10 minutes.")
    session.screenshot("code-more.png")
    # Snoozing its app is there too, and holds the next one back.
    session.click("Snooze 1 hour")
    session.until("the snoozed app's message to go", toasts=0, count=1)
    session.send("--app-name=Messages", "Another one", "Not now.")
    session.until("the next one only in the list", toasts=0, count=2)


def files(session):
    """A screenshot: its picture, its editor, its folder, and the bin with a way back."""
    folder = session.home / "Pictures/Screenshots"
    folder.mkdir(parents=True)
    shot = folder / "2026-12-28 at 11.02.png"
    shutil.copyfile(ICONS / "slack.png", shot)
    session.send("--app-name=Files", icon("thunar"), "--hint=int:value:64", "Copying 1,204 photos", "About 3 minutes left")
    session.says("Copying 1,204 photos", "64%", without=("Files", "now"))
    sender = session.send("--app-name=Screenshot", f"--icon={shot}", "--action=default=Edit", "--action=0=Edit", "Screenshot saved", "Copied, and in Pictures")
    session.says("Screenshot saved", "Copied, and in Pictures", without=("Screenshot", "now"))
    session.still()
    session.screenshot("screenshot.png")
    below = session.place("Copying 1,204 photos")["y"]
    session.click("Move to the bin")
    session.says("In the bin", shot.name, without=("Edit",))
    assert not shot.exists() and (session.home / ".local/share/Trash/files" / shot.name).exists()
    # Without its picture the card is smaller, and the next one moves up to it.
    session.wait(lambda: session.place("Copying 1,204 photos")["y"] < below - 80, "the next message to close up", timeout=6)
    session.still()
    session.screenshot("bin.png")
    session.click("Undo")
    session.says("Screenshot saved", without=("In the bin",))
    assert shot.exists()
    session.wait(lambda: abs(session.place("Copying 1,204 photos")["y"] - below) < 2, "the picture to be back", timeout=6)
    session.click("Show")
    session.wait(lambda: session.done.exists() and "ShowItems ['file://" in session.done.read_text(), "the file manager to be asked")
    assert "2026-12-28%20at%2011.02.png" in session.done.read_text()
    session.until("the message to go to the list", toasts=1, count=2)
    session.clear()
    assert session.chosen(sender) == ""
    sender = session.send("--app-name=Screenshot", f"--icon={shot}", "--action=default=Edit", "--action=0=Edit", "Screenshot saved", "Copied, and in Pictures")
    session.click("Edit")
    assert session.chosen(sender) == "0"
    # A picture that can't be read, found out while the card still flies in:
    # the icon takes its place, and the next message closes up to it.
    session.clear()
    broken = folder / "broken.png"
    broken.write_text("not a picture")
    session.send("--app-name=Files", icon("thunar"), "Copied", "1,204 photos")
    session.says("Copied")
    session.still()
    session.send("--app-name=Screenshot", f"--icon={broken}", "Screenshot saved", "In Pictures")
    session.says("Screenshot saved", "In Pictures", "Screenshot")
    time.sleep(1)
    # Its card is the taller of the two: it has buttons.
    top, height = session.place("Screenshot saved")["y"], max(session.look()["cards"])
    gap = session.place("Copied")["y"] - top - height
    assert 0 < gap < 30, f"{gap} px of nothing between two messages"


def stacks(session):
    """Several messages from one app are one card, and nothing opens because the pointer passes."""
    for title, text in (("Running club", "Tomorrow at 9:00, usual spot"), ("Mum", "Call me when you can"), ("Tom", "Are you coming to the match tonight?")):
        session.send("--app-name=Signal", icon("signal"), title, text)
        session.says(text)
    session.says("Tom, and 2 more", "Signal", without=("Mum", "Running club"))
    session.still()
    session.screenshot("stack.png")
    before = session.look()["cards"]
    session.click("Tom, and 2 more", button=0x112)
    time.sleep(0.6)
    assert session.look()["cards"] == before, "the stack opened under the pointer"
    session.click("Show all 3")
    session.says("Tom, and 2 more", "Mum", "Running club")
    session.still()
    session.screenshot("stack-open.png")
    # A row goes by its own ×; the rest stays.
    session.click("Mum", button=0x112)
    session.click("Mum", x=0, y=0.5, button=0x112)
    row = session.place("Mum")
    session.travel(row["x"] + 20, row["y"] + 8)
    session.click("Dismiss notification from Signal")
    session.says("Tom, and 1 more", "Running club", without=("Mum",))
    # Closed again, and its body opens it as its button does.
    session.click("Show one")
    session.says("Tom, and 1 more", without=("Running club",))
    session.click("Are you coming to the match tonight?")
    session.says("Running club")
    session.click("Clear")
    session.until("all of them to go", toasts=0, count=0)


def battery(session):
    """The battery warns twice, tells the truth while it is up, and passes Focus."""
    session.ask("toasts", "set", "notifHistoryPersist", "true")
    session.ask("toasts", "battery", 24, "false")
    time.sleep(0.5)
    assert session.look()["toasts"] == 0
    session.ask("toasts", "battery", 19, "false")
    session.says("19% left", "Battery")
    session.place("Save power")
    session.click("Fine for now")
    session.until("the first warning to go", toasts=0, count=0)
    session.ask("toasts", "battery", 17, "false")
    session.ask("toasts", "focus", "true")
    session.ask("toasts", "battery", 5, "false")
    session.says("5% left")
    session.until("one that stays", urgent=1, toasts=1)
    session.still()
    session.screenshot("battery.png")
    session.ask("toasts", "battery", 4, "false")
    session.says("4% left", without=("5% left",))
    # The history on disk is for later, when this is no longer true.
    session.send("--app-name=Slack", "Kept", "This one is.")
    history = lambda: "".join(path.read_text() for path in (session.home / ".local/state").rglob("history.json"))  # noqa: E731
    session.wait(lambda: "Kept" in history(), "the history to be written")
    assert "% left" not in history(), history()
    session.click("Save power")
    session.until("the power saver, and no message", profile=0, urgent=0, count=1)
    session.clear()
    session.ask("toasts", "battery", 3, "false")
    time.sleep(0.6)
    assert session.look()["toasts"] == 0, "it was said already"
    session.ask("toasts", "battery", 3, "true")
    session.ask("toasts", "battery", 3, "false")
    session.says("3% left", without=("Save power",))
    session.ask("toasts", "battery", 3, "true")
    session.until("the charger to take it away", toasts=0, count=0)
    session.ask("toasts", "focus", "false")


def times(session):
    """An ordinary message leaves for the bell; a critical one stays; what doesn't fit is counted."""
    session.ask("toasts", "set", "notifDuration", "4")
    session.send("--app-name=Backups", "--urgency=critical", "Backup failed", "The disk is not connected.")
    session.says("Backup failed")
    for app, name in (("Slack", "slack"), ("Thunderbird", "thunderbird"), ("Steam", "steam")):
        session.send(f"--app-name={app}", icon(name), f"From {app}", "Hello.")
        session.says(f"From {app}")
    session.until("one that doesn't fit", waiting=1, toasts=3)
    session.place("+1 more")
    session.screenshot("waiting.png")
    # The pointer on one keeps it, for as long as it is there.
    session.click("From Steam", button=0x112)
    session.until("the others to leave for the bell", toasts=1, count=4)
    time.sleep(1)
    assert session.look()["toasts"] == 1
    session.travel(720, 899)
    session.until("it to follow", toasts=0, count=4)
    session.send("--app-name=Backups", "--urgency=critical", "Backup failed again", "The disk is not connected.")
    session.says("Backup failed again")
    time.sleep(5)
    session.until("the critical one to be there still", urgent=1, toasts=1)
    session.click("Backup failed again", button=0x112)
    session.click("Dismiss notification from Backups")
    session.until("it to go when told", toasts=0, count=4)


PARTS = {part.__name__: part for part in (replies, codes, files, stacks, battery, times)}


def main(parts=PARTS, script=__file__, about=__doc__, session_type=Messages):
    sys.exit(control_center.main(parts, session_type, script, about))


if __name__ == "__main__":
    main()
