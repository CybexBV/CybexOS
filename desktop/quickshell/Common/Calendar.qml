pragma ComponentBehavior: Bound
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "CalendarHelpers.js" as CalendarHelpers
import "ProcHelpers.js" as ProcHelpers

// System-calendar state backed by GNOME Online Accounts + Evolution Data
// Server. The child process receives only a time window; GOA and EDS keep the
// OAuth tokens and cached calendars outside the shell.
Singleton {
    id: root

    readonly property bool enabled: Settings.modOpts.clock.showEvents
    readonly property int daysAhead: Settings.modOpts.clock.daysAhead
    readonly property int pollIntervalSecs: Settings.modOpts.clock.pollMins * 60

    property bool ready: false
    property bool loading: false
    property bool available: true
    property string fetchError: ""
    property string goaError: ""
    property double updatedAt: 0
    property double rangeStartMs: 0
    property double rangeEndMs: 0
    property double requestStartMs: 0
    property double requestEndMs: 0
    // Whether the last request was the rolling default window (month grid +
    // upcoming horizon) rather than a month the user browsed to. Only the
    // default window has to move with the clock.
    property bool requestIsDefault: false
    property double browsedAt: 0
    property var calendars: []
    property var events: []
    property var sourceErrors: []
    property string lastPayloadFingerprint: ""
    property bool mutating: false
    property string mutationError: ""
    property string pendingMutationAction: ""

    readonly property var writableCalendars: CalendarHelpers.writableCalendars(calendars)
    readonly property string defaultCalendarUid: CalendarHelpers.defaultCalendarUid(calendars)

    signal mutationSucceeded(string action, string uid, string calendarUid)
    signal mutationFailed(string message)

    // One claim for the next event, shared by every display. Keep the
    // startup delay and the existing idle, resume and midnight rules.
    property int watchers: 0
    readonly property bool followToday: enabled && Island.active && Settings.islandEventMinutes > 0
    property var todayEvents: []
    Claim {
        active: root.followToday && warmUp.done
        onClaimed: {
            root.watchers++;
            if (!root.loading && (!root.ready || !root.requestIsDefault
                    || Date.now() - root.updatedAt >= root.pollIntervalSecs * 1000))
                root.refreshDefault();
        }
        onReleased: root.release()
    }
    onFollowTodayChanged: {
        if (followToday)
            cacheToday();
        else
            todayEvents = [];
    }
    // Browsing another month must not replace the clock's upcoming meetings.
    function cacheToday() {
        const now = Date.now();
        if (followToday && rangeStartMs <= now && rangeEndMs >= now + 3600000)
            todayEvents = events;
    }
    onUpdatedAtChanged: cacheToday()

    function acquire() {
        watchers++;
        if (enabled)
            refreshDefault();
    }

    function release() {
        watchers = Math.max(0, watchers - 1);
        if (followToday && watchers === 1 && !requestIsDefault)
            refreshDefault();
    }

    readonly property string partialWarning: sourceErrors.length === 0 ? ""
        : sourceErrors.length === 1 ? I18n.tr("One calendar could not be read")
        : I18n.format("%1 calendars could not be read", [sourceErrors.length])

    function dayStart(value) {
        const date = value instanceof Date ? value : new Date(value);
        return new Date(date.getFullYear(), date.getMonth(), date.getDate()).getTime();
    }

    function monthWindow(value) {
        const date = value instanceof Date ? value : new Date(value);
        const first = new Date(date.getFullYear(), date.getMonth(), 1);
        const mondayOffset = (first.getDay() + 6) % 7;
        const startDate = new Date(first.getFullYear(), first.getMonth(),
            1 - mondayOffset);
        const endDate = new Date(startDate.getFullYear(), startDate.getMonth(),
            startDate.getDate() + 42);
        return { start: startDate.getTime(), end: endDate.getTime() };
    }

    function defaultWindow() {
        const now = new Date();
        const month = monthWindow(now);
        // Include the complete visible month grid and the configured upcoming
        // horizon in one EDS query. Local-midnight construction survives DST.
        const upcomingEnd = new Date(now.getFullYear(), now.getMonth(),
            now.getDate() + daysAhead + 1).getTime();
        return { start: month.start, end: Math.max(month.end, upcomingEnd) };
    }

    function startRange(startMs, endMs) {
        if (!enabled)
            return;
        const start = Math.floor(Number(startMs) / 1000) * 1000;
        const end = Math.ceil(Number(endMs) / 1000) * 1000;
        if (!Number.isFinite(start) || !Number.isFinite(end) || end <= start)
            return;
        requestStartMs = start;
        requestEndMs = end;
        requestIsDefault = false;
        loading = true;
        fetchProc.staleRuns += fetchProc.running ? 1 : 0;
        fetchProc.running = false;
        fetchProc.running = true;
    }

    function refreshDefault() {
        const window = defaultWindow();
        startRange(window.start, window.end);
        requestIsDefault = enabled;
    }

    // The poll recomputes the default window, so upcoming() keeps working
    // across midnight and days of uptime. A month the user browsed to within
    // the last poll interval is refreshed in place instead; after that the
    // poll returns to the default window.
    function pollRefresh() {
        if (!requestIsDefault && requestEndMs > requestStartMs
                && Date.now() - browsedAt < pollIntervalSecs * 1000)
            startRange(requestStartMs, requestEndMs);
        else
            refreshDefault();
    }

    // Ends a fetch that never reported back, so `loading` cannot stick.
    function abandonFetch(reason) {
        if (fetchProc.running) {
            fetchProc.staleRuns++;
            fetchProc.running = false;
        } else {
            fetchProc.staleRuns = 0;
        }
        loading = false;
        fetchError = reason;
        console.warn("calendar fetch failed:", reason);
    }

    function msUntilNextDay() {
        const now = new Date();
        const next = new Date(now.getFullYear(), now.getMonth(),
            now.getDate() + 1).getTime();
        return Math.max(1000, next - now.getTime() + 5000);
    }

    function refresh() {
        if (requestStartMs > 0 && requestEndMs > requestStartMs)
            startRange(requestStartMs, requestEndMs);
        else
            refreshDefault();
    }

    function ensureMonth(value, force) {
        if (!enabled)
            return;
        const window = monthWindow(value);
        const heldStart = loading ? requestStartMs : rangeStartMs;
        const heldEnd = loading ? requestEndMs : rangeEndMs;
        if (!force && heldStart <= window.start && heldEnd >= window.end)
            return;
        const today = new Date();
        const sameMonth = value.getFullYear() === today.getFullYear()
            && value.getMonth() === today.getMonth();
        if (sameMonth) {
            refreshDefault();
            return;
        }
        browsedAt = Date.now();
        startRange(window.start, window.end);
    }

    function upcoming(limit) {
        const now = Date.now();
        const date = new Date(now);
        const end = new Date(date.getFullYear(), date.getMonth(),
            date.getDate() + daysAhead + 1).getTime();
        return CalendarHelpers.upcoming(events, now, end, limit);
    }

    function dayGroups(windowStartMs, windowEndMs, todayMs, selectedMs) {
        return CalendarHelpers.dayGroups(events, windowStartMs, windowEndMs,
            todayMs, selectedMs);
    }

    function clearMutationError() {
        mutationError = "";
    }

    function runMutation(action, payload) {
        if (mutating || mutateRequest.running)
            return false;
        mutationError = "";
        pendingMutationAction = action;
        mutating = true;
        const body = Object.assign({}, payload, { action: action });
        mutateRequest.inputText = JSON.stringify(body) + "\n";
        mutateRequest.running = true;
        return true;
    }

    function createEvent(payload) {
        return runMutation("create", payload);
    }

    function updateEvent(payload) {
        return runMutation("update", payload);
    }

    function deleteEvent(calendarUid, uid, recurrenceId, scope) {
        return runMutation("delete", {
            calendarUid: calendarUid || "",
            uid: uid || "",
            recurrenceId: recurrenceId || "",
            scope: scope || "all"
        });
    }

    function finishMutation(code, body, errText) {
        const action = pendingMutationAction;
        pendingMutationAction = "";
        mutating = false;
        let reply = null;
        try {
            reply = JSON.parse(body);
        } catch (error) {
            console.warn("calendar mutation parse failed:", error);
        }
        if (code === 0 && reply && reply.ok === true) {
            mutationError = "";
            refresh();
            mutationSucceeded(reply.action || action,
                typeof reply.uid === "string" ? reply.uid : "",
                typeof reply.calendarUid === "string" ? reply.calendarUid : "");
            return;
        }
        const reason = (reply && typeof reply.error === "string" && reply.error.trim() !== "")
            ? reply.error.trim()
            : ProcHelpers.commandError("calendar-mutate.py", code, errText);
        mutationError = reason;
        console.warn("calendar mutation failed:", reason);
        mutationFailed(reason);
    }

    function manageAccounts() {
        Settings.showPanel("accounts");
    }

    // Straight to Settings' account picker, which the accounts page opens
    // once it knows online accounts are installed.
    function addAccount() {
        SystemSettings.accountPickerRequested = true;
        Settings.showPanel("accounts");
    }

    function openCalendar(value) {
        const date = value instanceof Date ? value : new Date(value);
        const pad = number => String(number).padStart(2, "0");
        const isoDate = date.getFullYear() + "-" + pad(date.getMonth() + 1)
            + "-" + pad(date.getDate());
        AppEnvironment.run(["gnome-calendar", "--date", isoDate]);
    }

    function settle(exitCode, body, errText) {
        loading = false;
        if (exitCode !== 0) {
            fetchError = ProcHelpers.commandError("calendar-events.py", exitCode, errText);
            console.warn("calendar fetch failed:", fetchError);
            return;
        }

        let raw = null;
        try {
            raw = JSON.parse(body);
        } catch (error) {
            console.warn("calendar response parse failed:", error);
        }
        const payload = CalendarHelpers.normalizePayload(raw);
        if (!payload) {
            fetchError = "calendar-events.py returned output this shell could not read";
            return;
        }

        available = payload.available;
        fetchError = payload.available ? "" : payload.error
            || "GNOME calendar support is unavailable";
        goaError = payload.goaError;
        const fingerprint = JSON.stringify([payload.calendars, payload.events, payload.sourceErrors]);
        if (fingerprint !== lastPayloadFingerprint) {
            lastPayloadFingerprint = fingerprint;
            calendars = payload.calendars;
            events = payload.events;
            sourceErrors = payload.sourceErrors;
        }
        rangeStartMs = payload.rangeStartMs || requestStartMs;
        rangeEndMs = payload.rangeEndMs || requestEndMs;
        updatedAt = Date.now();
        ready = true;
    }

    Process {
        id: fetchProc

        property int staleRuns: 0
        property string body: ""
        property string errText: ""
        property bool exitSeen: false
        property int lastExit: 0

        command: [
            "timeout", "30s",
            "python3", Quickshell.shellDir + "/scripts/calendar-events.py",
            String(Math.floor(root.requestStartMs / 1000)),
            String(Math.ceil(root.requestEndMs / 1000))
        ]

        stdout: StdioCollector {
            onStreamFinished: fetchProc.body = text
        }
        stderr: StdioCollector {
            onStreamFinished: fetchProc.errText = text
        }
        onExited: (exitCode, exitStatus) => {
            fetchProc.exitSeen = true;
            fetchProc.lastExit = exitCode;
        }
        onRunningChanged: {
            if (running) {
                body = "";
                errText = "";
                exitSeen = false;
                lastExit = 0;
            } else if (staleRuns > 0) {
                staleRuns--;
            } else {
                root.settle(exitSeen ? lastExit : ProcHelpers.NOT_STARTED, body, errText);
            }
        }
    }

    CommandRequest {
        id: mutateRequest
        command: [
            "timeout", "25s",
            "python3", "-B", Quickshell.shellDir + "/scripts/calendar-mutate.py"
        ]
        stdinEnabled: true
        timeoutMs: 30000
        timeoutMessage: I18n.tr("Calendar update timed out")
        onCompleted: (code, body, errText) => root.finishMutation(code, body, errText)
    }

    Timer {
        interval: root.pollIntervalSecs * 1000
        running: root.enabled && root.watchers > 0 && !Activity.idle
        repeat: true
        onTriggered: root.pollRefresh()
    }

    Connections {
        target: Activity

        function onResumed() {
            if (root.enabled && root.watchers > 0 && !root.loading
                    && Date.now() - root.updatedAt >= root.pollIntervalSecs * 1000)
                root.pollRefresh();
        }
    }

    // The helper answers within its own 15 s deadline and `timeout` kills it
    // at 30 s; this is the last resort for a run whose exit never arrives.
    Timer {
        interval: 45000
        running: root.loading
        onTriggered: root.abandonFetch("Calendar request timed out")
    }

    // The default window starts from today: move it at local midnight rather
    // than waiting for the next poll. Re-armed after every firing, so a
    // suspend or DST change only delays it to the following check. With no
    // Day sheet open, the next one to open asks for today's window itself.
    Timer {
        id: dayRollover
        interval: root.msUntilNextDay()
        running: root.enabled
        onTriggered: {
            if (root.requestIsDefault && root.watchers > 0)
                root.refreshDefault();
            interval = root.msUntilNextDay();
            restart();
        }
    }

    Connections {
        target: WallClock

        function onJumped() {
            if (!root.enabled)
                return;
            dayRollover.interval = root.msUntilNextDay();
            dayRollover.restart();
            if (root.requestIsDefault && root.watchers > 0 && root.updatedAt > 0
                    && root.dayStart(new Date()) !== root.dayStart(root.updatedAt))
                root.refreshDefault();
        }
    }

    onEnabledChanged: {
        if (enabled) {
            if (watchers > 0 || ready || warmUp.done)
                refreshDefault();
            else
                warmUp.restart();
        } else {
            warmUp.stop();
            fetchProc.staleRuns += fetchProc.running ? 1 : 0;
            fetchProc.running = false;
            loading = false;
            fetchError = "";
        }
    }
    onDaysAheadChanged: {
        if (enabled && (watchers > 0 || ready || warmUp.done))
            refreshDefault();
    }

    // Keep the first calendar read out of the startup burst.
    Timer {
        id: warmUp
        property bool done: false
        interval: 12000
        onTriggered: {
            if (root.enabled && !root.ready && !root.loading)
                root.refreshDefault();
            done = true;
        }
    }

    Component.onCompleted: {
        if (enabled)
            warmUp.start();
    }
}
