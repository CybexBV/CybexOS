// Which characters of a number roll (RollingText.qml). Kept free of Qt APIs so
// tests/quickshell/rolling-text.test.cjs can run it under Node.

function value(text) {
    var found = String(text).match(/-?\d+(?:\.\d+)?/);
    return found ? Number(found[0]) : NaN;
}

// 1 when the number grew, and the new digits come up from below; -1 when it
// shrank.
function way(before, after) {
    return value(after) < value(before) ? -1 : 1;
}

// The characters of `after`, each with the one it takes the place of ("" for
// none) and its index, matched from the right as numbers grow to the left. A
// character `after` no longer has comes with a negative index. Null when this
// is no change of one number: a dash that became a reading is simply there.
function cells(before, after) {
    var from = String(before), to = String(after);
    if (from === to || !/\d/.test(from) || !/\d/.test(to) || Math.abs(from.length - to.length) > 2)
        return null;
    var list = [];
    for (var back = 1; back <= Math.max(from.length, to.length); back++)
        list.unshift({ before: from.charAt(from.length - back), after: to.charAt(to.length - back),
            at: to.length - back });
    return list;
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { way: way, cells: cells };
