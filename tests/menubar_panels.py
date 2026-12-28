"""The rig for the menubar's other panels (Today, Notes, Music): the Control
Center's session (control-center.py), asked about whichever panel is open.

The panels are read by objectName: `place(name)` says where an item is and
`read(name, property)` what it holds. Calendars and reminders are kept in files
in the session's home, through the shell's own helpers' commands, so what a
panel adds is there again when it asks.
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

# Added to the popout host: what the open panel shows and where it is.
PROBE = """
    IpcHandler {
        target: "panel"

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
        function find(name: string): var {
            let found = null;
            walk(host.activePanel, node => {
                if (node.objectName === name)
                    found = node;
                return found !== null;
            });
            return found;
        }
        function item(name: string): string {
            const found = find(name);
            if (!found)
                return "{}";
            const at = found.mapToItem(null, 0, 0);
            return JSON.stringify({ x: at.x, y: at.y, width: found.width, height: found.height,
                focus: found.activeFocus, text: found.text === undefined ? "" : String(found.text) });
        }
        // Every shown item whose objectName starts so, in the order drawn.
        function names(prefix: string): string {
            const seen = [];
            walk(host.activePanel, node => {
                if (String(node.objectName).startsWith(prefix) && node.width > 0 && node.height > 0)
                    seen.push(node.objectName);
                return false;
            });
            return JSON.stringify(seen);
        }
        function value(name: string, property: string): string {
            const found = name === "" ? host.activePanel : find(name);
            const held = found ? found[property] : undefined;
            return JSON.stringify(held === undefined ? null : held);
        }
        function look(): string {
            const panel = host.activePanel;
            return JSON.stringify({ open: Popouts.open && panel !== null, name: Popouts.currentName,
                height: panel ? panel.implicitHeight : 0, width: panel ? panel.implicitWidth : 0, dark: Theme.dark });
        }
        function set(key: string, value: string): void { Settings.set(key, JSON.parse(value)); }
        function option(module: string, key: string, value: string): void { Settings.setModuleOption(module, key, JSON.parse(value)); }
        function weather(on: bool): void {
            Weather.placed = on;
            Object.assign(Weather, { ready: on, updatedAt: Date.now(), temp: 6, feels: 3, humidity: 84, wind: 23, windDir: "SW",
                condition: Weather.describe(61), code: 61, isDay: true });
            const now = new Date(), hour = now.getHours(), pad = n => String(n).padStart(2, "0");
            Weather.hours = [6, 7, 7, 7, 6, 6, 5, 5, 4, 4, 3, 3].map((temp, i) => ({ time: pad((hour + i) % 24) + ":00", hour: (hour + i) % 24,
                code: [61, 61, 3, 2, 2, 1, 1, 0, 0, 0, 2, 3][i], temp: temp, rain: [80, 65, 30, 15, 10, 5, 0, 0, 0, 5, 10, 15][i],
                isDay: (hour + i) % 24 > 8 && (hour + i) % 24 < 17 }));
            Weather.days = [[61, 3, 7, 80], [3, 2, 6, 20], [2, 0, 5, 10], [71, -2, 2, 60], [0, -3, 3, 0], [2, 1, 6, 15], [61, 4, 9, 70]].map((d, i) => {
                const at = new Date(now.getFullYear(), now.getMonth(), now.getDate() + i, 12);
                return { day: at.toDateString().slice(0, 3), date: at.getFullYear() + "-" + pad(at.getMonth() + 1) + "-" + pad(at.getDate()),
                    code: d[0], lo: d[1], hi: d[2], rain: d[3], sunrise: "08:50", sunset: "16:33" };
            });
        }
    }
"""
CALENDAR = """
import json, sys
from pathlib import Path
kept = Path(%r)
state = json.loads(kept.read_text())
if Path(sys.argv[0]).name == "calendar-events.py":
    # As the real one: only what lies in the stretch of time asked for.
    start, end = int(sys.argv[1]) * 1000, int(sys.argv[2]) * 1000
    state["events"] = [event for event in state["events"] if event["startMs"] < end and event["endMs"] > start]
    print(json.dumps({**state, "available": True, "rangeStartMs": start, "rangeEndMs": end}))
    raise SystemExit
asked = json.loads(sys.stdin.readline())
with kept.with_suffix(".log").open("a") as log:
    log.write(json.dumps(asked) + "\\n")
calendars = {calendar["uid"]: calendar for calendar in state["calendars"]}
uid = asked.get("uid") or f"new-{len(state['events'])}"
if asked["action"] != "create":
    state["events"] = [event for event in state["events"] if event["uid"] != uid]
if asked["action"] != "delete":
    calendar = calendars[asked.get("targetCalendarUid") or asked["calendarUid"]]
    state["events"].append({**{key: asked[key] for key in ("summary", "location", "description", "allDay", "startMs", "endMs")},
                            "id": uid, "uid": uid, "calendarUid": calendar["uid"], "calendar": calendar["name"], "color": calendar["color"]})
kept.write_text(json.dumps(state))
print(json.dumps({"ok": True, "action": asked["action"], "uid": uid, "calendarUid": asked["calendarUid"]}))
"""
CALENDARS = [{"uid": "work", "name": "Work", "color": "#4d8df6", "isDefault": True}, {"uid": "home", "name": "Home", "color": "#3fb27f"},
             {"uid": "days", "name": "Holidays", "color": "#e0699a", "readonly": True}]


class Panels(control_center.ControlCenter):
    def __init__(self, base, cover):
        super().__init__(base, cover)
        self.patch(self.shell / "Bar/PopoutHost.qml", ("import QtQuick.Effects\n", "import QtQuick.Effects\nimport Quickshell.Io\n"),
                   ("    // The layer-shell input region.", PROBE + "\n    // The layer-shell input region."))
        weather = self.shell / "Common/Weather.qml"
        text = weather.read_text()
        for name, value in (("wanted", "false"), ("locationSet", "placed"), ("place", '"Haarlem"')):
            text, count = re.subn(rf"(readonly property \w+ {name}:)[^\n]*\n(?:        [^\n]*\n)*", rf"\1 {value}\n", text)
            assert count == 1, name
        # Nothing here may ask the internet for a forecast.
        text = text.replace("Singleton {\n    id: root\n", "Singleton {\n    id: root\n    property bool placed: false\n", 1)
        text, count = re.subn(r"    function acquire\(\) \{\n", "    function acquire() {\n        return;\n", text)
        assert count == 1
        weather.write_text(text)
        self.calendar = self.home / "calendar.json"
        for name in ("calendar-events.py", "calendar-mutate.py"):
            (self.shell / "scripts" / name).write_text(CALENDAR % str(self.calendar))
        self.events([])
        # The shell's own reminders, without systemd to ring them.
        self.script("systemd-run", "")
        self.script("systemctl", "import sys\nraise SystemExit(0 if any('quickshell-reminder' in word for word in sys.argv) else 1)\n")
        reminder = base / "bin/quickshell-reminder"
        reminder.write_text(f'#!/bin/sh\nexec bash "{ROOT}/assets/scripts/quickshell-reminder" "$@"\n')
        reminder.chmod(0o700)

    def events(self, events):
        """What the calendars hold: [(days from today, from, until, title, calendar, {more})]."""
        now = time.localtime()
        day = lambda ahead: time.mktime((now.tm_year, now.tm_mon, now.tm_mday + ahead, 0, 0, 0, 0, 0, -1)) * 1000  # noqa: E731
        by_name = {calendar["name"]: calendar for calendar in CALENDARS}
        rows = []
        for index, (ahead, start, end, title, calendar, *more) in enumerate(events):
            whole = start is None
            rows.append({"id": f"e{index}", "uid": f"e{index}", "summary": title, "calendar": calendar, "calendarUid": by_name[calendar]["uid"],
                         "color": by_name[calendar]["color"], "readonly": by_name[calendar].get("readonly", False), "allDay": whole,
                         "startMs": day(ahead) if whole else day(ahead) + start * 3600000,
                         "endMs": day(ahead + 1) if whole else day(ahead) + end * 3600000, **(more[0] if more else {})})
        self.calendar.write_text(json.dumps({"calendars": CALENDARS, "events": rows}))

    def look(self):
        try:
            return json.loads(self.ask("panel", "look").splitlines()[-1])
        except (IndexError, json.JSONDecodeError, subprocess.TimeoutExpired):
            return {}

    def answer(self, question, *args):
        return json.loads(self.ask("panel", question, *args).splitlines()[-1])

    def read(self, name, value):
        return self.answer("value", name, value)

    def place(self, name):
        def there():
            try:
                return self.answer("item", name)
            except (IndexError, json.JSONDecodeError):
                return {}
        return self.wait(there, f"{name} to be there", timeout=10)

    def gone(self, name):
        self.wait(lambda: not self.answer("item", name), f"{name} to go", timeout=10)

    def holds(self, name, value, wanted):
        """Waits until the item's property is `wanted`, or answers to it."""
        seen = []

        def there():
            seen[:] = [self.read(name, value)]
            return wanted(seen[0]) if callable(wanted) else seen[0] == wanted
        try:
            self.wait(there, "", timeout=10)
        except AssertionError:
            raise AssertionError(f"{name or 'the panel'}.{value}: wanted {wanted}, saw {seen}") from None

    def still(self):
        """The panel has stopped growing or shrinking."""
        last = []

        def there():
            now = [self.look().get("height"), self.look().get("width")]
            same = now == last
            last[:] = now
            return same
        self.wait(there, "the panel to rest", timeout=10)
        time.sleep(0.35)


def main(parts, script, about, session_type=Panels):
    sys.exit(control_center.main(parts, session_type, script, about))
