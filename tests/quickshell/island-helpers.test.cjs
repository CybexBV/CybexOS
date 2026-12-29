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

const toast = (key, sourceKey = key, critical = false) => ({ key, sourceKey, critical });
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
    let state = I.nextNotice([toast("b"), toast("fire", "x", true), toast("a")], empty, 0);
    assert.equal(state.key, "fire");
    state = I.nextNotice([toast("b"), toast("fire", "x", true), toast("a")], state, 2000);
    assert.deepEqual([state.key, plain(state.retire)], ["a", []], "it is not retired");
    state = I.nextNotice([toast("b"), toast("fire", "x", true)], state, 4000);
    assert.equal(state.key, "b");
    state = I.nextNotice([toast("fire", "x", true)], state, 6000);
    assert.equal(state.key, "fire");
    assert.equal(I.nextNotice([], state, 7000).key, "");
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
