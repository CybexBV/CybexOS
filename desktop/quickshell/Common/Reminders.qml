pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "CountdownHelpers.js" as Countdown
import "Format.js" as Format
import "ProcHelpers.js" as ProcHelpers

// Canonical reminder state lives in the helper's atomic JSON records. This
// singleton is a live read model for the bar and manager; systemd owns timing.
// A record whose time has come is marked as fired and stays one until it is
// answered: this shows it as a card with Done and Snooze (Notifs.send).
Singleton {
    id: root

    readonly property string helper:
        "quickshell-reminder"
    property var all: []
    // Still to come, the soonest first.
    readonly property var records: all.filter(record => !record.fired)
    // The time has come and nobody has answered.
    readonly property var due: all.filter(record => !!record.fired && answered[record.id] !== record.fired)
    // Answered here, while a list from just before that may still arrive.
    property var answered: ({})
    property bool loading: false
    property bool refreshPending: false
    property string error: ""
    readonly property int count: records.length
    readonly property double nextDue: count > 0 ? Number(records[0].due) : 0
    readonly property string nextDueLabel: nextDue > 0
        ? Qt.formatDateTime(new Date(nextDue * 1000), Settings.timeFormat)
        : ""
    readonly property string tooltip: count === 0 ? I18n.tr("Reminders")
        : count === 1 ? I18n.format("1 reminder · next %1", [nextDueLabel])
        : I18n.format("%1 reminders · next %2", [count, nextDueLabel])

    // ---- the last hour ----------------------------------------------------
    // From an hour before its time the soonest one shows beside the clock,
    // with the minutes that are left; before that it only waits.
    property double nowMs: Date.now()
    readonly property int minutesLeft: nextDue > 0
        ? Math.max(1, Math.ceil((nextDue * 1000 - nowMs) / Format.MS_MINUTE)) : 0
    readonly property bool close: nextDue > 0 && minutesLeft <= 60
    // How much of it is left, of that hour or of the whole when that is less.
    readonly property real left: close
        ? Math.min(1, minutesLeft / Math.max(1, Math.min(60, Number(records[0].minutes) || 60))) : 0

    // Wakes when the minutes read differently, not every second.
    function tick() {
        clock.stop();
        nowMs = Date.now();
        const time = nextDue * 1000 - nowMs;
        if (nextDue <= 0 || time <= Format.MS_MINUTE)
            return;
        clock.interval = Math.max(50, Math.min(Format.MS_HOUR, time > Format.MS_HOUR
            ? time - Format.MS_HOUR : Countdown.nextChangeMs(time)));
        clock.start();
    }
    Timer {
        id: clock
        onTriggered: root.tick()
    }
    Connections {
        target: WallClock
        function onJumped() { root.tick(); }
    }

    // ---- the ones that wait for an answer ----------------------------------
    onDueChanged: show()
    function show() {
        const waiting = Notifs.entries.filter(entry => entry.reminder);
        for (const entry of waiting) {
            if (!due.some(record => record.id === entry.reminder))
                Notifs.removeEntry(entry.key);
        }
        for (const record of due) {
            if (!waiting.some(entry => entry.reminder === record.id))
                Notifs.send({ appName: I18n.tr("Reminder"), summary: String(record.message || "").trim()
                    || I18n.tr("Reminder"), reminder: record.id });
        }
    }
    Connections {
        target: Notifs
        function onReminderAnswered(id, minutes) {
            // What is on screen follows at once, the helper a moment later.
            const record = root.all.find(item => item.id === id);
            if (record)
                root.answered = Object.assign({}, root.answered, { [id]: record.fired });
            root.run(minutes > 0 ? ["snooze", id, String(minutes)] : ["cancel", id]);
        }
    }

    function refresh() {
        if (listProc.running) {
            refreshPending = true;
            return;
        }
        loading = true;
        listProc.running = true;
    }

    function restore() {
        if (!restoreProc.running)
            restoreProc.running = true;
    }

    function run(args) {
        Quickshell.execDetached([helper].concat(args));
        settle.restart();
    }

    function add(minutes, message) {
        run(["add", String(minutes), message || ""]);
    }

    function cancel(id) {
        run(["cancel", id]);
    }

    function clear() {
        run(["clear"]);
    }

    Process {
        id: listProc
        property bool exitSeen: false
        property int lastExit: 0
        command: [root.helper, "list", "--json"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text);
                    root.all = (Array.isArray(parsed) || parsed instanceof Array) ? parsed : [];
                    root.error = "";
                } catch (e) {
                    root.error = I18n.tr("Could not read reminders");
                }
            }
        }
        onExited: (exitCode, exitStatus) => {
            listProc.exitSeen = true;
            listProc.lastExit = exitCode;
        }
        // Settles on the falling edge of `running`: a helper that cannot be
        // launched sends no exited(), and must not leave `loading` stuck or
        // a queued refresh stranded.
        onRunningChanged: {
            if (running) {
                exitSeen = false;
                lastExit = 0;
                return;
            }
            root.loading = false;
            if ((exitSeen ? lastExit : ProcHelpers.NOT_STARTED) !== 0)
                root.error = I18n.tr("Could not read reminders");
            if (root.refreshPending) {
                root.refreshPending = false;
                Qt.callLater(root.refresh);
            }
        }
    }

    // The helper calls `reminders refresh` over IPC itself whenever restore
    // delivered or rescheduled something, so its exit needs no second list —
    // unless this list still shows an overdue record, which is either still
    // failing delivery or was delivered behind a missed IPC call.
    Process {
        id: restoreProc
        command: [root.helper, "restore"]
        onRunningChanged: {
            if (running)
                return;
            if (root.count > 0 && root.nextDue * 1000 <= Date.now())
                root.refresh();
            root.armRestore();
        }
    }

    // add/cancel/clear refresh the shell over IPC once their work is done;
    // this single delayed read is only the fallback for a missed call.
    Timer {
        id: settle
        interval: 1500
        onTriggered: root.refresh()
    }

    // Restore delivers overdue records whose notification previously failed
    // and recreates missing timers. With nothing held there is nothing to
    // restore; otherwise it runs shortly after the earliest due time (the
    // systemd timer normally delivers first), every minute while a record is
    // overdue, and at least hourly as a lost-timer check.
    function restoreDelayMs() {
        const untilDue = nextDue * 1000 - Date.now() + 30000;
        return Math.max(Format.MS_MINUTE, Math.min(Format.MS_HOUR, untilDue));
    }

    function armRestore() {
        if (count === 0 || !startupRestore.done) {
            restoreTimer.stop();
            return;
        }
        restoreTimer.interval = restoreDelayMs();
        restoreTimer.restart();
    }

    onRecordsChanged: {
        tick();
        armRestore();
    }

    Timer {
        id: restoreTimer
        onTriggered: root.restore()
    }

    // Session start: the list is a cheap local read and goes at once; the
    // restore pass (jq and systemctl per record) waits out the startup burst.
    Timer {
        id: startupRestore
        property bool done: false
        interval: 8000
        onTriggered: {
            done = true;
            root.restore();
        }
    }

    property bool startupRefreshed: false
    function ensureLoaded() {
        if (startupRefreshed)
            return;
        startupRefreshed = true;
        refresh();
    }

    Connections {
        target: FirstFrame
        function onPassedChanged() {
            if (FirstFrame.passed)
                root.ensureLoaded();
        }
    }

    Component.onCompleted: {
        if (FirstFrame.passed)
            ensureLoaded();
        startupRestore.start();
    }
}
