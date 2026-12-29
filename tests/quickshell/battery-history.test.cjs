// The Power tab's battery history (Common/BatteryHistoryModel.js): UPower's
// charge record and the shell's screen tallies, turned into 24 hourly columns.
process.env.TZ = "UTC";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { load, shellDir, untranslated } = require("./shell.cjs");

const M = load("BatteryHistoryModel.js");
const H = 3600;
// 2026-11-30 12:30 UTC: the current hour is 12:00, the window starts 13:00 yesterday.
const NOW = Date.UTC(2026, 10, 30, 12, 30) / 1000;
const HOUR12 = NOW - 30 * 60;
const FIRST = HOUR12 - 23 * H;

function history(...batteries) {
    return JSON.stringify({ batteries });
}

test("UPower's record is read defensively", () => {
    assert.equal(M.parseHistory("not json"), null);
    assert.equal(M.parseHistory("{}"), null);
    assert.deepEqual(M.parseHistory(history()), []);
    const [battery] = M.parseHistory(history({ energyFull: 52.1,
        history: [[200, 40, 2], "bad", [100, 140, 1], [null, 3, 2], [150, -5, 2], [200, 0, 0]] }));
    assert.equal(battery.energyFull, 52.1);
    // [200, 0, 0] is the row UPower adds when it starts, not a reading.
    assert.deepEqual(battery.points, [
        { at: 100, level: 100, state: 1 }, { at: 150, level: 0, state: 2 }, { at: 200, level: 40, state: 2 }]);
    assert.equal(M.parseHistory(history({ energyFull: "x", history: null }))[0].energyFull, 0);
});

test("two packs make one series weighted by their size", () => {
    const series = M.mergeSeries([
        { energyFull: 30, points: [{ at: 10, level: 100, state: 2 }, { at: 30, level: 90, state: 2 }] },
        { energyFull: 10, points: [{ at: 20, level: 20, state: 1 }] },
        { energyFull: 50, points: [] }
    ]);
    // Nothing until both packs with a record have a reading.
    assert.deepEqual(series, [
        { at: 20, level: 80, plugged: true },
        { at: 30, level: 72.5, plugged: true }
    ]);
    // An unknown size weighs every pack the same.
    assert.equal(M.mergeSeries([
        { energyFull: 0, points: [{ at: 1, level: 100, state: 2 }] },
        { energyFull: 10, points: [{ at: 1, level: 50, state: 2 }] }
    ]).at(-1).level, 75);
    assert.deepEqual(M.mergeSeries([]), []);
    for (const state of M.PLUGGED_STATES)
        assert.equal(M.mergeSeries([{ energyFull: 1, points: [{ at: 1, level: 50, state }] }])[0].plugged, true);
    for (const state of [2, 3, 6])
        assert.equal(M.mergeSeries([{ energyFull: 1, points: [{ at: 1, level: 50, state }] }])[0].plugged, false);
});

test("tallies count screen and awake time per hour, never across a sleep", () => {
    const start = Date.UTC(2026, 10, 30, 9, 50) / 1000;
    let tallies = M.recordTally({}, null, { at: start, screenOn: true }, 180);
    assert.deepEqual(tallies, {}, "the first record only marks the start");
    tallies = M.recordTally(tallies, { at: start, screenOn: true }, { at: start + 120, screenOn: false }, 180);
    // 09:50 to 09:52 with the screen on.
    assert.deepEqual(tallies, { [start - 50 * 60]: { screen: 120, awake: 120 } });
    tallies = M.recordTally(tallies, { at: start + 120, screenOn: false }, { at: start + 180, screenOn: false }, 180);
    assert.deepEqual(tallies[start - 50 * 60], { screen: 120, awake: 180 });
    // Asleep for an hour: nothing counted.
    const asleep = M.recordTally(tallies, { at: start + 180, screenOn: true }, { at: start + 180 + H, screenOn: true }, 180);
    assert.deepEqual(asleep, tallies);
    // A span over the hour splits at it.
    const split = M.recordTally({}, { at: start + 540, screenOn: true }, { at: start + 660, screenOn: true }, 180);
    assert.deepEqual(split, { [start - 50 * 60]: { screen: 60, awake: 60 }, [start + 600]: { screen: 60, awake: 60 } });
    // Old hours fall away.
    const old = M.recordTally({ [start - 30 * H]: { screen: 5, awake: 5 } }, null, { at: start, screenOn: true }, 180);
    assert.deepEqual(old, {});
});

test("saved tallies are read defensively", () => {
    assert.deepEqual(M.parseTallies(""), {});
    assert.deepEqual(M.parseTallies("[]"), {});
    assert.deepEqual(M.parseTallies('{"7200":{"screen":9000,"awake":-4},"x":{},"3600":5}'),
        { 7200: { screen: 3600, awake: 0 } });
});

test("the chart has 24 hours ending now, with levels, plugged time and screen time", () => {
    const series = [
        { at: FIRST - 600, level: 90, plugged: false },
        { at: FIRST + 1800, level: 80, plugged: false },
        // Asleep from FIRST + 2h to FIRST + 6h: no readings, no tallies.
        { at: FIRST + 6 * H + 600, level: 60, plugged: true },
        { at: FIRST + 7 * H, level: 75, plugged: false }
    ];
    const tallies = { [FIRST]: { screen: 1800, awake: 3600 }, [HOUR12]: { screen: 600, awake: 600 } };
    const chart = M.chart(series, tallies, NOW, { level: 70, plugged: false });
    assert.equal(chart.columns.length, 24);
    assert.equal(chart.columns[0].start, FIRST);
    assert.equal(chart.columns[23].start, HOUR12);
    assert.equal(chart.hasData, true);

    const first = chart.columns[0];
    assert.deepEqual([first.level, first.measured, first.screen, first.change], [80, true, 1800, null]);
    // Asleep: at each hour's end, on the line from the reading before the
    // gap (80 at FIRST + 30 min) to the one after it (60 at FIRST + 6h 10m).
    const asleep = i => 80 - 20 * ((i + 1) * H - 1800) / (6 * H + 600 - 1800);
    for (let i = 1; i < 6; i++)
        assert.deepEqual([chart.columns[i].level, chart.columns[i].measured], [asleep(i), false]);
    assert.deepEqual([chart.columns[6].level, chart.columns[6].measured], [60, true]);
    assert.equal(chart.columns[6].change, 60 - asleep(5));
    // Plugged from FIRST+6h+10m to FIRST+7h.
    assert.equal(chart.columns[6].plugged, H - 600);
    assert.equal(chart.columns[7].plugged, 0);
    // A reading on the hour belongs to the hour it starts.
    assert.deepEqual([chart.columns[7].level, chart.columns[7].change], [75, 15]);
    // The current hour ends at the battery now.
    // Hours 8 to 22 were asleep too: on the line from 75 (FIRST + 7h) to 70 now.
    assert.deepEqual([chart.columns[22].level, chart.columns[22].measured],
        [75 - 5 * (16 * H) / (16 * H + 1800), false]);
    assert.deepEqual([chart.columns[23].level, chart.columns[23].measured], [70, true]);
    assert.equal(chart.screen, 2400);
    // 90 → 80 is from before the window; 80 → 60 and 75 → 70 are in it.
    assert.equal(chart.used, 25);
});

test("a reboot and an afternoon asleep read as neither a drop nor a charge", () => {
    // A laptop's real record: draining, a reboot at 12:18 (UPower's 0% row
    // after the reading at the same second), asleep until 18:20, then
    // charging. UPower returns the newest rows first.
    const boot = HOUR12 - 6 * H + 18 * 60;
    const rows = [
        [boot - 50 * 60, 57, 2], [boot - 380, 56, 2], [boot, 55, 2], [boot, 0, 0],
        [boot + 6 * H + 85, 52, 2], [boot + 6 * H + 260, 53, 1]
    ].reverse();
    const series = M.mergeSeries(M.parseHistory(history({ energyFull: 68.6, history: rows })));
    const chart = M.chart(series, {}, boot + 6 * H + 400, { level: 54, plugged: true });
    const hours = chart.columns.slice(-8);
    assert.deepEqual(hours.slice(0, 2).map(column => column.level), [57, 55]);
    // Asleep from 55 to 52, the first reading after it: a slow drain, not a
    // climb from 0, and not toward the charge the last hour ends at.
    let previous = 55;
    for (const hour of hours.slice(2, 7)) {
        assert.equal(hour.measured, false);
        assert.ok(hour.level > 52 && hour.level < previous, String(hour.level));
        previous = hour.level;
    }
    assert.equal(hours[7].level, 54);
    assert.equal(chart.used, 5);
});

test("hours before the record begins have no bar", () => {
    const chart = M.chart([{ at: HOUR12 - 2 * H + 60, level: 50, plugged: false }], {}, NOW, null);
    assert.equal(chart.columns[20].level, -1);
    assert.equal(chart.columns[21].level, 50);
    // Not seen awake and no reading of their own: the last reading, faint.
    assert.deepEqual([chart.columns[23].level, chart.columns[23].measured], [50, false]);
    assert.equal(M.chart([], {}, NOW, null).hasData, false);
});

test("a steady charge-limit day still reads as awake from the tallies", () => {
    const tallies = {};
    for (let i = 0; i < 24; i++)
        tallies[FIRST + i * H] = { screen: 0, awake: 3600 };
    const chart = M.chart([{ at: FIRST - H, level: 80, plugged: true }], tallies, NOW, { level: 80, plugged: true });
    assert.ok(chart.columns.every(column => column.measured && column.level === 80));
    assert.equal(chart.columns[1].change, 0);
    assert.equal(chart.columns[0].plugged, H);
    assert.equal(chart.columns[23].plugged, 1800);
    assert.equal(chart.used, 0);
});

test("changes round to a decimal while small", () => {
    assert.equal(M.roundChange(3.14), 3.1);
    assert.equal(M.roundChange(-0.04), -0);
    assert.equal(M.roundChange(12.6), 13);
});

test("the Power tab draws the history from BatteryHistory while it is open", () => {
    const power = untranslated(fs.readFileSync(path.join(shellDir, "Popovers/Drawer/DrawerPower.qml"), "utf8"));
    assert.match(power, /visible: root\.emptyKind === "" && BatteryHistory\.available && chart\.hasData/);
    assert.match(power, /Claim \{\s*active: root\.visible && root\.emptyKind === ""\s*onClaimed: BatteryHistory\.acquire\(\)\s*onReleased: BatteryHistory\.release\(\)/);
    assert.match(power, /I18n\.format\("Last 24 hours, screen on %1", \[history\.screenText\]\)/);
    assert.match(power, /Accessible\.role: Accessible\.Chart/);
    // One line (ControlHelpers.chargeLine, control-center.test.cjs), drawn with
    // the panel rather than a moment after it, and ending in a red point: now.
    assert.match(power, /ControlHelpers\.chargeLine\(columns, width, levelHeight\)/);
    assert.doesNotMatch(power, /Canvas \{/);
    assert.match(power, /color: Theme\.red/);
    assert.match(power, /if \(!hour\.measured\)\s*return I18n\.format\("%1: about %2%, asleep or off"/);
    assert.match(power, /"%1: %2%, used %3%", \[span, level, String\(-change\)\]/);
    const history = fs.readFileSync(path.join(shellDir, "Common/BatteryHistory.qml"), "utf8");
    // The tally runs on laptops from session start; UPower is asked only while the tab is open.
    assert.match(history, /running: Battery\.isLaptop/);
    assert.match(history, /running: root\.watchers > 0/);
    assert.match(fs.readFileSync(path.join(shellDir, "shell.qml"), "utf8"), /void BatteryHistory\.tracking;/);
});
