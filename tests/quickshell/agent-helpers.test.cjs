const test = require("node:test");
const assert = require("node:assert/strict");
const { load } = require("./shell.cjs");

// What the island says about Claude Code and Codex, from what their hooks tell.
const A = load("AgentHelpers.js");
const plain = value => JSON.parse(JSON.stringify(value));

const told = (event, extra = {}) => ({ agent: "claude", session: "one", pid: 10, pids: [10, 5], cwd: "/home/me/site", name: "", event, ...extra });
function play(events, sessions = []) {
    let notice = "";
    for (const [at, event, extra] of events)
        ({ sessions, notice } = A.receive(sessions, told(event, extra), at));
    return { sessions, notice, state: sessions[0] ? sessions[0].state : "" };
}

test("a turn is work until it stops, and only a long one is worth a message", () => {
    assert.equal(play([[0, "SessionStart"]]).state, "idle");
    assert.equal(play([[0, "UserPromptSubmit", { prompt: "Fix it" }]]).sessions[0].prompt, "Fix it");
    const short = play([[1000, "UserPromptSubmit"], [6000, "Stop", { last: "Done" }]]);
    assert.deepEqual([short.state, short.notice, short.sessions[0].last], ["finished", "", "Done"]);
    const long = play([[1000, "UserPromptSubmit"], [1000 + A.LONG_TURN, "Stop"]]);
    assert.deepEqual([long.state, long.notice], ["finished", "finished"]);
    assert.deepEqual([play([[0, "UserPromptSubmit"], [100, "StopFailure"]]).notice], ["failed"]);
    assert.equal(play([[0, "UserPromptSubmit"], [100, "Interrupt"]]).state, "idle");
    assert.deepEqual(plain(play([[0, "UserPromptSubmit"], [9, "SessionEnd"]]).sessions), []);
});

test("agents inside a session don't end its turn", () => {
    assert.equal(play([[0, "UserPromptSubmit"], [50000, "Stop", { inner: true }]]).state, "working");
    const more = play([[0, "UserPromptSubmit"], [50000, "Stop", { more: true }]]);
    assert.deepEqual([more.state, more.notice], ["working", ""], "a helper is still at it");
    assert.equal(play([[0, "UserPromptSubmit"], [10, "Stop"], [20, "PostToolUse", { inner: true }]]).state, "finished");
    assert.equal(play([[0, "UserPromptSubmit"], [10, "Stop"], [20, "PostToolUse"]]).state, "working", "it woke up again");
});

test("/clear starts another session in the same program", () => {
    const { sessions } = play([[0, "SessionStart"], [1, "SessionStart", { session: "two" }], [2, "SessionStart", { session: "three", pid: 11 }]]);
    assert.deepEqual(plain(sessions.map(item => item.session)), ["two", "three"]);
});

test("what was missed is put right from Claude Code's own list", () => {
    const found = { alive: [10], sessions: [{ agent: "claude", session: "one", pid: 10, pids: [10], status: "busy", since: 500, cwd: "/a/b", name: "site" }] };
    const [added] = A.reconcile([], found, 10000);
    assert.deepEqual([added.state, added.started, added.name], ["working", 500, "site"]);
    const idle = { ...found, sessions: [{ ...found.sessions[0], status: "idle" }] };
    assert.equal(A.reconcile([added], idle, 10000)[0].state, "idle", "its end was missed");
    assert.equal(A.reconcile([{ ...added, since: 9000 }], idle, 10000)[0].state, "working", "its own message may be on its way");
    const done = { ...added, state: "finished", since: 600 };
    assert.equal(A.reconcile([done], idle, 10000)[0].state, "finished", "not looked at yet");
    assert.deepEqual(plain(A.reconcile([added], { alive: [], sessions: [] }, 10000)), [], "its program is gone");
    assert.equal(A.reconcile([{ ...added, agent: "codex", key: "codex:x" }], { alive: [10], sessions: [] }, 10000).length, 1);
});

test("the mark is about what needs someone first, and never about the window in use", () => {
    const at = (key, state, since = 0) => ({ key, agent: "claude", state, since });
    const sessions = [at("a", "working"), at("b", "finished"), at("c", "working"), at("d", "idle")];
    const state = (asks, focused) => { const found = A.summary(sessions, asks, focused); return [found.state, ...found.sessions.map(item => item.key)]; };
    assert.deepEqual(state([], ""), ["finished", "b"]);
    assert.deepEqual(state([{ key: "c" }], ""), ["waiting", "c"]);
    assert.deepEqual(state([], "b"), ["working", "a", "c"]);
    assert.deepEqual(A.summary([at("d", "idle")], [], "").state, "");
    assert.deepEqual(A.sorted(sessions, [{ key: "d" }]).map(item => item.key), ["d", "b", "a", "c"]);
});

test("a session is found in its window, or in none when that isn't certain", () => {
    const windows = [{ address: "0x1", pid: 5, title: "htop" }, { address: "0x2", pid: 5, title: "✳ site" }, { address: "0x3", pid: 99, title: "site" }];
    const session = { pids: [10, 5], name: "", window: "" };
    assert.equal(A.windowOf(session, windows), "", "one terminal, two windows");
    assert.equal(A.windowOf({ ...session, name: "site" }, windows), "0x2");
    assert.equal(A.windowOf({ ...session, window: "0x1", name: "site" }, windows), "0x1", "where the person typed");
    assert.equal(A.windowOf({ ...session, window: "0x3" }, windows), "", "that one belongs to another program");
    assert.equal(A.windowOf({ ...session, pids: [99] }, windows), "0x3");
});

test("questions are answered when each has an answer", () => {
    const questions = [{ id: "Which?", many: false, options: [{ id: "A" }, { id: "B" }] }, { id: "What?", many: true, options: [{ id: "x" }, { id: "y" }, { id: "z" }] }];
    let chosen = A.choose({}, 0, questions[0], "A");
    chosen = A.choose(chosen, 0, questions[0], "B");
    assert.equal(A.answers(questions, chosen), null);
    chosen = A.choose(chosen, 1, questions[1], "z");
    chosen = A.choose(chosen, 1, questions[1], "x");
    assert.deepEqual(plain(A.answers(questions, chosen)), { "Which?": "B", "What?": "x, z" });
    chosen = A.choose(A.choose(chosen, 1, questions[1], "z"), 1, questions[1], "x");
    assert.equal(A.answers(questions, chosen), null, "taken back again");
});

test("only Claude Code's own terminal message is left out", () => {
    assert.ok(A.doubled({ appName: "kitty", summary: "Claude Code" }));
    assert.ok(!A.doubled({ appName: "kitty", summary: "Build done" }));
    assert.ok(!A.doubled({ appName: "Chat", summary: "Claude Code is out" }));
    assert.equal(A.title({ name: "", cwd: "/home/me/site/", agent: "codex" }), "site");
    assert.equal(A.title({ name: "", cwd: "", agent: "codex" }), "Codex");
    assert.equal(A.minutes(0, 119999), 1);
});
