.import "AgentModels.js" as AgentModels

// Pure rules for the Cybex OS Assistant (docs/assistant.md): where the
// character stands, which side of it the box opens on, which agent answers,
// and how a turn snapshot from the service reads on screen. Shared by QML and
// Node tests, so no Qt APIs.

// Space kept between the character, its box and the edges of the output.
var EDGE = 12;
var GAP = 10;
// The box opens below unless it would get less than this and above has more.
var MIN_BELOW = 300;
// Super+I held this long is push-to-talk; a shorter press is a tap.
var HOLD_MS = 280;

var AGENT_IDS = ["claude", "codex"];
var AGENT_LABELS = { claude: "Claude Code", codex: "Codex" };
// Brand marks bundled with the shell (BrandIcons.qml).
var AGENT_ICONS = { claude: "claude", codex: "openai" };

// The approval card's glyph for each kind of request.
var APPROVAL_GLYPHS = { command: "terminal", edit: "edit", apply: "deployed_code_update", other: "security" };

var ACTIVE_STATUSES = ["running", "waiting"];
var FINISHED_STATUSES = ["completed", "stopped", "failed"];
// The service's step while the agent thinks or writes; any other step is a
// tool at work (cybexos_assistant/turn.py).
var THINKING_STEP = "Thinking";

function clamp(value, low, high) {
    return Math.max(low, Math.min(high, value));
}

// Where the character stands on an output of width × height. A saved place
// of -1 is the default: the top-right corner, below the bar's reserve. A saved
// place from a larger output is pulled back inside this one.
function placement(saved, output, size, topReserve) {
    var width = Math.max(size, output.width || 0);
    var height = Math.max(size, output.height || 0);
    var reserve = Math.max(0, topReserve || 0);
    var x = typeof saved.x === "number" && saved.x >= 0 ? saved.x : width - size - EDGE * 2;
    var y = typeof saved.y === "number" && saved.y >= 0 ? saved.y : reserve + EDGE * 2;
    return {
        x: Math.round(clamp(x, 0, width - size)),
        y: Math.round(clamp(y, 0, height - size))
    };
}

// The box under (or over) the character. It flips above only when below is
// cramped and above is roomier; `room` is the height it may grow to, which
// the reply card scrolls within.
function dockPlacement(bubble, size, output, dockWidth, topReserve) {
    var width = output.width || 0;
    var height = output.height || 0;
    var reserve = Math.max(0, topReserve || 0);
    var w = Math.min(dockWidth, Math.max(0, width - EDGE * 2));
    var below = height - (bubble.y + size + GAP) - EDGE;
    var aboveRoom = bubble.y - GAP - Math.max(EDGE, reserve);
    var above = below < MIN_BELOW && aboveRoom > below;
    var x = clamp(bubble.x + size / 2 - w / 2, EDGE, Math.max(EDGE, width - w - EDGE));
    return {
        x: Math.round(x),
        width: Math.round(w),
        above: above,
        room: Math.max(0, Math.round(above ? aboveRoom : below)),
        // The edge the box grows from: its top when below, its bottom when above.
        anchorY: Math.round(above ? bubble.y - GAP : bubble.y + size + GAP)
    };
}

// The output under a point in global (compositor) coordinates, for a drag
// that ended on another display. Returns -1 when the point is on none.
function outputAt(outputs, x, y) {
    for (var i = 0; i < outputs.length; i++) {
        var o = outputs[i];
        if (x >= o.x && x < o.x + o.width && y >= o.y && y < o.y + o.height)
            return i;
    }
    return -1;
}

// ---- the pointer on the character ------------------------------------------------------
// A press turns into a drag once it has moved the platform's drag distance
// (Application.styleHints.startDragDistance, 10 by default), never less than this.
var DRAG_THRESHOLD = 6;
// A press this short that comes up this close to where it went down (twice
// the drag distance) is a click, even if a shaky hand crossed the distance.
var CLICK_MS = 250;

function dragThreshold(platformDistance) {
    return Math.max(DRAG_THRESHOLD, Number(platformDistance) || 0);
}

function dragged(dx, dy, threshold) {
    var limit = typeof threshold === "number" ? threshold : DRAG_THRESHOLD;
    return Math.abs(dx) > limit || Math.abs(dy) > limit;
}

function pressIsClick(dx, dy, ms, threshold) {
    var limit = typeof threshold === "number" ? threshold : DRAG_THRESHOLD;
    return ms <= CLICK_MS && Math.sqrt(dx * dx + dy * dy) <= limit * 2;
}

// Where he takes the pointer, in output coordinates. His box, grown by
// HIT_PAD for the hat and star that reach past it in some poses; tucked,
// the box of his tilted drawing. Kept on the output, and tucked at least
// TUCK_MIN_TARGET wide, so the strip that shows is easy to hit. The input
// mask and the press test both use this one rectangle.
var HIT_PAD = 6;
// Degrees he leans out from behind the edge he is tucked behind.
var TUCK_TILT = 12;
var TUCK_MIN_TARGET = 40;

function hitArea(bubble, size, tuck, outputWidth, pad, minimum) {
    var grow = typeof pad === "number" ? pad : HIT_PAD;
    var least = typeof minimum === "number" ? minimum : TUCK_MIN_TARGET;
    var span = size;
    if (tuck === "left" || tuck === "right") {
        var angle = TUCK_TILT * Math.PI / 180;
        span = size * (Math.abs(Math.cos(angle)) + Math.abs(Math.sin(angle)));
    }
    var x = bubble.x - (span - size) / 2 - grow;
    var y = bubble.y - (span - size) / 2 - grow;
    var left = Math.max(0, x);
    var right = Math.min(Math.max(0, outputWidth || 0), x + span + grow * 2);
    if (tuck === "left" && right - left < least)
        right = left + least;
    else if (tuck === "right" && right - left < least)
        left = right - least;
    return {
        x: Math.round(left),
        y: Math.round(y),
        width: Math.max(0, Math.round(right - left)),
        height: Math.round(span + grow * 2)
    };
}

// The same rectangle where he rests on an output, tucked or not: `place`
// is Assistant.restingPlace's. Not where a drag holds him, so what keeps
// clear of him (NotifPolicy.assistantClearance) moves once he lands.
function restingHitArea(place, size, tuck, outputWidth, pad, minimum) {
    var x = tuck === "left" || tuck === "right" ? tuckedX(tuck, size, outputWidth) : place.x;
    return hitArea({ x: x, y: place.y }, size, tuck, outputWidth, pad, minimum);
}

function within(point, area, margin) {
    var m = margin || 0;
    return !!point && !!area && point.x >= area.x - m && point.x < area.x + area.width + m
        && point.y >= area.y - m && point.y < area.y + area.height + m;
}

// ---- stepping aside (Settings: assistantFade) --------------------------------------------
// He fades and lets clicks through only for a pointer that passed across
// him: in and out quickly, across a good part of him, without slowing. It
// is decided as the pointer leaves, so a pointer that comes to rest on him
// (to click him) never fades him. The speed is the pass's whole path over
// its whole time, never one motion over the milliseconds since the last
// (events delivered together look infinitely fast that way), and a pass
// seen in a burst of a few milliseconds is no pass at all. Where the
// platform gives the events' own velocity, the last one must not have
// slowed down.
var PASS_MIN_MS = 12;
var PASS_MAX_MS = 450;
// A pause this long between motions over him is slowing down.
var PASS_GAP_MS = 80;
// How far across him, as a share of his size, first to last sample.
var PASS_SHARE = 0.4;
// Pixels per millisecond.
var PASS_MIN_SPEED = 0.6;

// samples: [{ x, y, t, v }] while the pointer was on him, in order; v is the
// speed in px/ms from the event's velocity, 0 when the platform gave none.
function passedThrough(samples, leftAt, size) {
    if (!samples || samples.length < 2)
        return false;
    var first = samples[0];
    var last = samples[samples.length - 1];
    var duration = leftAt - first.t;
    if (!(duration >= PASS_MIN_MS && duration <= PASS_MAX_MS) || leftAt - last.t > PASS_GAP_MS)
        return false;
    var path = 0;
    for (var i = 1; i < samples.length; i++) {
        var a = samples[i - 1];
        var b = samples[i];
        if (b.t - a.t > PASS_GAP_MS)
            return false;
        path += Math.sqrt(Math.pow(b.x - a.x, 2) + Math.pow(b.y - a.y, 2));
    }
    var across = Math.sqrt(Math.pow(last.x - first.x, 2) + Math.pow(last.y - first.y, 2));
    if (across < size * PASS_SHARE)
        return false;
    if (path / Math.max(PASS_MIN_MS, last.t - first.t) < PASS_MIN_SPEED)
        return false;
    return !(last.v > 0) || last.v >= PASS_MIN_SPEED / 2;
}

// A pass fades him only once the pointer has gone on out of his
// surroundings (FADE_NEAR). His default place is by the screen's edge and
// the bar, where a quick approach easily overshoots his far side by a few
// pixels and comes straight back to click him: that pointer never got far,
// so he stays and takes the click. A pass on its way somewhere else is
// that far within a reading or two, and a return trip to click what is
// under him comes much later. Waited on for PASS_CONFIRM_MS at most; a
// pointer back on him, or one that cannot be read, is no pass.
var PASS_CONFIRM_MS = 600;

function passConfirm(point, area, since, now) {
    if (!point || within(point, area, 0))
        return "cancel";
    if (!within(point, area, FADE_NEAR))
        return "fade";
    return now - since >= PASS_CONFIRM_MS ? "cancel" : "wait";
}

// Faded, he reads the pointer from the compositor (hyprctl cursorpos) and
// returns when it rests on him, when it has stayed out of his surroundings
// for a while (so a return trip can still click what is under him), or after
// FADE_MAX_MS with the pointer off him. No reading at all brings him back.
var FADE_NEAR = 48;
var FADE_REST_MS = 250;
var FADE_JITTER = 4;
var FADE_HOLD_MS = 2500;
var FADE_MAX_MS = 20000;
// How often the pointer is read: near him often, so he returns promptly.
var FADE_POLL_NEAR_MS = 90;
var FADE_POLL_FAR_MS = 250;
// Near him only for this long: a pointer working in the window under him
// is read at the slower rate after that, not ten times a second.
var FADE_POLL_FAST_FOR_MS = 1500;
// Without a reading for this long he returns.
var FADE_READ_TIMEOUT_MS = 2000;
// How much of him still shows while faded: enough to find him again on a
// dark or busy wallpaper (0.22 all but lost him there), little enough that
// he reads as stepped aside (compared at 0.22, 0.30 and 0.40, 2026-11-29).
var FADED_OPACITY = 0.35;

function fadeStart(now, point) {
    return { fadedAt: now, nearAt: now, nearSince: now, stillSince: now, anchor: point || null,
        near: true, over: false, still: false };
}

// How long until the next reading: often while the pointer has only just
// come near him or onto him, and while it stands still on him (it may be
// coming to rest there), so he returns promptly; less often otherwise.
function fadePollMs(state, now) {
    if (!state)
        return FADE_POLL_FAR_MS;
    if (state.still)
        return FADE_POLL_NEAR_MS;
    return state.near && now - state.nearSince < FADE_POLL_FAST_FOR_MS ? FADE_POLL_NEAR_MS : FADE_POLL_FAR_MS;
}

// A run of the pointer reader (hyprctl) has ended: whether it read nothing,
// which brings him back. Only for the run that is still the latest: its end
// can be reported after the next run has started, and that one has not
// read anything yet.
function fadeReadMissed(endedRun, currentRun, read) {
    return endedRun === currentRun && !read;
}

// One reading while faded: `point` in output coordinates (null when it could
// not be read), `area` his hitArea. Returns the next state and whether he
// comes back, with why.
function fadeStep(state, point, area, now) {
    if (!point)
        return { state: state, unfade: true, reason: "unread" };
    var near = within(point, area, FADE_NEAR);
    var over = within(point, area, 0);
    // Arriving near him, or onto him, starts the fast readings again.
    var next = {
        fadedAt: state.fadedAt, nearAt: near ? now : state.nearAt,
        nearSince: (near && !state.near) || (over && !state.over) ? now : state.nearSince,
        stillSince: state.stillSince, anchor: state.anchor, near: near, over: over, still: false
    };
    var moved = !next.anchor || Math.max(Math.abs(point.x - next.anchor.x), Math.abs(point.y - next.anchor.y)) > FADE_JITTER;
    if (moved || !over) {
        next.anchor = { x: point.x, y: point.y };
        next.stillSince = now;
    } else {
        // On him and where the last reading saw it.
        next.still = true;
    }
    if (over && now - next.stillSince >= FADE_REST_MS)
        return { state: next, unfade: true, reason: "rest" };
    if (!near && now - next.nearAt >= FADE_HOLD_MS)
        return { state: next, unfade: true, reason: "away" };
    if (!over && now - next.fadedAt >= FADE_MAX_MS)
        return { state: next, unfade: true, reason: "timeout" };
    return { state: next, unfade: false, reason: "" };
}

// Back under a still pointer, Hyprland is asked to move it a pixel and back
// so it looks at his surface again (AssistantWindow's refocus). Only while
// the pointer is still where the reading that brought him back saw it
// (`stored`, FADE_JITTER) and on him: a person who has moved on is never
// pulled back. The pixel is towards his middle, so it stays on him and on
// his output, also at the output's last column and beside another display.
// Output coordinates; returns the point to move to, or null.
function refocusStep(live, stored, area) {
    if (!live || !stored || !within(live, area, 0))
        return null;
    if (Math.max(Math.abs(live.x - stored.x), Math.abs(live.y - stored.y)) > FADE_JITTER)
        return null;
    var cx = area.x + area.width / 2;
    var cy = area.y + area.height / 2;
    var dx = cx > live.x + 0.5 ? 1 : cx < live.x - 0.5 ? -1 : 0;
    var dy = dx !== 0 ? 0 : cy > live.y + 0.5 ? 1 : cy < live.y - 0.5 ? -1 : 0;
    if (dx === 0 && dy === 0)
        dx = live.x + 1 < area.x + area.width ? 1 : -1;
    return { x: live.x + dx, y: live.y + dy };
}
// The nudge as Hyprland runs it (hyprctl eval): Hyprland itself checks that
// the pointer is still where the reading saw it (`at`, layout coordinates),
// then moves it to `step` and back, all in one go. A check made only
// before hyprctl starts leaves a moment in which a person can move on and
// still be pulled back. Within REFOCUS_SLACK of `at`, for a reading printed
// in whole pixels.
var REFOCUS_SLACK = 1.5;

function refocusLua(step, at) {
    var move = function (p) {
        return "hl.dispatch(hl.dsp.cursor.move({ x = " + p.x + ", y = " + p.y + " }))";
    };
    return "local p = hl.get_cursor_pos() "
        + "if p and math.abs(p.x - " + at.x + ") <= " + REFOCUS_SLACK
        + " and math.abs(p.y - " + at.y + ") <= " + REFOCUS_SLACK + " then "
        + move(step) + " " + move(at) + " end";
}

// The first try once his input region is back (a frame or two after he
// returns), and once more a little later should no hover have followed.
var REFOCUS_FIRST_MS = 32;
var REFOCUS_RETRY_MS = 150;
var REFOCUS_TRIES = 2;
// Back under a resting pointer, he keeps his faded look until this surface
// has the pointer (the hover the nudge brings), so he never looks back while
// a press would still reach the window underneath; for this long at most,
// past both tries and their hyprctl runs.
var RETURN_SETTLE_MS = 400;

// His menu (a right click on him): beside where he takes the pointer, level
// with his top, on the side with room (the right first), never over his
// face; tucked, beside the strip that still shows. Kept on the output and
// below the bar's band. `menu` is { width, height }.
function menuPlacement(area, menu, output, tuck, strip, gap, topReserve) {
    var width = output.width || 0;
    var height = output.height || 0;
    var x;
    if (tuck === "left")
        x = strip + gap;
    else if (tuck === "right")
        x = width - strip - gap - menu.width;
    else if (area.x + area.width + gap + menu.width <= width - EDGE)
        x = area.x + area.width + gap;
    else
        x = area.x - gap - menu.width;
    var top = Math.max(EDGE, topReserve || 0);
    return {
        x: Math.round(clamp(x, EDGE, Math.max(EDGE, width - menu.width - EDGE))),
        y: Math.round(clamp(area.y, top, Math.max(top, height - menu.height - EDGE)))
    };
}

// A click on him right after one that opened something (a habitual double
// click) leaves it open instead of closing it again.
function clickIgnored(openedAt, now, interval) {
    return openedAt > 0 && now - openedAt >= 0 && now - openedAt < (interval || 400);
}

// "auto" follows the `cybex agent` default when it is one of ours and
// installed, then Claude Code, then Codex. An explicit choice that is not
// installed is still returned: the service reports it as missing, which
// tells the person what to install.
function resolveAgent(setting, agents, preferred) {
    var installed = function(id) {
        return !!(agents && agents[id] && agents[id].available);
    };
    if (setting === "claude" || setting === "codex")
        return setting;
    var ready = function(id) {
        return installed(id) && agents[id].auth === "ready";
    };
    if (AGENT_IDS.indexOf(preferred) !== -1 && ready(preferred))
        return preferred;
    for (var j = 0; j < AGENT_IDS.length; j++) {
        if (ready(AGENT_IDS[j]))
            return AGENT_IDS[j];
    }
    if (AGENT_IDS.indexOf(preferred) !== -1 && installed(preferred))
        return preferred;
    for (var i = 0; i < AGENT_IDS.length; i++) {
        if (installed(AGENT_IDS[i]))
            return AGENT_IDS[i];
    }
    return "claude";
}

function anyAgent(agents) {
    return AGENT_IDS.some(function(id) {
        return !!(agents && agents[id] && agents[id].available);
    });
}

// The model sent with a turn; "default" leaves it to the agent's own config.
function modelFor(agent, claudeModel, codexModel) {
    var value = agent === "codex" ? codexModel : claudeModel;
    return value && value !== "default" ? value : "";
}

function active(turn) {
    return !!turn && ACTIVE_STATUSES.indexOf(turn.status) !== -1;
}

function finished(turn) {
    return !!turn && FINISHED_STATUSES.indexOf(turn.status) !== -1;
}

// What Whiz does for each kind of step the service reports (`stepKind`,
// docs/assistant.md): a command and a desktop change are both spells.
var STEP_POSES = {
    think: "thinking", read: "reading", search: "searching", write: "writing", run: "casting",
    change: "casting", install: "brewing", delegate: "delegating", tool: "working"
};
// A question that ran this long ends with a thumbs-up rather than a nod.
var PROUD_AFTER_MS = 60000;
// Nobody used the assistant for this long: he gets drowsy.
var DROWSY_AFTER_MS = 600000;

// The pose for a running turn's step. A service from before `stepKind`
// sends none: then a tool's step is work and its own step is thinking.
function workPose(stepKind, step) {
    if (stepKind && STEP_POSES[stepKind])
        return STEP_POSES[stepKind];
    return step && step !== THINKING_STEP ? "working" : "thinking";
}

// How a completed turn is celebrated: a shrug when the ownership rules
// refused something it asked for, a thumbs-up after a minute or more, a nod
// otherwise.
function celebrationPose(refused, took) {
    if (refused)
        return "shrug";
    return (took || 0) >= PROUD_AFTER_MS ? "proud" : "finished";
}

// Whether an open reply offers something to act on: a widget to add to the
// bar, or a staged change the updater has built and checked, waiting for
// review (Assistant/AssistantReply.qml). A widget is on offer until it is on
// the bar: `onBar` is what the shell itself knows to be there, whoever put
// it there and whenever, and `added` what this reply's button was clicked
// for a moment ago, before the shell has seen it.
function replyOffers(turn, deployment, added, onBar) {
    if (!turn || turn.status !== "completed")
        return false;
    var done = (added || []).concat(onBar || []);
    var widget = (turn.plugins || []).some(function(plugin) {
        return done.indexOf(plugin.id) === -1;
    });
    var review = !!turn.staged && !!deployment && deployment.transaction === turn.staged
        && deployment.state === "ready";
    return widget || review;
}

// Whiz's pose (Assistant/Wiz.qml), the most urgent state first: being
// dragged, no service, a file held over him, the microphone, a question
// waiting, a turn at work (by the kind of its step), a routine's finding, a
// finished turn's celebration or another happy moment, a long quiet while, a
// failed reply, an open box, which he listens to, and a reply that offers
// something to act on, which he points at.
function characterPose(state) {
    if (state.dragging)
        return "carried";
    if (!state.connected)
        return "asleep";
    if (state.fileOver)
        return "curious";
    if (state.listening)
        return "listening";
    if (state.waiting)
        return "needs-input";
    if (state.busy)
        return workPose(state.stepKind, state.step);
    if (state.transcribing)
        return "thinking";
    // A routine found something: the amber star until it is opened.
    if (state.attention)
        return "needs-input";
    if (state.celebrating)
        return celebrationPose(state.refused, state.took);
    if (state.speaking)
        return "happy";
    if (state.drowsy)
        return "drowsy";
    if (state.failed)
        return "sorry";
    if (state.composing)
        return "listening";
    if (state.offers)
        return "pointing";
    return "idle";
}

// "8 s", "1 min 05 s", "12 min": the worker pill's elapsed time.
function elapsedLabel(ms) {
    var seconds = Math.max(0, Math.floor((ms || 0) / 1000));
    if (seconds < 60)
        return seconds + " s";
    var minutes = Math.floor(seconds / 60);
    if (minutes >= 10)
        return minutes + " min";
    var rest = seconds % 60;
    return minutes + " min " + (rest < 10 ? "0" : "") + rest + " s";
}

// A ~/-relative path reads better in a narrow card than the full home path.
function displayPath(path, home) {
    var value = String(path || "");
    if (home && (value === home || value.indexOf(home + "/") === 0))
        return "~" + value.slice(home.length);
    return value;
}

// Closure changes from `nix store diff-closures` as rows for the review card:
// "obsidian: ∅ → 1.9.12, +148.2 MiB" becomes {name, change, kind}.
function closureChanges(text, limit) {
    var rows = [];
    String(text || "").replace(/\x1b\[[0-?]*[ -/]*[@-~]/g, "").split("\n").forEach(function(line) {
        var match = /^\s*([^:]+):\s*(.+?)\s*$/.exec(line);
        if (!match)
            return;
        var change = match[2];
        var kind = /∅ →/.test(change) ? "added" : /→ ∅/.test(change) ? "removed" : "changed";
        rows.push({ name: match[1].trim(), change: change, kind: kind });
    });
    var max = limit || 8;
    return { rows: rows.slice(0, max), more: Math.max(0, rows.length - max) };
}

// Turns a service failure into the one action that would fix it.
function errorAction(kind, agent) {
    switch (kind) {
    case "auth": return { label: "Sign in", auth: true };
    case "missing": return { label: "Settings", page: "assistant" };
    case "service": return { label: "Start the assistant", unit: "cybexos-assistant.service" };
    default: return null;
    }
}

// A finished turn's reply as it is copied: the text, without the trailing
// whitespace Markdown leaves behind.
function copyText(turn) {
    return String(turn && turn.text || "").replace(/\s+$/, "");
}

// A whole conversation as it is copied: each question, then its answer.
function conversationText(conversation) {
    return ((conversation && conversation.turns) || []).map(function(turn) {
        var answer = turn.status === "failed" ? (turn.error || "") : (turn.text || "");
        return "> " + String(turn.prompt || "").split("\n").join("\n> ") + "\n\n" + answer.replace(/\s+$/, "");
    }).join("\n\n");
}

// ---- conversation history ---------------------------------------------------
// The new box lists this many recent conversations under its suggestions.
var RECENT_LIMIT = 3;
var DAY_MS = 24 * 3600 * 1000;

function startOfDay(ms, offsetDays) {
    var d = new Date(ms);
    return new Date(d.getFullYear(), d.getMonth(), d.getDate() + (offsetDays || 0)).getTime();
}

// The heading a conversation is listed under: "today", "yesterday", "week"
// (the five days before) or "older".
function historyGroup(at, now) {
    if (at >= startOfDay(now, 0))
        return "today";
    if (at >= startOfDay(now, -1))
        return "yesterday";
    if (at >= startOfDay(now, -6))
        return "week";
    return "older";
}

// How a row reads its time: "now", "minutes" (value), "time" (today),
// "yesterday", "weekday" (the last week) or "date". The view formats the
// time, weekday and date in the shell's language.
function historyTime(at, now) {
    var minutes = Math.floor(Math.max(0, now - at) / 60000);
    if (minutes < 1)
        return { kind: "now", value: 0 };
    if (minutes < 60)
        return { kind: "minutes", value: minutes };
    var group = historyGroup(at, now);
    if (group === "today")
        return { kind: "time", value: at };
    if (group === "yesterday")
        return { kind: "yesterday", value: at };
    if (group === "week")
        return { kind: "weekday", value: at };
    return { kind: "date", value: at };
}

// Rows under their day headings, newest first, headings in order.
function groupConversations(rows, now) {
    var order = ["today", "yesterday", "week", "older"];
    var groups = {};
    (rows || []).forEach(function(row) {
        var key = historyGroup(row.updatedAt || 0, now);
        (groups[key] = groups[key] || []).push(row);
    });
    return order.filter(function(key) { return !!groups[key]; }).map(function(key) {
        return { group: key, rows: groups[key] };
    });
}

// A row's status, live while its question runs in the service.
function liveStatus(row, turn) {
    if (row && turn && turn.conversation === row.id && active(turn))
        return turn.status;
    return row ? row.status : "";
}

// Clicking the character, a tap of Super+I or the launcher opens a new
// conversation, unless the last one still needs the person: a question
// running or waiting for an answer, or an answer they have not seen.
function opensLastConversation(state) {
    return !!(state.busy || (state.unread && state.hasReply));
}

// ---- his workspace ---------------------------------------------------------------
// He stays on the Hyprland workspace he was called to (Settings:
// assistantWorkspace), or is on every one (assistantAllWorkspaces). An id
// of 0 (or Hyprland's -1) is unknown: he is not placed yet, or no Hyprland
// says which workspace a display shows (a test's Sway). He is then on
// whichever workspace his display shows.
function knownWorkspace(id) {
    return typeof id === "number" && isFinite(id) && id !== 0 && id !== -1;
}

function onWorkspace(all, placed, active) {
    return !!all || !knownWorkspace(placed) || !knownWorkspace(active) || placed === active;
}

// A Hyprland client that covers its display, from its IPC object: fullscreen
// 2 or 3. 1 is maximized, which keeps the bar and its tiled place.
function coversDisplay(ipc) {
    return !!ipc && (ipc.fullscreen === true || Number(ipc.fullscreen) >= 2);
}

// Whether a window covers that workspace, among Hyprland's toplevels
// ({ workspace: { id }, lastIpcObject }).
function fullscreenOn(toplevels, id) {
    if (!knownWorkspace(id))
        return false;
    return Array.prototype.some.call(toplevels || [], function(top) {
        return !!top && !!top.workspace && top.workspace.id === id && coversDisplay(top.lastIpcObject);
    });
}

// The workspaces his menu offers to move him to: his display's, as the bar's
// strip shows them (WorkspaceHelpers.barEntries), his own marked.
function workspaceChoices(entries, placed) {
    return Array.prototype.filter.call(entries || [], function(entry) {
        return !!entry && knownWorkspace(entry.id);
    }).map(function(entry) {
        return { id: entry.id, label: String(entry.label || entry.localNumber || entry.id), here: entry.id === placed };
    });
}

// ---- replies ------------------------------------------------------------------
// A reply as blocks Whiz draws one by one (AssistantMarkdown.qml), so each has
// its own spacing and look rather than Qt's Markdown defaults (paragraphs
// without space between them, deep list indents):
//   {kind: "text", text}             a paragraph; single newlines break the line
//   {kind: "heading", level, text}
//   {kind: "label", text}            a short line ending in ":" that introduces a list
//   {kind: "group", items: [{title, text}]}   a bullet list whose items all start
//                                    with a bold lead-in ("**Title:** rest")
//   {kind: "list", ordered, items: [{marker, text}]}
//   {kind: "quote", text}, {kind: "table", text}, {kind: "rule"}
//   {kind: "code", lang, text}       a fenced block, with its own Copy button
// Text stays Markdown; inlineHtml() draws a block's inline formatting. An
// unclosed fence (a reply still streaming) runs to the end.
var LABEL_MAX = 60;
var GROUP_TITLE_MAX = 80;

function lineIndent(line) {
    var width = 0;
    for (var i = 0; i < line.length; i++) {
        if (line.charAt(i) === " ")
            width += 1;
        else if (line.charAt(i) === "\t")
            width += 4 - width % 4;
        else
            break;
    }
    return width;
}

function thematicBreak(line) {
    return /^\s{0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*$/.test(line);
}

// A list item's line; a lone "-" or "1." is an item still being written.
function listItemOf(line) {
    var match = /^(\s*)([-*+]|\d{1,9}[.)])(?:[ \t]+(.*)|[ \t]*)$/.exec(line);
    if (!match || thematicBreak(line))
        return null;
    return {
        indent: lineIndent(match[1]),
        ordered: /\d/.test(match[2]),
        marker: match[2],
        text: match[3] || ""
    };
}

// "**The details:**" or "The details:" alone on its line, before a list.
function labelText(text) {
    var line = String(text || "").trim();
    if (line === "" || line.indexOf("\n") !== -1)
        return "";
    var wrapped = /^(\*\*|__)([\s\S]+)\1$/.exec(line);
    if (wrapped)
        line = wrapped[2].trim();
    if (line.charAt(line.length - 1) !== ":")
        return "";
    line = line.slice(0, -1).trim();
    var inner = /^(\*\*|__)([\s\S]+)\1$/.exec(line);
    if (inner)
        line = inner[2].trim();
    return line !== "" && line.length <= LABEL_MAX ? line : "";
}

// "**Title:** rest", "**Title.** rest", "**Title** — rest", "**Title**: rest"
// or a bold title alone. A bold word that only starts a sentence ("**Don't**
// unplug it") is no title. While a reply streams, the last item may still be
// typing its lead-in.
function leadIn(text, last) {
    var source = String(text || "");
    var match = /^(\*\*|__)([\s\S]+?)\1([\s\S]*)$/.exec(source);
    if (match) {
        var inside = match[2].trim();
        var separated = /[:.]$/.test(inside) || /^\s*(?::|—|–|-(?=\s))/.test(match[3]) || match[3].trim() === "";
        var title = inside.replace(/\s*[:.]$/, "").trim();
        if (!separated || title === "" || title.length > GROUP_TITLE_MAX || title.indexOf("\n") !== -1)
            return null;
        return { title: title, text: match[3].replace(/^\s*(?::|—|–|-(?=\s))?\s*/, "") };
    }
    var partial = /^(\*\*|__)([^*_\n]*)$/.exec(source);
    if (last && partial && partial[2].length <= GROUP_TITLE_MAX)
        return { title: partial[2].trim(), text: "" };
    return null;
}

function listBlock(list) {
    var items = list.items.map(function(item) {
        return { marker: item.marker, text: item.lines.join("\n").replace(/\s+$/, "") };
    });
    if (!list.ordered) {
        var rows = [];
        for (var i = 0; i < items.length; i++) {
            var row = leadIn(items[i].text, i === items.length - 1);
            if (!row)
                break;
            rows.push(row);
        }
        if (rows.length === items.length && rows.length > 0)
            return { kind: "group", items: rows };
    }
    return {
        kind: "list",
        ordered: list.ordered,
        items: items.map(function(item) {
            return { marker: list.ordered ? item.marker.replace(")", ".") : "", text: item.text };
        })
    };
}

function proseBlocks(lines, blocks) {
    var paragraph = [];
    var list = null;
    var quote = null;
    var table = null;

    function flushParagraph() {
        var joined = paragraph.join("\n").replace(/^\s+|\s+$/g, "");
        if (joined !== "")
            blocks.push({ kind: "text", text: joined });
        paragraph = [];
    }
    function flushList() {
        if (list)
            blocks.push(listBlock(list));
        list = null;
    }
    function flushQuote() {
        if (quote)
            blocks.push({ kind: "quote", text: quote.join("\n").replace(/^\s+|\s+$/g, "") });
        quote = null;
    }
    function flushTable() {
        if (table)
            blocks.push({ kind: "table", text: table.join("\n") });
        table = null;
    }
    function flushAll() {
        flushParagraph();
        flushList();
        flushQuote();
        flushTable();
    }

    for (var i = 0; i < lines.length; i++) {
        var line = lines[i].replace(/\r$/, "");
        if (line.trim() === "") {
            flushParagraph();
            flushQuote();
            flushTable();
            if (list)
                list.blank = true;
            continue;
        }
        var item = listItemOf(line);
        var indent = lineIndent(line);
        var heading = /^\s{0,3}(#{1,6})[ \t]+(.*?)(?:[ \t]+#+)?[ \t]*$/.exec(line);
        var interrupts = !!heading || thematicBreak(line) || /^\s{0,3}>/.test(line) || /^\s*\|/.test(line);

        if (list) {
            var last = list.items[list.items.length - 1];
            if (item && item.indent <= list.indent + 1 && item.ordered === list.ordered) {
                list.items.push({ marker: item.marker, lines: [item.text] });
                list.blank = false;
                continue;
            }
            if (!interrupts && (indent >= list.indent + 2 || (!list.blank && !item))) {
                // A nested item reads as a line of its own inside its parent.
                var nested = indent >= list.indent + 2 ? listItemOf(line) : null;
                last.lines.push(nested ? (nested.ordered ? nested.marker.replace(")", ".") + " " : "◦ ") + nested.text
                    : line.trim());
                list.blank = false;
                continue;
            }
            flushList();
        }

        if (heading) {
            flushAll();
            blocks.push({ kind: "heading", level: heading[1].length, text: heading[2] });
            continue;
        }
        // A setext underline; one "-" is more likely a list item being written.
        if (paragraph.length > 0 && /^\s{0,3}(={2,}|-{2,})[ \t]*$/.test(line)) {
            var title = paragraph.join("\n").trim();
            paragraph = [];
            blocks.push({ kind: "heading", level: line.trim().charAt(0) === "=" ? 1 : 2, text: title });
            continue;
        }
        if (thematicBreak(line)) {
            flushAll();
            blocks.push({ kind: "rule" });
            continue;
        }
        var quoted = /^\s{0,3}>[ \t]?(.*)$/.exec(line);
        if (quoted) {
            flushParagraph();
            flushTable();
            quote = quote || [];
            quote.push(quoted[1]);
            continue;
        }
        flushQuote();
        if (/^\s*\|/.test(line)) {
            flushParagraph();
            table = table || [];
            table.push(line);
            continue;
        }
        flushTable();
        if (item) {
            flushParagraph();
            // A short line ending in ":" right before the list names it.
            var previous = blocks[blocks.length - 1];
            var label = previous && previous.kind === "text" ? labelText(previous.text) : "";
            if (label !== "")
                blocks[blocks.length - 1] = { kind: "label", text: label };
            list = { ordered: item.ordered, indent: item.indent, blank: false,
                items: [{ marker: item.marker, lines: [item.text] }] };
            continue;
        }
        paragraph.push(line);
    }
    flushAll();
}

function markdownBlocks(text) {
    var lines = String(text || "").split("\n");
    var blocks = [];
    var prose = [];
    var code = null;
    for (var i = 0; i < lines.length; i++) {
        var line = lines[i];
        var fence = /^\s{0,3}(`{3,}|~{3,})\s*([^`\s]*)/.exec(line);
        if (code === null && fence) {
            proseBlocks(prose, blocks);
            prose = [];
            code = { marker: fence[1], lang: fence[2] || "", lines: [] };
        } else if (code !== null && new RegExp("^\\s{0,3}" + code.marker.charAt(0) + "{" + code.marker.length + ",}\\s*$").test(line)) {
            blocks.push({ kind: "code", lang: code.lang, text: code.lines.join("\n") });
            code = null;
        } else if (code !== null) {
            code.lines.push(line);
        } else {
            prose.push(line);
        }
    }
    if (code !== null)
        blocks.push({ kind: "code", lang: code.lang, text: code.lines.join("\n") });
    proseBlocks(prose, blocks);
    return blocks;
}

// A block's inline Markdown as the small HTML subset Qt's rich text draws:
// bold, italics, strikethrough, `code` on a faint chip, links (web, mail and
// bare URLs), and a line break for each newline. Everything else, raw HTML
// included, shows as written. `style`: {link, code, mono} — the link colour,
// the code chip's fill and the monospace family.
function escapeHtml(text) {
    return String(text).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
}

function inlineHtml(text, style) {
    var options = style || {};
    var tokens = [];
    function token(html) {
        tokens.push(html);
        return "" + (tokens.length - 1) + "";
    }
    function link(href, labelHtml) {
        var inner = options.link ? "<font color=\"" + escapeHtml(options.link) + "\">" + labelHtml + "</font>" : labelHtml;
        return token("<a href=\"" + escapeHtml(href) + "\">" + inner + "</a>");
    }
    var source = String(text || "").replace(/[]/g, "");

    // Code spans first: nothing inside them is Markdown.
    var out = "";
    var i = 0;
    while (i < source.length) {
        if (source.charAt(i) !== "`") {
            out += source.charAt(i);
            i += 1;
            continue;
        }
        var run = 1;
        while (source.charAt(i + run) === "`")
            run += 1;
        var ticks = source.substr(i, run);
        var close = -1;
        var search = i + run;
        while (search < source.length) {
            var at = source.indexOf(ticks, search);
            if (at === -1)
                break;
            if (source.charAt(at + run) !== "`" && source.charAt(at - 1) !== "`") {
                close = at;
                break;
            }
            search = at + run;
            while (source.charAt(search) === "`")
                search += 1;
        }
        if (close === -1) {
            out += ticks;
            i += run;
            continue;
        }
        var code = source.slice(i + run, close).replace(/\n/g, " ");
        if (/^ [\s\S]*[^ ][\s\S]* $/.test(code))
            code = code.slice(1, -1);
        var css = "white-space:pre-wrap;";
        if (options.mono)
            css += "font-family:'" + String(options.mono).replace(/['"<>]/g, "") + "';";
        if (options.code)
            css += "background-color:" + escapeHtml(options.code) + ";";
        out += token("<span style=\"" + css + "\"> " + escapeHtml(code) + " </span>");
        i = close + run;
    }
    source = out;

    source = source.replace(/\\([!-\/:-@\[-`{-~])/g, function(match, character) {
        return token(escapeHtml(character));
    });
    source = source.replace(/<((?:https?:\/\/|mailto:)[^\s<>]+)>/gi, function(match, href) {
        return link(href, escapeHtml(href));
    });
    source = source.replace(/!?\[([^\]\n]*)\]\(\s*<?([^)\s>]+)>?(?:\s+(?:"[^"\n]*"|'[^'\n]*'))?\s*\)/g,
        function(match, label, href) {
            if (match.charAt(0) === "!")
                return label;
            return link(href, inlineHtml(label, { mono: options.mono, code: options.code }));
        });
    source = source.replace(/(^|[\s(])((?:https?:\/\/)[^\s<>]+?)(?=[.,;:!?)\]]*(?:\s|$))/gi, function(match, before, href) {
        return before + link(href, escapeHtml(href));
    });

    source = escapeHtml(source);
    source = source.replace(/\*\*(?=\S)([\s\S]*?\S)\*\*/g, "<b>$1</b>");
    source = source.replace(/(^|[^A-Za-z0-9_])__(?=\S)([\s\S]*?\S)__(?![A-Za-z0-9_])/g, "$1<b>$2</b>");
    source = source.replace(/~~(?=\S)([\s\S]*?\S)~~/g, "<s>$1</s>");
    source = source.replace(/(^|[^*\\])\*(?=[^\s*])([\s\S]*?[^\s*\\])\*(?!\*)/g, "$1<i>$2</i>");
    source = source.replace(/(^|[^A-Za-z0-9_])_(?=[^\s_])([\s\S]*?[^\s_])_(?![A-Za-z0-9_])/g, "$1<i>$2</i>");
    source = source.replace(/(?: {2,}|\\)?\n/g, "<br>");

    var restored = source;
    for (var guard = 0; guard < 4 && //.test(restored); guard++) {
        restored = restored.replace(/(\d+)/g, function(match, index) {
            return tokens[Number(index)];
        });
    }
    return restored;
}

// The reply's first paragraph as its headline: the first sentence stands out,
// the rest of the paragraph follows quieter. Null when the paragraph has no
// short first sentence to lead with. A sentence still streaming leads whole.
var LEAD_SENTENCE_MAX = 180;
var ABBREVIATIONS = /(?:^|[\s(])(?:e\.g|i\.e|etc|vs|approx|incl|Mr|Mrs|Ms|Dr|St|No|Nr)\.$/i;

function balanced(text) {
    var source = String(text).replace(/`[^`]*`/g, "");
    var count = function(pattern) {
        var found = source.match(pattern);
        return found ? found.length : 0;
    };
    return count(/\*\*/g) % 2 === 0 && count(/__/g) % 2 === 0 && count(/`/g) % 2 === 0
        && count(/\[/g) === count(/\]/g) && count(/\(/g) === count(/\)/g);
}

function leadParts(text) {
    var source = String(text || "").replace(/^\s+|\s+$/g, "");
    if (source === "")
        return null;
    var pattern = /[.!?…]["'”’)\]*_]*(?=\s)/g;
    var match;
    while ((match = pattern.exec(source)) !== null) {
        var end = match.index + match[0].length;
        var first = source.slice(0, end);
        if (ABBREVIATIONS.test(first) || !balanced(first))
            continue;
        if (first.length > LEAD_SENTENCE_MAX)
            return null;
        return { first: first, rest: source.slice(end).replace(/^\s+/, "") };
    }
    return source.length <= LEAD_SENTENCE_MAX ? { first: source, rest: "" } : null;
}

// The headline as rich text, or "" when the paragraph has none. `style` adds
// `rest`: the colour of the quieter part.
function leadHtml(text, style) {
    var parts = leadParts(text);
    if (!parts)
        return "";
    var options = style || {};
    var html = "<span style=\"font-weight:600;\">" + inlineHtml(parts.first, options) + "</span>";
    if (parts.rest !== "") {
        var rest = inlineHtml(parts.rest, options);
        html += " " + (options.rest ? "<span style=\"color:" + escapeHtml(options.rest) + ";\">" + rest + "</span>" : rest);
    }
    return html;
}

// ---- what changed ------------------------------------------------------------------
// "barOpacity" reads "Bar opacity" when the settings index has no label for it.
function humanizeKey(key) {
    var words = String(key || "").replace(/([a-z0-9])([A-Z])/g, "$1 $2").replace(/[_-]+/g, " ").trim();
    return words === "" ? "" : words.charAt(0).toUpperCase() + words.slice(1).toLowerCase();
}

// A setting's value as a change row shows it: On/Off, 80% for a 0–1
// opacity, a short text.
function formatValue(value, present) {
    if (present === false)
        return "default";
    if (value === null || value === undefined)
        return "none";
    if (value === true)
        return "On";
    if (value === false)
        return "Off";
    if (typeof value === "number") {
        if (value > 0 && value < 1 && String(value).length <= 5)
            return Math.round(value * 100) + "%";
        return String(value);
    }
    if (typeof value === "string")
        return value === "" ? "empty" : value.length > 28 ? value.slice(0, 27) + "…" : value;
    var text = JSON.stringify(value);
    return text.length > 28 ? text.slice(0, 27) + "…" : text;
}

function settingRow(key, rows) {
    for (var i = 0; i < (rows || []).length; i++) {
        if (rows[i].key === key)
            return rows[i];
    }
    return null;
}

// A setting's value where the file had none: the default it stood at, when
// `defaults` (Settings.defaults) knows the key, so a row reads "Off → On"
// rather than "default → On".
function settingValue(key, value, present, defaults) {
    if (present === false && defaults && Object.prototype.hasOwnProperty.call(defaults, key))
        return formatValue(defaults[key], true);
    return formatValue(value, present);
}

// One change from the service's log as a row reads: what, old → new, and
// whether Undo is offered (docs/assistant.md). A setting is named as
// Settings names it, with where it lives ("Appearance · Theme") in `place`;
// `defaults` resolves a value the file did not hold yet.
function changeRow(change, rows, defaults) {
    var c = change || {};
    var row = { id: c.id, kind: c.kind, status: c.status, undoable: !!c.undoable, at: c.at || 0,
        question: c.question || "", conversation: c.conversation || "", label: "", before: "", after: "",
        detail: "", place: "", glyph: "edit", action: "undo" };
    switch (c.kind) {
    case "setting": {
        var found = settingRow(c.key, rows);
        row.label = found ? found.label : humanizeKey(c.key);
        row.place = found ? [found.pageLabel || "", found.group || ""].filter(function(part) { return part !== ""; })
            .join(" · ") : "";
        row.before = settingValue(c.key, c.before, c.hadBefore, defaults);
        row.after = settingValue(c.key, c.after, c.hasAfter, defaults);
        row.glyph = /^(wall|palette|theme|accent|font|bar|glass)/i.test(c.key || "") ? "palette" : "tune";
        break;
    }
    case "file":
        row.label = c.path || "";
        row.detail = (c.files && c.files[0] && c.files[0].op) || c.op || "modified";
        row.glyph = "description";
        row.action = row.detail === "created" ? "delete" : "undo";
        break;
    case "plugin":
        row.label = c.name || c.plugin || "";
        row.detail = c.op || "created";
        row.glyph = "widgets";
        row.action = c.op === "created" ? "remove" : "undo";
        break;
    case "app":
        row.label = (c.app && (c.app.name || c.app.id)) || "";
        row.detail = c.op || "installed";
        row.glyph = "apps";
        row.action = c.op === "installed" ? "remove" : "undo";
        break;
    case "routine":
        row.label = (c.routine && c.routine.title) || "";
        row.detail = c.op === "deleted" ? "removed" : "created";
        row.glyph = "repeat";
        row.action = c.op === "created" ? "remove" : "undo";
        break;
    case "system":
        row.label = "System change";
        row.detail = c.transaction || "";
        row.glyph = "deployed_code_update";
        row.action = "review";
        break;
    }
    return row;
}

// Rows under day headings, as History groups conversations.
function groupChanges(changes, now) {
    return groupConversations((changes || []).map(function(change) {
        return Object.assign({}, change, { updatedAt: change.at || 0 });
    }), now);
}

// ---- the suggestion that fits the moment ----------------------------------------------
var SITUATION_MS = 3600 * 1000;
var REPEATS = 3;

// The one situational suggestion, or null: a failure first, then a kept
// update, then a warning repeated in notifications. `state` holds the
// moments the shell noticed: {now, updateFailed: {at, version}, kept: {at,
// version}, warnings: [{key, summary, at}], dismissedAt}. Each lasts an hour
// and ends once used or when Whiz is asked something else (dismissedAt).
function situation(state) {
    var s = state || {};
    var now = s.now || 0;
    var fresh = function(at) {
        return typeof at === "number" && at > 0 && now - at < SITUATION_MS && at > (s.dismissedAt || 0);
    };
    if (s.updateFailed && fresh(s.updateFailed.at))
        return { kind: "update-failed", at: s.updateFailed.at, version: s.updateFailed.version || "" };
    if (s.kept && fresh(s.kept.at))
        return { kind: "kept", at: s.kept.at, version: s.kept.version || "" };
    var counts = {};
    var latest = {};
    (s.warnings || []).forEach(function(warning) {
        if (!fresh(warning.at))
            return;
        counts[warning.key] = (counts[warning.key] || 0) + 1;
        if (!latest[warning.key] || warning.at > latest[warning.key].at)
            latest[warning.key] = warning;
    });
    var best = null;
    Object.keys(counts).forEach(function(key) {
        if (counts[key] >= REPEATS && (!best || latest[key].at > best.at))
            best = { kind: "repeated", at: latest[key].at, summary: latest[key].summary, count: counts[key] };
    });
    return best;
}

// Whether a notification reads as something going wrong, which earns it an
// Ask Whiz action and counts toward a repeated warning.
function looksLikeFailure(summary, body, critical) {
    if (critical)
        return true;
    return /\b(fail(ed|s|ure)?|error|could ?n[o']t|can ?n[o']t|unable|disconnected|lost|crash(ed)?|denied|problem)\b/i
        .test(String(summary || "") + " " + String(body || "").slice(0, 400));
}

// ---- placing the character -------------------------------------------------------------
// While dragging, these spots catch the character: the four corners and the
// middle of each side edge, kept clear of the bar.
var SNAP_DISTANCE = 72;

function snapZones(output, size, topReserve) {
    var w = output.width || 0;
    var h = output.height || 0;
    var top = Math.max(0, topReserve || 0) + EDGE * 2;
    var left = EDGE * 2;
    var right = Math.max(left, w - size - EDGE * 2);
    var bottom = Math.max(top, h - size - EDGE * 2);
    var middle = Math.round((top + bottom) / 2);
    return [
        { id: "top-left", x: left, y: top }, { id: "top-right", x: right, y: top },
        { id: "bottom-left", x: left, y: bottom }, { id: "bottom-right", x: right, y: bottom },
        { id: "left", x: left, y: middle }, { id: "right", x: right, y: middle }
    ];
}

// The zone a drop lands in, or null to stay exactly where it was dropped.
function snapTarget(point, zones) {
    var best = null;
    var bestDistance = SNAP_DISTANCE;
    (zones || []).forEach(function(zone) {
        var distance = Math.sqrt(Math.pow(zone.x - point.x, 2) + Math.pow(zone.y - point.y, 2));
        if (distance <= bestDistance) {
            best = zone;
            bestDistance = distance;
        }
    });
    return best;
}

// A drop with more than this share of him past the side edge tucks him away.
var TUCK_SHARE = 0.4;
// How much of him still shows when tucked: the hat's brim and one eye.
var TUCK_VISIBLE = 0.36;

function tuckSide(pointerX, grabX, size, width) {
    var left = pointerX - grabX;
    if (left < -size * TUCK_SHARE)
        return "left";
    if (left + size > width + size * TUCK_SHARE)
        return "right";
    return "";
}

function tuckedX(side, size, width) {
    var shown = Math.round(size * TUCK_VISIBLE);
    return side === "left" ? shown - size : width - shown;
}

// ---- agent and model ------------------------------------------------------------------
// The models come from AgentModels.js, which Settings and Notes read too.
// `current`, a chosen model the list does not have (a vendor renamed it),
// is offered as itself (`unknown: true`) rather than as nothing.
function modelChoices(agent, current) {
    return AgentModels.choices(agent, current);
}

function modelLabel(agent, value) {
    var choices = modelChoices(agent);
    for (var i = 0; i < choices.length; i++) {
        if (choices[i].value === value)
            return choices[i].label;
    }
    return value || "Default";
}

// How hard the agent thinks (AgentModels.js, its labels too). "default"
// leaves it to the agent's own configuration; Codex also has "none".
var CLAUDE_EFFORTS = [AgentModels.DEFAULT_EFFORT].concat(AgentModels.efforts("claude"));
var CODEX_EFFORTS = [AgentModels.DEFAULT_EFFORT].concat(AgentModels.efforts("codex"));

function effortChoices(agent) {
    return agent === "codex" ? CODEX_EFFORTS : CLAUDE_EFFORTS;
}

// The picker's segment widths in a track `room` wide with `gap` between
// them, each needing `needed[i]` for its whole label: equal while every
// label fits its share; else each label's own width and the rest of the room
// shared equally, so a longer word ("Default") is not cut off; equal again
// when even that does not fit, and the labels elide.
function segmentWidths(room, gap, needed) {
    var count = needed.length;
    if (count === 0)
        return [];
    var inner = Math.max(0, room - gap * (count - 1));
    var equal = inner / count;
    var total = needed.reduce(function(sum, width) { return sum + width; }, 0);
    if (needed.every(function(width) { return width <= equal; }) || total > inner)
        return needed.map(function() { return equal; });
    var share = (inner - total) / count;
    return needed.map(function(width) { return width + share; });
}

// The effort sent with a turn: "" leaves it to the agent, like modelFor.
function effortFor(agent, claudeEffort, codexEffort) {
    var value = agent === "codex" ? codexEffort : claudeEffort;
    if (!value || value === "default")
        return "";
    return effortChoices(agent).some(function(choice) { return choice.value === value; }) ? value : "";
}

// ---- telling the person ----------------------------------------------------------------
// A question that took this long earns a notification when it finishes out of sight.
var NOTIFY_AFTER_MS = 20000;

// The app name Whiz sends his notifications under, and every name that marks
// one as his own: before the rename he sent them under his old name, and
// saved notification history still holds those (docs/assistant.md).
var NOTIFY_APP_NAME = "Whiz";
var OWN_APP_NAMES = [NOTIFY_APP_NAME, "Wiz"];

// Whether a notification with this app name is one Whiz sent himself.
function ownNotification(appName) {
    return OWN_APP_NAMES.indexOf(String(appName || "")) !== -1;
}

// Whether a turn's moment ("finished" or "waiting") becomes a notification.
function notifies(setting, moment, boxVisible, durationMs) {
    if (setting === "never")
        return false;
    if (setting === "closed" && boxVisible)
        return false;
    if (moment === "waiting")
        return true;
    return durationMs >= NOTIFY_AFTER_MS;
}

// ---- attachments ----------------------------------------------------------------------------
var IMAGE_EXTENSIONS = ["png", "jpg", "jpeg", "webp", "gif"];
var ATTACHMENT_GLYPHS = { window: "window", selection: "select", image: "photo", text: "warning", file: "attach_file" };

function attachmentGlyph(kind) {
    return ATTACHMENT_GLYPHS[kind] || "attach_file";
}
var MAX_ATTACHMENTS = 8;

function isImagePath(path) {
    var match = /\.([A-Za-z0-9]+)$/.exec(String(path || ""));
    return !!match && IMAGE_EXTENSIONS.indexOf(match[1].toLowerCase()) !== -1;
}

// file:///home/a%20b.txt → /home/a b.txt; anything not a local file → "".
function localPath(url) {
    var text = String(url || "");
    if (text.indexOf("file://") !== 0)
        return text.charAt(0) === "/" ? text : "";
    try {
        return decodeURIComponent(text.slice(7).replace(/^localhost/, ""));
    } catch (e) {
        return "";
    }
}

function lineCount(text) {
    var value = String(text || "").replace(/\n+$/, "");
    return value === "" ? 0 : value.split("\n").length;
}

function sizeLabel(bytes) {
    var value = Math.max(0, bytes || 0);
    if (value < 1024)
        return value + " B";
    if (value < 1024 * 1024)
        return Math.round(value / 1024) + " KB";
    return (value / 1024 / 1024).toFixed(1) + " MB";
}

var exported = {
    EDGE: EDGE,
    GAP: GAP,
    MIN_BELOW: MIN_BELOW,
    DRAG_THRESHOLD: DRAG_THRESHOLD,
    CLICK_MS: CLICK_MS,
    dragThreshold: dragThreshold,
    pressIsClick: pressIsClick,
    HIT_PAD: HIT_PAD,
    TUCK_TILT: TUCK_TILT,
    TUCK_MIN_TARGET: TUCK_MIN_TARGET,
    hitArea: hitArea,
    restingHitArea: restingHitArea,
    within: within,
    PASS_MIN_MS: PASS_MIN_MS,
    PASS_MAX_MS: PASS_MAX_MS,
    PASS_GAP_MS: PASS_GAP_MS,
    PASS_SHARE: PASS_SHARE,
    PASS_MIN_SPEED: PASS_MIN_SPEED,
    passedThrough: passedThrough,
    PASS_CONFIRM_MS: PASS_CONFIRM_MS,
    passConfirm: passConfirm,
    FADE_NEAR: FADE_NEAR,
    FADE_REST_MS: FADE_REST_MS,
    FADE_JITTER: FADE_JITTER,
    FADE_HOLD_MS: FADE_HOLD_MS,
    FADED_OPACITY: FADED_OPACITY,
    FADE_MAX_MS: FADE_MAX_MS,
    FADE_POLL_NEAR_MS: FADE_POLL_NEAR_MS,
    FADE_POLL_FAR_MS: FADE_POLL_FAR_MS,
    FADE_POLL_FAST_FOR_MS: FADE_POLL_FAST_FOR_MS,
    fadePollMs: fadePollMs,
    fadeReadMissed: fadeReadMissed,
    refocusStep: refocusStep,
    REFOCUS_SLACK: REFOCUS_SLACK,
    refocusLua: refocusLua,
    REFOCUS_FIRST_MS: REFOCUS_FIRST_MS,
    REFOCUS_RETRY_MS: REFOCUS_RETRY_MS,
    REFOCUS_TRIES: REFOCUS_TRIES,
    RETURN_SETTLE_MS: RETURN_SETTLE_MS,
    menuPlacement: menuPlacement,
    FADE_READ_TIMEOUT_MS: FADE_READ_TIMEOUT_MS,
    fadeStart: fadeStart,
    fadeStep: fadeStep,
    clickIgnored: clickIgnored,
    HOLD_MS: HOLD_MS,
    AGENT_IDS: AGENT_IDS,
    AGENT_LABELS: AGENT_LABELS,
    AGENT_ICONS: AGENT_ICONS,
    APPROVAL_GLYPHS: APPROVAL_GLYPHS,
    clamp: clamp,
    placement: placement,
    dockPlacement: dockPlacement,
    outputAt: outputAt,
    dragged: dragged,
    resolveAgent: resolveAgent,
    anyAgent: anyAgent,
    modelFor: modelFor,
    active: active,
    finished: finished,
    STEP_POSES: STEP_POSES,
    PROUD_AFTER_MS: PROUD_AFTER_MS,
    DROWSY_AFTER_MS: DROWSY_AFTER_MS,
    workPose: workPose,
    celebrationPose: celebrationPose,
    replyOffers: replyOffers,
    characterPose: characterPose,
    elapsedLabel: elapsedLabel,
    displayPath: displayPath,
    closureChanges: closureChanges,
    errorAction: errorAction,
    copyText: copyText,
    RECENT_LIMIT: RECENT_LIMIT,
    startOfDay: startOfDay,
    historyGroup: historyGroup,
    historyTime: historyTime,
    groupConversations: groupConversations,
    liveStatus: liveStatus,
    opensLastConversation: opensLastConversation,
    knownWorkspace: knownWorkspace,
    onWorkspace: onWorkspace,
    coversDisplay: coversDisplay,
    fullscreenOn: fullscreenOn,
    workspaceChoices: workspaceChoices,
    conversationText: conversationText,
    markdownBlocks: markdownBlocks,
    inlineHtml: inlineHtml,
    leadParts: leadParts,
    leadHtml: leadHtml,
    LEAD_SENTENCE_MAX: LEAD_SENTENCE_MAX,
    humanizeKey: humanizeKey,
    formatValue: formatValue,
    settingRow: settingRow,
    settingValue: settingValue,
    changeRow: changeRow,
    groupChanges: groupChanges,
    SITUATION_MS: SITUATION_MS,
    situation: situation,
    looksLikeFailure: looksLikeFailure,
    SNAP_DISTANCE: SNAP_DISTANCE,
    snapZones: snapZones,
    snapTarget: snapTarget,
    TUCK_VISIBLE: TUCK_VISIBLE,
    tuckSide: tuckSide,
    tuckedX: tuckedX,
    modelChoices: modelChoices,
    modelLabel: modelLabel,
    effortChoices: effortChoices,
    segmentWidths: segmentWidths,
    effortFor: effortFor,
    NOTIFY_AFTER_MS: NOTIFY_AFTER_MS,
    NOTIFY_APP_NAME: NOTIFY_APP_NAME,
    OWN_APP_NAMES: OWN_APP_NAMES,
    ownNotification: ownNotification,
    notifies: notifies,
    isImagePath: isImagePath,
    localPath: localPath,
    lineCount: lineCount,
    sizeLabel: sizeLabel,
    MAX_ATTACHMENTS: MAX_ATTACHMENTS,
    attachmentGlyph: attachmentGlyph
};

if (typeof module !== "undefined" && module.exports)
    module.exports = exported;
