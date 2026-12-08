const test = require("node:test");
const assert = require("node:assert/strict");
const { load } = require("./shell.cjs");

const H = load("LayoutHelpers.js");
const SettingsHelpers = load("SettingsHelpers.js");

test("the clock pill and the status pill group per the edge-drawer design", () => {
    const defaults = SettingsHelpers.defaultMods();
    const defaultOptions = SettingsHelpers.defaultModOpts();
    const center = H.groupModules(defaults.center,
        id => SettingsHelpers.moduleGroup(id, defaultOptions));
    // Clock and weather share one filled "time" pill; indicators and Notes
    // each retain their own pointer target.
    assert.deepEqual(center.map(group => group.kind), ["solo", "time", "solo"]);
    assert.deepEqual(center[1].items.map(item => item.entry.id),
        ["clock", "weather"]);
    assert.deepEqual(center[2].items.map(item => item.entry.id), ["notes"]);
    assert.ok(SettingsHelpers.groupFilled("time"));

    const right = H.groupModules(defaults.right,
        id => SettingsHelpers.moduleGroup(id, defaultOptions));
    const notificationGroup = right.find(group =>
        group.items.some(item => item.entry.id === "notifications"));
    assert.equal(notificationGroup.kind, "status");
    assert.ok(!SettingsHelpers.groupFilled("chip"));
    // Notifications and the four status glyphs share one filled pill; each keeps its own
    // pointer target inside it (the pill is furniture, not a hit area).
    const statusGroup = right.find(group =>
        group.items.some(item => item.entry.id === "vol"));
    assert.equal(statusGroup.kind, "status");
    assert.ok(SettingsHelpers.groupFilled("status"));
    assert.deepEqual(statusGroup.items.map(item => item.entry.id),
        ["notifications", "vol", "wifi", "bt", "batt"]);

    const separateOptions = SettingsHelpers.defaultModOpts();
    separateOptions.notifications.group = "solo";
    const separated = H.groupModules(defaults.right,
        id => SettingsHelpers.moduleGroup(id, separateOptions));
    assert.equal(separated.find(group =>
        group.items.some(item => item.entry.id === "notifications")).kind, "solo");
    assert.deepEqual(separated.find(group =>
        group.items.some(item => item.entry.id === "vol"))
        .items.map(item => item.entry.id), ["vol", "wifi", "bt", "batt"]);
});

test("stacked drops subtract each column origin before finding the row", () => {
    const columns = [
        { id: "left", y: 0, height: 90, rowsStart: 20, pitch: 31, length: 2 },
        { id: "center", y: 98, height: 121, rowsStart: 20, pitch: 31, length: 3 },
        { id: "right", y: 227, height: 152, rowsStart: 20, pitch: 31, length: 4 }
    ];
    assert.deepEqual(H.stackedDropIndex(columns, 120), { col: "center", idx: 0 });
    assert.deepEqual(H.stackedDropIndex(columns, 174), { col: "center", idx: 2 });
    assert.deepEqual(H.stackedDropIndex(columns, 999), { col: "right", idx: 4 });
});

test("measured fitting compacts auto detail before prefer-detail", () => {
    const result = H.fitBar({
        width: 800, gutter: 8,
        widths: { left: 300, center: 220, right: 310 },
        entries: [
            { id: "media", col: "left", saving: 60, policy: "prefer" },
            { id: "weather", col: "center", saving: 30, policy: "auto" },
            { id: "clock", col: "center", saving: 45, policy: "auto" },
            { id: "notifications", col: "right", saving: 60, policy: "auto" }
        ]
    });
    assert.deepEqual(result.compact, ["notifications", "weather", "clock"]);
    assert.equal(result.compact.includes("media"), false);
    assert.equal(result.fits, true);
});

test("forced compact modules stay present and the center shifts last", () => {
    const result = H.fitBar({
        width: 800, gutter: 8,
        widths: { left: 330, center: 180, right: 250 },
        entries: [
            { id: "media", col: "left", saving: 20, policy: "compact" },
            { id: "weather", col: "center", saving: 10, policy: "auto" }
        ]
    });
    assert.ok(result.compact.includes("media"));
    assert.ok(result.compact.includes("weather"));
    assert.equal(result.fits, true);
    assert.equal(result.shifted, true);
    assert.ok(result.widths.left + 8 <= result.centerX);
    assert.ok(result.centerX + result.widths.center + 8
        <= 800 - result.widths.right);
});

test("narrow bars overflow low-priority modules but retain core status", () => {
    const entries = [
        { id: "ws", col: "left", width: 90, saving: 0, policy: "auto" },
        { id: "media", col: "left", width: 120, saving: 40, policy: "auto" },
        { id: "indicators", col: "center", width: 60, saving: 0, policy: "auto", centerSide: "left" },
        { id: "clock", col: "center", width: 100, saving: 30, policy: "auto", centerSide: "right" },
        { id: "updates", col: "right", width: 60, saving: 20, policy: "auto" },
        { id: "wifi", col: "right", width: 40, saving: 0, policy: "auto" },
        { id: "batt", col: "right", width: 55, saving: 15, policy: "auto" }
    ];
    const result = H.fitBar({
        width: 430, gutter: 8, overflowWidth: 30,
        widths: { left: 210, center: 160, right: 155 },
        centerExtents: { left: 60, right: 100 },
        entries
    });
    assert.equal(result.fits, true);
    assert.ok(result.overflow.includes("media") || result.overflow.includes("updates"));
    for (const critical of ["ws", "clock", "wifi", "batt"])
        assert.equal(result.overflow.includes(critical), false);
    assert.deepEqual(H.OVERFLOW_ORDER.slice(0, 5),
        ["media", "updates", "weather", "tray", "bt"]);
});

test("asymmetric center extents pin the resting anchor while actions reveal on its left", () => {
    const hidden = H.fitBar({
        width: 1200, gutter: 8,
        widths: { left: 220, center: 180, right: 260 },
        centerExtents: { left: 40, right: 140 },
        entries: []
    });
    const revealed = H.fitBar({
        width: 1200, gutter: 8,
        widths: { left: 220, center: 330, right: 260 },
        centerExtents: { left: 190, right: 140 },
        entries: []
    });
    assert.equal(hidden.centerX + 40, 600);
    assert.equal(revealed.centerX + 190, 600,
        "the resting centre anchor must stay fixed as the left extent grows");
    assert.equal(hidden.centerOffset, 0);
    assert.equal(revealed.centerOffset, 0);
});

test("centerPin centres middle widgets without counting quick icons", () => {
    const barCenter = 600;
    // Default middle widgets without quick icons: clock (110) + gap (6) + notes (28) = 144.
    const restPin = H.centerPin({ totalWidth: 144, excludedWidth: 0, excludedSide: "left" });
    assert.equal(restPin, 72);
    const restX = barCenter - restPin;
    assert.equal(restX, 528);
    assert.equal(restX + 144, 672, "middle widgets are symmetric around the bar centre");

    // Hovering the clock opens 160 px of inactive quick icons + 6 px Row gap on the left.
    const revealedLeftPin = H.centerPin({ totalWidth: 144 + 166, excludedWidth: 166, excludedSide: "left" });
    assert.equal(revealedLeftPin, 238);
    const revealedLeftX = barCenter - revealedLeftPin;
    assert.equal(revealedLeftX + 166, restX,
        "clock and notes stay centred when quick icons open on their left");
    assert.equal(revealedLeftX + 166 + 144, restX + 144);

    // An active indicator (28 px + 6 px gap) stays excluded from centring too:
    // [active(28), gap(6), clock(110), gap(6), notes(28)] = 178.
    const activeRestPin = H.centerPin({ totalWidth: 178, excludedWidth: 34, excludedSide: "left" });
    assert.equal(activeRestPin, 106);
    assert.equal(barCenter - activeRestPin + 34, restX,
        "active quick icons do not shift the centred middle widgets");
    const activeRevealedPin = H.centerPin({ totalWidth: 178 + 132, excludedWidth: 166, excludedSide: "left" });
    assert.equal(barCenter - activeRevealedPin + 166, restX,
        "opening inactive quick icons beside active ones keeps the middle widgets fixed");
    assert.equal(barCenter - activeRevealedPin + 132, barCenter - activeRestPin,
        "active quick icons stay put while inactive ones open to their left");

    // Quick icons set to Always (160 px + 6 px gap) are also excluded on the left.
    const alwaysPin = H.centerPin({ totalWidth: 144 + 166, excludedWidth: 166, excludedSide: "left" });
    assert.equal(barCenter - alwaysPin + 166, restX,
        "always-shown quick icons do not push the clock and notes off-centre");

    // If the user placed quick icons to the right of the clock, they stay excluded on the right.
    const rightPin = H.centerPin({ totalWidth: 144 + 166, excludedWidth: 166, excludedSide: "right" });
    assert.equal(rightPin, 72);
    assert.equal(barCenter - rightPin, restX,
        "clock and notes stay centred when quick icons sit on their right");

    // When quick icons are the only visible middle widget, they centre normally.
    assert.equal(H.centerPin({ totalWidth: 160, excludedWidth: 160, excludedSide: "left" }), 80);
    assert.equal(H.centerPin({ totalWidth: 160, excludedWidth: 166, excludedSide: "right" }), 80);
});

test("symmetric center compaction shrinks both centerExtents halves equally", () => {
    const result = H.fitBar({
        width: 560, gutter: 8,
        widths: { left: 200, center: 180, right: 200 },
        centerExtents: { left: 90, right: 90 },
        entries: [
            { id: "clock", col: "center", width: 110, saving: 40, policy: "auto", centerSide: "both" }
        ]
    });
    assert.deepEqual(result.compact, ["clock"]);
    assert.deepEqual(result.centerExtents, { left: 70, right: 70 });
    assert.equal(result.centerX, 280 - 70);
    assert.equal(result.centerOffset, 0);
});

test("high resolution wheel deltas emit only accumulated steps", () => {
    let accumulator = 0;
    let steps = 0;
    for (let i = 0; i < 4; i++) {
        const result = H.accumulateWheel(accumulator, 30, 120);
        accumulator = result.accumulator;
        steps += result.steps;
    }
    assert.equal(steps, 1);
    assert.equal(accumulator, 0);
    assert.deepEqual(H.accumulateWheel(0, -240, 120), { accumulator: 0, steps: -2 });
});
