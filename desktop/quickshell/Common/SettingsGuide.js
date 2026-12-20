// Show in Settings (docs/assistant.md): the ring Settings' guide draws
// around one row, and which row Ask Cybex means. Settings/SettingsGuide.qml
// measures the row and its page and calls ring(); everything here is plain
// geometry and lookup, so it is tested under Node (settings-guide.test.cjs).
//
// Rectangles are {x, y, width, height} in one coordinate space (the guide's
// layer).

.pragma library

// The ring around `row`, `pad` clear of it on every side, and whether the
// row is in the page's `viewport`: the middle of its first line (`line`
// high; the whole row when it is shorter) lies inside it. Scrolled away,
// the ring waits unseen.
function ring(row, viewport, pad, line) {
    var middle = row.y + Math.min(row.height, line > 0 ? line : row.height) / 2;
    return {
        x: row.x - pad, y: row.y - pad, width: row.width + pad * 2, height: row.height + pad * 2,
        inView: middle >= viewport.y && middle <= viewport.y + viewport.height
    };
}

// ---- which row --------------------------------------------------------------
// Ask Cybex's settings_search and settings_show (Common/AssistantTools.qml)
// name a row of the search index (SettingsSearchData.ROWS) by one string, its
// handle: the settings key, else the search anchor, else its page and label
// ("keyboard:keyboard-layouts"). Every row has one, and no two rows share it.
// Settings' guide can find a row by its key or anchor and mark it; a row
// with neither only opens its page.

function slug(text) {
    return String(text || "").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "");
}

function handle(row) {
    return row.key || row.anchor || row.page + ":" + slug(row.label);
}

// The row a handle names, or null. A key or an anchor wins over a page and
// label, so a handle that is both names the row Settings can point at.
function rowFor(rows, text) {
    text = String(text || "");
    if (text === "")
        return null;
    var by = function(test) {
        for (var i = 0; i < rows.length; i++) {
            if (test(rows[i]))
                return rows[i];
        }
        return null;
    };
    return by(function(row) { return row.key === text; })
        || by(function(row) { return row.anchor === text; })
        || by(function(row) { return handle(row) === text; });
}

// Whether Settings' guide can find the row on its page and mark it.
function pointable(row) {
    return !!(row.key || row.anchor);
}

// Whether settings_set may change the row: a settings key the schema knows,
// and not one Ask Cybex may not touch (`blocked`).
function changeable(row, defaults, blocked) {
    return !!row.key && Object.prototype.hasOwnProperty.call(defaults, row.key) && !blocked(row.key);
}

function valueType(value) {
    return (Array.isArray(value) || value instanceof Array) ? "list" : value === null ? "none" : typeof value;
}

// The rows that match the most of the query's words, best first: a row whose
// label holds the whole query before others that match as many words, then
// the index's own order. No words: the index from the top.
function searchRows(rows, query, limit) {
    var words = String(query || "").toLowerCase().split(/\s+/).filter(function(word) { return word !== ""; });
    var whole = words.join(" ");
    var found = [];
    for (var i = 0; i < rows.length; i++) {
        var row = rows[i];
        var haystack = [row.label, row.group, row.pageLabel, row.terms, row.key, row.anchor || "", handle(row)]
            .join(" ").toLowerCase();
        var score = words.filter(function(word) { return haystack.indexOf(word) !== -1; }).length;
        if (words.length > 0 && score === 0)
            continue;
        found.push({ row: row, score: score, named: whole !== "" && row.label.toLowerCase().indexOf(whole) !== -1,
            index: i });
    }
    found.sort(function(a, b) {
        return b.score - a.score || (b.named ? 1 : 0) - (a.named ? 1 : 0) || a.index - b.index;
    });
    return found.slice(0, limit).map(function(entry) { return entry.row; });
}

var SEARCH_NOTE = "Pass a result's row to settings_show to show it. Only a result with changeable true "
    + "can be changed, with settings_set and its key; the others can only be shown.";

// settings_search's answer. A row settings_set may change keeps the fields
// the tool always gave (key, label, page, group, current, default, type);
// every row also has `row`, its handle, and `changeable`. `current(key)`
// reads a setting's value now.
function searchResult(rows, query, defaults, current, blocked) {
    return {
        results: searchRows(rows, query, 12).map(function(row) {
            var entry = { key: row.key || "", label: row.label, page: row.pageLabel, group: row.group || "" };
            var change = changeable(row, defaults, blocked);
            if (change) {
                entry.current = current(row.key);
                entry["default"] = defaults[row.key];
                entry.type = valueType(defaults[row.key]);
            }
            entry.row = handle(row);
            entry.changeable = change;
            return entry;
        }),
        note: SEARCH_NOTE
    };
}

var exported = {
    ring: ring,
    slug: slug,
    handle: handle,
    rowFor: rowFor,
    pointable: pointable,
    changeable: changeable,
    valueType: valueType,
    searchRows: searchRows,
    searchResult: searchResult
};

if (typeof module !== "undefined" && module.exports)
    module.exports = exported;
