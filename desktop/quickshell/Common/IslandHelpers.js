// What the clock's island shows at rest, and which message it shows next.
// No Qt in here, so tests/quickshell/island-helpers.test.cjs runs it in Node.

// A message is seen for at least this long before the next one takes its place.
var LEAST_SHOWN = 2000;

// Where everything beside the clock goes while the island is closed.
//
// `items`: [{ key, side, order, priority, text, small }]: -1 is left of the
// clock and 1 right of it, `order` counts from the clock out, `text` is the
// width of its words (0 for none) and `small` a number of a digit or two.
// `options`: { step, gap, room, texts, most }: the width of one mark, the room
// between it and its words, the room on each side of the clock, how many may
// have words, and how many marks a side holds before the least important ones
// fold into "+2".
//
// Gives { left, right, places, folded }: the width of each side, for each
// shown item { side, offset, width, text }, and what was folded on each side.
function rest(items, options) {
    var speaking = byPriority(items.filter(function (item) { return item.text > 0 && !item.small; }))
        .slice(0, options.texts).map(function (item) { return item.key; });
    var plan = { left: 0, right: 0, places: {}, folded: { left: [], right: [] } };
    [-1, 1].forEach(function (side) {
        var name = side < 0 ? "left" : "right";
        var row = items.filter(function (item) { return item.side === side; });
        var worded = row.filter(function (item) {
            return item.text > 0 && (item.small || speaking.indexOf(item.key) !== -1);
        }).map(function (item) { return item.key; });
        var shown = row, folded = [];
        if (row.length > options.most) {
            shown = byPriority(row).slice(0, options.most - 1);
            folded = row.filter(function (item) { return shown.indexOf(item) === -1; });
        }

        function widthOf(item) {
            return options.step + (worded.indexOf(item.key) !== -1 ? options.gap + item.text : 0);
        }
        function total() {
            return shown.reduce(function (sum, item) { return sum + widthOf(item); }, 0)
                + (folded.length ? options.step : 0);
        }
        // Words go first, then whole marks, the least important one each time.
        while (total() > options.room) {
            var last = byPriority(shown.filter(function (item) { return worded.indexOf(item.key) !== -1; })).pop();
            if (last) {
                worded = worded.filter(function (key) { return key !== last.key; });
            } else if (shown.length > 0) {
                var least = byPriority(shown).pop();
                shown = shown.filter(function (item) { return item !== least; });
                folded.push(least);
            } else {
                break;
            }
        }

        var offset = 0;
        shown.slice().sort(function (a, b) { return a.order - b.order; }).forEach(function (item) {
            var width = widthOf(item);
            plan.places[item.key] = { side: side, offset: offset, width: width, text: worded.indexOf(item.key) !== -1 };
            offset += width;
        });
        if (folded.length && options.room >= options.step) {
            plan.places["more-" + name] = { side: side, offset: offset, width: options.step, text: true };
            offset += options.step;
        }
        plan[name] = offset;
        plan.folded[name] = folded.map(function (item) { return item.key; });
    });
    return plan;
}

function byPriority(items) {
    return items.slice().sort(function (a, b) { return b.priority - a.priority || a.order - b.order; });
}

// The same words with every digit a zero: a clock that counts down keeps its
// width, and what is measured by it only changes with its length.
function shape(text) {
    return String(text || "").replace(/[0-9]/g, "0");
}

// The message the island shows, one at a time. `toasts` are the ones waiting
// on this screen, newest first, as Notifs keeps them: { key, sourceKey,
// critical }. `state` is { key, since, seen }: what is shown, since when, and
// what has been. Each is seen for LEAST_SHOWN at least, in the order they
// came; critical ones go first and come back until they are handled.
//
// Gives { key, since, seen, retire, wait }: what to show now, what is done
// with, and in how many milliseconds to ask again (0: not before a change).
function nextNotice(toasts, state, now) {
    var seen = (state.seen || []).filter(function (key) {
        return toasts.some(function (item) { return item.key === key; });
    });
    var current = toasts.find(function (item) { return item.key === state.key; }) || null;
    var fresh = toasts.filter(function (item) { return item !== current && seen.indexOf(item.key) === -1; });
    var next = fresh.filter(function (item) { return item.critical; }).pop() || fresh[fresh.length - 1] || null;
    var retire = [], wait = 0;

    function show(item) {
        current = item;
        if (seen.indexOf(item.key) === -1)
            seen = [item.key].concat(seen);
    }

    var since = state.since;
    if (next && current && current.sourceKey !== next.sourceKey && now - since < LEAST_SHOWN) {
        wait = LEAST_SHOWN - (now - since);
    } else if (next) {
        // One after another from the same source are one conversation: the
        // newest shows, the earlier ones are counted on it.
        if (current && current.sourceKey !== next.sourceKey)
            retire = group(toasts, current).filter(function (item) { return !item.critical; });
        if (current && current.sourceKey === next.sourceKey) {
            fresh.filter(function (item) { return item.sourceKey === next.sourceKey; }).forEach(function (item) {
                if (seen.indexOf(item.key) === -1)
                    seen = [item.key].concat(seen);
            });
            next = fresh.find(function (item) { return item.sourceKey === next.sourceKey; });
        }
        show(next);
        since = now;
        // Another one is waiting behind it.
        if (fresh.some(function (item) { return seen.indexOf(item.key) === -1; }))
            wait = LEAST_SHOWN;
    } else if (!current && toasts.length > 0) {
        // Only what was seen before is left: a critical one that still waits.
        show(toasts[0]);
        since = now;
    }
    return { key: current ? current.key : "", since: current ? since : 0, seen: seen,
        retire: retire.map(function (item) { return item.key; }), wait: wait };
}

function group(toasts, entry) {
    return toasts.filter(function (item) { return item.sourceKey === entry.sourceKey; });
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { LEAST_SHOWN: LEAST_SHOWN, rest: rest, shape: shape, nextNotice: nextNotice, group: group };
