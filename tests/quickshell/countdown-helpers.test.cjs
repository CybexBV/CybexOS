const test = require("node:test");
const assert = require("node:assert/strict");
const { load } = require("./shell.cjs");
const C = load("CountdownHelpers.js");

test("the next wake lands exactly where the label changes", () => {
    // Every millisecond in the final two minutes, then a coarse sweep of the
    // next hours: the label holds until the wake and changes on it.
    const lefts = [];
    for (let left = 1; left <= 125000; left++)
        lefts.push(left);
    for (let left = 125000; left <= 3 * 3600000; left += 997)
        lefts.push(left);
    for (const left of lefts) {
        const wait = C.nextChangeMs(left);
        assert.ok(wait > 0 && wait <= 60000, `${left}: ${wait}`);
        assert.notEqual(C.remainingLabel(left - wait), C.remainingLabel(left),
            `${left}: the label must change at the wake`);
        assert.equal(C.remainingLabel(left - wait + 1), C.remainingLabel(left),
            `${left}: the label must hold until the wake`);
    }
    // A minute label wakes about once a minute; seconds only at the end.
    assert.equal(C.nextChangeMs(10 * 60000 + 30000), 30000);
    assert.equal(C.nextChangeMs(10 * 60000), 60000);
    assert.equal(C.nextChangeMs(60500), 500);
    assert.equal(C.nextChangeMs(60000), 1000);
    assert.equal(C.nextChangeMs(0), 0);
    assert.equal(C.nextChangeMs(-1), 0);
    assert.equal(C.nextChangeMs(NaN), 0);
});

test("labels read in compact units a view can translate whole", () => {
    assert.equal(C.remainingLabel(9500), "10s");
    assert.equal(C.remainingLabel(10 * 60000), "10m");
    assert.equal(C.remainingLabel(125 * 60000), "2h 5m");
    const seen = [];
    const fill = (template, values) => {
        seen.push(template);
        return `<${template}|${values.join(",")}>`;
    };
    assert.equal(C.remainingLabel(9500, fill), "<%1s|10>");
    assert.equal(C.remainingLabel(10 * 60000, fill), "<%1m|10>");
    assert.equal(C.remainingLabel(125 * 60000, fill), "<%1h %2m|2,5>");
    assert.deepEqual(seen, C.REMAINING_FORMATS, "every template is listed for the catalog");
});

test("the soonest change covers every reminder and ignores finished ones", () => {
    const now = 1_000_000_000;
    const due = ms => (now + ms) / 1000;
    assert.equal(C.soonestChangeMs([], now), 0);
    assert.equal(C.soonestChangeMs(null, now), 0);
    assert.equal(C.soonestChangeMs([due(-3000), due(0)], now), 0);
    assert.equal(C.soonestChangeMs([due(10 * 60000 + 30000), due(5 * 60000 + 12000)], now), 12000);
    assert.equal(C.soonestChangeMs([due(-3000), due(45500)], now), 500);
    assert.equal(C.soonestChangeMs(["" + due(90000)], now), 30000);
});

test("the reminder pills' parts change exactly where the labels do", () => {
    // remainingParts drives the popover's "14 min" pills; the wake that
    // nextChangeMs gives must land on its changes as well.
    const word = parts => `${parts.hours}h${parts.minutes}m${parts.seconds}s`;
    for (let left = 1; left <= 3 * 3600000; left += left < 125000 ? 1 : 997) {
        const wait = C.nextChangeMs(left);
        assert.notEqual(word(C.remainingParts(left - wait)), word(C.remainingParts(left)),
            `${left}: the parts must change at the wake`);
        assert.equal(word(C.remainingParts(left - wait + 1)), word(C.remainingParts(left)),
            `${left}: the parts must hold until the wake`);
    }
    assert.deepEqual({ ...C.remainingParts(9500) }, { hours: 0, minutes: 0, seconds: 10 });
    assert.deepEqual({ ...C.remainingParts(14 * 60000) }, { hours: 0, minutes: 14, seconds: 0 });
    assert.deepEqual({ ...C.remainingParts(60 * 60000) }, { hours: 1, minutes: 0, seconds: 0 });
    assert.deepEqual({ ...C.remainingParts(125 * 60000) }, { hours: 2, minutes: 5, seconds: 0 });
    for (const done of [0, -5000, NaN, undefined])
        assert.deepEqual({ ...C.remainingParts(done) }, { hours: 0, minutes: 0, seconds: 0 });
});

test("the reminder time row: presets, the Other field and the setting's default", () => {
    assert.deepEqual([...C.PRESET_MINUTES], [5, 15, 30, 60]);

    // Only a positive whole number is a time the helper takes.
    assert.equal(C.typedMinutes("45"), 45);
    assert.equal(C.typedMinutes(" 007 "), 7);
    for (const bad of ["", "0", "00", "-5", "1.5", "1e3", "abc", null, undefined])
        assert.equal(C.typedMinutes(bad), 0, String(bad));

    // An empty Other field is the last preset; a number takes over and no
    // preset shows chosen; a field that holds no time leaves nothing to add.
    const plain = choice => ({ ...choice });
    assert.deepEqual(plain(C.reminderChoice(15, "")), { preset: 15, minutes: 15 });
    assert.deepEqual(plain(C.reminderChoice(15, "  ")), { preset: 15, minutes: 15 });
    assert.deepEqual(plain(C.reminderChoice(15, "45")), { preset: 0, minutes: 45 });
    assert.deepEqual(plain(C.reminderChoice(60, "0")), { preset: 0, minutes: 0 });
    assert.deepEqual(plain(C.reminderChoice(7, "")), { preset: 0, minutes: 0 },
        "a length that is no preset never shows a preset chosen");

    // The indicator's default: its preset, or the Other field over the next
    // preset up, which an emptied field returns to.
    for (const minutes of C.PRESET_MINUTES)
        assert.deepEqual(plain(C.initialReminderChoice(minutes)), { preset: minutes, other: "" });
    assert.deepEqual(plain(C.initialReminderChoice("30")), { preset: 30, other: "" });
    assert.deepEqual(plain(C.initialReminderChoice(10)), { preset: 15, other: "10" });
    assert.deepEqual(plain(C.initialReminderChoice(90)), { preset: 60, other: "90" });
    assert.deepEqual(plain(C.initialReminderChoice(undefined)), { preset: 5, other: "" });
});
