// Pure Notes state and Markdown-editing helpers shared by QML and Node tests.
// Keep this file free of Qt APIs so malformed-file handling and editor
// transformations can be verified without constructing the shell.

// What is written while every note looks as it does by itself. The release
// before this one refuses any other version and any key it does not know, so a
// rollback keeps reading the file until somebody chooses a colour or a pin.
var VERSION = 2;
// The same, with an optional `color` and `pinned` per note.
var STYLED_VERSION = 3;
var LEGACY_VERSION = 1;
var MAX_TITLE_LENGTH = 50;
var UNTITLED_TITLE = "Untitled note";
var ID_PATTERN = /^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$/;
var RECORD_KEYS = ["id", "title", "body", "createdAt", "updatedAt"];
var LEGACY_RECORD_KEYS = ["id", "body", "createdAt", "updatedAt"];
var STYLE_KEYS = ["color", "pinned"];
// The colours a note can have, in the order the editor offers them.
var COLORS = [
    { name: "amber", hex: "#e8b04a", label: "Amber" },
    { name: "green", hex: "#4fb286", label: "Green" },
    { name: "blue", hex: "#5b9df5", label: "Blue" },
    { name: "pink", hex: "#e0699a", label: "Pink" },
    { name: "violet", hex: "#9a86ea", label: "Violet" }
];
var DAY_MS = 24 * 60 * 60000;
// What a card shows of its note: about this many lines, of about this many
// characters at half the panel's width.
var CARD_LINES = 5;
var CARD_LINE_LENGTH = 30;
var TITLE_EFFORTS = {
    codex: ["none", "low", "medium", "high", "xhigh", "max"],
    claude: ["low", "medium", "high", "xhigh", "max"]
};

function isObject(value) {
    return value !== null && typeof value === "object" && !(Array.isArray(value) || value instanceof Array);
}

// Every one of `keys` and nothing else, but for what is `optional`.
function hasOnlyKeys(value, keys, optional) {
    var actual = Object.keys(value);
    return keys.every(function(key) { return actual.indexOf(key) !== -1; })
        && actual.every(function(key) {
            return keys.indexOf(key) !== -1 || (optional || []).indexOf(key) !== -1;
        });
}

function isList(value) {
    return Array.isArray(value) || value instanceof Array;
}

function isBlank(body) {
    return typeof body !== "string" || body.trim() === "";
}

function normalizeTitle(value) {
    if (typeof value !== "string")
        return "";
    var compact = value.replace(/[\u0000-\u001f\u007f]/g, " ")
        .replace(/\s+/g, " ").trim();
    var title = "";
    var characters = 0;
    for (var i = 0; i < compact.length && characters < MAX_TITLE_LENGTH; i++) {
        var first = compact.charCodeAt(i);
        title += compact.charAt(i);
        if (first >= 0xd800 && first <= 0xdbff && i + 1 < compact.length) {
            var second = compact.charCodeAt(i + 1);
            if (second >= 0xdc00 && second <= 0xdfff) {
                title += compact.charAt(++i);
            }
        }
        characters++;
    }
    return title.trim();
}

function isUntitled(title) {
    var normalized = normalizeTitle(title);
    return normalized === "" || normalized === UNTITLED_TITLE;
}

// A note of one short line is its own title: there is nothing to name.
function speaksForItself(body) {
    var text = typeof body === "string" ? body.trim() : "";
    return text.indexOf("\n") === -1 && titleLength(plainText(text)) <= MAX_TITLE_LENGTH;
}

function shouldAutoGenerateTitle(title, provider, body) {
    return isUntitled(title) && !speaksForItself(body)
        && (provider === "codex" || provider === "claude");
}

function titleLength(value) {
    var count = 0;
    for (var i = 0; i < value.length; i++, count++) {
        var first = value.charCodeAt(i);
        if (first >= 0xd800 && first <= 0xdbff && i + 1 < value.length) {
            var second = value.charCodeAt(i + 1);
            if (second >= 0xdc00 && second <= 0xdfff)
                i++;
        }
    }
    return count;
}

// A line without its Markdown signs, as a card shows it. Signs that are not
// Markdown stay: "2 * 3", snake_case and what is inside `code`.
function plainText(line) {
    return String(line == null ? "" : line)
        .replace(/!\[([^\]]*)\]\([^)]*\)/g, "$1")
        .replace(/\[([^\]]+)\]\([^)]*\)/g, "$1")
        .split(/(`[^`]+`)/).map(function(part, index) {
            if (index % 2 === 1)
                return part.slice(1, -1);
            return part.replace(/<(https?:\/\/[^>\s]+)>/g, "$1")
                .replace(/(^|[^\\*])\*\*(\S|\S.*?\S)\*\*/g, "$1$2")
                .replace(/~~(\S|\S.*?\S)~~/g, "$1")
                .replace(/(^|[^\w\\])__(\S|\S.*?\S)__(?!\w)/g, "$1$2")
                .replace(/(^|[^\w\\*])\*([^\s*]|[^\s*][^*]*[^\s*])\*(?![\w*])/g, "$1$2")
                .replace(/(^|[^\w\\])_([^\s_]|[^\s_].*?[^\s_])_(?!\w)/g, "$1$2")
                .replace(/\\([\\`*{}\[\]()#+.!_>~-])/g, "$1");
        }).join("");
}

function isRule(line) {
    return /^(?:-{3,}|\*{3,}|_{3,})$/.test(line.trim());
}

function isFence(line) {
    return /^\s*(?:```|~~~)/.test(line);
}

// Quote and heading signs in front of a line.
function withoutBlockSigns(line) {
    return line.trim().replace(/^(?:>\s*)+/, "").replace(/^#{1,6}\s+/, "");
}

// A line that is one checkbox: what is in front of its mark, the mark, and
// what it says.
var CHECK_PATTERN = /^(\s*[-*+] \[)([ xX])(\](?:\s+(.*?))?\s*)$/;

// Take the first line that contains prose after common Markdown decorations
// are removed. This is deliberately local and deterministic, and is only used
// to migrate schema-v1 notes. What is written in the panel goes through
// splitDraft() instead, and a note without a title is stored under the generic
// untitled label, which no card shows.
function fallbackTitle(body) {
    var lines = typeof body === "string" ? body.split(/\r?\n/) : [];
    for (var i = 0; i < lines.length; i++) {
        if (isFence(lines[i]) || isRule(lines[i]))
            continue;
        var line = plainText(withoutBlockSigns(lines[i])
            .replace(/^(?:[-*+] |[0-9]+[.)] )/, "")
            .replace(/^\[[ xX]\]\s*/, ""));
        var title = normalizeTitle(line);
        if (title !== "")
            return title;
    }
    return UNTITLED_TITLE;
}

function validTitle(title) {
    return typeof title === "string" && title !== ""
        && titleLength(title) <= MAX_TITLE_LENGTH && normalizeTitle(title) === title;
}

function validId(id) {
    return typeof id === "string" && ID_PATTERN.test(id);
}

function validTimestamp(value) {
    return typeof value === "number" && isFinite(value) && value >= 0
        && Math.floor(value) === value && value <= 9007199254740991;
}

// Calendar days, so that "Yesterday" starts at midnight and not 24 hours ago.
function dayNumber(ms) {
    var date = new Date(ms);
    return Math.round(Date.UTC(date.getFullYear(), date.getMonth(), date.getDate()) / DAY_MS);
}

// How to say when a note was changed: "today", "yesterday", by its "weekday"
// in the last week, by its "date", and with the "year" when it is another one.
// A time in the future is clock skew and counts as today.
function changedWhen(updatedAt, nowMs) {
    if (!validTimestamp(updatedAt) || !validTimestamp(nowMs))
        return "";
    var days = dayNumber(nowMs) - dayNumber(updatedAt);
    if (days <= 0)
        return "today";
    if (days === 1)
        return "yesterday";
    if (days < 7)
        return "weekday";
    return new Date(updatedAt).getFullYear() === new Date(nowMs).getFullYear() ? "date" : "year";
}

function validColor(name) {
    return COLORS.some(function(color) { return color.name === name; });
}

// The colour a note has when nobody chose one, from its id, so that nothing
// about it needs storing.
function ownColor(id) {
    var sum = 0;
    for (var i = 0; i < String(id).length; i++)
        sum = (sum * 31 + String(id).charCodeAt(i)) % 1000003;
    return COLORS[sum % COLORS.length].name;
}

function noteColor(record) {
    return record.color || ownColor(record.id);
}

function isStyled(record) {
    return STYLE_KEYS.some(function(key) { return key in record; });
}

function validRecord(record) {
    return isObject(record) && hasOnlyKeys(record, RECORD_KEYS, STYLE_KEYS)
        && (!("color" in record) || validColor(record.color))
        && (!("pinned" in record) || record.pinned === true)
        && validId(record.id) && validTitle(record.title)
        && typeof record.body === "string"
        && !isBlank(record.body) && validTimestamp(record.createdAt)
        && validTimestamp(record.updatedAt) && record.updatedAt >= record.createdAt;
}

function validLegacyRecord(record) {
    return isObject(record) && hasOnlyKeys(record, LEGACY_RECORD_KEYS)
        && validId(record.id) && typeof record.body === "string"
        && !isBlank(record.body) && validTimestamp(record.createdAt)
        && validTimestamp(record.updatedAt) && record.updatedAt >= record.createdAt;
}

// A colour and a pin are there only when they were chosen.
function copyRecord(record) {
    var copy = {};
    RECORD_KEYS.concat(STYLE_KEYS).forEach(function(key) {
        if (key in record)
            copy[key] = record[key];
    });
    return copy;
}

function changedCopy(record, changes) {
    return Object.assign(copyRecord(record), changes);
}

// Newest edits lead. The remaining comparisons make equal timestamps stable
// across input order too, which keeps serialization deterministic.
function compareRecords(left, right) {
    if (left.updatedAt !== right.updatedAt)
        return right.updatedAt - left.updatedAt;
    if (left.createdAt !== right.createdAt)
        return right.createdAt - left.createdAt;
    return left.id < right.id ? -1 : left.id > right.id ? 1 : 0;
}

function sortRecords(records) {
    return (isList(records) ? records : []).map(copyRecord).sort(compareRecords);
}

// By the rules of the file's version; without one, of the newest.
function validateRecords(records, version) {
    if (!isList(records))
        return { ok: false, reason: "notes is not an array" };
    var seen = Object.create(null);
    for (var i = 0; i < records.length; i++) {
        var valid = version === LEGACY_VERSION ? validLegacyRecord(records[i])
            : validRecord(records[i]) && (version !== VERSION || !isStyled(records[i]));
        if (!valid)
            return { ok: false, reason: "invalid note at index " + i };
        if (Object.prototype.hasOwnProperty.call(seen, records[i].id))
            return { ok: false, reason: "duplicate note id" };
        seen[records[i].id] = true;
    }
    return { ok: true, reason: "" };
}

// Strict parsing is deliberate. Silently dropping one damaged record and
// later saving the survivors would destroy the only copy of that note. A
// future version or any malformed shape therefore blocks all mutations until
// the user repairs or moves the file.
function parseState(text) {
    if (typeof text !== "string" || text.trim() === "")
        return { status: "corrupt", value: null, records: [],
            error: "Empty Notes state" };
    var parsed;
    try {
        parsed = JSON.parse(text);
    } catch (error) {
        return { status: "corrupt", value: null, records: [], error: "Invalid JSON" };
    }
    if (!isObject(parsed) || !hasOnlyKeys(parsed, ["v", "notes"])
            || [LEGACY_VERSION, VERSION, STYLED_VERSION].indexOf(parsed.v) === -1) {
        return { status: "corrupt", value: null, records: [],
            error: "Unsupported Notes state" };
    }
    var migrated = parsed.v === LEGACY_VERSION;
    var checked = validateRecords(parsed.notes, parsed.v);
    if (!checked.ok)
        return { status: "corrupt", value: null, records: [], error: checked.reason };
    var source = migrated ? parsed.notes.map(function(record) {
        return {
            id: record.id,
            title: fallbackTitle(record.body),
            body: record.body,
            createdAt: record.createdAt,
            updatedAt: record.updatedAt
        };
    }) : parsed.notes;
    var records = sortRecords(source);
    return {
        status: "ok",
        value: { v: migrated ? VERSION : parsed.v, notes: records },
        records: records,
        error: "",
        migrated: migrated
    };
}

// Fixed root and record key order plus a total record ordering make the same
// logical state serialize to the same bytes every time. The version follows
// what is in it, so it goes back when the last colour and pin are gone.
function serializeState(records) {
    var checked = validateRecords(records);
    if (!checked.ok)
        throw new Error(checked.reason);
    var ordered = {
        v: records.some(isStyled) ? STYLED_VERSION : VERSION,
        notes: sortRecords(records)
    };
    return JSON.stringify(ordered, null, 2) + "\n";
}

function findRecord(records, id) {
    var list = isList(records) ? records : [];
    for (var i = 0; i < list.length; i++) {
        if (list[i].id === id)
            return list[i];
    }
    return null;
}

function addRecord(records, body, id, now, title) {
    var list = isList(records) ? records : [];
    if (isBlank(body) || !validId(id) || !validTimestamp(now)
            || findRecord(list, id) !== null)
        return { changed: false, records: sortRecords(list), record: null };
    var normalizedTitle = normalizeTitle(title);
    var record = {
        id: id,
        title: normalizedTitle === "" ? UNTITLED_TITLE : normalizedTitle,
        body: body,
        createdAt: now,
        updatedAt: now
    };
    return {
        changed: true,
        records: sortRecords(list.concat([record])),
        record: copyRecord(record)
    };
}

function updateRecord(records, id, body, now) {
    var list = isList(records) ? records : [];
    if (isBlank(body))
        return removeRecord(list, id);
    if (!validTimestamp(now))
        return { changed: false, records: sortRecords(list), record: null };
    var found = findRecord(list, id);
    if (!found || found.body === body)
        return { changed: false, records: sortRecords(list), record: found };
    var updated = null;
    var next = list.map(function(record) {
        if (record.id !== id)
            return copyRecord(record);
        updated = changedCopy(record, { body: body, updatedAt: Math.max(now, record.updatedAt) });
        return updated;
    });
    return { changed: true, records: sortRecords(next), record: copyRecord(updated) };
}

// Manual title changes participate in the note's edit ordering. An empty
// title is represented by the generic untitled label rather than copying any
// part of the note body into the title field.
function updateTitleRecord(records, id, title, now) {
    var list = isList(records) ? records : [];
    if (!validTimestamp(now))
        return { changed: false, records: sortRecords(list), record: null };
    var found = findRecord(list, id);
    if (!found)
        return { changed: false, records: sortRecords(list), record: null };
    var normalized = normalizeTitle(title);
    if (normalized === "")
        normalized = UNTITLED_TITLE;
    if (normalized === found.title)
        return { changed: false, records: sortRecords(list), record: found };
    var updated = null;
    var next = list.map(function(record) {
        if (record.id !== id)
            return copyRecord(record);
        updated = changedCopy(record, { title: normalized, updatedAt: Math.max(now, record.updatedAt) });
        return updated;
    });
    return { changed: true, records: sortRecords(next), record: copyRecord(updated) };
}

// Model results are metadata: applying one must not make an otherwise
// untouched note look newly edited or disturb its list position.
function applyGeneratedTitle(records, id, title) {
    var list = isList(records) ? records : [];
    var found = findRecord(list, id);
    var normalized = normalizeTitle(title);
    if (!found || normalized === "" || normalized === found.title)
        return { changed: false, records: sortRecords(list), record: found };
    var updated = null;
    var next = list.map(function(record) {
        if (record.id !== id)
            return copyRecord(record);
        updated = changedCopy(record, { title: normalized });
        return updated;
    });
    return { changed: true, records: sortRecords(next), record: copyRecord(updated) };
}

// How a note looks is not an edit of it either. The colour it has by itself is
// not a choice, so choosing that one again leaves nothing to store.
function styleRecord(records, id, style) {
    var list = isList(records) ? records : [];
    var found = findRecord(list, id);
    if (!found || ("color" in style && !validColor(style.color)))
        return { changed: false, records: sortRecords(list), record: found };
    var updated = copyRecord(found);
    if ("color" in style) {
        delete updated.color;
        if (style.color !== ownColor(id))
            updated.color = style.color;
    }
    if ("pinned" in style) {
        delete updated.pinned;
        if (style.pinned === true)
            updated.pinned = true;
    }
    if (updated.color === found.color && updated.pinned === found.pinned)
        return { changed: false, records: sortRecords(list), record: found };
    return {
        changed: true,
        records: sortRecords(list.map(function(record) { return record.id === id ? updated : record; })),
        record: copyRecord(updated)
    };
}

function captureTitleRequest(record, provider, model, effort) {
    if (!validRecord(record) || ["codex", "claude"].indexOf(provider) === -1
            || typeof model !== "string" || model.trim() === ""
            || TITLE_EFFORTS[provider].indexOf(effort) === -1)
        return null;
    return {
        id: record.id,
        title: record.title,
        body: record.body,
        provider: provider,
        model: model,
        effort: effort
    };
}

function titleRequestCurrent(records, request, provider, model, effort) {
    if (!request || request.provider !== provider || request.model !== model
            || request.effort !== effort)
        return false;
    var record = findRecord(records, request.id);
    return record !== null && record.title === request.title
        && record.body === request.body;
}

function removeRecord(records, id) {
    var list = isList(records) ? records : [];
    var deleted = findRecord(list, id);
    if (!deleted)
        return { changed: false, records: sortRecords(list), deleted: null };
    return {
        changed: true,
        records: sortRecords(list.filter(function(record) { return record.id !== id; })),
        deleted: copyRecord(deleted)
    };
}

function restoreDeleted(records, deleted) {
    var list = isList(records) ? records : [];
    if (!validRecord(deleted) || findRecord(list, deleted.id) !== null)
        return { changed: false, records: sortRecords(list), record: null };
    return {
        changed: true,
        records: sortRecords(list.concat([copyRecord(deleted)])),
        record: copyRecord(deleted)
    };
}

// The editor's leave-focus rule in pure form: a blank existing note is a
// deletion, while a blank never-materialized draft remains a no-op.
function commitDraft(records, id, body, now, newId) {
    if (isBlank(body)) {
        if (!id)
            return { changed: false, records: sortRecords(records), deleted: null,
                record: null };
        return removeRecord(records, id);
    }
    return id ? updateRecord(records, id, body, now)
        : addRecord(records, body, newId, now);
}

// ---- the panel's cards -------------------------------------------------------

// What was typed in the write box, as a note. Of several lines the first is
// the title when it fits and is a line of its own rather than the start of a
// list; one line is simply the text.
function splitDraft(text) {
    var whole = typeof text === "string" ? text.replace(/^(?:[ \t]*\r?\n)+/, "").replace(/\s+$/, "") : "";
    var end = whole.indexOf("\n");
    var first = end === -1 ? "" : whole.slice(0, end);
    var rest = whole.slice(end + 1).replace(/^(?:[ \t]*\r?\n)+/, "");
    var title = /^\s*(?:>|[-*+] |[0-9]+[.)] )/.test(first) || isFence(first) || isRule(first) ? ""
        : plainText(withoutBlockSigns(first)).replace(/\s+/g, " ").trim();
    if (title === "" || titleLength(title) > MAX_TITLE_LENGTH || normalizeTitle(title) !== title)
        return { title: "", body: end === -1 ? whole.trim() : whole };
    return { title: title, body: rest };
}

// The parts a card draws: runs of text, and checkboxes with the line of the
// note they are on. `more` counts the boxes there was no room for. A text's
// `lines` is what is left for it; how it wraps is only known once it is drawn,
// so what follows it is given its share by a guess.
function cardParts(body, title) {
    var lines = typeof body === "string" ? body.split("\n") : [];
    var parts = [];
    var fenced = false;
    var titled = false;
    lines.forEach(function(line, index) {
        if (isFence(line)) {
            fenced = !fenced;
            return;
        }
        if (line.trim() === "" || (!fenced && isRule(line)))
            return;
        var check = fenced ? null : CHECK_PATTERN.exec(line);
        var text = fenced ? line.replace(/\s+$/, "") : check ? plainText(check[4] || "")
            : plainText(withoutBlockSigns(line).replace(/^[-*+] /, "• "));
        if (text === "")
            return;
        // A note that was named after its own first line says it once.
        if (parts.length === 0 && !titled && !check && normalizeTitle(text) === title) {
            titled = true;
            return;
        }
        var last = parts[parts.length - 1];
        if (check)
            parts.push({ kind: "check", text: text, line: index, done: check[2] !== " " });
        else if (last && last.kind === "text")
            last.text += last.text.length < CARD_LINES * CARD_LINE_LENGTH * 4 ? "\n" + text : "";
        else
            parts.push({ kind: "text", text: text });
    });
    var left = CARD_LINES;
    var shown = [];
    var more = 0;
    parts.forEach(function(part) {
        if (left <= 0) {
            more += part.kind === "check" ? 1 : 0;
            return;
        }
        part.lines = left;
        left -= part.kind === "check" ? 1 : part.text.split("\n").reduce(function(sum, line) {
            return sum + Math.max(1, Math.ceil(line.length / CARD_LINE_LENGTH));
        }, 0);
        shown.push(part);
    });
    return { parts: shown, more: more };
}

// The note with the checkbox on this line of it ticked, or no longer.
function toggleCheck(body, line) {
    var lines = String(body == null ? "" : body).split("\n");
    var check = CHECK_PATTERN.exec(lines[line] || "");
    if (!check)
        return String(body == null ? "" : body);
    lines[line] = check[1] + (check[2] === " " ? "x" : " ") + check[3];
    return lines.join("\n");
}

function folded(text) {
    return text.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase();
}

// The cards in order: pinned ones first, then the last changed. `ranks` holds
// the time a note keeps its place by when that is not its own, so that ticking
// a box does not send its card elsewhere. With a query, only the notes with
// every word of it in their title or text.
function cardOrder(records, ranks, query) {
    var words = folded(String(query || "")).split(/\s+/).filter(Boolean);
    var rank = function(record) {
        return Object.prototype.hasOwnProperty.call(ranks || {}, record.id) ? ranks[record.id] : record.updatedAt;
    };
    return (isList(records) ? records : []).filter(function(record) {
        var text = words.length === 0 ? "" : folded((isUntitled(record.title) ? "" : record.title) + "\n" + record.body);
        return words.every(function(word) { return text.indexOf(word) !== -1; });
    }).sort(function(left, right) {
        return (right.pinned === true) - (left.pinned === true) || rank(right) - rank(left)
            || compareRecords(left, right);
    }).map(function(record) { return record.id; });
}

function normalizedSelection(text, start, end) {
    var length = text.length;
    var first = Math.max(0, Math.min(length, Number(start) || 0));
    var last = Math.max(0, Math.min(length, Number(end) || 0));
    if (first > last) {
        var held = first;
        first = last;
        last = held;
    }
    return { start: first, end: last };
}

function inlineMarkers(text, start, end, open, close) {
    var source = String(text == null ? "" : text);
    var selection = normalizedSelection(source, start, end);
    var selected = source.slice(selection.start, selection.end);
    var replacement = open + selected + close;
    var next = source.slice(0, selection.start) + replacement
        + source.slice(selection.end);
    var innerStart = selection.start + open.length;
    var innerEnd = innerStart + selected.length;
    return {
        text: next,
        selectionStart: innerStart,
        selectionEnd: innerEnd,
        cursorPosition: innerEnd
    };
}

function linkMarkers(text, start, end) {
    var source = String(text == null ? "" : text);
    var selection = normalizedSelection(source, start, end);
    var selected = source.slice(selection.start, selection.end);
    var label = selected === "" ? "link text" : selected;
    var destination = "https://";
    var replacement = "[" + label + "](" + destination + ")";
    var next = source.slice(0, selection.start) + replacement
        + source.slice(selection.end);
    var selectStart = selected === "" ? selection.start + 1
        : selection.start + label.length + 3;
    var selectEnd = selectStart + (selected === "" ? label.length : destination.length);
    return {
        text: next,
        selectionStart: selectStart,
        selectionEnd: selectEnd,
        cursorPosition: selectEnd
    };
}

function listPrefix(line) {
    var match = /^(?:[-*+] \[[ xX]\] |[-*+] |[0-9]+[.)] )/.exec(line);
    return match ? match[0] : "";
}

function toggleLines(text, start, end, kind) {
    var source = String(text == null ? "" : text);
    var selection = normalizedSelection(source, start, end);
    var lineStart = source.lastIndexOf("\n", selection.start - 1) + 1;
    var probeEnd = selection.end > selection.start
            && source.charAt(selection.end - 1) === "\n"
        ? selection.end - 1 : selection.end;
    var newline = source.indexOf("\n", probeEnd);
    var lineEnd = newline === -1 ? source.length : newline;
    var lines = source.slice(lineStart, lineEnd).split("\n");
    var checklist = kind === "checklist";
    var allActive = lines.every(function(line) {
        return checklist ? /^- \[[ xX]\] /.test(line)
            : /^- (?!\[[ xX]\] )/.test(line);
    });
    var desired = checklist ? "- [ ] " : "- ";
    var transformed = lines.map(function(line) {
        var existing = listPrefix(line);
        if (allActive)
            return line.slice(existing.length);
        return desired + line.slice(existing.length);
    }).join("\n");
    var next = source.slice(0, lineStart) + transformed + source.slice(lineEnd);
    if (selection.start !== selection.end) {
        return {
            text: next,
            selectionStart: lineStart,
            selectionEnd: lineStart + transformed.length,
            cursorPosition: lineStart + transformed.length
        };
    }
    var firstExisting = listPrefix(lines[0]);
    var delta = allActive ? -firstExisting.length : desired.length - firstExisting.length;
    var cursor = Math.max(lineStart, selection.start + delta);
    return { text: next, selectionStart: cursor, selectionEnd: cursor,
        cursorPosition: cursor };
}

function transformMarkdown(text, start, end, action) {
    if (action === "bold")
        return inlineMarkers(text, start, end, "**", "**");
    if (action === "italic")
        return inlineMarkers(text, start, end, "_", "_");
    if (action === "code")
        return inlineMarkers(text, start, end, "`", "`");
    if (action === "link")
        return linkMarkers(text, start, end);
    if (action === "bullet" || action === "checklist")
        return toggleLines(text, start, end, action);
    var source = String(text == null ? "" : text);
    var selection = normalizedSelection(source, start, end);
    return { text: source, selectionStart: selection.start,
        selectionEnd: selection.end, cursorPosition: selection.end };
}

function escapeHtml(value) {
    return String(value == null ? "" : value)
        .replace(/&/g, "&amp;")
        .replace(/</g, "&lt;")
        .replace(/>/g, "&gt;");
}

function escapeHtmlAttribute(value) {
    return escapeHtml(value).replace(/"/g, "&quot;").replace(/'/g, "&#39;");
}

// A link label that is one code span (`file.rs`) keeps its code face.
function markdownLinkLabel(label) {
    var code = /^`([^`\n]+)`$/.exec(label);
    if (code)
        return "<tt>" + escapeHtml(code[1]) + "</tt>";
    return escapeHtml(label);
}

// MarkdownText otherwise uses Qt's literal blue for anchors. Styling the
// rendered copy never touches the raw body retained in Notes.records. The
// assistant's replies use it too (Assistant/AssistantMarkdown.qml).
function styleMarkdownLinks(markdown, linkColor) {
    var source = String(markdown == null ? "" : markdown);
    var color = String(linkColor == null ? "" : linkColor).trim();
    if (!/^#[0-9a-f]{6}$/i.test(color))
        color = "#ffffff";
    var pattern = /(^|[^!\\])\[([^\]\n]+)\]\((<[^>\n]+>|[^)\s]+)(?:\s+(?:"[^"\n]*"|'[^'\n]*'))?\)/g;
    return source.replace(pattern, function(match, prefix, label, destination) {
        if (destination.charAt(0) === "<"
                && destination.charAt(destination.length - 1) === ">")
            destination = destination.slice(1, -1);
        return prefix + "<a href=\"" + escapeHtmlAttribute(destination)
            + "\"><font color=\"" + color + "\">"
            + markdownLinkLabel(label) + "</font></a>";
    });
}

var exported = {
    VERSION: VERSION,
    STYLED_VERSION: STYLED_VERSION,
    LEGACY_VERSION: LEGACY_VERSION,
    COLORS: COLORS,
    MAX_TITLE_LENGTH: MAX_TITLE_LENGTH,
    UNTITLED_TITLE: UNTITLED_TITLE,
    isBlank: isBlank,
    normalizeTitle: normalizeTitle,
    shouldAutoGenerateTitle: shouldAutoGenerateTitle,
    fallbackTitle: fallbackTitle,
    validTitle: validTitle,
    validId: validId,
    validTimestamp: validTimestamp,
    changedWhen: changedWhen,
    ownColor: ownColor,
    noteColor: noteColor,
    isUntitled: isUntitled,
    plainText: plainText,
    validRecord: validRecord,
    compareRecords: compareRecords,
    sortRecords: sortRecords,
    validateRecords: validateRecords,
    parseState: parseState,
    serializeState: serializeState,
    findRecord: findRecord,
    addRecord: addRecord,
    updateRecord: updateRecord,
    updateTitleRecord: updateTitleRecord,
    applyGeneratedTitle: applyGeneratedTitle,
    styleRecord: styleRecord,
    captureTitleRequest: captureTitleRequest,
    titleRequestCurrent: titleRequestCurrent,
    removeRecord: removeRecord,
    restoreDeleted: restoreDeleted,
    commitDraft: commitDraft,
    splitDraft: splitDraft,
    cardParts: cardParts,
    toggleCheck: toggleCheck,
    cardOrder: cardOrder,
    inlineMarkers: inlineMarkers,
    linkMarkers: linkMarkers,
    toggleLines: toggleLines,
    transformMarkdown: transformMarkdown,
    styleMarkdownLinks: styleMarkdownLinks
};

if (typeof module !== "undefined" && module.exports)
    module.exports = exported;
