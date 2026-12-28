pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "ProcHelpers.js" as ProcHelpers
import "WallClockHelpers.js" as WallClockHelpers

// Shared wall-clock time that stays accurate across sleep and clock steps.
//
// Quickshell's SystemClock schedules its ticks on Qt's QTimer (Linux
// CLOCK_MONOTONIC), which pauses during suspend and ignores wall-clock jumps.
// After waking from sleep, a minute-precision SystemClock could show the
// pre-sleep time for up to a full minute.
//
// Two lightweight, zero-polling event streams cover every wake and clock step:
//   1. scripts/clock-watch.py holds a CLOCK_REALTIME timerfd with
//      TFD_TIMER_ABSTIME | TFD_TIMER_CANCEL_ON_SET: exact minute boundaries,
//      kernel resume (timerfd_resume), NTP steps and manual clock changes.
//   2. `gdbus monitor` on org.freedesktop.login1 catches PrepareForSleep(false)
//      immediately even on shallow s2idle wakes or mocked suspends that do not
//      invoke kernel timekeeping_resume.
//
// SystemClock stays only as a fallback while clock-watch.py is not running.
Singleton {
    id: root

    property date date: WallClockHelpers.minuteFloor(Date.now())
    // True only while committing a jump/resume update so the menubar's
    // AnimatedText snaps directly to the current time instead of animating out
    // the stale pre-sleep label.
    property bool snapping: false
    property int resyncRevision: 0
    readonly property bool watching: watchProc.running

    signal jumped()

    // Force a Quickshell SystemClock (used by seconds mode and gated popovers)
    // to drop its paused monotonic QTimer, read currentDateTime() now, and
    // re-arm for the next boundary.
    function resync(clock) {
        if (!clock || !clock.enabled)
            return;
        clock.enabled = false;
        clock.enabled = true;
    }

    function applyEvent(kind, epochMs) {
        const at = Number(epochMs);
        const next = WallClockHelpers.minuteFloor(Number.isFinite(at) ? at : Date.now());
        if (kind === "jump" || kind === "sync") {
            if (date.getTime() !== next.getTime()) {
                snapping = true;
                date = next;
                snapping = false;
            }
            if (kind === "jump") {
                if (!watchProc.running)
                    resync(fallbackClock);
                resyncRevision++;
                jumped();
            }
            return;
        }
        if (date.getTime() !== next.getTime())
            date = next;
    }

    function handleWatchLine(line) {
        const parsed = WallClockHelpers.parseEvent(line);
        if (!parsed)
            return;
        applyEvent(parsed.kind, parsed.epochMs);
    }

    function handleSleepLine(line) {
        if (WallClockHelpers.isWakeSignal(line))
            applyEvent("jump", Date.now());
    }

    function refreshNow() {
        applyEvent("jump", Date.now());
    }

    // Fallback only while the CLOCK_REALTIME watcher is down.
    SystemClock {
        id: fallbackClock
        precision: SystemClock.Minutes
        enabled: !watchProc.running
        onDateChanged: {
            if (!watchProc.running)
                root.applyEvent("tick", fallbackClock.date.getTime());
        }
    }

    Timer {
        id: watchRestart
        interval: WallClockHelpers.MONITOR_RESTART_MIN_MS
        onTriggered: {
            if (!watchProc.running)
                watchProc.running = true;
        }
    }

    Timer {
        id: sleepRestart
        interval: WallClockHelpers.MONITOR_RESTART_MIN_MS
        onTriggered: {
            if (!sleepProc.running)
                sleepProc.running = true;
        }
    }

    Process {
        id: watchProc

        property real startedAt: Date.now()
        property int shortRuns: 0
        property string errText: ""
        property bool exitSeen: false
        property int lastExit: 0
        property string lastLoggedFailure: ""

        command: ["python3", "-B", Quickshell.shellDir + "/scripts/clock-watch.py"]
        running: true

        stdout: SplitParser {
            onRead: line => root.handleWatchLine(line)
        }
        stderr: StdioCollector {
            onStreamFinished: watchProc.errText = text
        }
        onExited: (exitCode, exitStatus) => {
            watchProc.exitSeen = true;
            watchProc.lastExit = exitCode;
        }
        onRunningChanged: {
            if (running) {
                watchRestart.stop();
                startedAt = Date.now();
                errText = "";
                exitSeen = false;
                lastExit = 0;
                return;
            }
            const ranMs = startedAt > 0 ? Date.now() - startedAt : 0;
            startedAt = 0;
            shortRuns = WallClockHelpers.monitorShortRuns(shortRuns, ranMs);
            if (shortRuns === 1) {
                lastLoggedFailure = "";
            } else {
                const failure = ProcHelpers.commandError("clock-watch.py",
                    exitSeen ? lastExit : ProcHelpers.NOT_STARTED, errText);
                if (failure !== lastLoggedFailure) {
                    console.warn("wall clock watcher stopped:", failure);
                    lastLoggedFailure = failure;
                }
            }
            watchRestart.interval = WallClockHelpers.monitorRestartDelay(shortRuns);
            watchRestart.restart();
        }
    }

    Process {
        id: sleepProc

        property real startedAt: Date.now()
        property int shortRuns: 0
        property bool seenHealthyRun: false

        command: [
            "gdbus", "monitor", "--system",
            "--dest", "org.freedesktop.login1",
            "--object-path", "/org/freedesktop/login1"
        ]
        // qmllint disable incompatible-type
        environment: ({ LC_ALL: "C" })
        // qmllint enable incompatible-type
        running: true

        stdout: SplitParser {
            onRead: line => root.handleSleepLine(line)
        }
        stderr: StdioCollector {}
        onRunningChanged: {
            if (running) {
                sleepRestart.stop();
                startedAt = Date.now();
                if (seenHealthyRun)
                    root.applyEvent("jump", Date.now());
                return;
            }
            const ranMs = startedAt > 0 ? Date.now() - startedAt : 0;
            startedAt = 0;
            if (ranMs >= WallClockHelpers.MONITOR_HEALTHY_RUN_MS)
                seenHealthyRun = true;
            shortRuns = WallClockHelpers.monitorShortRuns(shortRuns, ranMs);
            sleepRestart.interval = WallClockHelpers.monitorRestartDelay(shortRuns);
            sleepRestart.restart();
        }
    }

    // A moment as people say it: "Today at 19:16", "Monday at 21:40", "12 Sep
    // at 08:02", "12 Sep 2025"; "" for none (Settings/LocalTime.js parses a
    // stored one). `time` is its clock time as the bar writes it.
    function moment(ms: double, nowMs: double, time: string): string {
        if (!isFinite(ms))
            return "";
        const date = new Date(ms);
        const day = value => new Date(value).setHours(0, 0, 0, 0);
        const days = Math.round((day(nowMs) - day(ms)) / 86400000);
        const capital = text => text.charAt(0).toUpperCase() + text.slice(1);
        if (days === 0)
            return I18n.format("Today at %1", [time]);
        if (days === 1)
            return I18n.format("Yesterday at %1", [time]);
        if (days > 1 && days < 7)
            return I18n.format("%1 at %2", [capital(I18n.formatDate(date, "dddd")), time]);
        return date.getFullYear() === new Date(nowMs).getFullYear()
            ? I18n.format("%1 at %2", [I18n.formatDate(date, "d MMM"), time]) : I18n.formatDate(date, "d MMM yyyy");
    }
}
