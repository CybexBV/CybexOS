"use strict";

// How a day is laid out and summed up on the Today panel (Common/DayHelpers.js).

const assert = require("node:assert/strict");
const test = require("node:test");
const day = require("../../desktop/quickshell/Common/DayHelpers.js");

const at = (hours, ahead = 0) => new Date(2026, 11, 28 + ahead, 0, Math.round(hours * 60)).getTime();
const START = at(0);
const END = at(0, 1);
const event = (summary, from, to, more = {}) => ({ summary, startMs: at(from), endMs: at(to), allDay: false, ...more });
const reminder = (message, hours) => ({ message, due: at(hours) / 1000 });
const METRICS = { hour: 40, block: 20, pill: 24, gap: 2, now: -1 };
const lay = (events, reminders = [], more = {}) => day.layout(events, reminders, START, END, { ...METRICS, ...more });

test("an event takes its hours, and a short one enough to read", () => {
    const { blocks } = lay([event("Review", 11.5, 12.5), event("Standup", 9, 9.25), event("Late", 23.75, 25)]);
    assert.deepEqual(blocks.map(b => [b.event.summary, b.top, b.height]), [["Standup", 360, 20], ["Review", 460, 38], ["Late", 940, 20]]);
});

test("events at the same time stand side by side, the next one has the width again", () => {
    const { blocks } = lay([event("A", 9, 11), event("B", 10, 12), event("C", 11, 12), event("D", 12, 13)]);
    assert.deepEqual(blocks.map(b => [b.event.summary, b.column, b.columns]), [["A", 0, 2], ["B", 1, 2], ["C", 0, 2], ["D", 0, 1]]);
});

test("what lasts all day has no place on the line, what crosses midnight is cut there", () => {
    const { whole, blocks } = lay([event("Fair", 0, 24, { allDay: true }), event("Trip", -10, 40), event("Night", 22, 30), event("Yesterday", -5, 0)]);
    assert.deepEqual(whole.map(e => e.summary), ["Fair", "Trip"]);
    assert.deepEqual(blocks.map(b => [b.event.summary, b.top, b.height]), [["Night", 880, 78]]);
    assert.deepEqual(lay([event("Night", -2, 6)]).blocks.map(b => [b.top, b.height]), [[0, 238]]);
});

test("reminders keep clear of each other, of now and of the event they ring in", () => {
    const { pills } = lay([], [reminder("two", 10.2), reminder("one", 10), reminder("tomorrow", 25)]);
    assert.deepEqual(pills.map(p => [p.reminder.message, p.top, p.beside]), [["one", 388, false], ["two", 414, false]]);
    assert.equal(lay([], [reminder("soon", 10.25)], { now: 404 }).pills[0].top, 406);
    assert.equal(lay([], [reminder("later", 15)], { now: 404 }).pills[0].top, 588);
    const busy = lay([event("Review", 11.5, 12.5), event("Lunch", 13, 14)], [reminder("oven", 12)]);
    assert.equal(busy.pills[0].beside, true);
    assert.deepEqual(busy.blocks.map(b => b.narrow), [true, false]);
});

test("the day in one line", () => {
    const events = [event("Standup", 9, 9.25), event("Review", 11.5, 12.5), event("Lunch", 13, 14), event("Fair", 0, 24, { allDay: true })];
    const told = hours => {
        const { kind, event: which, events: left, reminders } = day.outlook(events, [reminder("oven", 12), reminder("bin", 30)], at(hours), START, END);
        return [kind, which && which.summary, left, reminders];
    };
    assert.deepEqual(told(8), ["until", "Standup", 3, 1]);
    assert.deepEqual(told(11.5), ["during", "Review", 2, 1]);
    assert.deepEqual(told(12.75), ["until", "Lunch", 1, 0]);
    assert.deepEqual(told(14), ["after", null, 0, 0]);
    const open = day.outlook([events[3]], undefined, at(9), START, END);
    assert.deepEqual([open.kind, open.whole.length], ["open", 1]);
});

test("the time left is never less than a minute", () => {
    assert.deepEqual([-1, 20000, 60000, 60001, 3600000, 5400000, 14 * 60000 + 1].map(day.remaining).map(left => [left.hours, left.minutes]),
        [[0, 1], [0, 1], [0, 1], [0, 2], [1, 0], [1, 30], [0, 15]]);
});

test("the half hour under the pointer", () => {
    assert.deepEqual([-5, 0, 19, 20, 410, 5000].map(y => day.slotAt(y, 40)), [0, 0, 0, 30, 600, 1410]);
});
