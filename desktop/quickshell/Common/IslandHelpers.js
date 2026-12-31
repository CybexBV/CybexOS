// What the clock's island shows at rest, and what it shows of what happens.
// No Qt in here, so tests/quickshell/island-helpers.test.cjs runs it in Node.

// Priority within the queue of cards and within the temporary lines.
// A line briefly replaces a card unless someone is working on it.
// What stays waits for an answer; the rest goes by itself.
// `lasts` is in milliseconds, where nothing else says how long.
var MOMENTS = [
    { kind: "reminder", place: "card", stays: true },
    { kind: "critical", place: "card", stays: true },
    { kind: "screenshot", place: "card", lasts: 7000 },
    { kind: "message", place: "card" },
    { kind: "dictation", place: "line" },
    { kind: "level", place: "line" },
    { kind: "workspace", place: "line", lasts: 1450 },
    { kind: "track", place: "line", lasts: 2450 },
    { kind: "headphones", place: "line", lasts: 2600 },
    { kind: "charger", place: "line", lasts: 2600 },
    { kind: "output", place: "line", lasts: 2600 }
];

// A card is seen for at least this long before the next one takes its place.
var LEAST_SHOWN = 2000;

function moment(kind) {
    return MOMENTS.find(function (item) { return item.kind === kind; }) || null;
}

function rank(kind) {
    var at = MOMENTS.findIndex(function (item) { return item.kind === kind; });
    return at < 0 ? MOMENTS.length : at;
}

function stays(kind) {
    var item = moment(kind);
    return item !== null && item.stays === true;
}

function lasts(kind) {
    var item = moment(kind);
    return item && item.lasts || 0;
}

// The most important of these; of two alike the one that came first. They are
// given newest first, as Notifs keeps them.
function winner(items) {
    var best = null;
    for (var i = items.length - 1; i >= 0; i--) {
        if (!best || rank(items[i].kind) < rank(best.kind))
            best = items[i];
    }
    return best;
}

// Which side of the clock each item is on and how far from it, from the
// person's own list (Settings.islandItems): { side, order } by id. Orders are
// ten apart, for an item that stands for several marks.
function sides(items) {
    var places = {};
    var clock = items.findIndex(function (item) { return item.id === "clock"; });
    items.forEach(function (item, index) {
        if (item.id !== "clock" && item.id !== "date")
            places[item.id] = { side: index < clock ? -1 : 1, order: Math.abs(index - clock) * 10 };
    });
    return places;
}

// Where everything beside the clock goes while the island is closed.
//
// `items`: [{ key, side, order, priority, text, small, keep }]: -1 is left of
// the clock and 1 right of it, `order` counts from the clock out, `text` is
// the width of its words (0 for none) and `small` a number of a digit or two.
// `keep` is a mark the person wants there always: it has its words, never
// folds to make place for a passing one and doesn't count towards `most`.
// Only a screen too narrow for all of it can take it away.
// `options`: { step, gap, room, texts, most }: the width of one mark, the room
// between it and its words, the room on each side of the clock, how many may
// have words, and how many marks a side holds before the least important ones
// fold into "+2".
//
// Gives { left, right, places, folded }: the width of each side, for each
// shown item { side, offset, width, text }, and what was folded on each side.
function rest(items, options) {
    var speaking = byPriority(items.filter(function (item) { return item.text > 0 && !item.small && !item.keep; }))
        .slice(0, options.texts).map(function (item) { return item.key; });
    var plan = { left: 0, right: 0, places: {}, folded: { left: [], right: [] } };
    [-1, 1].forEach(function (side) {
        var name = side < 0 ? "left" : "right";
        var row = items.filter(function (item) { return item.side === side; });
        var worded = row.filter(function (item) {
            return item.text > 0 && (item.small || item.keep || speaking.indexOf(item.key) !== -1);
        }).map(function (item) { return item.key; });
        var shown = row, folded = [];
        var passing = row.filter(function (item) { return !item.keep; });
        if (passing.length > options.most) {
            shown = row.filter(function (item) { return item.keep; })
                .concat(byPriority(passing).slice(0, options.most - 1));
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

// The card the island shows, one at a time. `cards` are the ones waiting on
// this screen, newest first: { key, sourceKey, kind }. `state` is { key, since,
// seen }: what is shown, since when, and what has been. Each is seen for
// LEAST_SHOWN at least, the most important first and then in the order they
// came; what stays comes back until it is answered.
//
// Gives { key, since, seen, retire, wait }: what to show now, what is done
// with, and in how many milliseconds to ask again (0: not before a change).
function nextNotice(cards, state, now) {
    var seen = (state.seen || []).filter(function (key) {
        return cards.some(function (item) { return item.key === key; });
    });
    var current = cards.find(function (item) { return item.key === state.key; }) || null;
    var fresh = cards.filter(function (item) { return item !== current && seen.indexOf(item.key) === -1; });
    var next = winner(fresh);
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
            retire = group(cards, current).filter(function (item) { return !stays(item.kind); });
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
    } else if (!current && cards.length > 0) {
        // Only what was seen before is left: what stays, or a card the wheel
        // went past.
        show(winner(cards));
        since = now;
    }
    return { key: current ? current.key : "", since: current ? since : 0, seen: seen,
        retire: retire.map(function (item) { return item.key; }), wait: wait };
}

// The card `by` places further among those that wait, in the order they would
// come by themselves: most important first, and then as they came in. It stops
// at both ends.
function beside(cards, key, by) {
    var order = pile(cards), at = order.indexOf(key);
    return at < 0 ? key : order[Math.max(0, Math.min(order.length - 1, at + by))];
}

function pile(cards) {
    return cards.map(function (item, index) { return { key: item.key, rank: rank(item.kind), index: index }; })
        .sort(function (a, b) { return a.rank - b.rank || b.index - a.index; })
        .map(function (item) { return item.key; });
}

function group(toasts, entry) {
    return toasts.filter(function (item) { return item.sourceKey === entry.sourceKey; });
}

// Only the specific occurrence dismissed by the user stays hidden.
// Keep Join within reach for five minutes after the scheduled start.
function nextEvent(events, now, minutes, dismissed) {
    if (!(minutes > 0))
        return null;
    var eligible = events.filter(function (event) {
        return !event.allDay && event.startMs <= now + minutes * 60000
            && event.startMs > now - 300000 && event.endMs > now
            && !dismissed.includes(eventKey(event));
    });
    return eligible.sort(function (a, b) { return a.startMs - b.startMs; })[0] || null;
}

function eventKey(event) {
    return JSON.stringify([event.calendarUid, event.uid || event.id || event.summary, event.startMs]);
}

// Screen captures are video sources too. Ordinary webcams are private
// inputs, but they do not mean the desktop itself is on display.
function screenSource(name, metadata) {
    var props = metadata || {};
    return /^(Screen|Screencast)$/i.test(props["media.role"] || "")
        || [name, props["application.name"], props["node.name"], props["media.name"]].some(function (value) {
            return /xdg-desktop-portal|^xdp[hwr]?(?:[-_ ]|$)|^screen(?:cast| share| capture)/i.test(value || "");
        });
}

// ---- the lines ------------------------------------------------------------

// What BlueZ calls a device that plays sound: "audio-headset", "audio-card".
function playsSound(icon) {
    return /audio|headset|headphone/.test(String(icon || ""));
}

// What changed in what one hears with, once it has settled. `before` and
// `after` are { phones: [{ id, name, battery }], output, label, glyph }: the
// wireless devices that are connected and where the sound goes. Headphones
// that connect take the sound with them a moment later, which is one thing
// that happened and not two: `greeted` is the one that was just told about, if
// any. Null: nothing worth a line.
function soundLine(before, after, greeted) {
    var come = after.phones.filter(function (phone) {
        return !before.phones.some(function (old) { return old.id === phone.id; });
    }).pop();
    if (come)
        return { kind: "headphones", glyph: "headphones", text: come.name, id: come.id,
            note: come.battery >= 0 ? come.battery + "%" : "" };
    if (!before.output || !after.output || before.output === after.output)
        return null;
    // BlueZ writes an address with colons, its sound output with underscores.
    if (greeted && after.output.indexOf(greeted.replace(/:/g, "_")) !== -1)
        return null;
    return { kind: "output", glyph: after.glyph, text: after.label, note: "" };
}

// The lines that wait, with this one: the same kind of news only once, its
// newest, and the most important first.
function queued(lines, line) {
    return lines.filter(function (item) { return item.kind !== line.kind; }).concat([line])
        .map(function (item, index) { return { item: item, index: index }; })
        .sort(function (a, b) { return rank(a.item.kind) - rank(b.item.kind) || a.index - b.index; })
        .map(function (entry) { return entry.item; });
}

// Read the most colourful opaque pixel from the little RGBA cover sample.
// Ignore transparent padding and keep a neutral cover neutral.
function coverTone(pixels) {
    var best = null, strongest = -1;
    for (var i = 0; i + 3 < pixels.length; i += 4) {
        if (pixels[i + 3] < 128)
            continue;
        var r = pixels[i], g = pixels[i + 1], b = pixels[i + 2];
        var chroma = Math.max(r, g, b) - Math.min(r, g, b);
        if (chroma > strongest) {
            strongest = chroma;
            best = [r, g, b];
        }
    }
    return best;
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { nextEvent: nextEvent, eventKey: eventKey, screenSource: screenSource, MOMENTS: MOMENTS, LEAST_SHOWN: LEAST_SHOWN, moment: moment, rank: rank, stays: stays,
        lasts: lasts, winner: winner, sides: sides, rest: rest, shape: shape, nextNotice: nextNotice, beside: beside, pile: pile,
        group: group, playsSound: playsSound, soundLine: soundLine, queued: queued, coverTone: coverTone };
