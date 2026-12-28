const test = require("node:test");
const assert = require("node:assert/strict");
const { load } = require("./shell.cjs");

const H = load("OsdHelpers.js");
const plain = value => JSON.parse(JSON.stringify(value));

// `hyprctl devices -j` on a laptop with a keyboard plugged in.
const devices = (over = {}) => ({ mice: [], keyboards: [
    { name: "power-button", layout: "us,nl", variant: ",", active_layout_index: 0, active_keymap: "English (US)", capsLock: false, main: false },
    { name: "at-translated-set-2-keyboard", layout: "us,nl", variant: "intl,", active_layout_index: 0,
        active_keymap: "English (US, intl., with dead keys)", capsLock: false, main: true, ...over }
] });

test("the keyboard typed on says whether Caps Lock is on and which layout it uses", () => {
    assert.deepEqual(plain(H.keyboard(devices({ capsLock: true, active_layout_index: 1, active_keymap: "Dutch" }))), {
        name: "at-translated-set-2-keyboard", caps: true, index: 1, label: "Dutch",
        layouts: [{ layout: "us", variant: "intl" }, { layout: "nl", variant: "" }] });
    assert.equal(H.keyboard({ keyboards: [{ name: "x", main: false }] }), null);
    assert.equal(H.keyboard(null), null);
    assert.equal(H.keyboard({}), null);
});

test("the layouts stand beside each other under their own names", () => {
    const board = H.keyboard(devices({ active_layout_index: 1, active_keymap: "Dutch" }));
    assert.deepEqual(plain(H.layoutChoices(board, { "us:intl": "English (US, intl.)", nl: "Dutch" })),
        [{ label: "English (US, intl.)", on: false }, { label: "Dutch", on: true }]);
    // Before the catalogue has answered.
    assert.deepEqual(plain(H.layoutChoices(board, {})), [{ label: "US", on: false }, { label: "Dutch", on: true }]);
    assert.deepEqual(plain(H.layoutChoices(null, {})), []);
});

test("only a layout that really changed is news", () => {
    const name = "at-translated-set-2-keyboard";
    const second = H.keyboard(devices({ active_layout_index: 1 })), first = H.keyboard(devices());
    assert.equal(H.layoutSwitched(second, {}), true, "a new keyboard starts on its first");
    assert.equal(H.layoutSwitched(first, {}), false, "Hyprland repeats it after a reload");
    assert.equal(H.layoutSwitched(second, { [name]: 1 }), false);
    assert.equal(H.layoutSwitched(first, { [name]: 1 }), true);
    assert.equal(H.layoutSwitched(H.keyboard(devices({ layout: "us" })), { [name]: 1 }), false, "nothing to switch between");
    assert.equal(H.layoutSwitched(null, {}), false);
});

test("the media keys are answered by the player that changed", () => {
    const before = [{ key: "spotify", playing: true, state: "a" }, { key: "chrome", playing: false, state: "x" }];
    assert.equal(H.changedPlayer(before, before), null);
    assert.equal(H.changedPlayer(before, [before[0], { key: "chrome", playing: true, state: "y" }]).key, "chrome");
    assert.equal(H.changedPlayer(before, [{ key: "spotify", playing: false, state: "b" }, before[1]]).key, "spotify");
    assert.equal(H.changedPlayer(before, [...before, { key: "mpv", playing: true, state: "" }]).key, "mpv");
    assert.equal(H.changedPlayer(before, [...before, { key: "mpv", playing: false, state: "" }]), null, "it only came by");
    assert.equal(H.changedPlayer(before, []), null);
});

test("a lamp's own steps are its whole range", () => {
    assert.equal(H.lampLevel(1, 2), 0.5);
    assert.equal(H.lampLevel(0, 3), 0);
    assert.equal(H.lampLevel(300, 255), 1);
    assert.equal(H.lampLevel(-1, 3), -1);
    assert.equal(H.lampLevel(NaN, 3), -1);
    assert.equal(H.lampLevel(2, 0), -1);
});
