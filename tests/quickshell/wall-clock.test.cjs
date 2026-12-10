// Wall-clock resynchronization across sleep and clock steps: pure parsing and
// backoff rules in WallClockHelpers.js plus the QML wiring contracts.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir, load } = require("./shell.cjs");

const W = load("WallClockHelpers.js");

function read(relative) {
    return fs.readFileSync(path.join(shellDir, relative), "utf8");
}

test("WallClockHelpers truncates dates to whole minutes without shifting the day", () => {
    const sample = new Date(2026, 11, 10, 9, 34, 47, 812);
    const floored = W.minuteFloor(sample);
    assert.equal(floored.getFullYear(), 2026);
    assert.equal(floored.getMonth(), 11);
    assert.equal(floored.getDate(), 10);
    assert.equal(floored.getHours(), 9);
    assert.equal(floored.getMinutes(), 34);
    assert.equal(floored.getSeconds(), 0);
    assert.equal(floored.getMilliseconds(), 0);
    assert.equal(sample.getSeconds(), 47, "input Date must not be mutated");

    const fromMs = W.minuteFloor(sample.getTime());
    assert.equal(fromMs.getTime(), floored.getTime());
    assert.equal(W.minuteFloor(NaN).getSeconds(), 0);
});

test("WallClockHelpers parses clock-watch lines and logind resume signals", () => {
    assert.deepEqual(W.parseEvent("sync 1796895000123"),
        { kind: "sync", epochMs: 1796895000123 });
    assert.deepEqual(W.parseEvent("tick 1796895060001\n"),
        { kind: "tick", epochMs: 1796895060001 });
    assert.deepEqual(W.parseEvent("jump 1796913302005"),
        { kind: "jump", epochMs: 1796913302005 });
    for (const bad of ["", "other 123", "tick", "tick abc", null, undefined])
        assert.equal(W.parseEvent(bad), null, String(bad));

    assert.equal(
        W.isWakeSignal("/org/freedesktop/login1: org.freedesktop.login1.Manager.PrepareForSleep (false,)"),
        true);
    assert.equal(
        W.isWakeSignal("/org/freedesktop/login1: org.freedesktop.login1.Manager.PrepareForSleep (false)"),
        true);
    assert.equal(
        W.isWakeSignal("/org/freedesktop/login1: org.freedesktop.login1.Manager.PrepareForSleep (true,)"),
        false, "going to sleep must not fire a wake refresh");
    assert.equal(
        W.isWakeSignal("/org/freedesktop/login1: org.freedesktop.DBus.Properties.PropertiesChanged ('org.freedesktop.login1.Manager', {'PreparingForSleep': <false>}, @as [])"),
        false);
    assert.equal(W.isWakeSignal(""), false);
    assert.equal(W.isWakeSignal(null), false);
});

test("WallClockHelpers backs off short monitor runs and resets after a healthy run", () => {
    assert.equal(W.monitorShortRuns(0, 50), 1);
    assert.equal(W.monitorShortRuns(3, 50), 4);
    assert.equal(W.monitorShortRuns(5, W.MONITOR_HEALTHY_RUN_MS), 1);
    assert.equal(W.monitorRestartDelay(1), 2000);
    assert.equal(W.monitorRestartDelay(2), 4000);
    assert.equal(W.monitorRestartDelay(3), 8000);
    assert.equal(W.monitorRestartDelay(4), 16000);
    assert.equal(W.monitorRestartDelay(5), 30000);
    assert.equal(W.monitorRestartDelay(99), 30000);
});

test("WallClock watches CLOCK_REALTIME and logind resume, with SystemClock only as fallback", () => {
    const wall = read("Common/WallClock.qml");
    assert.match(wall, /scripts\/clock-watch\.py/);
    assert.match(wall, /"gdbus", "monitor", "--system",[\s\S]*?"org\.freedesktop\.login1"/);
    assert.match(wall, /SystemClock\s*\{\s*id:\s*fallbackClock[\s\S]*?enabled:\s*!watchProc\.running/);
    assert.match(wall, /clock\.enabled = false;\s*clock\.enabled = true;/,
        "resync must toggle SystemClock.enabled so Quickshell re-reads currentDateTime");
});

test("the menubar clock and shell timers follow WallClock immediately on wake", () => {
    const clock = read("Bar/Modules/Clock.qml");
    assert.match(clock, /showSeconds \? secondsClock\.date : WallClock\.date/);
    assert.match(clock, /animateChange:\s*!Settings\.modOpts\.clock\.seconds && !WallClock\.snapping/,
        "a wake/jump snaps the menubar clock immediately instead of animating out stale time");
    assert.match(clock, /SystemClock\s*\{\s*id:\s*secondsClock[\s\S]*?enabled:\s*root\.showSeconds/);
    assert.match(clock, /target:\s*WallClock[\s\S]*?WallClock\.resync\(secondsClock\)/);

    const notifs = read("Common/Notifs.qml");
    assert.match(notifs, /WallClock\.date\.getHours\(\) \* 60 \+ WallClock\.date\.getMinutes\(\)/);
    assert.match(notifs, /target:\s*WallClock[\s\S]*?root\.scheduleDndTick\(\);[\s\S]*?root\.scheduleSnoozes\(\);/);

    const sys = read("Common/SysInfo.qml");
    assert.match(sys, /target:\s*WallClock[\s\S]*?root\.refreshIdleInhibitClock\(\);/);

    const calendar = read("Common/Calendar.qml");
    assert.match(calendar, /target:\s*WallClock[\s\S]*?dayRollover\.interval = root\.msUntilNextDay\(\);/);

    for (const rel of [
        "Popovers/DaySheetPopover.qml",
        "Popovers/WeatherPopover.qml",
        "Settings/RegionPage.qml",
        "Settings/BarPreview.qml",
        "Settings/BackupPage.qml",
        "Settings/TextSizePreview.qml",
        "Welcome/HelloStep.qml"
    ])
        assert.match(read(rel), /target:\s*WallClock[\s\S]*?WallClock\.resync\(clock\)/, rel);

    assert.match(read("Popovers/ReminderPopover.qml"),
        /target:\s*WallClock[\s\S]*?root\.scheduleTick\(\)/);
});
