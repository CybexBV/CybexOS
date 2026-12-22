// Three fingers on the touchpad take the overview with them: what
// desktop/hypr/input.lua tells the shell, and what Common/Overview.qml makes
// of it. nix/tests/screen-cover.nix swipes over a real (virtual) touchpad.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { shellDir, load } = require("./shell.cjs");
const { luaBinary } = require("./keybindings-support.cjs");

const H = load("OverviewHelpers.js");
const read = relative => fs.readFileSync(path.join(shellDir, relative), "utf8");
const overview = read("Common/Overview.qml");
const body = name => overview.match(new RegExp(`function ${name}\\([^)]*\\) \\{([^]*?)\\n    \\}`))[1];

test("it is as far open as the fingers are, and never further than open or closed", () => {
    assert.equal(H.swipeReach(0, 110), 0.5);
    assert.equal(H.swipeReach(0, 400), 1);
    assert.equal(H.swipeReach(0, -50), 0);
    assert.equal(H.swipeReach(1, -55), 0.75, "down from open");
});

test("a flick decides by its direction, a slow swipe by where it ends", () => {
    assert.equal(H.swipeOpens(0.1, 4, false), true);
    assert.equal(H.swipeOpens(0.9, -4, true), false);
    assert.equal(H.swipeOpens(0.5, 0, false), true, "half open was meant");
    assert.equal(H.swipeOpens(0.5, 0, true), false, "half closed too");
    assert.equal(H.swipeOpens(0.2, 0, false), false);
    assert.equal(H.swipeOpens(0.8, 0, true), true);
});

test("their speed is evened out over a touchpad's uneven steps", () => {
    let speed = 0;
    for (const moved of [0, 4, 1, 5, 2, 3, 4, 2, 3, 3, 4, 2])
        speed = H.swipeSpeed(speed, moved, 8);
    assert.ok(speed > 1.2 && speed < 2, `3 px every 8 ms is 1.7 reaches a second: ${speed}`);
    assert.equal(H.swipeSpeed(2, 5, 0), 2);
});

test("the wallpaper is there before the windows are halfway", () => {
    assert.equal(H.swipePresence(0), 0);
    assert.equal(H.swipePresence(0.6), 1);
    assert.ok(H.swipePresence(0.3) > 0.45 && H.swipePresence(0.3) < 0.55);
});

test("Hyprland tells the shell what the fingers do", () => {
    const binary = luaBinary();
    assert.ok(binary, "Lua is required: run these tests through nix develop");
    const result = spawnSync(binary, ["-"], { encoding: "utf8", input: `
local made, told = {}, {}
hl = { config = function() end, gesture = function(spec) if spec.action ~= "unset" then made[spec.direction] = spec.action end end,
  dispatch = function(value) told[#told + 1] = value end, dsp = { event = function(text) return text end } }
os.getenv = function() return nil end
dofile(${JSON.stringify(path.resolve(shellDir, "../hypr/input.lua"))})
made.up.start({ delta = { x = 0, y = -6 } })
made.up.update({ delta = { x = 1, y = -6.25 }, time_ms = 5120 })
made.up.finish({ cancelled = false, time_ms = 5300 })
made.down.start({})
made.down.finish({ cancelled = true, time_ms = 5400 })
print(table.concat(told, "|"))
` });
    assert.equal(result.status, 0, result.stderr);
    assert.equal(result.stdout.trim(), "cybexos-overview up|cybexos-overview move -6.25 5120|cybexos-overview end 5300"
        + "|cybexos-overview down|cybexos-overview cancel 5400");
});

test("four fingers pull the row of windows along, where Hyprland can do that", () => {
    const gestures = version => {
        const result = spawnSync(luaBinary(), ["-"], { encoding: "utf8", input: `
local made = {}
hl = { config = function() end, version = function() return ${JSON.stringify(version)} end, gesture = function(spec)
  if type(spec.action) == "string" and spec.action ~= "unset" then made[#made + 1] = spec.fingers .. " " .. spec.direction .. " " .. spec.action end
end }
os.getenv = function() return nil end
dofile(${JSON.stringify(path.resolve(shellDir, "../hypr/input.lua"))})
print(table.concat(made, "|"))
` });
        assert.equal(result.status, 0, result.stderr);
        return result.stdout.trim();
    };
    assert.equal(gestures("v0.57.2"), "3 horizontal workspace|4 horizontal scroll_move");
    assert.equal(gestures("0.56.2"), "3 horizontal workspace");
});

// Overview's own functions over a plain object.
function hold(open, options = {}) {
    const root = { open, gliding: false, swiping: false, held: false, swipeWay: "", swipeBase: 0, swipeTravel: 0,
        swipeSpeed: 0, swipeTime: 0, prepared: 0, prepare() { this.prepared++; },
        toggle() { this.open = !this.open; }, close() { this.open = false; } };
    const swipe = { value: 0, to: 0, speed: 0, moving: false, halt() { this.speed = 0; this.moving = false; },
        release(from, speed) { this.value = from; this.speed = speed; this.moving = this.value !== this.to; } };
    const guard = { restart() {}, stop() {} };
    const run = (name, names) => (...values) => new Function("root", "swipe", "swipeGuard", "Theme", "OverviewHelpers", "names",
        "values", `with (root) { return (function (${names}) {${body(name)}}).apply(null, values); }`)(root, swipe, guard,
        { reducedMotion: options.reducedMotion === true }, H, names, values);
    return { root, swipe, start: run("swipeStart", "way"), move: run("swipeMove", "up, time"), end: run("swipeEnd", "cancelled, time") };
}

test("let go, it finishes what was begun at the speed it had, or goes back", () => {
    const up = hold(false);
    up.start("up");
    assert.deepEqual([up.root.held, up.root.swiping, up.root.open, up.root.prepared], [true, true, false, 1],
        "it takes no key until they let go");
    for (let i = 1; i <= 10; i++)
        up.move(6, 1000 + i * 8);
    assert.ok(Math.abs(up.swipe.value - 60 / 220) < 1e-9);
    up.end(false, 1085);
    assert.equal(up.root.open, true, "a flick opens it");
    assert.equal(up.swipe.to, 1);
    assert.ok(up.swipe.speed > 2, "and it goes on as fast");
    assert.equal(up.root.held, false);

    const rested = hold(false);
    rested.start("up");
    rested.move(40, 1000);
    rested.end(false, 1500);
    assert.deepEqual([rested.root.open, rested.swipe.to, rested.swipe.speed], [false, 0, 0], "a small one goes back");

    const down = hold(true);
    down.start("down");
    assert.equal(down.swipe.value, 1);
    down.move(-120, 1000);
    down.end(false, 1500);
    assert.deepEqual([down.root.open, down.swipe.to], [false, 0]);

    const lost = hold(true);
    lost.start("down");
    lost.move(-150, 1000);
    lost.end(true, 1001);
    assert.deepEqual([lost.root.open, lost.swipe.to], [true, 1], "cancelled, it is as it was");
});

test("with Reduce motion, and up when it is open, the swipe is a switch", () => {
    const plain = hold(false, { reducedMotion: true });
    plain.start("up");
    plain.move(200, 1000);
    assert.equal(plain.root.swiping, false);
    plain.end(false, 1010);
    assert.equal(plain.root.open, true);
    const again = hold(true);
    again.start("up");
    again.end(false, 1010);
    assert.equal(again.root.open, false);
    const nothing = hold(false);
    nothing.start("down");
    nothing.end(false, 1010);
    assert.equal(nothing.root.open, false);
});
