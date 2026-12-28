#!/usr/bin/env python3
"""Drive the real Today panel (calendar, weather and reminders) with clicks and typed keys.

The rig is menubar_panels.py: the whole shell under a private headless Sway,
with calendars kept in a file and the shell's own reminders. What the panel
adds, changes and deletes is checked there, not only on the screen.
"""
from __future__ import annotations

import json
from pathlib import Path
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
import menubar_panels  # noqa: E402

HOUR = time.localtime().tm_hour + time.localtime().tm_min / 60


def day(s):
    """A believable day around now, whenever this runs."""
    s.ask("panel", "weather", "true")
    base = min(max(HOUR, 1.5), 17)
    s.events([(0, base - 1.4, base - 1.15, "Standup", "Work"),
              (0, base + 1.3, base + 2.3, "Design review", "Work", {"location": "Meet", "url": "https://meet.google.com/abc-defg-hij",
               "attendees": [{"name": name} for name in ("Eva", "Noor", "Sem", "Jo", "Max")], "description": "Walk through the new menubar views."}),
              (0, base + 2.8, base + 3.8, "Lunch with Noor", "Home", {"location": "Café Loetje"}), (0, base + 5, base + 6, "1:1 Sem", "Work"),
              (1, 10, 11.5, "Planning 1.1", "Work"), (1, 19, 21, "Climbing", "Home"), (3, None, None, "New Year's Eve", "Holidays"),
              (4, None, None, "New Year's Day", "Holidays"), (-6, 10, 11, "Dentist", "Home"), (-12, 9, 10, "Demo", "Work")])


def looks(s):
    """What it looks like, for the pictures; each state is one the other parts check."""
    day(s)
    s.open("calendar")
    s.wait(lambda: s.answer("names", "event-"), "the events")
    s.press("take the bread out in 15 min", "-k", "Return")
    s.place("reminder-Take the bread out")
    s.screenshot("today.png")
    s.open("weather")
    s.screenshot("weather.png")
    s.open("calendar")
    s.click("event-Design review", x=.2)
    s.screenshot("event.png")
    s.click("todayEdit")
    s.screenshot("form.png")
    s.open("calendar")
    s.press("Lunch with Eva tomorrow at 1")
    s.screenshot("add.png")


def daylight(s):
    s.ask("panel", "set", "themeMode", '"light"')
    day(s)
    s.open("calendar")
    s.wait(lambda: s.answer("names", "event-"), "the events")
    s.press("take the bread out in 15 min", "-k", "Return")
    s.place("reminder-Take the bread out")
    s.screenshot("light.png")
    s.open("weather")
    s.screenshot("light-weather.png")
    s.open("calendar")
    s.click("event-Design review", x=.2)
    s.click("todayEdit")
    s.screenshot("light-form.png")
    s.ask("panel", "set", "shellFontSize", "18")
    s.open("calendar")
    s.screenshot("large-text.png")


def bare(s):
    """No events, no place for the weather."""
    s.open("reminders")
    s.holds("todayHeadline", "text", "The day is yours")
    s.screenshot("empty.png")
    s.click("todaySky")
    s.place("todayPlace")
    s.screenshot("place.png")


def kept(s):
    return json.loads(s.calendar.read_text())["events"]


def reminders(s):
    return {record["message"]: record["due"] for record in
            (json.loads(path.read_text()) for path in (s.home / ".local/state/cybexos/shell/reminders").glob("*.json"))}


def adding(s):
    """One line becomes a reminder, an event or a note, and each is really kept."""
    s.open("reminders")
    s.holds("todayAdd", "text", "")
    s.press("bread in 15 min")
    s.holds("todayBecomes", "text", lambda text: text.startswith("Bread · today, "))
    asked = time.time()
    s.press("-k", "Return")
    s.place("reminder-Bread")
    s.holds("todayAdd", "text", "")
    assert abs(reminders(s)["Bread"] - asked - 900) < 20, reminders(s)

    # Dutch, and the kind changed by hand.
    s.press("tandarts morgen om half 3")
    s.holds("todayBecomes", "text", lambda text: text.startswith("Tandarts · tomorrow, ") and "–" in text)
    s.click("todayAs-reminder")
    s.holds("todayBecomes", "text", lambda text: "–" not in text)
    s.click("todayAs-event")
    s.click("todayAddButton")
    s.wait(lambda: kept(s), "the event to be kept")
    event = kept(s)[0]
    assert event["summary"] == "Tandarts" and event["calendar"] == "Work" and event["endMs"] - event["startMs"] == 3600000, event
    assert time.localtime(event["startMs"] / 1000)[3:5] == (14, 30), event
    # The panel goes to the day it is on.
    s.holds("todayDayName", "text", "Tomorrow")
    s.place("event-Tandarts")

    s.press("Buy new filters")
    s.holds("todayBecomes", "text", "Kept in Notes")
    s.press("-k", "Return")
    s.wait(lambda: "Buy new filters" in (s.home / ".local/state/cybexos/shell/notes.json").read_text(), "the note to be kept")

    # Removing a reminder can be taken back.
    s.click("todayBack")
    s.click("remove-Bread")
    s.gone("reminder-Bread")
    s.wait(lambda: not reminders(s), "the reminder to go")
    s.click("todaySaidAction")
    s.place("reminder-Bread")
    assert abs(reminders(s)["Bread"] - asked - 900) < 20, reminders(s)

    # Escape empties the line first, then closes the panel.
    s.press("half a thought", "-k", "Escape")
    s.holds("todayAdd", "text", "")
    s.press("-k", "Escape")
    s.until("the panel to close", open=False)


def changing(s):
    """An event opens in place, is changed and deleted there, and Escape goes back one step."""
    s.events([(0, 9, 10, "Standup", "Work"), (1, 10, 11, "Planning", "Work"), (1, None, None, "Fair", "Holidays")])
    s.open("calendar")
    day = s.answer("value", "todayMonthGrid", "today")
    assert day
    s.press("-k", "Right")
    s.holds("todayDayName", "text", "Tomorrow")
    s.click("event-Planning", x=.3)
    s.holds("todayEventTitle", "text", "Planning")
    s.click("todayEdit")
    s.place("todayWhat")
    s.press("-M", "ctrl", "a", "-m", "ctrl", "Plan the week")
    # The end keeps its distance from the start.
    s.click("todayFrom", x=.3)
    s.press("-M", "ctrl", "a", "-m", "ctrl", "1330", "-k", "Return")
    s.holds("todayFrom", "text", "13:30")
    s.holds("todayUntil", "text", "14:30")
    s.wheel("todayUntil", 2)
    s.holds("todayUntil", "text", lambda text: text in ("14:00", "15:00"))
    s.click("calendar-Home")
    s.screenshot("change.png")
    s.click("todaySave")
    s.wait(lambda: any(event["summary"] == "Plan the week" for event in kept(s)), "the change to be kept")
    event = next(event for event in kept(s) if event["summary"] == "Plan the week")
    assert event["calendar"] == "Home" and time.localtime(event["startMs"] / 1000)[3:5] == (13, 30), event
    s.gone("todayWhat")

    # Somebody else's calendar is only read.
    s.click("event-Fair")
    s.holds("todayEventTitle", "text", "Fair")
    s.gone("todayEdit")

    # Deleting asks; Escape takes the question back, then closes the details.
    s.click("event-Plan the week", x=.3)
    s.holds("todayEventTitle", "text", "Plan the week")
    s.click("todayDelete")
    s.place("todayDeleteYes")
    s.press("-k", "Escape")
    s.gone("todayDeleteYes")
    s.click("todayDelete")
    s.click("todayDeleteYes")
    s.gone("event-Plan the week")
    assert sorted(event["summary"] for event in kept(s)) == ["Fair", "Standup"]

    # A free hour starts one, the month picks its day, and nothing is written until it is saved.
    timeline = s.place("todayTimeline")
    s.travel(timeline["x"] + 200, timeline["y"] + 60)
    s.pointer.button(True)
    s.pointer.button(False)
    s.place("todayWhat")
    s.click("todaySave")
    s.until("the form to stay", open=True)
    s.click("todayDay")
    s.holds("todayMonth", "text", "Choose a day")
    s.press("-k", "Escape")
    s.holds("todayMonth", "text", lambda text: text != "Choose a day")
    s.click("todayAllDay")
    s.place("todayLastDay")
    s.gone("todayFrom")
    s.press("-k", "Escape")
    s.gone("todayWhat")
    assert len(kept(s)) == 2


def around(s):
    """The menubar's three names are one panel, and the weather is a part of it."""
    s.ask("panel", "weather", "true")
    soon = min(HOUR + 0.6, 22.5)
    s.events([(0, soon, soon + 1, "Standup", "Work")])
    s.open("calendar")
    s.place("event-Standup")
    s.click("todaySky")
    s.place("todayHours")
    # Without its widget on the menubar the forecast is not a panel of its own.
    s.until("the name to stay", name="calendar")
    s.press("-k", "Escape")
    s.gone("todayHours")
    s.ask("popouts", "open", "weather")
    s.place("todayHours")
    s.click("todayChangePlace")
    s.place("todayPlace")
    s.press("-k", "Escape")
    s.gone("todayPlace")
    s.place("todayHours")
    # Another event takes the forecast's place.
    s.click("event-Standup", x=.3)
    s.gone("todayHours")
    s.holds("todayEventTitle", "text", "Standup")
    # Months turn, and the way back is there while it is needed. What is said
    # of today stays, though the calendar now holds another month.
    said = s.read("todayDetail", "text")
    assert "1 event to go" in said, said
    s.click("todayNextMonth")
    s.click("todayNextMonth")
    s.press("-k", "Escape")
    s.holds("", "dayRead", False)
    s.place("event-Standup")
    assert s.read("todayDetail", "text") == said
    s.click("todayBack")
    s.gone("todayBack")
    s.place("event-Standup")
    # Closed and opened again it is on today.
    s.press("-k", "Right")
    s.holds("todayDayName", "text", "Tomorrow")
    s.open("calendar")
    s.holds("todayDayName", "text", "Today")


PARTS = {part.__name__: part for part in (looks, daylight, bare, adding, changing, around)}

if __name__ == "__main__":
    menubar_panels.main(PARTS, __file__, __doc__)
