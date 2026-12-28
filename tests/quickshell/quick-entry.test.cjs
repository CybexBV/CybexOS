"use strict";

// The line on the Today panel (Common/QuickEntry.js): what it takes out as a
// day and a time, in English and in Dutch, and what is left as the title.

const assert = require("node:assert/strict");
const test = require("node:test");
const quick = require("../../desktop/quickshell/Common/QuickEntry.js");

// Monday 28 December 2026, 10:10.
const NOW = new Date(2026, 11, 28, 10, 10).getTime();
const clock = minutes => minutes < 0 ? "" : `${String(Math.floor(minutes / 60)).padStart(2, "0")}:${String(minutes % 60).padStart(2, "0")}`;
const told = (line, now = NOW) => {
    const found = quick.read(line, now);
    const when = found.due > 0 ? `+${Math.round((found.due - now) / 60000)}`
        : [found.date.slice(5), clock(found.start) + (found.end >= 0 ? `-${clock(found.end)}` : "")].filter(Boolean).join(" ");
    return [found.kind, when, found.title];
};

const LINES = {
    // from now
    "Bread in 15 min": ["reminder", "+15", "Bread"],
    "bread in 15m": ["reminder", "+15", "Bread"],
    "Laundry in an hour": ["reminder", "+60", "Laundry"],
    "Laundry in 1 hour 20 min": ["reminder", "+80", "Laundry"],
    "Laundry in 1h20": ["reminder", "+80", "Laundry"],
    "in half an hour take the cake out": ["reminder", "+30", "Take the cake out"],
    "Call back in an hour and a half": ["reminder", "+90", "Call back"],
    "in two hours stretch": ["reminder", "+120", "Stretch"],
    "in 10 minutes": ["reminder", "+10", ""],
    "brood over een half uur": ["reminder", "+30", "Brood"],
    "brood over een kwartier": ["reminder", "+15", "Brood"],
    "was over anderhalf uur": ["reminder", "+90", "Was"],
    "bellen over 1,5 uur": ["reminder", "+90", "Bellen"],
    "bellen over twee uur": ["reminder", "+120", "Bellen"],
    "bellen over 1 uur en 5 minuten": ["reminder", "+65", "Bellen"],
    // a day and a time
    "Lunch with Eva tomorrow at 1": ["event", "12-29 13:00", "Lunch with Eva"],
    "Tomorrow at 9:30 standup": ["event", "12-29 09:30", "Standup"],
    "Gym friday 6pm": ["event", "01-01 18:00", "Gym"],
    "Gym on fri at 7": ["event", "01-01 07:00", "Gym"],
    "Gym fri 7pm": ["event", "01-01 19:00", "Gym"],
    "Dinner tonight at 8": ["event", "12-28 20:00", "Dinner"],
    "Dinner tonight": ["event", "12-28 20:00", "Dinner"],
    "Run tomorrow morning at 6": ["event", "12-29 06:00", "Run"],
    "Coffee at 11": ["event", "12-28 11:00", "Coffee"],
    "Coffee at 9": ["event", "12-28 21:00", "Coffee"],
    "Coffee at 09:00": ["event", "12-29 09:00", "Coffee"],
    "Coffee at noon": ["event", "12-28 12:00", "Coffee"],
    "Review from 1 to 3": ["event", "12-28 13:00-15:00", "Review"],
    "Review 13:00-14:30 tomorrow": ["event", "12-29 13:00-14:30", "Review"],
    "Review tomorrow 1-3pm": ["event", "12-29 13:00-15:00", "Review"],
    "Review 11 to 1pm": ["event", "12-28 11:00-13:00", "Review"],
    "Workshop tomorrow at 10 for 3 hours": ["event", "12-29 10:00-13:00", "Workshop"],
    "Workshop at 14:00 until 16:00": ["event", "12-28 14:00-16:00", "Workshop"],
    "Tea at quarter past 4": ["event", "12-28 16:15", "Tea"],
    "Tea at half past 4": ["event", "12-28 16:30", "Tea"],
    "Tandarts dinsdag om 14:30": ["event", "12-29 14:30", "Tandarts"],
    "tandarts dinsdag om half 3": ["event", "12-29 14:30", "Tandarts"],
    "tandarts dinsdagmiddag om kwart voor drie": ["event", "12-29 14:45", "Tandarts"],
    "eten morgenavond": ["event", "12-29 20:00", "Eten"],
    "eten morgenavond om 7": ["event", "12-29 19:00", "Eten"],
    "sporten morgenochtend om 6 uur": ["event", "12-29 06:00", "Sporten"],
    "overleg van 1 tot 3": ["event", "12-28 13:00-15:00", "Overleg"],
    "overleg overmorgen 15u30": ["event", "12-30 15:30", "Overleg"],
    "bioscoop vanavond 20:15": ["event", "12-28 20:15", "Bioscoop"],
    "cursus zaterdag om 10 uur 2 uur lang": ["event", "01-02 10:00-12:00", "Cursus"],
    // the panel's own example, in both languages
    "Lunch met Eva morgen om 1 uur": ["event", "12-29 13:00", "Lunch met Eva"],
    "Brood over 15 min": ["reminder", "+15", "Brood"],
    // a day alone
    "Mum's birthday saturday": ["event", "01-02", "Mum's birthday"],
    "New tyres on 3 january": ["event", "01-03", "New tyres"],
    "New tyres January 3rd": ["event", "01-03", "New tyres"],
    "Taxes 1 May 2027": ["event", "05-01", "Taxes"],
    "banden wisselen 3 januari": ["event", "01-03", "Banden wisselen"],
    "huur op de 1e": ["event", "01-01", "Huur"],
    "Deadline 2027-02-14": ["event", "02-14", "Deadline"],
    "Holiday in 2 weeks": ["event", "01-11", "Holiday"],
    "Monday planning": ["event", "01-04", "Planning"],
    // asked for by name
    "remind me to call Sem at 15:00": ["reminder", "12-28 15:00", "Call Sem"],
    "Remind me tomorrow to pay the rent": ["reminder", "12-29", "Pay the rent"],
    "herinner me eraan om 15:00 de garage te bellen": ["reminder", "12-28 15:00", "De garage te bellen"],
    // nothing in it
    "Buy milk": ["note", "", "Buy milk"],
    "RAL 7016 for the door": ["note", "", "RAL 7016 for the door"],
    "Room for 2-3 people": ["note", "", "Room for 2-3 people"],
    "do the dishes": ["note", "", "do the dishes"],
    "Version 1.30 is out": ["note", "", "Version 1.30 is out"],
    "Take over the shift": ["note", "", "Take over the shift"],
    "note: call at 3": ["note", "", "call at 3"],
    "Between 2 chairs": ["note", "", "Between 2 chairs"],
};
for (const [line, wanted] of Object.entries(LINES))
    test(`"${line}"`, () => assert.deepEqual(told(line), wanted));

test("the time that has passed is tomorrow's, unless today was said", () => {
    const late = new Date(2026, 11, 31, 22, 30).getTime();
    assert.deepEqual(told("Call at 9:15", late), ["event", "01-01 09:15", "Call"]);
    assert.deepEqual(told("Call today at 09:15", late), ["event", "12-31 09:15", "Call"]);
    assert.deepEqual(told("Party at midnight", late), ["event", "01-01 00:00", "Party"]);
});

test("nonsense times and dates stay in the title", () => {
    assert.equal(quick.read("Meet at 27:80", NOW).date, "");
    assert.equal(quick.read("On 31 february", NOW).date, "");
    for (const line of ["", " ", "at", "in", "tomorrow", "om", "1-2-3", "🎂 morgen", "a".repeat(5000)])
        assert.equal(typeof quick.read(line, NOW).title, "string");
});

test("what a reminder without a time does", () => {
    const due = line => quick.dueFor(quick.read(line, NOW), NOW, 20);
    assert.equal(due("in 5 min"), NOW + 5 * 60000);
    assert.equal(due("Buy milk"), NOW + 20 * 60000);
    assert.equal(due("remind me today to call"), NOW + 20 * 60000);
    assert.equal(due("remind me tomorrow to call"), new Date(2026, 11, 29, 9).getTime());
    assert.equal(due("remind me at 15:00"), new Date(2026, 11, 28, 15).getTime());
});

test("what an event without a time or a day does", () => {
    const event = line => quick.eventFor(quick.read(line, NOW), NOW);
    assert.deepEqual(event("Buy milk"), { allDay: false, startMs: new Date(2026, 11, 28, 11).getTime(), endMs: new Date(2026, 11, 28, 12).getTime() });
    assert.deepEqual(event("Mum's birthday saturday"), { allDay: true, startMs: new Date(2027, 0, 2).getTime(), endMs: new Date(2027, 0, 3).getTime() });
    assert.deepEqual(event("Review 13:00-14:30 tomorrow"), { allDay: false, startMs: new Date(2026, 11, 29, 13).getTime(), endMs: new Date(2026, 11, 29, 14, 30).getTime() });
    assert.equal(event("Bread in 13 min").startMs, new Date(2026, 11, 28, 10, 25).getTime());
});
