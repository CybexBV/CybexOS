// The arithmetic of the blocked bar (LevelBlocks.qml). Keep this file free of
// Qt APIs so tests/quickshell/level-blocks.test.cjs runs it under Node.

// One square for each press of the volume and brightness keys (5 %).
var COUNT = 20;

// A length in whole pixels of a screen of `ratio`, given back in the shell's
// own units; never less than one pixel.
function pixels(length, ratio) {
    var scale = ratio > 0 ? ratio : 1;
    return Math.max(1, Math.round(length * scale)) / scale;
}

// How many squares are lit: any level above nothing lights at least one.
function lit(value) {
    var level = Number(value);
    if (!(level > 0))
        return 0;
    return Math.max(1, Math.min(COUNT, Math.round(level * COUNT)));
}

// A level kept in range and to whole percents, as the readout beside it.
function held(value, least) {
    var level = Math.max(0, Math.min(1, Number(value) || 0));
    return Math.max(least || 0, Math.round(level * 100) / 100);
}

// One step further, onto the squares: from 47 % up is 50 %, down is 45 %.
function stepped(value, by) {
    var size = Math.abs(by), level = Number(value) || 0;
    if (!(size > 0))
        return level;
    var at = level / size;
    return Math.max(0, Math.min(1, (by > 0 ? Math.floor(at + 1.001) : Math.ceil(at - 1.001)) * size));
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { COUNT: COUNT, pixels: pixels, lit: lit, held: held, stepped: stepped };
