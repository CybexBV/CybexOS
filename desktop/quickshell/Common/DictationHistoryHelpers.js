// What the dictation history shows (DictationHistory.qml): its rows by day,
// and how much was dictated this week. Pure, so the same code runs under Node
// in tests.
.pragma library

// Words that never reached a window (scripts/dictation.py, UNTYPED).
function untyped(entry) {
    return !!entry && (entry.status === "failed" || entry.status === "held");
}

function dayStart(time) {
    var date = new Date(time);
    return new Date(date.getFullYear(), date.getMonth(), date.getDate()).getTime();
}

// "today", "yesterday" or "earlier", for seconds since 1970.
function dayOf(seconds, now) {
    var today = new Date(dayStart(now));
    if (seconds * 1000 >= today.getTime())
        return "today";
    var before = new Date(today.getFullYear(), today.getMonth(), today.getDate() - 1).getTime();
    return seconds * 1000 >= before ? "yesterday" : "earlier";
}

// The words typed since Monday, as far as the history still has them.
function weekWords(entries, now) {
    var today = new Date(dayStart(now));
    var monday = new Date(today.getFullYear(), today.getMonth(), today.getDate() - (today.getDay() + 6) % 7).getTime();
    return entries.reduce(function(sum, entry) {
        return sum + ((entry.time || 0) * 1000 >= monday && !untyped(entry) ? entry.words || 0 : 0);
    }, 0);
}

// What a search looks through, in the order of the entries: made once for all
// the letters that are typed.
function searched(entries) {
    return entries.map(function(entry) {
        return (String(entry.text || "") + "\n" + String(entry.app || "")).toLowerCase();
    });
}

// What to list, newest first: a suggestion, then each day with its
// dictations, and what can be done with all of them. A search leaves the
// dictations alone. Rows hold what they are called by, not what they say:
// the list keeps a row as long as its key stays. `texts` is `searched`.
function rows(entries, texts, query, suggested) {
    var needle = String(query || "").trim().toLowerCase();
    var found = [];
    var day = -1;
    for (var i = 0; i < entries.length; i++) {
        var entry = entries[i];
        if (needle !== "" && String(texts[i]).indexOf(needle) === -1)
            continue;
        var start = dayStart((entry.time || 0) * 1000);
        if (start !== day) {
            day = start;
            found.push({ kind: "day", key: "day-" + start, time: start / 1000 });
        }
        found.push({ kind: "entry", key: "entry-" + entry.id, id: entry.id });
    }
    if (needle === "" && found.length > 0) {
        if (suggested)
            found.unshift({ kind: "suggestion", key: "suggestion" });
        found.push({ kind: "all", key: "all" });
    }
    return found;
}

// The next dictation from a row, that way, or -1.
function nextEntry(list, from, step) {
    for (var i = from + step; i >= 0 && i < list.length; i += step)
        if (list[i].kind === "entry")
            return i;
    return -1;
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { untyped: untyped, dayOf: dayOf, weekWords: weekWords, searched: searched, rows: rows, nextEntry: nextEntry };
