// Numbers of which only the digits that change roll (Common/RollingText.qml).
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir, load } = require("./shell.cjs");

const R = load("RollHelpers.js");
const read = relative => fs.readFileSync(path.join(shellDir, relative), "utf8");
const turning = (before, after) => (R.cells(before, after) || [])
    .filter(cell => cell.before !== cell.after).map(cell => `${cell.before}>${cell.after}@${cell.at}`);

test("only the characters that change roll, matched from the right", () => {
    assert.deepEqual(turning("16:58", "16:59"), ["8>9@4"]);
    assert.deepEqual(turning("16:59", "17:00"), ["6>7@1", "5>0@3", "9>0@4"]);
    assert.deepEqual(turning("9%", "10%"), [">1@0", "9>0@1"], "a digit the number didn't have comes in");
    assert.deepEqual(turning("100%", "99%"), ["1>@-1", "0>9@0", "0>9@1"], "and one it no longer has goes");
    assert.deepEqual(turning("9:59 AM", "10:00 AM"), [">1@0", "9>0@1", "5>0@3", "9>0@4"]);
});

test("what is no change of one number is simply there", () => {
    for (const [before, after] of [["50%", "50%"], ["—", "12°"], ["", "70%"], ["--", "40"], ["5", "Set location 1"]])
        assert.equal(R.cells(before, after), null, `${before} to ${after}`);
});

test("a number rolls up when it grows and down when it shrinks", () => {
    assert.equal(R.way("45%", "50%"), 1);
    assert.equal(R.way("50%", "45%"), -1);
    assert.equal(R.way("-5°", "-4°"), 1, "five below is colder than four below");
    assert.equal(R.way("1°", "-1°"), -1);
});

test("the time always rolls up, and nothing rolls every second or while a key is held", () => {
    const text = read("Common/RollingText.qml"), clock = read("Bar/Modules/Clock.qml");
    assert.match(clock, /RollingText \{[^}]*?way: 1/);
    assert.match(clock, /animateChange: !Settings\.modOpts\.clock\.seconds && !WallClock\.snapping/);
    assert.match(text, /const calm = now - changedAt > length;/);
    assert.match(text, /if \(animateChange && calm && visible && !Theme\.reducedMotion\)/);
    assert.match(text, /active: root\.rolling !== null/, "at rest it is one Text");
    assert.match(text, /textFormat: Text\.PlainText/);
    for (const file of ["Bar/Modules/Volume.qml", "Bar/Modules/Battery.qml", "Bar/Modules/Weather.qml", "OsdWindow.qml",
        "Popovers/Drawer/DrawerSliderRow.qml", "Popovers/Drawer/DrawerSessionFooter.qml"])
        assert.match(read(file), /RollingText \{/, file);
});
