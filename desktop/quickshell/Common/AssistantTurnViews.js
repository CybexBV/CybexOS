// Pure rules for how one answer reads around the assistant panel (docs/assistant.md):
// the latest lines of an answer still streaming in, the drafts kept per
// conversation, and what a finished answer offers. Shared by QML and Node
// tests, so no Qt APIs.

// How many characters of a streaming answer the working box keeps; it shows
// its last few lines of them.
var STREAM_TAIL = 480;
// How many conversations keep a draft; the oldest one goes first.
var MAX_DRAFTS = 30;

// The end of an answer still being written, as plain lines: Markdown's
// markers go (headings, bold, code ticks, fences, quotes, link targets) and
// list items keep a bullet, so half-written syntax never shows. A cut
// start begins at a line or word with an ellipsis.
function streamTail(text, limit) {
    var value = String(text || "").replace(/\r\n?/g, "\n");
    var keep = limit > 0 ? limit : STREAM_TAIL;
    var cut = false;
    if (value.length > keep) {
        value = value.slice(value.length - keep);
        var newline = value.indexOf("\n");
        var space = value.indexOf(" ");
        if (newline >= 0 && newline < 120)
            value = value.slice(newline + 1);
        else if (space >= 0 && space < 40)
            value = value.slice(space + 1);
        cut = true;
    }
    var lines = [];
    var blank = false;
    value.split("\n").forEach(function(raw) {
        if (/^\s*(```|~~~)/.test(raw))
            return;
        var line = raw
            .replace(/^\s{0,3}#{1,6}\s+/, "")
            .replace(/^\s*>\s?/, "")
            .replace(/^(\s*)[-*+]\s+/, "$1• ")
            .replace(/!?\[([^\]]*)\]\([^)]*\)?/g, "$1")
            .replace(/\*\*|__|`/g, "")
            .replace(/\s+$/, "");
        if (/^\s*([-*_]\s*){3,}$/.test(line))
            line = "";
        if (line.trim() === "") {
            if (lines.length > 0)
                blank = true;
            return;
        }
        if (blank)
            lines.push("");
        blank = false;
        lines.push(line);
    });
    var joined = lines.join("\n");
    return cut && joined !== "" ? "…" + joined : joined;
}

// The drafts after leaving conversation `from` with `text` in its field: one
// per conversation, "" for a new one, an empty draft leaving no entry, the
// most recently left last, and only the newest MAX_DRAFTS kept.
function storeDraft(drafts, from, text) {
    var next = {};
    var key = String(from || "");
    Object.keys(drafts || {}).forEach(function(name) {
        if (name !== key && String(drafts[name] || "") !== "")
            next[name] = drafts[name];
    });
    if (String(text || "").trim() !== "")
        next[key] = String(text);
    var names = Object.keys(next);
    for (var i = 0; i < names.length - MAX_DRAFTS; i++)
        delete next[names[i]];
    return next;
}

// The draft conversation `id` left in its field.
function draftFor(drafts, id) {
    return String((drafts || {})[String(id || "")] || "");
}

// What a draft carries besides its words: its chips and the screenshot taken
// for it. The drafts not in view keep theirs in `parked`, under the same key
// as their words ("" a new conversation's); a draft with nothing attached
// leaves no entry. Copies, never the stored lists themselves.
function extrasFor(parked, key) {
    var entry = (parked || {})[String(key || "")];
    if (!entry)
        return { attachments: [], screenPath: "", screenOutput: "" };
    return { attachments: (entry.attachments || []).slice(), screenPath: String(entry.screenPath || ""),
        screenOutput: String(entry.screenOutput || "") };
}

// `parked` with draft `key`'s extras set to `extras` (null or empty: none).
function parkExtras(parked, key, extras) {
    var next = {};
    var name = String(key || "");
    Object.keys(parked || {}).forEach(function(other) {
        if (other !== name)
            next[other] = parked[other];
    });
    if (extras && ((extras.attachments || []).length > 0 || String(extras.screenPath || "") !== ""))
        next[name] = extrasFor({ entry: extras }, "entry");
    return next;
}

// The chips a refused question brings back to the draft it came from: its
// own first, then any added there meanwhile, one window and one selection at
// most (the question's own), and never more than `max`. `dropped` are the
// ones that no longer fit, whose copied images are to be deleted.
function returnAttachments(present, sent, max) {
    var kept = (sent || []).slice();
    var dropped = [];
    var ids = kept.map(function(item) { return item.id; });
    (present || []).forEach(function(item) {
        if (ids.indexOf(item.id) !== -1)
            return;
        var single = item.kind === "window" || item.kind === "selection";
        if ((single && kept.some(function(entry) { return entry.kind === item.kind; })) || kept.length >= max)
            dropped.push(item);
        else
            kept.push(item);
    });
    return { attachments: kept, dropped: dropped };
}

// What Try again asks with: the answer's own agent, model, effort and Fast
// as the service reports them, else as the shell recorded when it asked
// (`recorded`), else `fallback` (the picker's) for an answer from before.
// The live answer and a stored conversation's (turns[].model, .effort,
// .fast) say so the same way; a field there that is null was the agent's
// own default ("") and stays so, whatever the picker says now; Fast's null
// (Codex's own setting) stays null, apart from off. Only an
// answer without the field at all (from before it was kept) falls back.
function askedWith(turn, recorded, fallback) {
    var own = turn || {};
    var noted = recorded || {};
    var base = fallback || {};
    function pick(name) {
        if (Object.prototype.hasOwnProperty.call(own, name))
            return own[name] === null ? (name === "fast" ? null : "") : own[name];
        if (noted[name] !== undefined && noted[name] !== null)
            return noted[name];
        return base[name];
    }
    return { agent: String(own.agent || noted.agent || base.agent || ""), model: String(pick("model") || ""),
        effort: String(pick("effort") || ""), fast: typeof pick("fast") === "boolean" ? pick("fast") : null };
}

// How many questions the shell remembers what they were asked with.
var MAX_ASKED = 20;

// `asked` with turn `id`'s agent, model, effort and Fast noted, the newest
// MAX_ASKED kept.
function noteAsked(asked, id, how) {
    var next = {};
    Object.keys(asked || {}).forEach(function(name) {
        if (name !== String(id))
            next[name] = asked[name];
    });
    if (String(id || "") !== "")
        next[String(id)] = { agent: String(how.agent || ""), model: String(how.model || ""),
            effort: String(how.effort || ""), fast: typeof how.fast === "boolean" ? how.fast : null };
    var names = Object.keys(next);
    for (var i = 0; i < names.length - MAX_ASKED; i++)
        delete next[names[i]];
    return next;
}

// A finished main answer that can be asked again as it was: it failed or was
// stopped, and its question is known.
function retryable(turn) {
    return !!turn && (turn.status === "failed" || turn.status === "stopped")
        && String(turn.prompt || "").trim() !== "" && !turn.routine;
}

// The service had to start a new session for this answer, without what was
// said before. An answer that does not say so lost nothing.
function contextLost(turn) {
    return !!turn && turn.contextLost === true;
}

// Whether the widget is on the bar already: added from the reply, or
// enabled in Settings or with `cybex plugin enable` (UserPlugins).
function widgetOnBar(id, added, enabled) {
    return (added || []).indexOf(id) !== -1 || (enabled || []).indexOf(id) !== -1;
}

// A question asked from elsewhere (Ask Cybex) into a field that may already
// hold the person's own words: both stay, the question after a blank line,
// and the same question asked again is not added twice.
function withQuestion(field, question) {
    var asked = String(question || "").trim();
    var kept = String(field || "").replace(/\s+$/, "");
    if (asked === "")
        return String(field || "");
    if (kept.trim() === "")
        return asked;
    if (kept === asked || kept.slice(-(asked.length + 2)) === "\n\n" + asked)
        return kept;
    return kept + "\n\n" + asked;
}

// Whether `list` holds an attachment carrying the same thing as `item`:
// Ask Cybex from the same place twice attaches it once.
function holdsSame(list, item) {
    return !!item && (list || []).some(function(entry) {
        return entry.kind === item.kind && String(entry.label || "") === String(item.label || "")
            && String(entry.text || "") === String(item.text || "") && String(entry.path || "") === String(item.path || "");
    });
}

var exported = {
    STREAM_TAIL: STREAM_TAIL,
    MAX_DRAFTS: MAX_DRAFTS,
    streamTail: streamTail,
    storeDraft: storeDraft,
    draftFor: draftFor,
    extrasFor: extrasFor,
    parkExtras: parkExtras,
    returnAttachments: returnAttachments,
    askedWith: askedWith,
    MAX_ASKED: MAX_ASKED,
    noteAsked: noteAsked,
    retryable: retryable,
    contextLost: contextLost,
    widgetOnBar: widgetOnBar,
    withQuestion: withQuestion,
    holdsSame: holdsSame
};

if (typeof module !== "undefined" && module.exports)
    module.exports = exported;
