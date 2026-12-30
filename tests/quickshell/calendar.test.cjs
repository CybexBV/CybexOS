const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { shellDir, load } = require("./shell.cjs");

const Calendar = load("CalendarHelpers.js");

function read(relative) {
    return fs.readFileSync(path.join(shellDir, relative), "utf8");
}

function event(summary, startMs, endMs, extra = {}) {
    return {
        id: summary,
        uid: summary,
        calendarUid: "work",
        calendar: "Work",
        color: "#123456",
        summary,
        startMs,
        endMs,
        ...extra
    };
}

test("calendar payloads are bounded, sorted and deduplicated", () => {
    const payload = Calendar.normalizePayload({
        available: true,
        onlineAccounts: 1.8,
        onlineCalendarAccounts: 1,
        calendars: [
            { uid: "work", name: "Work", color: "#abc123", isOnline: true },
            null
        ],
        events: [
            event("Later", 3000, 4000, { color: "not-a-color" }),
            event("First", 1000, 2000),
            event("First", 1000, 2000),
            event("Broken", 5000, 4000)
        ],
        sourceErrors: [{ calendar: "Private", message: "offline" }]
    });

    assert.equal(payload.onlineAccounts, 1);
    assert.equal(payload.onlineCalendarAccounts, 1);
    assert.deepEqual(payload.events.map(item => item.summary), ["First", "Later"]);
    assert.equal(payload.events[1].color, Calendar.DEFAULT_COLOR);
    assert.deepEqual(payload.calendars, [
        { uid: "work", name: "Work", color: "#abc123", isOnline: true, readonly: false, isDefault: false }
    ]);
    assert.deepEqual(payload.sourceErrors,
        [{ calendar: "Private", message: "offline" }]);
    assert.equal(Calendar.normalizePayload([]), null);
});

test("event windows use half-open boundaries", () => {
    const midnight = Date.UTC(2026, 7, 28);
    const next = midnight + Calendar.DAY_MS;
    const previousAllDay = event("Previous", midnight - Calendar.DAY_MS, midnight,
        { allDay: true });
    const currentAllDay = event("Current", midnight, next, { allDay: true });
    const crossing = event("Crossing", midnight - 1000, midnight + 1000);

    assert.equal(Calendar.overlaps(previousAllDay, midnight, next), false);
    assert.equal(Calendar.overlaps(currentAllDay, midnight, next), true);
    assert.equal(Calendar.overlaps(crossing, midnight, next), true);
    assert.deepEqual(
        Calendar.eventsInRange([previousAllDay, currentAllDay, crossing], midnight, next, 1)
            .map(item => item.summary),
        ["Current"]
    );
});

test("upcoming events retain ongoing items and obey the configured limit", () => {
    const now = 10_000;
    const rows = Calendar.upcoming([
        event("Past", 1000, 9000),
        event("Ongoing", 5000, 20_000),
        event("Soon", 12_000, 13_000),
        event("Outside", 50_000, 60_000)
    ], now, 40_000, 2);
    assert.deepEqual(rows.map(item => item.summary), ["Ongoing", "Soon"]);
});



test("invalid helper ranges still return a machine-readable envelope", () => {
    const script = path.join(shellDir, "scripts", "calendar-events.py");
    const run = spawnSync("python3", [script, "20", "10"], { encoding: "utf8" });
    assert.equal(run.status, 0, run.stderr);
    const payload = JSON.parse(run.stdout);
    assert.equal(payload.available, false);
    assert.match(payload.error, /window is not valid/);
    assert.deepEqual(payload.events, []);
});

// A stand-in for the PyGObject EDS/GOA surface the helper touches, so its
// source handling runs without Evolution Data Server. Each source's connect
// logs the wait it was given. Synced sources must all reach connect before
// any can respond, even on a busy runner.
const FAKE_GI_REPOSITORY = String.raw`
import json, os, threading, time

CONFIG = json.loads(os.environ["FAKE_EDS"])
LOG = os.environ["FAKE_EDS_LOG"]
LOG_LOCK = threading.Lock()
SYNC = threading.Barrier(sum(bool(s.get("syncConnect")) for s in CONFIG["sources"]) or 1, timeout=5)


class _Time:
    def __init__(self, seconds, is_date=False, ical_str=None):
        self.seconds = seconds
        self._is_date = is_date
        self._ical_str = ical_str or f"T{seconds}"
    def is_null_time(self):
        return False
    def get_timezone(self):
        return None
    def as_timet_with_zone(self, zone):
        return self.seconds
    def is_date(self):
        return self._is_date
    def as_ical_string(self):
        return self._ical_str


class _Param:
    def __init__(self, value):
        self.value = value
    def get_cn(self):
        return self.value
    def get_partstat(self):
        return self.value


class _Prop:
    def __init__(self, kind, value, params=None):
        self.kind = kind
        self.value = value
        self.params = params or {}
    def get_value_as_string(self):
        return self.value
    def get_url(self):
        return self.value
    def get_organizer(self):
        return self.value
    def get_attendee(self):
        return self.value
    def get_first_parameter(self, kind):
        return _Param(self.params[kind]) if kind in self.params else None


class _Component:
    def __init__(self, spec):
        self.spec = spec
        self._iter_pos = {}
    def get_status(self):
        return self.spec.get("status", "confirmed")
    def get_uid(self):
        return self.spec["uid"]
    def get_summary(self):
        return self.spec.get("summary")
    def get_location(self):
        return self.spec.get("location", "")
    def get_description(self):
        return self.spec.get("description", "")
    def get_recurrenceid(self):
        rid = self.spec.get("recurrenceId")
        return _Time(self.spec["start"], ical_str=rid) if rid else None
    def _props_for(self, kind):
        if kind == "URL" and self.spec.get("url"):
            return [_Prop("URL", self.spec["url"])]
        if kind == "RRULE" and self.spec.get("rrule"):
            return [_Prop("RRULE", self.spec["rrule"])]
        if kind == "ATTENDEE":
            return [
                _Prop("ATTENDEE", f"mailto:{a['email']}", {"CN": a.get("name", ""), "PARTSTAT": a.get("status", "ACCEPTED")})
                for a in self.spec.get("attendees", [])
            ]
        return []
    def get_first_property(self, kind):
        props = self._props_for(kind)
        self._iter_pos[kind] = 1
        return props[0] if props else None
    def get_next_property(self, kind):
        props = self._props_for(kind)
        idx = self._iter_pos.get(kind, 0)
        self._iter_pos[kind] = idx + 1
        return props[idx] if idx < len(props) else None


class _Client:
    def __init__(self, spec):
        self.spec = spec
    def is_readonly(self):
        return bool(self.spec.get("readonly", False))
    def set_default_timezone(self, zone):
        pass
    def generate_instances_sync(self, start, end, cancellable, callback, data):
        if self.spec.get("generateError"):
            raise RuntimeError(self.spec["generateError"])
        for event in self.spec.get("events", []):
            callback(_Component(event),
                     _Time(event["start"], bool(event.get("allDay", False))),
                     _Time(event["end"], bool(event.get("allDay", False))),
                     None, None)


class _Extension:
    def __init__(self, spec):
        self.spec = spec
    def get_selected(self):
        return True
    def get_color(self):
        return "#123456"
    def get_backend_name(self):
        return self.spec.get("backend", "local")


class _Source:
    def __init__(self, spec):
        self.spec = spec
    def get_enabled(self):
        return True
    def get_extension(self, name):
        return _Extension(self.spec)
    def has_extension(self, name):
        return False
    def get_uid(self):
        return self.spec["uid"]
    def get_display_name(self):
        return self.spec["name"]
    def get_parent(self):
        return ""


class _Registry:
    def list_sources(self, extension):
        return [_Source(spec) for spec in CONFIG["sources"]]
    def ref_source(self, uid):
        for spec in CONFIG["sources"]:
            if spec["uid"] == uid:
                return _Source(spec)
        return None
    def ref_default_calendar(self):
        for spec in CONFIG["sources"]:
            if spec.get("default"):
                return _Source(spec)
        return None


class ICalGLib:
    class Timezone:
        @staticmethod
        def get_utc_timezone():
            return "UTC"
    class PropertyStatus:
        CANCELLED = "cancelled"
        DELETED = "deleted"
    class PropertyKind:
        URL_PROPERTY = "URL"
        RRULE_PROPERTY = "RRULE"
        RDATE_PROPERTY = "RDATE"
        ORGANIZER_PROPERTY = "ORGANIZER"
        ATTENDEE_PROPERTY = "ATTENDEE"
    class ParameterKind:
        CN_PARAMETER = "CN"
        PARTSTAT_PARAMETER = "PARTSTAT"


class ECal:
    class ClientSourceType:
        EVENTS = "events"
    @staticmethod
    def util_get_system_timezone():
        return "Europe/Amsterdam"
    class Client:
        @staticmethod
        def connect_sync(source, source_type, wait, cancellable):
            with LOG_LOCK, open(LOG, "a") as stream:
                stream.write(json.dumps({"uid": source.spec["uid"], "wait": wait}) + "\n")
            if source.spec.get("syncConnect"):
                SYNC.wait()
            elif "connectDelay" in source.spec:
                time.sleep(source.spec["connectDelay"])
            return _Client(source.spec)


class EDataServer:
    SOURCE_EXTENSION_CALENDAR = "Calendar"
    SOURCE_EXTENSION_GOA = "GNOME Online Accounts"
    SOURCE_EXTENSION_COLLECTION = "Collection"
    class SourceRegistry:
        @staticmethod
        def new_sync(cancellable):
            return _Registry()


class _Account:
    def __init__(self, spec):
        self.spec = spec
    def get_provider_type(self):
        return self.spec["type"]
    def get_id(self):
        return self.spec["id"]
    def get_calendar_disabled(self):
        return self.spec.get("disabled", False)


class _AccountObject:
    def __init__(self, spec):
        self.spec = spec
    def get_account(self):
        return _Account(self.spec)
    def get_calendar(self):
        # GOA exports a calendar only where one is served and switched on.
        return object() if self.spec.get("calendar") and not self.spec.get("disabled") else None


class Goa:
    class Client:
        @staticmethod
        def new_sync(cancellable):
            return Goa
    @staticmethod
    def get_accounts():
        return [_AccountObject(spec) for spec in CONFIG.get("accounts", [])]
`;

function runFakeEds(sources, deadlineSeconds, accounts = []) {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "calendar-eds-"));
    try {
        const gi = path.join(tmp, "gi");
        fs.mkdirSync(path.join(gi, "repository"), { recursive: true });
        fs.writeFileSync(path.join(gi, "__init__.py"),
            "def require_version(namespace, version):\n    pass\n");
        fs.writeFileSync(path.join(gi, "repository", "__init__.py"), FAKE_GI_REPOSITORY);
        const log = path.join(tmp, "connects.log");
        fs.writeFileSync(log, "");
        const helper = path.join(shellDir, "scripts", "calendar-events.py");
        const script = [
            "import importlib.util, sys, time",
            `sys.path.insert(0, ${JSON.stringify(tmp)})`,
            `spec = importlib.util.spec_from_file_location("calendar_events", ${JSON.stringify(helper)})`,
            "module = importlib.util.module_from_spec(spec)",
            "spec.loader.exec_module(module)",
            `module.arm_deadline(${deadlineSeconds})`,
            "module.main(['1000', '100000'])",
        ].join("\n");
        const started = Date.now();
        const run = spawnSync("python3", ["-B", "-c", script], {
            encoding: "utf8",
            timeout: 15000,
            env: { ...process.env, FAKE_EDS: JSON.stringify({ sources, accounts }), FAKE_EDS_LOG: log },
        });
        return {
            run,
            wallMs: Date.now() - started,
            payload: run.stdout ? JSON.parse(run.stdout) : null,
            connects: fs.readFileSync(log, "utf8").trim().split("\n").filter(Boolean)
                .map(line => JSON.parse(line)),
        };
    } finally {
        fs.rmSync(tmp, { recursive: true, force: true });
    }
}

test("every calendar-capable online account counts, and its calendars are online ones", () => {
    const { run, payload } = runFakeEds([
        { uid: "m365", name: "Work", backend: "microsoft365" },
        { uid: "ews", name: "Office", backend: "ews" },
        { uid: "local", name: "Personal" },
    ], 10, [
        { id: "a1", type: "ms_graph", calendar: true },
        { id: "a2", type: "exchange", calendar: true, disabled: true },
        { id: "a3", type: "owncloud", calendar: true },
        { id: "a4", type: "webdav", calendar: false, disabled: true },
        { id: "a5", type: "webdav", calendar: true, disabled: true },
        { id: "a6", type: "webdav", calendar: true },
        { id: "a7", type: "imap_smtp" },
    ]);
    assert.equal(run.status, 0, run.stderr);
    // GOA marks a contacts-only WebDAV account like one with its calendars
    // switched off, so WebDAV counts only while it offers a calendar; a mail
    // account never does.
    assert.equal(payload.onlineAccounts, 4);
    assert.equal(payload.onlineCalendarAccounts, 3);
    assert.deepEqual(payload.calendars.map(calendar => [calendar.name, calendar.isOnline]),
        [["Office", true], ["Personal", false], ["Work", true]]);
});

test("calendar sources connect side by side with a one-second connect wait", () => {
    const { run, payload, connects } = runFakeEds([
        { uid: "work", name: "Work", syncConnect: true,
            events: [{ uid: "standup", summary: "Standup", start: 3000, end: 3600 }] },
        { uid: "home", name: "Home", syncConnect: true,
            events: [
                { uid: "dentist", summary: "Dentist", start: 2000, end: 2600 },
                { uid: "gone", summary: "Cancelled", start: 2500, end: 2600,
                    status: "cancelled" },
            ] },
        { uid: "broken", name: "Broken", syncConnect: true, generateError: "offline" },
    ], 10);
    assert.equal(run.status, 0, run.stderr);
    assert.deepEqual(connects.map(connect => connect.wait), [1, 1, 1]);

    assert.equal(payload.available, true);
    assert.deepEqual(payload.events.map(event => [event.summary, event.startMs, event.calendar]),
        [["Dentist", 2000000, "Home"], ["Standup", 3000000, "Work"]]);
    assert.deepEqual(payload.calendars.map(calendar => calendar.name), ["Broken", "Home", "Work"]);
    assert.deepEqual(payload.sourceErrors, [{ calendar: "Broken", message: "offline" }]);
    assert.equal(payload.rangeStartMs, 1000000);
});

test("the deadline keeps the calendars that answered and names the one that did not", () => {
    const { run, wallMs, payload } = runFakeEds([
        { uid: "work", name: "Work",
            events: [{ uid: "standup", summary: "Standup", start: 3000, end: 3600 }] },
        { uid: "remote", name: "Remote", connectDelay: 30 },
    ], 1);
    assert.equal(run.status, 0, run.stderr);
    assert.ok(wallMs < 8000, `the deadline did not end the helper (${wallMs}ms)`);
    assert.equal(payload.available, true, "one slow calendar must not blank the rest");
    assert.deepEqual(payload.events.map(event => event.summary), ["Standup"]);
    assert.deepEqual(payload.sourceErrors,
        [{ calendar: "Remote", message: "Calendar request timed out" }]);
    const normalized = Calendar.normalizePayload(payload);
    assert.equal(normalized.available, true);
    assert.equal(normalized.sourceErrors.length, 1);
});

test("the Day sheet says when a calendar could not be read", () => {
    // A timed-out calendar leaves the others' events on screen; without a
    // note the Day sheet's schedule looks complete.
    const warning = /Text \{\s*id: partialWarningText\s*visible: Calendar\.partialWarning !== "" && Calendar\.ready[\s\S]{0,120}?text: Calendar\.partialWarning/;
    assert.match(read("Popovers/DaySheetPopover.qml"), warning);
});

test("the Day sheet is a calendar-only virtualized agenda with lazy subviews and themed scrollbars", () => {
    const grid = read("Popovers/MonthGrid.qml");
    const sheet = read("Popovers/DaySheetPopover.qml");
    const detail = read("Popovers/CalendarEventDetail.qml");
    const editor = read("Popovers/CalendarEventEditor.qml");
    const timePicker = read("Popovers/CalendarTimePicker.qml");
    const host = read("Bar/PopoutHost.qml");
    const calendarSvc = read("Common/Calendar.qml");
    const weather = read("Popovers/WeatherPopover.qml");
    const qmldir = read("Popovers/qmldir");

    assert.match(qmldir, /^MonthGrid MonthGrid\.qml$/m);
    assert.match(qmldir, /^WeatherPopover WeatherPopover\.qml$/m);
    assert.match(qmldir, /^CalendarEventDetail CalendarEventDetail\.qml$/m);
    assert.match(qmldir, /^CalendarEventEditor CalendarEventEditor\.qml$/m);
    assert.match(qmldir, /^CalendarDatePicker CalendarDatePicker\.qml$/m);
    assert.match(qmldir, /^CalendarTimePicker CalendarTimePicker\.qml$/m);

    // Six Monday-first weeks; single O(N) dot-bucketing pass instead of 42
    // per-cell scans or nested Repeaters; today is the accent pill and a
    // chosen date a selected tile.
    assert.match(grid, /model: 42/);
    assert.match(grid, /readonly property int startOffset: \(first\.getDay\(\) \+ 6\) % 7/);
    assert.match(grid, /CalendarHelpers\.monthDayDots\(root\.events, root\.first, 3\)/);
    assert.doesNotMatch(grid, /eventsInRange/);
    assert.match(grid, /tileColor: isToday \? Theme\.accent\s*: isSelected \? Theme\.selectedFill/);
    assert.match(grid, /color: day\.isToday \? Island\.ink : day\.tileColor/);
    assert.match(sheet, /id: monthGrid\s*circular: root\.inIsland/);
    assert.match(grid, /: day\.inMonth \|\| day\.isSelected \? Theme\.textHi : Theme\.textFaint/);
    assert.match(grid, /property real cellHeight: Math\.max\(32, Theme\.scaled\(32\)\)/);
    assert.match(grid, /signal chosen\(var date\)/);

    // Clock hero and weather details moved off the calendar popover.
    assert.doesNotMatch(sheet, /\bWeather\./);
    assert.doesNotMatch(sheet, /Theme\.typography\.clock/);
    assert.doesNotMatch(sheet, /weather_sky\.frag\.qsb/);

    // Choosing a date on the month grid selects it and scrolls the virtualized
    // ListView schedule to that day rather than closing the popover.
    assert.match(sheet, /MonthGrid \{[\s\S]*?month: root\.shownMonth[\s\S]*?selected: root\.selectedDate[\s\S]*?onChosen: date => root\.chooseDay\(date\)/);
    // Every open, warm or the first after the panel loads, starts on today.
    assert.match(sheet, /function openOnToday\(\) \{\s*monthTurns = false;\s*monthOffset = 0;[\s\S]{0,600}?scrollToDay\(root\.todayDayMs, false\)/);
    assert.match(sheet, /Component\.onCompleted: \{\s*if \(visible\)\s*openOnToday\(\);/);
    assert.match(sheet, /onVisibleChanged: \{\s*if \(visible\) \{\s*openOnToday\(\);/);
    assert.match(sheet, /Calendar\.ensureMonth\(shownMonth, false\)/);
    assert.match(sheet, /ListView \{\s*id: agendaList/);

    // Detail view, event editor, and inline pickers are lazy-loaded so opening
    // the calendar popover only instantiates the visible month + agenda rows.
    assert.match(sheet, /Loader \{\s*id: detailLoader[\s\S]*?active: root\.viewMode === "detail" && root\.activeEvent !== null/);
    assert.match(sheet, /Loader \{\s*id: editorLoader[\s\S]*?active: root\.editing/);
    assert.doesNotMatch(sheet, /CalendarDatePicker \{|CalendarTimePicker \{/);
    assert.match(editor, /Loader \{\s*active: root\.sheet\.activePicker === "startDate"/);
    assert.match(editor, /Loader \{\s*active: !root\.sheet\.draftAllDay\s*&& root\.sheet\.activePicker === "startTime"/);
    assert.match(editor, /CalendarDatePicker \{/);
    assert.match(editor, /CalendarTimePicker \{/);

    // Warm-latch calendar in PopoutHost so reopens skip incubation, and skip
    // unchanged payload reassignments on background refreshes.
    assert.match(host, /warmNames:\s*\[[^\]]*"calendar"/);
    assert.match(calendarSvc, /lastPayloadFingerprint/);

    // Every scrollable area (agenda, event details, edit/new form, time slots)
    // uses Cybex OS's themed ScrollChrome as a viewport sibling, never a
    // standard Qt ScrollBar or ScrollView.
    for (const [label, src] of [
        ["DaySheetPopover", sheet],
        ["CalendarEventDetail", detail],
        ["CalendarEventEditor", editor],
        ["CalendarTimePicker", timePicker]
    ]) {
        assert.doesNotMatch(src, /\bScrollBar\b|\bScrollView\b/, `${label} must not use Qt ScrollBar/ScrollView`);
    }
    assert.match(sheet, /ScrollChrome \{\s*anchors\.fill: agendaList\s*target: agendaList\s*edgeColor: root\.surfaceColor\s*thumbColor: Theme\.accent/);
    assert.match(detail, /ScrollChrome \{\s*anchors\.fill: detailFlick\s*target: detailFlick\s*edgeColor: root\.sheet\.surfaceColor\s*thumbColor: Theme\.accent/);
    assert.match(editor, /ScrollChrome \{\s*anchors\.fill: formFlick\s*target: formFlick\s*edgeColor: root\.sheet\.surfaceColor\s*thumbColor: Theme\.accent/);
    assert.match(timePicker, /ListView \{\s*id: slotList/);
    assert.match(timePicker, /ScrollChrome \{\s*anchors\.fill: slotList\s*target: slotList\s*edgeColor: root\.edgeColor\s*thumbColor: Theme\.accent/);

    // Event detail, edit, create, and delete actions wire cleanly into Calendar.
    assert.match(sheet, /Calendar\.createEvent\(/);
    assert.match(sheet, /Calendar\.updateEvent\(/);
    assert.match(sheet, /Calendar\.deleteEvent\(/);
    assert.match(sheet, /function handleEscape\(\): bool/);

    // WeatherPopover retains the no-location prompt for the optional Weather pill.
    assert.match(weather, /id: locationPrompt\s*visible: !Weather\.locationSet/);
});

test("CalendarHelpers time slots, steppers, duration presets, and duration-preserving shifts", () => {
    assert.deepEqual(Calendar.parseTimeText("0930"), { hours: 9, minutes: 30 });
    assert.deepEqual(Calendar.parseTimeText("14.45"), { hours: 14, minutes: 45 });
    assert.deepEqual(Calendar.parseTimeText("9pm"), { hours: 21, minutes: 0 });

    assert.deepEqual(Calendar.stepTimeMinutes(0, 0, -15), { hours: 23, minutes: 45 });
    assert.deepEqual(Calendar.stepTimeMinutes(23, 45, 30), { hours: 0, minutes: 15 });

    const slots = Calendar.timeSlots(15);
    assert.equal(slots.length, 96);
    assert.deepEqual(slots[0], { hours: 0, minutes: 0, totalMinutes: 0 });
    assert.deepEqual(slots[95], { hours: 23, minutes: 45, totalMinutes: 1425 });

    assert.equal(
        Calendar.durationMinutesBetween("2026-12-07", "09:30", "2026-12-07", "10:15"),
        45
    );
    assert.deepEqual(
        Calendar.applyDuration("2026-12-07", "23:30", 60, true),
        { endDate: "2026-12-08", endTime: "00:30" }
    );
    assert.deepEqual(
        Calendar.shiftPreservingDuration(
            "2026-12-07", "09:00", "2026-12-07", "09:45",
            "2026-12-07", "14:30", true
        ),
        { startDate: "2026-12-07", startTime: "14:30", endDate: "2026-12-07", endTime: "15:15" }
    );
    assert.deepEqual(
        Calendar.shiftPreservingDuration(
            "2026-12-07", "09:00", "2026-12-07", "10:00",
            "2026-12-07", "23:30", false
        ),
        { startDate: "2026-12-07", startTime: "23:30", endDate: "2026-12-08", endTime: "12:30 AM" }
    );
});

test("CalendarHelpers groups days, expands multi-day events, and keeps empty selected days", () => {
    const dec1 = new Date(2026, 11, 1).getTime();
    const dec10 = new Date(2026, 11, 10).getTime();
    const dec7 = new Date(2026, 11, 7).getTime();
    const dec8 = new Date(2026, 11, 8).getTime();
    const dec9 = new Date(2026, 11, 9).getTime();

    const list = [
        event("Trip", dec7, dec9, { allDay: true }),
        event("Standup", new Date(2026, 11, 7, 9, 30).getTime(),
            new Date(2026, 11, 7, 10, 0).getTime()),
        event("Dentist", new Date(2026, 11, 8, 11, 0).getTime(),
            new Date(2026, 11, 8, 11, 45).getTime())
    ];
    // Selected day dec5 has no events, today is dec7.
    const dec5 = new Date(2026, 11, 5).getTime();
    const groups = Calendar.dayGroups(list, dec1, dec10, dec7, dec5);
    assert.deepEqual(groups.map(g => g.dateIso), ["2026-12-05", "2026-12-07", "2026-12-08"]);
    assert.deepEqual(groups[0].events, []);
    // All-day event sorts before timed event on dec7, and spans dec8 too.
    assert.deepEqual(groups[1].events.map(e => e.summary), ["Trip", "Standup"]);
    assert.deepEqual(groups[2].events.map(e => e.summary), ["Trip", "Dentist"]);

    // Negative/unset anchor values (-1, null, NaN) never synthesize a 1970 day.
    const noAnchor = Calendar.dayGroups(list, dec1, dec10, dec7, -1);
    assert.deepEqual(noAnchor.map(g => g.dateIso), ["2026-12-07", "2026-12-08"]);

    // Flat virtualized agendaRows + dayRowIndex lookup.
    const rows = Calendar.agendaRows(list, dec1, dec10, dec7, dec5);
    assert.deepEqual(rows.map(r => `${r.kind}:${r.dateIso}`), [
        "day:2026-12-05",
        "empty:2026-12-05",
        "day:2026-12-07",
        "event:2026-12-07",
        "event:2026-12-07",
        "day:2026-12-08",
        "event:2026-12-08",
        "event:2026-12-08"
    ]);
    assert.equal(Calendar.dayRowIndex(rows, dec5), 0);
    assert.equal(Calendar.dayRowIndex(rows, dec7), 2);
    assert.equal(Calendar.dayRowIndex(rows, dec8), 5);
    assert.equal(Calendar.dayRowIndex(rows, dec9), -1);

    // Single-pass monthDayDots buckets at most 3 colors across all 42 cells.
    const dec2026First = new Date(2026, 11, 1); // Tuesday -> startOffset 1 (Nov 30 is cell 0)
    const dense = [
        event("A", new Date(2026, 11, 7, 8, 0).getTime(), new Date(2026, 11, 7, 9, 0).getTime(), { color: "#111111" }),
        event("B", new Date(2026, 11, 7, 10, 0).getTime(), new Date(2026, 11, 7, 11, 0).getTime(), { color: "#222222" }),
        event("C", new Date(2026, 11, 7, 12, 0).getTime(), new Date(2026, 11, 7, 13, 0).getTime(), { color: "#333333" }),
        event("D", new Date(2026, 11, 7, 14, 0).getTime(), new Date(2026, 11, 7, 15, 0).getTime(), { color: "#444444" }),
        event("Span", dec7, dec9, { allDay: true, color: "#555555" })
    ];
    const dots = Calendar.monthDayDots(dense, dec2026First, 3);
    assert.equal(dots.length, 42);
    // Dec 7 is offset 1 + 6 = cell 7; Dec 8 is cell 8; Dec 9 (exclusive end) is cell 9.
    assert.deepEqual(dots[7], ["#111111", "#222222", "#333333"]);
    assert.deepEqual(dots[8], ["#555555"]);
    assert.deepEqual(dots[9], []);
});

test("CalendarHelpers validates drafts, parses 12h/24h times, and extracts meeting URLs", () => {
    assert.equal(Calendar.parseDateIso("2026-02-30"), null);
    assert.deepEqual(Calendar.parseTimeText("9:30"), { hours: 9, minutes: 30 });
    assert.deepEqual(Calendar.parseTimeText("2:15 PM"), { hours: 14, minutes: 15 });
    assert.deepEqual(Calendar.parseTimeText("12:00 am"), { hours: 0, minutes: 0 });
    assert.equal(Calendar.parseTimeText("25:00"), null);

    const missingTitle = Calendar.validateDraft({
        calendarUid: "work", summary: "   ", allDay: false,
        startDate: "2026-12-07", startTime: "09:00", endTime: "10:00"
    });
    assert.equal(missingTitle.ok, false);
    assert.equal(missingTitle.errorKey, "missingTitle");

    const reversed = Calendar.validateDraft({
        calendarUid: "work", summary: "Sync", allDay: false,
        startDate: "2026-12-07", endDate: "2026-12-07",
        startTime: "11:00", endTime: "10:00"
    });
    assert.equal(reversed.ok, false);
    assert.equal(reversed.errorKey, "endBeforeStart");

    const allDay = Calendar.validateDraft({
        calendarUid: "work", summary: "Conference", allDay: true,
        startDate: "2026-12-07", endDate: "2026-12-08",
        location: "Amsterdam", description: "Bring badge"
    });
    assert.equal(allDay.ok, true);
    assert.equal(allDay.payload.startDate, "2026-12-07");
    assert.equal(allDay.payload.endDate, "2026-12-09"); // exclusive for iCal

    assert.equal(Calendar.recurrenceKind("FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"), "weekdays");
    assert.equal(Calendar.recurrenceKind("FREQ=DAILY"), "daily");
    assert.equal(Calendar.recurrenceKind("FREQ=YEARLY"), "yearly");
    assert.equal(Calendar.extractMeetingUrl({
        url: "", location: "Join at https://meet.example.com/abc-123.", description: ""
    }), "https://meet.example.com/abc-123");
    assert.equal(Calendar.extractMeetingUrl({
        url: "javascript:alert(1)", location: "http://insecure.example", description: ""
    }), "");

    const cals = [
        { uid: "ro", name: "Birthdays", readonly: true, isDefault: true },
        { uid: "home", name: "Home", readonly: false, isDefault: false },
        { uid: "work", name: "Work", readonly: false, isDefault: true }
    ];
    assert.deepEqual(Calendar.writableCalendars(cals).map(c => c.uid), ["home", "work"]);
    assert.equal(Calendar.defaultCalendarUid(cals), "work");
});

test("calendar-events.py reports readonly, default calendar, notes, recurrence, and attendees", () => {
    const { run, payload } = runFakeEds([
        {
            uid: "work", name: "Work", default: true, readonly: false,
            events: [{
                uid: "m1", summary: "Standup", start: 3000, end: 4800,
                location: "Room 4B", description: "Daily check-in",
                url: "https://meet.example.com/standup",
                rrule: "FREQ=WEEKLY;BYDAY=MO",
                attendees: [{ name: "Anna", email: "anna@example.com", status: "ACCEPTED" }]
            }]
        },
        {
            uid: "birthdays", name: "Birthdays", readonly: true,
            events: [{ uid: "b1", summary: "Emma", start: 5000, end: 91400, allDay: true }]
        }
    ], 10);
    assert.equal(run.status, 0, run.stderr);
    const workCal = payload.calendars.find(c => c.uid === "work");
    const bdayCal = payload.calendars.find(c => c.uid === "birthdays");
    assert.equal(workCal.readonly, false);
    assert.equal(workCal.isDefault, true);
    assert.equal(bdayCal.readonly, true);
    assert.equal(bdayCal.isDefault, false);

    const standup = payload.events.find(e => e.uid === "m1");
    assert.equal(standup.description, "Daily check-in");
    assert.equal(standup.url, "https://meet.example.com/standup");
    assert.equal(standup.recurring, true);
    assert.equal(standup.recurrenceRule, "FREQ=WEEKLY;BYDAY=MO");
    assert.equal(standup.occurrenceId, "T3000");
    assert.equal(standup.readonly, false);
    assert.deepEqual(standup.attendees, [
        { name: "Anna", email: "anna@example.com", status: "ACCEPTED" }
    ]);
    const bday = payload.events.find(e => e.uid === "b1");
    assert.equal(bday.readonly, true);
});

const FAKE_MUTATE_GI = String.raw`
import json, os

STATE = json.loads(os.environ["FAKE_MUTATE_STATE"])
OUT_LOG = os.environ["FAKE_MUTATE_LOG"]


def record(entry):
    with open(OUT_LOG, "a") as handle:
        handle.write(json.dumps(entry) + "\n")


class _Zone:
    def __init__(self, tzid):
        self._tzid = tzid
    def get_tzid(self):
        return self._tzid


class _Time:
    def __init__(self, seconds=0, is_date=False, raw="", is_utc=False):
        self.seconds = seconds
        self._is_date = is_date
        self.raw = raw
        self._is_utc = is_utc
    def is_null_time(self):
        return False
    def is_date(self):
        return self._is_date
    def is_utc(self):
        return self._is_utc
    def get_timezone(self):
        return None
    def as_timet_with_zone(self, zone):
        return self.seconds


class _Param:
    def __init__(self, name, value):
        self.name = name
        self.value = value


class _Prop:
    def __init__(self, kind, value):
        self.kind = kind
        self.value = value
        self.params = []
    def add_parameter(self, param):
        self.params.append((param.name, param.value))


class _Component:
    def __init__(self, data=None):
        data = data or {}
        self.uid = data.get("uid", "")
        self.props = {}
        for key in ("SUMMARY", "LOCATION", "DESCRIPTION", "RRULE", "DURATION", "ATTENDEE", "X-KEEP"):
            if key in data:
                self.props[key] = [_Prop(key, data[key])]
        if "start" in data:
            self.props["DTSTART"] = [_Prop("DTSTART", _Time(seconds=data["start"], is_date=bool(data.get("allDay", False))))]
        if "end" in data:
            self.props["DTEND"] = [_Prop("DTEND", _Time(seconds=data["end"], is_date=bool(data.get("allDay", False))))]
    def get_uid(self):
        return self.uid
    def get_dtstart(self):
        items = self.props.get("DTSTART")
        return items[0].value if items else None
    def get_first_property(self, kind):
        items = self.props.get(kind)
        return items[0] if items else None
    def remove_property(self, prop):
        items = self.props.get(prop.kind, [])
        if prop in items:
            items.remove(prop)
    def add_property(self, prop):
        self.props.setdefault(prop.kind, []).append(prop)
    def set_summary(self, value):
        self.props["SUMMARY"] = [_Prop("SUMMARY", value)]
    def set_location(self, value):
        self.props["LOCATION"] = [_Prop("LOCATION", value)]
    def set_description(self, value):
        self.props["DESCRIPTION"] = [_Prop("DESCRIPTION", value)]
    def snapshot(self):
        out = {}
        for kind, items in self.props.items():
            if not items:
                continue
            val = items[0].value
            if isinstance(val, _Time):
                out[kind] = {"seconds": val.seconds, "isDate": val._is_date, "raw": val.raw, "params": items[0].params}
            else:
                out[kind] = val
        return out


class _Client:
    def __init__(self, spec):
        self.spec = spec
    def is_readonly(self):
        return bool(self.spec.get("readonly", False))
    def set_default_timezone(self, zone):
        pass
    def add_timezone_sync(self, zone, cancellable):
        return True
    def get_object_sync(self, uid, rid, cancellable):
        key = f"{uid}:{rid}" if rid else uid
        found = self.spec.get("objects", {}).get(key)
        if found is None:
            raise RuntimeError("not found")
        return True, _Component(found)
    def create_object_sync(self, comp, flags, cancellable):
        if self.spec.get("failCreate"):
            return False, ""
        uid = self.spec.get("createdUid", "created-1")
        comp.uid = uid
        record({"op": "create", "cal": self.spec["uid"], "uid": uid, "comp": comp.snapshot()})
        return True, uid
    def modify_object_sync(self, comp, mod, flags, cancellable):
        record({"op": "modify", "cal": self.spec["uid"], "uid": comp.uid, "mod": mod, "comp": comp.snapshot()})
        return True
    def remove_object_sync(self, uid, rid, mod, flags, cancellable):
        record({"op": "remove", "cal": self.spec["uid"], "uid": uid, "rid": rid, "mod": mod})
        return True


class _Source:
    def __init__(self, spec):
        self.spec = spec
    def get_enabled(self):
        return self.spec.get("enabled", True)


class _Registry:
    def ref_source(self, uid):
        for spec in STATE["sources"]:
            if spec["uid"] == uid:
                return _Source(spec)
        return None


class EDataServer:
    class SourceRegistry:
        @staticmethod
        def new_sync(cancellable):
            return _Registry()


class ECal:
    class ClientSourceType:
        EVENTS = "events"
    class OperationFlags:
        NONE = 0
    class ObjModType:
        THIS = "THIS"
        ALL = "ALL"
    @staticmethod
    def util_get_system_timezone():
        return _Zone("Europe/Amsterdam")
    class Client:
        @staticmethod
        def connect_sync(source, source_type, wait, cancellable):
            return _Client(source.spec)


class ICalGLib:
    class PropertyKind:
        SUMMARY_PROPERTY = "SUMMARY"
        LOCATION_PROPERTY = "LOCATION"
        DESCRIPTION_PROPERTY = "DESCRIPTION"
        DTSTART_PROPERTY = "DTSTART"
        DTEND_PROPERTY = "DTEND"
        DTSTAMP_PROPERTY = "DTSTAMP"
        DURATION_PROPERTY = "DURATION"
        RRULE_PROPERTY = "RRULE"
        RDATE_PROPERTY = "RDATE"
        EXDATE_PROPERTY = "EXDATE"
        RECURRENCEID_PROPERTY = "RECURRENCEID"
        UID_PROPERTY = "UID"
    class Timezone:
        @staticmethod
        def get_utc_timezone():
            return _Zone("UTC")
    class Parameter:
        @staticmethod
        def new_tzid(tzid):
            return _Param("TZID", tzid)
    class Property:
        @staticmethod
        def new_dtstart(t): return _Prop("DTSTART", t)
        @staticmethod
        def new_dtend(t): return _Prop("DTEND", t)
        @staticmethod
        def new_dtstamp(t): return _Prop("DTSTAMP", t)
        @staticmethod
        def new_recurrenceid(t): return _Prop("RECURRENCEID", t)
    class Time:
        @staticmethod
        def new_from_string(s):
            return _Time(is_date=(len(s) == 8), raw=s, is_utc=s.endswith("Z"))
        @staticmethod
        def new_from_timet_with_zone(seconds, only_date, zone):
            return _Time(seconds=seconds, is_date=bool(only_date), is_utc=(zone.get_tzid() == "UTC"))
        @staticmethod
        def new_current_with_zone(zone):
            return _Time(seconds=999999, is_utc=True)
    class Component:
        @staticmethod
        def new_vevent():
            return _Component()
`;

function runFakeMutate(sources, request) {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "calendar-mutate-"));
    try {
        const gi = path.join(tmp, "gi");
        fs.mkdirSync(path.join(gi, "repository"), { recursive: true });
        fs.writeFileSync(path.join(gi, "__init__.py"),
            "def require_version(namespace, version):\n    pass\n");
        fs.writeFileSync(path.join(gi, "repository", "__init__.py"), FAKE_MUTATE_GI);
        const log = path.join(tmp, "ops.log");
        fs.writeFileSync(log, "");
        const helper = path.join(shellDir, "scripts", "calendar-mutate.py");
        const script = [
            "import importlib.util, sys",
            `sys.path.insert(0, ${JSON.stringify(tmp)})`,
            `spec = importlib.util.spec_from_file_location("calendar_mutate", ${JSON.stringify(helper)})`,
            "module = importlib.util.module_from_spec(spec)",
            "spec.loader.exec_module(module)",
            "module.main(sys.stdin.readline())",
        ].join("\n");
        const run = spawnSync("python3", ["-B", "-c", script], {
            encoding: "utf8",
            input: JSON.stringify(request) + "\n",
            timeout: 15000,
            env: {
                ...process.env,
                FAKE_MUTATE_STATE: JSON.stringify({ sources }),
                FAKE_MUTATE_LOG: log,
            },
        });
        return {
            run,
            reply: run.stdout ? JSON.parse(run.stdout) : null,
            ops: fs.readFileSync(log, "utf8").trim().split("\n").filter(Boolean)
                .map(line => JSON.parse(line)),
        };
    } finally {
        fs.rmSync(tmp, { recursive: true, force: true });
    }
}

test("calendar-mutate.py creates timed and all-day events and rejects read-only calendars", () => {
    const sources = [
        { uid: "work", readonly: false, createdUid: "new-42" },
        { uid: "birthdays", readonly: true }
    ];
    const created = runFakeMutate(sources, {
        action: "create", calendarUid: "work", summary: "Design sync",
        location: "Room 4B", description: "Agenda notes",
        allDay: false, startMs: 1796634000000, endMs: 1796637600000
    });
    assert.equal(created.run.status, 0, created.run.stderr);
    assert.deepEqual(created.reply, { ok: true, action: "create", uid: "new-42", calendarUid: "work" });
    assert.equal(created.ops.length, 1);
    assert.equal(created.ops[0].comp.SUMMARY, "Design sync");
    assert.equal(created.ops[0].comp.LOCATION, "Room 4B");
    assert.equal(created.ops[0].comp.DTSTART.isDate, false);
    assert.deepEqual(created.ops[0].comp.DTSTART.params, [["TZID", "Europe/Amsterdam"]]);

    const allDay = runFakeMutate(sources, {
        action: "create", calendarUid: "work", summary: "Offsite",
        allDay: true, startMs: 1796601600000, endMs: 1796688000000,
        startDate: "2026-12-07", endDate: "2026-12-08"
    });
    assert.equal(allDay.reply.ok, true);
    assert.equal(allDay.ops[0].comp.DTSTART.isDate, true);
    assert.equal(allDay.ops[0].comp.DTSTART.raw, "20261207");
    assert.equal(allDay.ops[0].comp.DTEND.raw, "20261208");

    const ro = runFakeMutate(sources, {
        action: "create", calendarUid: "birthdays", summary: "Nope",
        allDay: false, startMs: 1000, endMs: 2000
    });
    assert.equal(ro.reply.ok, false);
    assert.match(ro.reply.error, /read-only/i);
    assert.equal(ro.ops.length, 0);
});

test("calendar-mutate.py modifies preserving unknown fields, handles recurring scope, moves, and deletes", () => {
    const sources = [
        {
            uid: "work", readonly: false,
            objects: {
                "e1": {
                    uid: "e1", SUMMARY: "Old title", LOCATION: "Room 1",
                    DESCRIPTION: "Old note", DURATION: "PT1H",
                    ATTENDEE: "mailto:anna@example.com", "X-KEEP": "yes",
                    start: 10000, end: 13600
                },
                "rec1": {
                    uid: "rec1", SUMMARY: "Weekly sync", RRULE: "FREQ=WEEKLY",
                    start: 100000, end: 103600
                }
            }
        },
        { uid: "personal", readonly: false, createdUid: "moved-9" },
        { uid: "broken", readonly: false, failCreate: true }
    ];

    // Modify preserves ATTENDEE and X-KEEP, strips DURATION, and clears empty LOCATION.
    const edited = runFakeMutate(sources, {
        action: "update", calendarUid: "work", uid: "e1",
        summary: "New title", location: "", description: "Updated",
        allDay: false, startMs: 20000000, endMs: 23600000
    });
    assert.equal(edited.reply.ok, true);
    assert.equal(edited.ops[0].op, "modify");
    assert.equal(edited.ops[0].comp.SUMMARY, "New title");
    assert.equal(edited.ops[0].comp.LOCATION, undefined);
    assert.equal(edited.ops[0].comp.DURATION, undefined);
    assert.equal(edited.ops[0].comp.ATTENDEE, "mailto:anna@example.com");
    assert.equal(edited.ops[0].comp["X-KEEP"], "yes");

    // Recurring edit with scope="this" detaches with RECURRENCE-ID and drops RRULE.
    const editThis = runFakeMutate(sources, {
        action: "update", calendarUid: "work", uid: "rec1",
        recurring: true, recurrenceId: "20261214T093000", scope: "this",
        originalStartMs: 500000000,
        summary: "One-off sync", allDay: false, startMs: 500000000, endMs: 503600000
    });
    assert.equal(editThis.reply.ok, true);
    assert.equal(editThis.ops[0].mod, "THIS");
    assert.equal(editThis.ops[0].comp.RRULE, undefined);
    assert.equal(editThis.ops[0].comp.RECURRENCEID.raw, "20261214T093000");

    // Recurring edit with scope="all" shifts master start by delta (+1800s) instead of jumping to occurrence date.
    const editAll = runFakeMutate(sources, {
        action: "update", calendarUid: "work", uid: "rec1",
        recurring: true, recurrenceId: "20261214T093000", scope: "all",
        originalStartMs: 500000000,
        summary: "Weekly sync renamed", allDay: false, startMs: 501800000, endMs: 505400000
    });
    assert.equal(editAll.reply.ok, true);
    assert.equal(editAll.ops[0].mod, "ALL");
    assert.equal(editAll.ops[0].comp.DTSTART.seconds, 101800);
    assert.equal(editAll.ops[0].comp.DTEND.seconds, 105400);

    // Move across calendars creates in target first, then removes from source.
    const moved = runFakeMutate(sources, {
        action: "update", calendarUid: "work", targetCalendarUid: "personal",
        uid: "e1", summary: "Moved event", allDay: false,
        startMs: 20000000, endMs: 23600000
    });
    assert.equal(moved.reply.ok, true);
    assert.equal(moved.reply.calendarUid, "personal");
    assert.deepEqual(moved.ops.map(o => [o.op, o.cal]), [["create", "personal"], ["remove", "work"]]);

    // If creating in the target fails, the source copy must NOT be deleted.
    const failedMove = runFakeMutate(sources, {
        action: "update", calendarUid: "work", targetCalendarUid: "broken",
        uid: "e1", summary: "Should stay", allDay: false,
        startMs: 20000000, endMs: 23600000
    });
    assert.equal(failedMove.reply.ok, false);
    assert.equal(failedMove.ops.length, 0);

    // Delete single instance vs whole series.
    const delThis = runFakeMutate(sources, {
        action: "delete", calendarUid: "work", uid: "rec1",
        recurrenceId: "20261214T093000", scope: "this"
    });
    assert.equal(delThis.reply.ok, true);
    assert.deepEqual(delThis.ops[0], {
        op: "remove", cal: "work", uid: "rec1", rid: "20261214T093000", mod: "THIS"
    });
});

test("the Day sheet follows the popover rules: one header, two button styles, plain errors", () => {
    const sheet = read("Popovers/DaySheetPopover.qml");
    const detail = read("Popovers/CalendarEventDetail.qml");
    const editor = read("Popovers/CalendarEventEditor.qml");

    // The month is the popover's header, with the arrows as its actions;
    // "Schedule" stays the right pane's own heading.
    assert.match(sheet, /PopoverHeader \{\s*id: monthHeader\s*glyph: root\.inIsland \? "" : "calendar"[\s\S]{0,900}?id: monthActions[\s\S]{0,900}?accessibleName: I18n\.tr\("Previous month"\)[\s\S]{0,300}?accessibleName: I18n\.tr\("Next month"\)/);
    assert.match(sheet, /id: monthTitleMetrics\s*text: I18n\.formatDate\(root\.shownMonth, "MMMM yyyy"\)/);
    assert.match(sheet, /text: I18n\.tr\("Schedule"\)/);
    // The secondary button goes flat only in the island.
    assert.match(sheet, /id: openCalendarLink\s*flat: root\.inIsland/);
    assert.match(sheet, /ActionButton \{\s*id: openCalendarLink[\s\S]{0,200}?glyph: "open_in_new"/);
    assert.doesNotMatch(sheet.slice(sheet.indexOf("id: openCalendarLink"),
        sheet.indexOf("id: openCalendarLink") + 400), /primary: true|fill:/);
    assert.match(sheet, /label: I18n\.tr\("New event"\)\s*primary: true\s*glyph: "add"/);

    // Unavailable: plain words first, the helper's reason second and quieter,
    // and the one way out is the primary button.
    assert.match(sheet, /text: root\.unavailableMessage\(Calendar\.fetchError\)[\s\S]{0,700}?id: unavailableReason[\s\S]{0,300}?text: Calendar\.fetchError[\s\S]{0,160}?font\.pixelSize: Theme\.typography\.metadata\s*color: Theme\.textFaint[\s\S]{0,200}?label: I18n\.tr\("Online accounts"\)\s*primary: true/);
    const body = sheet.match(/function unavailableMessage\(error: string\): string \{([\s\S]*?)\n    \}/)[1];
    const message = new Function("I18n", "error", body).bind(null, { tr: text => text });
    assert.equal(message("GNOME calendar support is not installed (Namespace EDataServer not available)"),
        "Calendar events can't be shown. Calendar support isn't installed.");
    assert.equal(message("Evolution Data Server could not be opened (no registry)"),
        "Calendar events can't be shown. The calendar service didn't start.");
    assert.equal(message("calendar-events.py could not be started"),
        "Calendar events can't be shown. The calendar service didn't start.");
    assert.equal(message("Calendar request timed out"),
        "Calendar events can't be shown. The calendar service didn't answer in time.");
    assert.equal(message(""), "Calendar events can't be shown right now.");

    // Detail and editor: Save is the one primary; the rest are secondary,
    // and only the destructive ones keep a red tint.
    assert.match(editor, /label: Calendar\.mutating \? I18n\.tr\("Saving…"\) : I18n\.tr\("Save"\)\s*primary: true/);
    for (const [label, src] of [["CalendarEventDetail", detail], ["CalendarEventEditor", editor]]) {
        assert.doesNotMatch(src, /fill: "transparent"|fill: Theme\.accent|accentBgSoft/,
            `${label} draws only the two button styles`);
    }
    assert.match(detail, /label: I18n\.tr\("Delete"\)\s*tint: Theme\.redText\s*fill: Theme\.redBgSoft/);

    // Durations are one segmented control in the sans font, units spelled out.
    assert.match(editor, /id: durationTrack[\s\S]{0,300}?height: Theme\.inlineActionHeight[\s\S]{0,300}?color: Theme\.tile/);
    assert.match(editor, /color: chosen \? Theme\.segmentSelected : "transparent"/);
    assert.match(editor, /I18n\.tr\("1 hour"\)[\s\S]{0,80}?I18n\.format\("%1 hours", \[2\]\)/);
    const durations = editor.slice(editor.indexOf("id: durationTrack"), editor.indexOf("Recurring scope"));
    assert.doesNotMatch(durations, /fontNumeric|selectedFill/);
});

test("calendar helpers accept ICalGLib 4.0 and libical 4 IntEnum parameters", () => {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "calendar-ical4-"));
    try {
        const gi = path.join(tmp, "gi");
        fs.mkdirSync(path.join(gi, "repository"), { recursive: true });
        fs.writeFileSync(path.join(gi, "__init__.py"), [
            "def require_version(namespace, version):",
            "    if namespace == 'ICalGLib' and version != '4.0':",
            "        raise ValueError(f'Namespace {namespace} not available for version {version}')",
        ].join("\n") + "\n");
        fs.writeFileSync(path.join(gi, "repository", "__init__.py"), [
            "import enum",
            "class ParameterPartstat(enum.IntEnum):",
            "    X = 20600",
            "    NEEDSACTION = 20601",
            "    ACCEPTED = 20602",
            "class _Param:",
            "    def __init__(self, cn='', partstat=ParameterPartstat.X):",
            "        self._cn = cn",
            "        self._partstat = partstat",
            "    def get_cn(self): return self._cn",
            "    def get_partstat(self): return self._partstat",
            "class _Prop:",
            "    def __init__(self, kind, val, params=None):",
            "        self._kind, self._val, self._params = kind, val, params or {}",
            "    def get_attendee(self): return self._val",
            "    def get_first_parameter(self, k): return self._params.get(k)",
            "    def get_rrule(self):",
            "        class _Rule:",
            "            def to_string(self): return 'FREQ=WEEKLY;BYDAY=MO'",
            "        return _Rule()",
            "class _Time:",
            "    def __init__(self, s): self._s = s",
            "    def is_null_time(self): return False",
            "    def is_date(self): return False",
            "    def get_timezone(self): return None",
            "    def as_timet_with_zone(self, z): return self._s",
            "    def as_ical_string(self): return ''",
            "class _Comp:",
            "    def get_uid(self): return 'u1'",
            "    def get_summary(self): return 'Sync'",
            "    def get_location(self): return ''",
            "    def get_description(self): return ''",
            "    def get_recurrenceid(self): return None",
            "    def get_status(self): return 0",
            "    def get_first_property(self, k):",
            "        if k == 'ATTENDEE':",
            "            self._att = [_Prop('ATTENDEE', 'mailto:alex@example.com', {'CN': _Param(''), 'PARTSTAT': _Param('', ParameterPartstat.NEEDSACTION)})]",
            "            return self._att[0]",
            "        if k == 'RRULE': return _Prop('RRULE', '')",
            "        return None",
            "    def get_next_property(self, k): return None",
            "class ICalGLib:",
            "    class Timezone:",
            "        @staticmethod",
            "        def get_utc_timezone(): return 'UTC'",
            "    class ParameterKind:",
            "        CN_PARAMETER = 'CN'",
            "        PARTSTAT_PARAMETER = 'PARTSTAT'",
            "    class PropertyKind:",
            "        URL_PROPERTY = 'URL'",
            "        RRULE_PROPERTY = 'RRULE'",
            "        RDATE_PROPERTY = 'RDATE'",
            "        ORGANIZER_PROPERTY = 'ORGANIZER'",
            "        ATTENDEE_PROPERTY = 'ATTENDEE'",
            "    class PropertyStatus:",
            "        CANCELLED = 1",
            "        DELETED = 2",
            "class _CalExt:",
            "    def get_selected(self): return True",
            "    def get_backend_name(self): return 'local'",
            "    def get_color(self): return '#62a0ea'",
            "class _Source:",
            "    def get_uid(self): return 'local'",
            "    def get_display_name(self): return 'Personal'",
            "    def get_enabled(self): return True",
            "    def get_parent(self): return ''",
            "    def has_extension(self, ext): return ext == 'Calendar'",
            "    def get_extension(self, ext): return _CalExt()",
            "class EDataServer:",
            "    SOURCE_EXTENSION_CALENDAR = 'Calendar'",
            "    SOURCE_EXTENSION_GOA = 'GOA'",
            "    SOURCE_EXTENSION_COLLECTION = 'Collection'",
            "    class SourceRegistry:",
            "        @staticmethod",
            "        def new_sync(c): return EDataServer.SourceRegistry()",
            "        def list_sources(self, ext): return [_Source()]",
            "        def ref_default_calendar(self): return _Source()",
            "class ECal:",
            "    class ClientSourceType: EVENTS = 1",
            "    @staticmethod",
            "    def util_get_system_timezone(): return 'UTC'",
            "    class Client:",
            "        @staticmethod",
            "        def connect_sync(src, kind, wait, c): return ECal.Client()",
            "        def set_default_timezone(self, tz): pass",
            "        def is_readonly(self): return False",
            "        def generate_instances_sync(self, s, e, cancellable, cb, data):",
            "            cb(_Comp(), _Time(2000), _Time(5600), data, cancellable)",
            "class Goa:",
            "    class Client:",
            "        @staticmethod",
            "        def new_sync(c): return Goa.Client()",
            "        def get_accounts(self): return []",
        ].join("\n") + "\n");
        const eventsHelper = path.join(shellDir, "scripts", "calendar-events.py");
        const run = spawnSync("python3", ["-B", eventsHelper, "1000", "10000"], {
            encoding: "utf8",
            env: { ...process.env, PYTHONPATH: tmp },
        });
        assert.equal(run.status, 0, run.stderr);
        const payload = JSON.parse(run.stdout);
        assert.equal(payload.available, true, payload.error);
        assert.equal(payload.events.length, 1);
        assert.equal(payload.events[0].recurrenceRule, "FREQ=WEEKLY;BYDAY=MO");
        assert.deepEqual(payload.events[0].attendees, [
            { name: "alex@example.com", email: "alex@example.com", status: "NEEDS-ACTION" },
        ]);
    } finally {
        fs.rmSync(tmp, { recursive: true, force: true });
    }
});
