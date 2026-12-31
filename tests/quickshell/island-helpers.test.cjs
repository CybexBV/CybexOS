const test = require("node:test");
const assert = require("node:assert/strict");
const { load } = require("./shell.cjs");

// What the clock's island shows beside the time, and its one message at a time.
const I = load("IslandHelpers.js");
const P = load("NotifPolicy.js");
const plain = value => JSON.parse(JSON.stringify(value));

const mark = (key, side, order, priority, text = 0, small = false) => ({ key, side, order, priority, text, small });
const options = { step: 30, gap: 4, room: 400, texts: 2, most: 4 };

test("marks count from the clock out, on their own side", () => {
    const plan = I.rest([mark("bell", 1, 2, 5, 8, true), mark("media", -1, 1, 6, 40), mark("battery", 1, 1, 9, 24)], options);
    assert.deepEqual(plain(plan.places), {
        media: { side: -1, offset: 0, width: 74, text: true },
        battery: { side: 1, offset: 0, width: 58, text: true },
        bell: { side: 1, offset: 58, width: 42, text: true }
    });
    assert.deepEqual([plan.left, plan.right], [74, 100]);
    assert.deepEqual(plain(plan.folded), { left: [], right: [] });
    const nothing = I.rest([], options);
    assert.deepEqual([nothing.left, nothing.right, Object.keys(nothing.places).length], [0, 0, 0]);
});

test("two of them have words at most, the most important ones; a count is no words", () => {
    const plan = I.rest([mark("a", -1, 1, 1, 40), mark("b", -1, 2, 3, 40), mark("c", 1, 1, 2, 40), mark("bell", 1, 2, 0, 8, true)], options);
    assert.deepEqual(["a", "b", "c", "bell"].map(key => plan.places[key].text), [false, true, true, true]);
});

test("a full side folds its least important marks into one", () => {
    const row = [1, 2, 3, 4, 5, 6].map(n => mark("m" + n, 1, n, n));
    const plan = I.rest(row, options);
    assert.deepEqual(plain(plan.folded.right), ["m1", "m2", "m3"]);
    assert.deepEqual(plain(plan.places["more-right"]), { side: 1, offset: 90, width: 30, text: true });
    assert.equal(plan.right, 120, "never wider than the most it may hold");
});

test("little room takes the words first and then the marks, never more than there is", () => {
    const row = [mark("a", 1, 1, 3, 50), mark("b", 1, 2, 2, 50), mark("c", 1, 3, 1)];
    for (let room = 0; room <= 220; room += 5) {
        const plan = I.rest(row, { ...options, room });
        assert.ok(plan.right <= room, `${plan.right} in ${room}`);
        const shown = Object.keys(plan.places).filter(key => !key.startsWith("more"));
        assert.equal(shown.length + plan.folded.right.length, 3, "nothing gets lost at " + room);
        if (plan.folded.right.length)
            assert.ok(shown.every(key => !plan.places[key].text), "words go before marks at " + room);
    }
    assert.equal(I.rest(row, { ...options, room: 150 }).places.a.text, true, "the important one keeps its words");
    assert.equal(I.rest(row, { ...options, room: 150 }).places.b.text, false);
});

test("a countdown keeps its width while it counts", () => {
    assert.equal(I.shape("12:59"), I.shape("03:07"));
    assert.notEqual(I.shape("9:59"), I.shape("10:00"));
    assert.equal(I.shape(undefined), "");
});

const toast = (key, sourceKey = key, kind = "message") => ({ key, sourceKey, kind });
const empty = { key: "", since: 0, seen: [] };

test("messages from different senders take turns, each for two seconds at least", () => {
    let state = I.nextNotice([toast("a")], empty, 1000);
    assert.deepEqual([state.key, state.since, state.wait], ["a", 1000, 0]);
    state = I.nextNotice([toast("b"), toast("a")], state, 1500);
    assert.deepEqual([state.key, state.wait, plain(state.retire)], ["a", 1500, []], "the first one is not cut short");
    state = I.nextNotice([toast("b"), toast("a")], state, 3000);
    assert.deepEqual([state.key, state.since, plain(state.retire)], ["b", 3000, ["a"]]);
    // A burst comes in its own order.
    state = I.nextNotice([toast("d"), toast("c")], { key: "", since: 0, seen: [] }, 0);
    assert.deepEqual([state.key, state.wait], ["c", I.LEAST_SHOWN]);
});

test("more from the same sender shows the newest at once", () => {
    let state = I.nextNotice([toast("a1", "chat")], empty, 0);
    state = I.nextNotice([toast("a3", "chat"), toast("a2", "chat"), toast("a1", "chat")], state, 100);
    assert.deepEqual([state.key, state.wait, plain(state.retire)], ["a3", 0, []]);
    assert.deepEqual(plain(state.seen).sort(), ["a1", "a2", "a3"]);
});

test("a critical one goes first and comes back until it is handled", () => {
    let state = I.nextNotice([toast("b"), toast("fire", "x", "critical"), toast("a")], empty, 0);
    assert.equal(state.key, "fire");
    state = I.nextNotice([toast("b"), toast("fire", "x", "critical"), toast("a")], state, 2000);
    assert.deepEqual([state.key, plain(state.retire)], ["a", []], "it is not retired");
    state = I.nextNotice([toast("b"), toast("fire", "x", "critical")], state, 4000);
    assert.equal(state.key, "b");
    state = I.nextNotice([toast("fire", "x", "critical")], state, 6000);
    assert.equal(state.key, "fire");
    assert.equal(I.nextNotice([], state, 7000).key, "");
});

test("one list says what wins: a reminder, what is critical, a screenshot, a message", () => {
    const all = [toast("m"), toast("s", "s", "screenshot"), toast("c", "c", "critical"), toast("r", "r", "reminder")];
    for (const order of [all, all.slice().reverse()]) {
        let left = order.slice();
        const shown = [];
        while (left.length) {
            const first = I.winner(left);
            shown.push(first.key);
            left = left.filter(item => item !== first);
        }
        assert.deepEqual(shown, ["r", "c", "s", "m"]);
    }
    assert.equal(I.winner([toast("newer"), toast("older")]).key, "older", "of two alike the first to come");
    assert.equal(I.winner([]), null);
    assert.deepEqual(["reminder", "critical", "screenshot", "message", "level", "nothing"].map(I.stays),
        [true, true, false, false, false, false]);
    const order = ["dictation", "level", "workspace", "track", "charger"];
    assert.deepEqual(order.slice().reverse().sort((a, b) => I.rank(a) - I.rank(b)), order);
    assert.ok(I.rank("made-up") >= I.MOMENTS.length, "what the list doesn't know comes last");
    assert.ok(I.MOMENTS.every(item => ["card", "line"].includes(item.place)));
    assert.ok(I.lasts("charger") > 0 && I.lasts("message") === 0);
});

test("a reminder is back on top once the message that came by has gone", () => {
    const call = toast("call", "call", "reminder");
    let state = I.nextNotice([call], empty, 0);
    state = I.nextNotice([toast("m"), call], state, 500);
    assert.deepEqual([state.key, state.wait], ["call", 1500]);
    state = I.nextNotice([toast("m"), call], state, 2000);
    assert.deepEqual([state.key, plain(state.retire)], ["m", []]);
    state = I.nextNotice([call], state, 8000);
    assert.equal(state.key, "call");
});

test("the wheel goes through the waiting cards and stops at both ends", () => {
    const cards = [toast("new"), toast("old"), toast("call", "call", "reminder")];
    assert.deepEqual(plain(I.pile(cards)), ["call", "old", "new"], "the order in which they would come by themselves");
    assert.equal(I.beside(cards, "call", 1), "old");
    assert.equal(I.beside(cards, "old", 1), "new");
    assert.equal(I.beside(cards, "new", 1), "new");
    assert.equal(I.beside(cards, "call", -1), "call");
    assert.equal(I.beside(cards, "gone", 1), "gone");
});

const heard = (phones, output = "alsa.pci", label = "Speakers") => ({ phones, output, label, glyph: "speaker" });
const phone = (id, name = "WH-1000XM6", battery = 74) => ({ id, name, battery });

test("headphones that connect are one line, with the sound that follows them", () => {
    const xm6 = phone("AA:BB:CC");
    const line = I.soundLine(heard([]), heard([xm6]), "");
    assert.deepEqual([line.kind, line.text, line.note], ["headphones", "WH-1000XM6", "74%"]);
    const moved = heard([xm6], "bluez_output.AA_BB_CC.1", "WH-1000XM6");
    assert.equal(I.soundLine(heard([xm6]), moved, line.id), null, "the sound going along is the same news");
    assert.equal(I.soundLine(heard([xm6]), moved, "").kind, "output", "chosen later on, it is news of its own");
    assert.equal(I.soundLine(heard([]), moved, "").kind, "headphones", "both at once");
    assert.equal(I.soundLine(heard([]), heard([phone("A", "Buds", -1)]), "").note, "", "no battery, no number");
});

test("the sound going back to the speakers is one line, and nothing else is", () => {
    const xm6 = phone("AA:BB:CC");
    const line = I.soundLine(heard([xm6], "bluez_output.AA_BB_CC.1"), heard([]), "");
    assert.deepEqual([line.kind, line.text], ["output", "Speakers"]);
    assert.equal(I.soundLine(heard([xm6]), heard([]), ""), null, "they weren't in use");
    assert.equal(I.soundLine(heard([]), heard([]), ""), null);
    assert.equal(I.soundLine(heard([]), heard([], ""), ""), null, "the sound server starts again");
    assert.equal(I.soundLine(heard([], ""), heard([]), ""), null);
    assert.deepEqual(["audio-headset", "audio-card", "input-mouse", "", undefined].map(I.playsSound),
        [true, true, false, false, false]);
});

test("lines wait their turn, and the same news waits once", () => {
    let lines = I.queued([], { kind: "output", text: "a" });
    lines = I.queued(lines, { kind: "charger", text: "b" });
    lines = I.queued(lines, { kind: "output", text: "c" });
    assert.deepEqual(plain(lines).map(item => item.text), ["b", "c"]);
});

test("an item's place in the list says which side of the clock it is on, and how far", () => {
    const sides = plain(I.sides(["media", "shelf", "clock", "date", "weather", "batt"].map(id => ({ id }))));
    assert.deepEqual(sides, { media: { side: -1, order: 20 }, shelf: { side: -1, order: 10 },
        weather: { side: 1, order: 20 }, batt: { side: 1, order: 30 } });
});

test("a mark the person keeps never folds, keeps its words and counts for nothing", () => {
    const kept = (key, order, text) => ({ ...mark(key, 1, order, 0, text), keep: true });
    const row = [kept("weather", 1, 24), kept("volume", 2, 24), kept("battery", 3, 24), kept("network", 4, 0),
        mark("bell", 1, 5, 55, 8, true), mark("update", 1, 6, 65, 40), mark("reminder", 1, 7, 70, 40)];
    const roomy = I.rest(row, options);
    assert.deepEqual(plain(roomy.folded), { left: [], right: [] }, "three may pass beside four that stay");
    for (const key of ["weather", "volume", "battery", "update", "reminder"])
        assert.equal(roomy.places[key].text, true, key);
    const busy = I.rest([...row, mark("shelf", 1, 8, 45), mark("awake", 1, 9, 35)], options);
    assert.deepEqual(plain(busy.folded.right).sort(), ["awake", "shelf"]);
    for (const key of ["weather", "volume", "battery", "network"])
        assert.ok(busy.places[key], key);
    // Only a screen too narrow for all of it can take one away.
    const narrow = I.rest(row.slice(0, 4), { ...options, room: 90 });
    assert.ok(narrow.right <= 90, String(narrow.right));
});

test("a message never pushes an open page away", () => {
    const closed = { open: false, tab: "" }, list = { open: true, tab: "notifications" }, other = { open: true, tab: "overview" };
    assert.equal(P.islandRoute(closed, false, false), "toast");
    assert.equal(P.islandRoute(closed, true, false), "centre", "it waits under the bell");
    assert.equal(P.islandRoute(closed, true, true), "toast", "a critical one does come through");
    assert.equal(P.islandRoute(list, true, true), "list");
    assert.equal(P.islandRoute(other, true, false), "strip");
    assert.equal(P.islandRoute(other, true, true), "banner");
    assert.equal(P.islandRoute(null, false, false), "toast");
});

test("the player and track line use the strongest cover colour, ignoring transparent pixels", () => {
    assert.equal(I.coverTone([]), null);
    assert.equal(I.coverTone([255, 0, 0, 0]), null);
    assert.deepEqual(plain(I.coverTone([50, 50, 50, 255])), [50, 50, 50]);
    assert.deepEqual(plain(I.coverTone([255, 0, 0, 0, 18, 19, 20, 255, 192, 52, 130, 255])), [192, 52, 130]);
});

test("portal capture and ordinary video sources have different privacy signals", () => {
    assert.equal(I.screenSource("xdph-stream-42", {}), true);
    assert.equal(I.screenSource("video", {"application.name": "xdg-desktop-portal-hyprland"}), true);
    assert.equal(I.screenSource("capture", {"media.role": "Screen"}), true);
    assert.equal(I.screenSource("v4l2_input.pci", {"media.role": "Camera"}), false);
    assert.equal(I.screenSource("OBS Virtual Camera"), false);
});

test("the countdown respects the warning, dismissal, recurrence and late join window", () => {
    const minute = 60000, now = 90 * minute;
    const event = {uid: "a", startMs: now + 8 * minute, endMs: now + 30 * minute};
    const later = {...event, startMs: now + 14 * minute};
    const list = [later, {...event, allDay: true, startMs: now}, event];
    assert.equal(I.nextEvent(list, now, 0, []), null);
    assert.equal(I.nextEvent(list, now, 5, []), null);
    assert.equal(I.nextEvent(list, now, 15, []), event);
    assert.equal(I.nextEvent(list, now, 15, [I.eventKey(event)]), later);
    assert.equal(I.nextEvent(list, now + 12 * minute, 15, []), event);
    assert.equal(I.nextEvent(list, now + 13 * minute, 15, []), later);
    assert.equal(I.nextEvent(list, now + 30 * minute, 15, []), null);
});
