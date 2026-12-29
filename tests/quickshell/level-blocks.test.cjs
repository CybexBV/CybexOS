// The blocked bar (Common/LevelBlocks, owner's design of 2026-12-29): twenty
// exact squares with sharp corners, one for every press of the keys. What it
// looks like and does is driven for real in tests/control-center.py.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir, load } = require("./shell.cjs");

const B = load("LevelBlocks.js");
const read = name => fs.readFileSync(path.join(shellDir, name), "utf8");

test("one press of a volume or brightness key is one square", () => {
    assert.equal(B.COUNT, 20);
    for (let percent = 0; percent <= 100; percent += 5)
        assert.equal(B.lit(percent / 100), percent / 5, `${percent} %`);
    assert.equal(B.lit(0.01), 1, "anything above nothing shows");
    assert.equal(B.lit(1.5), 20);
    for (const nothing of [0, -1, NaN, undefined])
        assert.equal(B.lit(nothing), 0);
    // A step lands on the squares, from wherever the level was.
    assert.deepEqual([[0.47, 0.05], [0.47, -0.05], [0.5, 0.05], [0.5, -0.05], [0.98, 0.05], [0.02, -0.05]]
        .map(([value, by]) => Math.round(B.stepped(value, by) * 100)), [50, 45, 55, 45, 100, 0]);
    assert.equal(B.held(0, 0.01), 0.01, "a screen never goes black");
    assert.equal(B.held(0.4567, 0), 0.46, "whole percents, as the number beside it");
});

test("a square and the space beside it are whole pixels at every scale", () => {
    for (const ratio of [1, 1.25, 1.5, 1.6, 1.75, 2, 2.5]) {
        for (const length of [3, 9, 10, 14]) {
            const pixels = B.pixels(length, ratio) * ratio;
            assert.ok(Math.abs(pixels - Math.round(pixels)) < 1e-9, `${length} at ${ratio}: ${pixels}`);
            assert.ok(Math.abs(pixels - length * ratio) <= 0.5);
        }
    }
    assert.equal(B.pixels(0.2, 1), 1, "never nothing");
    assert.equal(B.pixels(10, 0), 10, "a window that does not say yet");
});

test("the squares are sharp, and drawn in the shell's own ink", () => {
    const blocks = read("Common/LevelBlocks.qml");
    assert.match(blocks, /width: root\.side\s*height: root\.side\s*radius: 0\s*antialiasing: false/);
    assert.match(blocks, /color: !on \? root\.track : root\.dimmed \? root\.rest : root\.ink/);
    assert.match(blocks, /ink: Theme\.textHi\s*property color rest: Theme\.textFaint\s*property color track: Theme\.hairline/);
    // In the clock's line, the menu bar's own.
    assert.match(read("Common/OsdLevel.qml"), /ink: small \? Theme\.barTextHi : Theme\.textHi/);
    assert.doesNotMatch(blocks, /Theme\.(accent|red\b|redText|barAccent)/, "no accent, and no red in front");
    // The screen's own pixels, not the display's rounded scale.
    assert.match(blocks, /root\.QsWindow\.window/);
});

test("volume and brightness have it everywhere, and nothing else does", () => {
    const users = [];
    const walk = dir => {
        for (const entry of fs.readdirSync(path.join(shellDir, dir), { withFileTypes: true })) {
            const name = path.join(dir, entry.name);
            if (entry.isDirectory())
                walk(name);
            else if (name.endsWith(".qml") && /\bLevelBlocks \{/.test(read(name)))
                users.push(name);
        }
    };
    walk(".");
    assert.deepEqual(users.sort(), ["Common/OsdLevel.qml", "Popovers/Drawer/LevelRow.qml", "Settings/DesktopPreview.qml"]);
});
