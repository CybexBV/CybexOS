// Pure rules for how one answer reads around Whiz's box (docs/assistant.md):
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

var exported = {
    STREAM_TAIL: STREAM_TAIL,
    MAX_DRAFTS: MAX_DRAFTS,
    streamTail: streamTail,
    storeDraft: storeDraft,
    draftFor: draftFor,
    retryable: retryable,
    contextLost: contextLost,
    widgetOnBar: widgetOnBar
};

if (typeof module !== "undefined" && module.exports)
    module.exports = exported;
