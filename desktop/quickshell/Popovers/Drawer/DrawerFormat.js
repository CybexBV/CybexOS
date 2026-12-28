// Pure rules for the Control Center: formatting for its readings
// (ControlHead.qml, ComputerTray.qml, DrawerProcesses.qml), the keyboard rule
// for a segmented choice (Popovers/SegmentedChoice.qml) and its switches'
// phases (ControlSwitches.qml). Keep this file free of Qt APIs so
// tests/quickshell/drawer-format.test.cjs runs the exact rules under Node.
// Units come from Common/SysInfoHelpers.js (docs/shell-states.md): storage
// decimal, memory binary; this file only arranges what they return.

// "11.8 GiB" and "30.7 GiB" read as "11.8 / 30.7 GiB"; mixed units keep
// both ("588 GB / 1 TB"). Anything that is not "<number> <unit>" (such as
// "Unavailable") is shown as it came.
function pair(used, total) {
    var a = String(used), b = String(total);
    var unitA = a.lastIndexOf(" "), unitB = b.lastIndexOf(" ");
    if (unitA > 0 && unitB > 0 && a.slice(unitA) === b.slice(unitB))
        return a.slice(0, unitA) + " / " + b;
    return a + " / " + b;
}

// Uptime to two units at most: "12d 23h", "4h 5m", "35m".
function shortUptime(seconds) {
    var value = Number(seconds);
    if (!isFinite(value) || value < 0)
        return "";
    var minutes = Math.floor(value / 60);
    var days = Math.floor(minutes / 1440);
    var hours = Math.floor(minutes / 60) % 24;
    var mins = minutes % 60;
    if (days > 0)
        return hours > 0 ? days + "d " + hours + "h" : days + "d";
    if (hours > 0)
        return mins > 0 ? hours + "h " + mins + "m" : hours + "h";
    return mins + "m";
}

// A process as people know it. Nix wraps programs as ".name-wrapped", and
// the kernel keeps only 15 characters of a command name, so the list showed
// ".quickshell-wra". Anything else is shown as it came.
function processLabel(name) {
    var text = String(name || "");
    if (text.charAt(0) !== "." || text.length < 3)
        return text;
    var dash = text.lastIndexOf("-");
    if (dash <= 1)
        return text;
    var tail = text.slice(dash + 1);
    if (tail === "wrapped" || (text.length === 15 && tail !== ""
            && "wrapped".indexOf(tail) === 0))
        return text.slice(1, dash);
    return text;
}

// A segmented choice's keys (the power profiles, a Focus's length), the way a
// radio group answers them: Left/Up and Right/Down step to the neighbour
// and choose it, Home and End the first and last, Enter and Space choose
// the focused one. Steps stop at the ends rather than wrap, as
// Settings/PillRow does. The index to choose, or -1 for a key the choice
// leaves alone (Tab, Escape). Key codes are Qt.Key_* values.
var KEYS = {
    space: 0x20, ret: 0x01000004, enter: 0x01000005, home: 0x01000010,
    end: 0x01000011, left: 0x01000012, up: 0x01000013, right: 0x01000014,
    down: 0x01000015
};

function segmentTarget(key, index, count) {
    var n = Math.max(0, Number(count) || 0);
    if (n === 0)
        return -1;
    var at = Math.max(0, Math.min(n - 1, Number(index) || 0));
    if (key === KEYS.left || key === KEYS.up)
        return Math.max(0, at - 1);
    if (key === KEYS.right || key === KEYS.down)
        return Math.min(n - 1, at + 1);
    if (key === KEYS.home)
        return 0;
    if (key === KEYS.end)
        return n - 1;
    if (key === KEYS.ret || key === KEYS.enter || key === KEYS.space)
        return at;
    return -1;
}

// A switch's phase (ControlSwitches.qml, docs/shell-states.md). `actual`
// is what is in effect, which a process-backed toggle (Night light, Stay
// awake) reports only once its process runs; `requested` is what was asked
// for; `pending` a change under way; `failed` a failure still being shown.
// A change under way outranks a failure, and both outrank the resting state.
function togglePhase(actual, requested, pending, failed) {
    if (pending)
        return requested ? "turningOn" : "turningOff";
    if (failed)
        return requested ? "failedOn" : "failedOff";
    return actual ? "on" : "off";
}

// What a press asks for. The tile shows the actual state, so a press asks
// for its opposite; while a change runs it reverses that change. When the
// answer equals what is already requested (a start that failed, shown off
// while still asked for), the press retries rather than withdrawing it.
function toggleTarget(actual, requested, pending) {
    return pending ? !requested : !actual;
}

var exported = {
    KEYS: KEYS,
    segmentTarget: segmentTarget,
    togglePhase: togglePhase,
    toggleTarget: toggleTarget,
    pair: pair,
    shortUptime: shortUptime,
    processLabel: processLabel
};

if (typeof module !== "undefined" && module.exports)
    module.exports = exported;
