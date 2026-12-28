#!/usr/bin/env python3
"""Drive the real Notes panel with pointer clicks and typed keys.

The session is the Control Center's (menubar_panels.py). What a note became is
read from notes.json itself, by the version it was written as. The title
helper's script is replaced by one that answers at once, without an agent.
"""
from __future__ import annotations

import json
from pathlib import Path
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
import menubar_panels  # noqa: E402

# Named, coloured and pinned as in the design; the newest is not the first.
KEPT = [("release", "Release list", "- [x] New Control Center\n- [ ] Look at the other views\n- [ ] Write the release notes", 0, {"color": "green", "pinned": True}),
        ("paint", "Paint for the door", "Ask the installer for the paint code. It was something like RAL 7016, but matte.", 1, {"color": "amber"}),
        ("eva", "Eva", "14:00 works too. Bring the old charger.", 3, {"color": "pink"}),
        ("reading", "Reading", "nixos.org: the section on cross compiling. And the piece about type in small panels.", 7, {"color": "blue"})]
NAMER = """
import json, sys
print(json.dumps({"ok": True, "title": "Named: " + json.loads(sys.stdin.readline())["body"].split()[0]}))
"""


def noon(days_ago):
    now = time.localtime()
    at = time.mktime((now.tm_year, now.tm_mon, now.tm_mday - days_ago, 12, 0, 0, 0, 0, -1))
    return round(min(at, time.time() - 60 if days_ago == 0 else at) * 1000)


def record(identifier, title, body, updated, style):
    return {"id": identifier, "title": title, "body": body, "createdAt": 1, "updatedAt": updated, **style}


def own_color(identifier):
    """The colour a note has by itself (NotesHelpers.ownColor)."""
    total = 0
    for letter in identifier:
        total = (total * 31 + ord(letter)) % 1000003
    return ["amber", "green", "blue", "pink", "violet"][total % 5]


def at_hand(session):
    """The card with the keyboard, and where it is."""
    for name in session.answer("names", "note-"):
        if name.count("-") == 1:
            card = session.answer("item", name)
            if card.get("focus"):
                return {**card, "name": session.read(name, "name")}
    return None


class Notes(menubar_panels.Panels):
    def __init__(self, base, cover):
        super().__init__(base, cover)
        self.keyboard = None
        self.file = self.home / ".local/state/cybexos/shell/notes.json"
        self.file.parent.mkdir(parents=True, exist_ok=True)
        (self.shell / "scripts/note-title.py").write_text(NAMER)
        part = sys.argv[sys.argv.index("--part") + 1]
        if part in SEEDS:
            version, notes = SEEDS[part]()
            self.file.write_text(json.dumps({"v": version, "notes": notes}))

    def open(self, name="notes"):
        # Without a keyboard on the seat no window ever has it, and each wtype
        # takes its own away again: one that only waits stays plugged in.
        if not self.keyboard:
            self.keyboard = self.start(["wtype", "-s", "600000"], "keyboard.log")
        super().open(name)

    def kept(self):
        return json.loads(self.file.read_text())

    def saved(self, what, wanted):
        """Waits until notes.json holds what `wanted` asks of it."""
        seen = [None]

        def there():
            seen[0] = self.kept() if self.file.exists() else None
            return seen[0] is not None and wanted(seen[0])
        try:
            self.wait(there, "", timeout=10)
        except AssertionError:
            raise AssertionError(f"{what}: {json.dumps(seen[0], indent=1)}") from None
        return seen[0]

    def body(self, identifier):
        return next(note["body"] for note in self.kept()["notes"] if note["id"] == identifier)

    def cards(self, *names):
        """The cards from first to last by their name (what a screen reader says)."""
        def there():
            return [self.read(f"note-{index}", "name") for index in range(len(names))] == list(names) \
                and self.answer("item", f"note-{len(names)}") == {}
        try:
            self.wait(there, "", timeout=10)
        except AssertionError:
            seen = [self.read(name, "name") for name in self.answer("names", "note-") if name.count("-") == 1]
            raise AssertionError(f"wanted {names}, saw {seen}") from None

    def focused(self, name):
        # What is written in is inside its item, which says so (NoteText).
        self.wait(lambda: self.answer("item", name).get("focus") or self.read(name, "active"), f"{name} to have the keyboard", timeout=10)

    def closed(self):
        self.wait(lambda: not self.look().get("open"), "the panel to close", timeout=10)


def writing(session):
    # Nothing kept: the write box, ready to type in, and one line.
    session.open()
    session.focused("noteWrite")
    assert session.place("notesQuiet")["text"] == "Jot down a thought, a list or a link."
    session.screenshot("empty.png")
    empty = session.look()["height"]

    # One line is the text, and the card is only that.
    session.press("Bread and milk", "-k", "Return")
    session.cards("Bread and milk")
    kept = session.saved("one note", lambda file: len(file["notes"]) == 1)
    assert kept["v"] == 2 and kept["notes"][0]["title"] == "Untitled note" and kept["notes"][0]["body"] == "Bread and milk", kept
    assert session.read("note-0", "title") == "" and session.place("note-0-changed")["text"] == "Today"
    assert session.place("notesCount")["text"] == "1 kept on this computer"

    # Of several lines the first is the title; the box grows with them.
    before = session.place("noteWrite")["height"]
    line = ("-M", "shift", "-k", "Return", "-m", "shift")
    session.press("Trip", *line, "* [ ] tent", *line, "* [ ] stove", *line, "and maps")
    session.holds("noteWrite", "height", lambda height: height > before + 20)
    session.screenshot("writing.png")
    session.click("noteKeep")
    session.cards("Trip", "Bread and milk")
    trip = session.saved("a titled note", lambda file: len(file["notes"]) == 2)["notes"][0]
    assert (trip["title"], trip["body"]) == ("Trip", "* [ ] tent\n* [ ] stove\nand maps"), trip
    session.focused("noteWrite")
    session.holds("noteWrite", "height", before)
    assert session.look()["height"] > empty

    # What is not kept yet is still there after closing, and in no file.
    session.press("half a thou", "-k", "Escape")
    session.closed()
    session.open()
    session.holds("noteWrite", "text", "half a thou")
    session.press("ght", "-k", "Return")
    session.cards("half a thought", "Trip", "Bread and milk")

    # From the box down to the cards, along them, and Delete with its Undo.
    session.press("-k", "Down")
    session.focused("note-0")
    session.press("-k", "Right")
    session.focused("note-1")
    session.press("-k", "Left", "-k", "Up")
    session.focused("noteWrite")
    session.press("-k", "Down", "-k", "Delete")
    session.cards("Trip", "Bread and milk")
    assert session.place("notesStatusText")["text"] == "Note deleted"
    session.focused("note-0")
    session.click("notesUndo")
    session.cards("half a thought", "Trip", "Bread and milk")
    session.gone("notesStatus")
    session.saved("all three again", lambda file: file["v"] == 2 and len(file["notes"]) == 3)


def cards(session):
    # Two columns, each card in the shorter one, the pinned one first.
    session.open()
    session.cards("Release list", "Paint for the door", "Eva", "Reading")
    session.still()
    session.screenshot("notes.png")
    places = [session.place(f"note-{index}") for index in range(4)]
    left, right = places[0]["x"], places[1]["x"]
    assert [place["x"] for place in places] == [left, right, right, left], places
    assert places[3]["y"] >= places[0]["y"] + places[0]["height"] and places[2]["y"] >= places[1]["y"] + places[1]["height"], places
    session.press("-k", "Escape")
    session.closed()
    session.ask("panel", "set", "themeMode", '"light"')
    session.open()
    session.screenshot("notes-light.png")
    session.ask("panel", "set", "themeMode", '"dark"')

    # A box ticks in the note, where the card is, without opening it.
    session.click("note-1", y=0.5)
    session.focused("noteBody")
    session.still()
    session.screenshot("edit.png")
    session.press("-k", "Escape")
    session.gone("noteBody")
    session.click("note-0-check-1", x=0.4)
    session.saved("a ticked box", lambda file: "- [x] Look at the other views" in file["notes"][0]["body"])
    session.gone("noteBody")
    session.click("note-0-check-0", x=0.05)
    assert session.saved("a box unticked", lambda file: "- [ ] New Control Center" in session.body("release"))["v"] == 3

    # The pin shows up under the pointer, and pinned cards come first.
    session.click("note-3-pin")
    session.cards("Release list", "Reading", "Paint for the door", "Eva")
    session.click("note-0-pin")
    session.cards("Reading", "Release list", "Paint for the door", "Eva")
    session.click("note-1-check-2", x=0.05)
    session.saved("a tick after unpinning", lambda file: "- [x] Write the release notes" in session.body("release"))
    session.cards("Reading", "Release list", "Paint for the door", "Eva")
    session.click("note-0-pin")
    session.cards("Release list", "Paint for the door", "Eva", "Reading")
    session.saved("no pins", lambda file: file["v"] == 3 and not any("pinned" in note for note in file["notes"]))


def editing(session):
    # The card opens where the write box is; the others stay below it.
    session.open()
    session.cards("Paint for the door", "Eva")
    session.click("note-0", y=0.5)
    session.focused("noteBody")
    session.cards("Eva")
    assert session.place("noteTitle")["text"] == "Paint for the door"
    session.press(" Or ", "-M", "ctrl", "-k", "b", "-m", "ctrl", "gloss")
    session.saved("what was typed, before Done", lambda file: session.body("paint").endswith("matte. Or **gloss**") and file["v"] == 2)

    # Colours: one that is not its own makes the file version 3.
    own = own_color("paint")
    other = "violet" if own != "violet" else "blue"
    session.click(f"noteColor-{other}")
    session.saved("a colour", lambda file: file["v"] == 3 and [note.get("color") for note in file["notes"] if note["id"] == "paint"] == [other])
    session.press("-k", "Escape")
    session.gone("noteBody")
    session.cards("Paint for the door", "Eva")
    session.click("note-0", y=0.5)
    session.click(f"noteColor-{own}")
    session.saved("its own colour, which needs no version 3", lambda file: file["v"] == 2)

    # The title, and Ctrl+Enter.
    session.click("noteTitle", x=0.9)
    session.press("!", "-M", "ctrl", "-k", "Return", "-m", "ctrl")
    session.cards("Paint for the door!", "Eva")

    # The bin, and Undo.
    session.click("note-1", y=0.5)
    session.click("noteDelete")
    session.cards("Paint for the door!")
    assert session.place("notesStatusText")["text"] == "Eva deleted"
    session.screenshot("deleted.png")
    session.saved("one note left", lambda file: len(file["notes"]) == 1)
    session.click("notesUndo")
    session.cards("Paint for the door!", "Eva")

    # Closing the panel keeps what was typed a moment ago.
    session.click("note-1", y=0.5)
    session.focused("noteBody")
    session.press(" Bye.")
    session.ask("popouts", "close")
    session.saved("the last words", lambda file: session.body("eva").endswith("charger. Bye."))
    session.open()
    session.cards("Eva", "Paint for the door!")
    session.focused("noteWrite")


def failing(session):
    # A save that fails says so, keeps the note and can be tried again.
    session.open()
    session.cards("Paint for the door", "Eva")
    session.file.unlink()
    session.file.mkdir()
    session.press("Not on disk", "-k", "Return")
    session.cards("Not on disk", "Paint for the door", "Eva")
    session.holds("notesStatusText", "text", "Could not save notes")
    session.screenshot("failed-save.png")
    session.file.rmdir()
    session.click("notesRetry")
    session.gone("notesStatus")
    session.saved("all of them", lambda file: len(file["notes"]) == 3)

    # The helper names what has something to name, and not a short line.
    session.ask("panel", "option", "notes", "titleProvider", '"claude"')
    session.press("Tea", "-k", "Return")
    session.press("A note that is far too long to be the title of itself, so it wants one", "-k", "Return")
    session.cards("Named: A", "Tea", "Not on disk", "Paint for the door", "Eva")
    assert session.saved("a name", lambda file: file["notes"][0]["title"] == "Named: A")["notes"][1]["title"] == "Untitled note"
    session.click("note-0", y=0.5)
    session.place("noteNamer")
    session.still()
    session.screenshot("edit-helper.png")


def many(session):
    # Three hundred notes: a few cards at first, never taller than the screen.
    started = time.monotonic()
    session.open()
    session.place("note-0")
    opened = time.monotonic() - started
    session.still()
    session.screenshot("many.png")
    height = session.look()["height"]
    assert height <= 900 - 40 and session.place("notesCount")["text"] == "300 kept on this computer", height
    first = len([name for name in session.answer("names", "note-") if name.count("-") == 1])
    assert first < 60, f"{first} cards were made at once"
    assert opened < 6, f"opening took {opened:.1f} s"
    session.wheel("notesScroll", -25)
    session.wait(lambda: session.answer("item", f"note-{first + 4}"), "more cards further down", timeout=10)
    assert session.look()["height"] == height

    # The keyboard's card stays in view, and gets its place back after Done.
    session.press("-k", "Escape")
    session.closed()
    session.open()
    session.press(*["-k", "Down"] * 11)
    session.wait(lambda: at_hand(session), "a card with the keyboard", timeout=10)
    session.still()
    seen, name = at_hand(session), session.read("", "order")
    frame = session.place("notesScroll")
    assert frame["y"] <= seen["y"] and seen["y"] + seen["height"] <= frame["y"] + frame["height"], (seen, frame)
    session.press("-k", "Return")
    session.focused("noteBody")
    session.press("-k", "Escape")
    session.wait(lambda: at_hand(session), "the card to have the keyboard again", timeout=10)
    session.still()
    back = at_hand(session)
    assert back["name"] == seen["name"] and name == session.read("", "order"), (seen, back)
    assert frame["y"] <= back["y"] and back["y"] + back["height"] <= frame["y"] + frame["height"], (back, frame)

    # Search looks through all of them, and Escape leaves one thing at a time.
    session.click("notesSearch")
    session.focused("noteQuery")
    session.press("number 299")
    session.cards("Number 299")
    session.still()
    session.screenshot("search.png")
    session.press("-k", "Return")
    session.focused("noteBody")
    session.press("-k", "Escape")
    session.gone("noteBody")
    session.cards("Number 299")
    session.click("noteQuery")
    session.press(" nowhere")
    session.holds("notesQuiet", "text", "No note has “number 299 nowhere” in it")
    session.press("-k", "Escape")
    session.gone("noteQuery")
    session.place("note-10")
    session.press("-k", "Escape")
    session.closed()


SEEDS = {
    "cards": lambda: (3, [record(name, title, body, noon(days), style) for name, title, body, days, style in KEPT]),
    "editing": lambda: (2, [record(name, title, body, noon(days), {}) for name, title, body, days, _ in KEPT[1:3]]),
    "failing": lambda: (2, [record(name, title, body, noon(days), {}) for name, title, body, days, _ in KEPT[1:3]]),
    "many": lambda: (2, [record(f"n{index}", f"Number {index}", "\n".join(["A line of this note that says something"] * (index % 5 + 1)),
                                noon(1) - index * 1000, {}) for index in range(300)]),
}
# Each in a session of its own, so they run side by side.
PARTS = {part.__name__: part for part in (writing, cards, editing, failing, many)}

if __name__ == "__main__":
    menubar_panels.main(PARTS, __file__, __doc__, Notes)
