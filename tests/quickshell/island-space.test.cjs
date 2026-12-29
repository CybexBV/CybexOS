const test = require("node:test");
const assert = require("node:assert/strict");
const { load, shellDir } = require("./shell.cjs");

// When windows get the strip beside the island: only where nothing they draw
// would lie under it.
const S = load("IslandSpaceHelpers.js");

const island = { left: 800, right: 1120, depth: 30 };
const options = { top: 0, workspace: 1, strip: 38, island };
const win = (extra = {}) => ({ address: "0x1", class: "app", at: [10, 48], size: [1900, 1000], floating: false, mapped: true, hidden: false, workspace: { id: 1 }, ...extra });

test("what lies under the island is measured as if the strip were given away", () => {
    assert.deepEqual(JSON.parse(JSON.stringify(S.under([win()], options))),
        [{ address: "0x1", appClass: "app", x: 790, width: 320, height: 20, windowWidth: 1900, windowHeight: 1000 }]);
    // The same window once it has the strip gives the same answer.
    assert.deepEqual(S.under([win({ at: [10, 10] })], { ...options, strip: 0 }), S.under([win()], options));
});

test("only tiled windows of this workspace that reach under it count", () => {
    for (const extra of [{ floating: true }, { mapped: false }, { hidden: true }, { workspace: { id: 2 } },
        { at: [10, 500] }, { at: [1130, 48], size: [700, 1000] }, { at: [10, 48], size: [780, 1000] }])
        assert.deepEqual(S.under([win(extra)], options).length, 0, JSON.stringify(extra));
    const halves = S.under([win({ at: [10, 48], size: [945, 1000] }), win({ address: "0x2", at: [965, 48], size: [945, 1000] })], options);
    assert.deepEqual(halves.map(item => [item.x, item.width]), [[790, 155], [0, 155]]);
});

test("a terminal's first line is always in use", () => {
    for (const name of ["kitty", "Alacritty", "com.mitchellh.ghostty", "foot", "org.kde.konsole", "org.gnome.Ptyxis"])
        assert.ok(S.terminal(name), name);
    for (const name of ["google-chrome", "steam", "stoat", "", undefined])
        assert.ok(!S.terminal(name), String(name));
});

function picture(width, height, paint) {
    const data = new Uint8ClampedArray(width * height * 4);
    for (let y = 0; y < height; y++)
        for (let x = 0; x < width; x++)
            data.set([...paint(x, y), 255], (y * width + x) * 4);
    return S.empty(data, width, height);
}

test("one colour, a slow gradient down and a line across are empty; words are not", () => {
    assert.ok(picture(320, 20, () => [30, 30, 34]));
    assert.ok(picture(320, 20, (x, y) => [30 + y * 4, 30, 34]));
    assert.ok(picture(320, 20, (x, y) => y === 19 ? [90, 90, 90] : [30, 30, 34]));
    assert.ok(picture(320, 20, (x, y) => y === 7 || y === 8 ? [90, 90, 90] : [30, 30, 34]), "in the middle, too");
    assert.ok(picture(320, 20, (x, y) => y < 2 ? [90, 90, 90] : [30, 30, 34]), "the window's own edge");
    assert.ok(!picture(320, 20, (x, y) => y < 8 ? [0, 0, 0] : [31, 31, 31]), "a wide field that starts there");
    assert.ok(picture(320, 20, x => [30 + x % 3, 31, 34]), "noise nobody sees");
    assert.ok(!picture(320, 20, (x, y) => y > 6 && y < 13 && x > 100 && x < 160 && x % 4 < 2 ? [220, 220, 220] : [30, 30, 34]), "a word");
    assert.ok(!picture(320, 20, x => x < 160 ? [30, 30, 34] : [70, 70, 80]), "the edge of a tab");
    assert.ok(!S.empty([], 0, 0), "nothing seen is not empty");
    assert.ok(!S.empty(new Uint8ClampedArray(320 * 20 * 4), 320, 20), "nor is a picture that never came");
});

test("the picture is read at its own size, at every scale of the screen", () => {
    const reader = require("node:fs").readFileSync(require("node:path").join(shellDir, "Bar/IslandSpace.qml"), "utf8").match(/Canvas \{[^]*$/)[0];
    // A Canvas holds as much as it is large; a grabbed picture is as sharp as the screen.
    assert.match(reader, /width: patch\.width\s+height: patch\.height/);
    assert.match(reader, /drawImage\(url, 0, 0, width, height\)/);
});

test("a workspace gets the strip after two clear looks and loses it at once", () => {
    let memory = S.look(null, true, 1000);
    assert.deepEqual([memory.free, memory.again], [false, S.SURE]);
    memory = S.look(memory, true, 1000 + S.SURE);
    assert.deepEqual([memory.free, memory.again], [true, 0]);
    assert.equal(S.look(memory, true, 9999).free, true);
    memory = S.look(memory, false, 10000);
    assert.equal(memory.free, false);
    memory = S.look(memory, true, 10100);
    assert.deepEqual([memory.free, memory.again], [false, S.FIRST_WAIT - 100], "not straight back");
});

test("one that keeps changing its mind waits longer, up to five minutes", () => {
    let memory = null, now = 0;
    const waits = [];
    for (let turn = 0; turn < 9; turn++) {
        while (!(memory && memory.free)) {
            memory = S.look(memory, true, now);
            now += memory.again;
        }
        memory = S.look(memory, false, now);
        waits.push(memory.until - now);
    }
    assert.deepEqual(waits.slice(0, 3), [8000, 16000, 32000]);
    assert.equal(waits.at(-1), S.LONGEST_WAIT);
    now += 3 * S.LONGEST_WAIT;
    memory = S.look({ ...memory, free: true }, false, now);
    assert.equal(memory.until - now, S.FIRST_WAIT, "a quiet time later it starts over");
});
