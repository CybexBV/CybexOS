// Pure launcher selection math shared by QML and Node tests. Keeping the
// empty-list behavior here avoids sprinkling modulo and clamp edge cases
// through the keyboard handler.

function countFor(value) {
    return Math.max(0, Math.floor(Number(value) || 0));
}

function clampSelection(selected, count) {
    var length = countFor(count);
    if (length === 0)
        return 0;
    return Math.max(0, Math.min(length - 1, Math.floor(Number(selected) || 0)));
}

function wrapSelection(selected, count, offset) {
    var length = countFor(count);
    if (length === 0)
        return 0;
    var current = clampSelection(selected, length);
    var next = current + Math.floor(Number(offset) || 0);
    return ((next % length) + length) % length;
}

function pageSelection(selected, count, offset) {
    var length = countFor(count);
    if (length === 0)
        return 0;
    var current = clampSelection(selected, length);
    return clampSelection(current + Math.floor(Number(offset) || 0), length);
}

// A grid under headings, as the lines a list draws: { section, first, count }
// is up to `columns` tiles, and the first line of a group has `heading` set.
function tileLines(items, columns) {
    var lines = [];
    var section = null;
    for (var i = 0; i < items.length; i++) {
        var line = lines[lines.length - 1];
        if (items[i].section !== section || line.count === columns) {
            lines.push({ section: items[i].section, first: i, count: 0, heading: items[i].section !== section });
            section = items[i].section;
            line = lines[lines.length - 1];
        }
        line.count++;
    }
    return lines;
}

function lineOf(lines, index) {
    var low = 0;
    var high = lines.length - 1;
    while (low < high) {
        var middle = Math.ceil((low + high) / 2);
        if (lines[middle].first <= index)
            low = middle;
        else
            high = middle - 1;
    }
    return low;
}

// Where an arrow goes from `index`. Up and down keep the column, or take the
// last tile of a shorter line; left and right go on to the next line. The
// edges hold, so a held key ends where the eye expects it.
function moveInTiles(lines, index, across, down) {
    if (lines.length === 0)
        return 0;
    var last = lines[lines.length - 1];
    var total = last.first + last.count;
    if (across !== 0)
        return clampSelection(clampSelection(index, total) + across, total);
    var at = lineOf(lines, clampSelection(index, total));
    var column = index - lines[at].first;
    var to = Math.max(0, Math.min(lines.length - 1, at + down));
    return to === at ? index : lines[to].first + Math.min(column, lines[to].count - 1);
}

var exported = {
    tileLines: tileLines,
    lineOf: lineOf,
    moveInTiles: moveInTiles,
    clampSelection: clampSelection,
    wrapSelection: wrapSelection,
    pageSelection: pageSelection
};

if (typeof module !== "undefined" && module.exports)
    module.exports = exported;
