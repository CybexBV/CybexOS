// What Claude Code and Codex are doing, from what their hooks tell
// (scripts/agent-hook.py). No Qt in here, so
// tests/quickshell/agent-helpers.test.cjs runs it in Node.
//
// A session is { key, agent, session, pid, pids, cwd, name, state, since,
// started, prompt, last, window }. `state` is one of
//   idle       it waits for the next thing to do, and the person has seen that
//   working    busy with a turn since `started`
//   waiting    it asks something in its own window
//   finished   done, and not looked at yet
//   failed     stopped by an error, and not looked at yet
// What it asks through the island is kept apart (Agents.asks): then the
// session is still working, and stateOf() says it waits.

var NAMES = { claude: "Claude Code", codex: "Codex" };
var SHORT = { claude: "Claude", codex: "Codex" };
var BRANDS = { claude: "claude", codex: "openai" };

// A turn at least this long is worth a message when it is done. A shorter one
// only leaves its mark: whoever asked is still there.
var LONG_TURN = 20000;
var MOST_ASKS = 8;

function sessionKey(message) {
    return message.agent + ":" + (message.session || message.pid || "");
}

// One message in, the sessions after it out. `notice` is "finished" or
// "failed" when that is worth telling.
function receive(sessions, message, now) {
    var key = sessionKey(message);
    var old = sessions.find(function (item) { return item.key === key; }) || null;
    var others = sessions.filter(function (item) { return item.key !== key; });
    if (message.event === "SessionEnd")
        return { sessions: others, notice: "" };
    // /clear starts another session in the same program.
    if (message.event === "SessionStart" && message.agent === "claude" && message.pid)
        others = others.filter(function (item) { return item.agent !== "claude" || item.pid !== message.pid; });

    var next = Object.assign({ state: "idle", since: now, started: 0, prompt: "", last: "", window: "" }, old || {}, {
        key: key, agent: message.agent, session: message.session || "", pid: message.pid || 0,
        pids: message.pids || [], cwd: message.cwd || (old ? old.cwd : ""), name: message.name || (old ? old.name : "")
    });
    var notice = "";
    function become(state) {
        if (next.state !== state)
            next.since = now;
        next.state = state;
    }

    switch (message.event) {
    case "UserPromptSubmit":
        next.since = now;
        next.state = "working";
        next.started = now;
        next.prompt = message.prompt || "";
        next.last = "";
        break;
    case "PermissionRequest":
    case "PostToolUse":
        // An agent inside a finished one can still be at it.
        if (message.inner && next.state !== "working" && next.state !== "waiting")
            break;
        if (next.state !== "working" && next.state !== "waiting")
            next.started = now;
        become("working");
        break;
    case "Stop":
        if (message.inner)
            break;
        next.last = message.last || "";
        if (message.more) {
            become("working");
            break;
        }
        notice = next.started && now - next.started >= LONG_TURN ? "finished" : "";
        become("finished");
        break;
    case "StopFailure":
        if (message.inner)
            break;
        next.last = message.last || "";
        notice = "failed";
        become("failed");
        break;
    case "Interrupt":
        if (!message.inner)
            become("idle");
        break;
    }
    return { sessions: others.concat([next]), notice: notice };
}

// What Claude Code itself says is open, and which processes are still there:
// { sessions, alive }. Adds what started before the island listened, corrects
// what was missed and drops what is gone.
function reconcile(sessions, found, now) {
    var alive = found.alive || [];
    var kept = sessions.filter(function (item) { return !item.pid || alive.indexOf(item.pid) !== -1; });
    var states = { busy: "working", waiting: "waiting", idle: "idle" };
    (found.sessions || []).forEach(function (item) {
        var key = sessionKey(item);
        var state = states[item.status] || "idle";
        var at = kept.findIndex(function (known) { return known.key === key; });
        if (at < 0) {
            kept = kept.concat([{ key: key, agent: item.agent, session: item.session, pid: item.pid,
                pids: item.pids || [], cwd: item.cwd || "", name: item.name || "", state: state,
                since: item.since || now, started: state === "working" ? item.since || now : 0,
                prompt: "", last: "", window: "" }]);
            return;
        }
        var known = Object.assign({}, kept[at], { name: item.name || kept[at].name });
        // Only what stood still for a moment: its own message may be on its way.
        if (now - (item.since || now) > 3000 && now - known.since > 3000) {
            var busy = known.state === "working" || known.state === "waiting";
            if (busy && state === "idle" || known.state === "waiting" && state === "working") {
                known.state = state;
                known.since = now;
            }
        }
        kept = kept.map(function (entry, index) { return index === at ? known : entry; });
    });
    return kept;
}

function stateOf(session, asks) {
    return asks.some(function (ask) { return ask.key === session.key; }) ? "waiting" : session.state;
}

var ORDER = ["waiting", "failed", "finished", "working", "idle"];

function sorted(sessions, asks) {
    return sessions.slice().sort(function (a, b) {
        return ORDER.indexOf(stateOf(a, asks)) - ORDER.indexOf(stateOf(b, asks)) || b.since - a.since;
    });
}

// The last folder of where it works, or its own name for what it does.
function title(session) {
    return session.name || folder(session.cwd) || NAMES[session.agent] || "";
}

function folder(path) {
    return String(path || "").replace(/\/+$/, "").split("/").pop();
}

// The one thing the mark beside the clock is about, and the sessions in that
// state: { state, sessions }. `focused` is the key of the session whose window
// is in use; its own window says it all.
function summary(sessions, asks, focused) {
    var rest = sessions.filter(function (item) { return item.key !== focused; });
    for (var i = 0; i < ORDER.length - 1; i++) {
        var these = rest.filter(function (item) { return stateOf(item, asks) === ORDER[i]; });
        if (these.length)
            return { state: ORDER[i], sessions: these };
    }
    return { state: "", sessions: [] };
}

// Which window a session is in. `windows` are { address, pid, title }.
// One terminal can have many windows in one process: the one that was in use
// when the person typed there is it, or else the one that carries its name.
function windowOf(session, windows) {
    var own = windows.filter(function (item) { return item.pid > 0 && session.pids.indexOf(item.pid) !== -1; });
    if (session.window && own.some(function (item) { return item.address === session.window; }))
        return session.window;
    if (own.length === 1)
        return own[0].address;
    var named = own.filter(function (item) { return session.name && String(item.title).indexOf(session.name) !== -1; });
    return named.length === 1 ? named[0].address : "";
}

// The answer to a list of questions, or null while one is still open.
// `chosen` maps a question's place to the ids of its chosen options.
function answers(questions, chosen) {
    var given = {};
    for (var i = 0; i < questions.length; i++) {
        var picked = questions[i].options.filter(function (option) {
            return (chosen[i] || []).indexOf(option.id) !== -1;
        });
        if (!picked.length)
            return null;
        given[questions[i].id] = picked.map(function (option) { return option.id; }).join(", ");
    }
    return given;
}

function choose(chosen, index, question, id) {
    var next = Object.assign({}, chosen);
    var now = next[index] || [];
    next[index] = !question.many ? [id] : now.indexOf(id) !== -1
        ? now.filter(function (item) { return item !== id; }) : now.concat([id]);
    return next;
}

// Whole minutes, so nothing is laid out again for a second going by.
function minutes(since, now) {
    return Math.max(0, Math.floor((now - since) / 60000));
}

// Claude Code asks its terminal for a desktop message as well. With the island
// showing the same, that one is left out.
function doubled(message) {
    return /^Claude Code\b/.test(String(message.summary || ""))
        && /^(?:kitty|com\.mitchellh\.ghostty|ghostty|foot|org\.wezfurlong\.wezterm|wezterm)$/i.test(String(message.appName || ""));
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { NAMES: NAMES, SHORT: SHORT, BRANDS: BRANDS, LONG_TURN: LONG_TURN, MOST_ASKS: MOST_ASKS,
        sessionKey: sessionKey, receive: receive, reconcile: reconcile, stateOf: stateOf, sorted: sorted, title: title,
        folder: folder, summary: summary, windowOf: windowOf, answers: answers, choose: choose, minutes: minutes,
        doubled: doubled };
