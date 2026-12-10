// Pure parsing and backoff rules for Common/WallClock.qml. Keep Qt APIs out
// of this file so Node unit tests exercise the same logic directly.

var MONITOR_RESTART_MIN_MS = 2000;
var MONITOR_RESTART_MAX_MS = 30000;
var MONITOR_HEALTHY_RUN_MS = 60000;

function minuteFloor(value) {
    var date = value instanceof Date
        ? new Date(value.getTime())
        : new Date(Number(value));
    if (!isFinite(date.getTime()))
        date = new Date();
    date.setSeconds(0, 0);
    return date;
}

// Parse one stdout line from scripts/clock-watch.py:
//   "sync <epoch_ms>" | "tick <epoch_ms>" | "jump <epoch_ms>"
function parseEvent(line) {
    if (typeof line !== "string")
        return null;
    var match = /^\s*(sync|tick|jump)\s+(\d+)\s*$/.exec(line);
    if (!match)
        return null;
    var epochMs = Number(match[2]);
    if (!isFinite(epochMs))
        return null;
    return { kind: match[1], epochMs: epochMs };
}

// `gdbus monitor --system --dest org.freedesktop.login1 --object-path /org/freedesktop/login1`
// emits `/org/freedesktop/login1: org.freedesktop.login1.Manager.PrepareForSleep (false,)`
// immediately after the system resumes from suspend or hibernate.
function isWakeSignal(line) {
    if (typeof line !== "string")
        return false;
    return /\bPrepareForSleep\s*\(\s*false\s*,?\s*\)/.test(line);
}

function monitorShortRuns(previousShortRuns, ranMs) {
    var previous = Math.max(0, Math.floor(Number(previousShortRuns) || 0));
    var ran = Number(ranMs);
    return isFinite(ran) && ran >= MONITOR_HEALTHY_RUN_MS ? 1 : previous + 1;
}

function monitorRestartDelay(shortRuns) {
    var runs = Math.max(1, Math.floor(Number(shortRuns) || 0));
    return Math.min(MONITOR_RESTART_MAX_MS,
        MONITOR_RESTART_MIN_MS * Math.pow(2, Math.min(runs - 1, 16)));
}

var exported = {
    MONITOR_RESTART_MIN_MS: MONITOR_RESTART_MIN_MS,
    MONITOR_RESTART_MAX_MS: MONITOR_RESTART_MAX_MS,
    MONITOR_HEALTHY_RUN_MS: MONITOR_HEALTHY_RUN_MS,
    minuteFloor: minuteFloor,
    parseEvent: parseEvent,
    isWakeSignal: isWakeSignal,
    monitorShortRuns: monitorShortRuns,
    monitorRestartDelay: monitorRestartDelay
};

if (typeof module !== "undefined" && module.exports)
    module.exports = exported;
