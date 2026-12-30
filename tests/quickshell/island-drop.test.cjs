// Settings drips out of the clock's island and goes back into it: the drop's
// path (IslandDropHelpers.js) and what Hyprland leaves out meanwhile
// (island_drop.lua). docs/shell-states.md, Island, describes it.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { shellDir, load } = require("./shell.cjs");
const { luaBinary } = require("./keybindings-support.cjs");

const Drops = load("IslandDropHelpers.js");
const hypr = path.resolve(shellDir, "../hypr");
const read = name => fs.readFileSync(path.join(shellDir, name), "utf8");

const ISLAND = { x: 1280, left: 110, right: 110, depth: 34 };
const PLACES = {
    "a large screen": Drops.placeOf(720, 331, 1120, 817, 1440, false),
    "a small screen": Drops.placeOf(80, 54, 1120, 730, 800, false),
    "off to one side": Drops.placeOf(164, 287, 1120, 817, 1440, false),
    "a narrow window": Drops.placeOf(1040, 400, 480, 400, 1440, false)
};
const FRAME = 1 / 60;

// Runs until it is done; `each` sees every frame.
function run(state, place, each = () => {}, seconds = 3) {
    let time = 0;
    for (; !state.done && time < seconds; time += FRAME) {
        Drops.advance(state, ISLAND, place, FRAME);
        each(Drops.picture(state, ISLAND, place), state);
    }
    return time;
}
function out(place) {
    const state = Drops.start("out", ISLAND, place, 1);
    state.mapped = true;
    return state;
}
// The window's own size and place, or none of it.
const whole = place => ({ x: 0, y: 0, width: 2 * place.half, height: place.far - place.near });
function inside(cut, shape, place) {
    if (cut.width <= 0 || cut.height <= 0) return true;
    const left = place.x - place.half + cut.x, near = place.near + cut.y, slack = 0.01;
    return left >= shape.x - shape.half - slack && left + cut.width <= shape.x + shape.half + slack
        && near >= shape.near - slack && near + cut.height <= shape.far + slack;
}

for (const [name, place] of Object.entries(PLACES)) {
    test(`${name}: it falls into the window's place without passing it`, () => {
        const state = out(place);
        const took = run(state, place, shape => {
            assert.ok(shape.far <= place.far + 0.5 && shape.near <= place.near + 0.5 && shape.half <= place.half + 0.5);
            assert.ok(shape.half > 0 && shape.far > shape.near && shape.radius > 0);
        });
        assert.ok(state.done && took > 0.4 && took < 1.1, String(took));
        assert.ok(Drops.off(state, place) < 0.5);
        const last = Drops.picture(state, ISLAND, place), cut = Drops.cut(last, place, false);
        assert.ok(last.link < 0.01);
        assert.ok(Math.abs(cut.width - 2 * place.half) < 1 && Math.abs(cut.height - (place.far - place.near)) < 1);
    });

    test(`${name}: the window shows only inside the shape, and only once that is solid`, () => {
        let seen = 0;
        const check = shape => {
            const cut = Drops.cut(shape, place, false);
            assert.ok(inside(cut, shape, place));
            if (shape.reveal > 0) {
                seen++;
                assert.ok(shape.tone > 0.999, `tone ${shape.tone}`);
                // Clear no sooner than the window begins.
                assert.ok(shape.from >= shape.inset && shape.to >= shape.from);
            } else {
                assert.equal(cut.width * cut.height, 0);
            }
        };
        const state = out(place);
        run(state, place, check);
        assert.ok(seen > 5);
    });

    test(`${name}: going back, the shape stays over the window until that has gone`, () => {
        const state = Drops.start("in", ISLAND, place, 1);
        const first = Drops.picture(state, ISLAND, place);
        assert.deepEqual({ ...Drops.cut(first, place, false) }, whole(place));
        assert.deepEqual([first.reveal, first.inset, first.link], [1, 0, 0]);
        let closed = 0;
        // The window is late to go, and nothing gives it away.
        for (let time = 0; time < 0.3; time += FRAME) {
            Drops.advance(state, ISLAND, place, FRAME);
            const shape = Drops.picture(state, ISLAND, place);
            assert.ok(inside(whole(place), shape, place));
            if (!closed && shape.reveal <= 0) closed = time + FRAME;
        }
        assert.ok(closed > 0.03 && closed < 0.1, String(closed));
        assert.ok(!state.done && state.near.at < place.near, "it reaches for the island meanwhile");
        state.mapped = false;
        const took = run(state, place, shape => assert.equal(shape.reveal, 0));
        assert.ok(state.done && took < 0.8, String(took));
        assert.ok(state.pace > 0, "the island swallows");
    });
}

test("it waits for a window that is late", () => {
    const place = PLACES["a large screen"], state = Drops.start("out", ISLAND, place, 1);
    run(state, place, shape => assert.equal(shape.reveal, 0), 1.5);
    assert.ok(!state.done && Drops.off(state, place) < 0.5);
    state.mapped = true;
    assert.ok(run(state, place) < 0.3 && state.done);
});

test("turned round halfway it goes on from where it is, both ways", () => {
    const place = PLACES["a large screen"];
    for (const turn of [0.05, 0.15, 0.25, 0.4]) {
        const state = out(place);
        let before = null;
        const smooth = shape => {
            // No jump: less than the fastest it ever moves in a frame.
            if (before) assert.ok(Math.abs(shape.far - before.far) < 130 && Math.abs(shape.half - before.half) < 80);
            assert.ok(inside(Drops.cut(shape, place, false), shape, place));
            before = shape;
        };
        run(state, place, smooth, turn);
        state.way = "in";
        run(state, place, (shape, now) => { smooth(shape); if (shape.reveal <= 0) now.mapped = false; }, turn);
        state.way = "out";
        state.mapped = true;
        run(state, place, smooth);
        assert.ok(state.done && Drops.off(state, place) < 0.5, String(turn));
    }
});

test("the neck snaps once, on the way out, however little room there is", () => {
    for (const near of [44, 60, 200, 700]) {
        const place = Drops.placeOf(720, near, 1120, 500, 1440, false), state = out(place);
        let snaps = 0, joined = true, least = 0;
        run(state, place, (shape, now) => {
            if (joined && !now.joined) snaps++;
            joined = now.joined;
            least = Math.min(least, now.pace);
        });
        assert.equal(snaps, 1, String(near));
        assert.ok(least < -50, "the island springs back");
        assert.ok(Drops.reach(ISLAND, place, 1) <= 150);
    }
});

test("the island comes to rest", () => {
    const state = { sway: 0, pace: 230 };
    let most = 0, time = 0;
    for (; (state.sway || state.pace) && time < 3; time += FRAME) {
        Drops.rock(state, FRAME);
        most = Math.max(most, state.sway);
    }
    assert.ok(time < 1 && most > 2 && most < 9, `${time} ${most}`);
});

test("a bottom bar mirrors it", () => {
    const place = Drops.placeOf(720, 292, 1120, 817, 1440, true);
    assert.deepEqual({ ...place }, { x: 1280, half: 560, near: 331, far: 1148 });
    // The part near the island is the window's lower one.
    const shape = { x: 1280, half: 560, near: 0, far: 731, inset: 0, reveal: 1 };
    assert.deepEqual({ ...Drops.cut(shape, place, true) }, { x: 0, y: 417, width: 1120, height: 400 });
    assert.deepEqual({ ...Drops.cut(shape, place, false) }, { x: 0, y: 0, width: 1120, height: 400 });
});

test("only a place on a screen that is there counts", () => {
    const screens = [{ name: "DP-1", height: 1440 }];
    assert.equal(Drops.parsePlace("DP-1 720 331 1120 817\n", screens, false).place.near, 331);
    for (const text of ["", "ready", "DP-2 720 331 1120 817", "DP-1 720 331 1120", "DP-1 a b c d", "DP-1 1 1 0 0"])
        assert.equal(Drops.parsePlace(text, screens, false), null, text);
});

// ---- island_drop.lua ---------------------------------------------------------------

function lua(body) {
    const binary = luaBinary();
    assert.ok(binary, "Lua is required: run these tests through nix develop");
    const result = spawnSync(binary, ["-"], { encoding: "utf8", input: `
package.path = ${JSON.stringify(hypr)} .. "/?.lua;" .. package.path
rules, timers, sent, animated, active = {}, {}, {}, true, nil
local function switch(entry) entry.set_enabled = function(self, on) self.on = on end; return entry end
settings = { mapped = true, initial_title = "Cybex OS Settings", at = { x = 2640, y = 331 }, size = { x = 1120, y = 817 },
  fullscreen = 0, hidden = false, visible = true, workspace = { active = true }, monitor = { name = "DP-1", x = 1920, y = 0 } }
other = { mapped = true, initial_title = "Cybex OS Settings - Firefox" }
windows = { other, settings }
hl = { get_config = function() return animated end, get_windows = function() return windows end, get_active_window = function() return active end,
  window_rule = function(rule) rule.on = true; rules[#rules + 1] = switch(rule); return rule end,
  timer = function(call, spec) local timer = switch({ call = call, spec = spec, on = true }); timers[#timers + 1] = timer; return timer end,
  dispatch = function(what) sent[#sent + 1] = what end,
  dsp = { event = function(name) return "event " .. name end, window = { close = function() return "close" end } } }
drop = require("island_drop")
${body}` });
    assert.equal(result.status, 0, result.stderr);
    return result.stdout.trim().split("\n");
}

test("the window is bare from begin() until landed(), with one rule for good", () => {
    assert.deepEqual(lua(`
print(drop.bare(settings), drop.begin(), drop.bare(settings), drop.bare(other), rules[1].on)
print(rules[1].no_anim, rules[1].no_shadow, rules[1].no_blur, rules[1].border_size, rules[1].match.initial_title)
print(drop.landed(), drop.bare(settings), rules[1].on, timers[1].on)
print(drop.begin(), #rules, rules[1].on)`), [
        "false\tready\ttrue\tfalse\ttrue",
        "true\ttrue\ttrue\t0\t^Cybex OS Settings$",
        "ready\tfalse\tfalse\tfalse",
        "ready\t1\ttrue"
    ]);
});

test("a shell that stops halfway leaves no bare window", () => {
    assert.deepEqual(lua(`
drop.begin(); timers[1].call()
print(timers[1].spec.type, timers[1].spec.timeout, drop.bare(settings), rules[1].on)
drop.begin(); package.loaded["island_drop"] = nil; require("island_drop"); print(timers[2].on)`),
    ["oneshot\t4000\tfalse\tfalse", "false"]);
});

test("where animations are off it opens as any other window", () => {
    assert.deepEqual(lua(`animated = false; print("<" .. drop.begin() .. ">", #rules, #timers)`), ["<>\t0\t0"]);
});

test("a place is said from its screen's corner, and only for a window in sight", () => {
    assert.deepEqual(lua(`
print(drop.place())
for _, change in ipairs({ { "fullscreen", 1 }, { "hidden", true }, { "visible", false }, { "mapped", false }, { "workspace", { active = false } } }) do
  local was = settings[change[1]]; settings[change[1]] = change[2]; print(change[1] .. "<" .. drop.place() .. ">"); settings[change[1]] = was
end
windows = { other }; print("<" .. drop.place() .. ">")`),
    ["DP-1 720 331 1120 817", "fullscreen<>", "hidden<>", "visible<>", "mapped<>", "workspace<>", "<>"]);
});

test("closing the window in use leaves Settings to the shell, once that has shown it can", () => {
    assert.deepEqual(lua(`
active = settings; drop.close()
drop.begin(); drop.landed(); drop.close()
active = other; drop.close(); active = nil; drop.close()
print(table.concat(sent, ","))`), ["close,event cybexos-settings-close,close,close"]);
});

test("the light of a new window plays as it lands, not under the shape", () => {
    assert.deepEqual(lua(`
local played = 0
package.loaded["window_light"] = { opened = function(entry) if not drop.bare(entry) then played = played + 1 end end }
drop.begin(); package.loaded["window_light"].opened(settings); print(played)
drop.landed(); print(played); drop.landed(); print(played)`), ["0", "1", "1"]);
    assert.match(fs.readFileSync(path.join(hypr, "window_light.lua"), "utf8"), /drop\.bare\(window\)/);
});

// ---- how it hangs together -----------------------------------------------------------

test("Settings asks for the drop, and its layer never goes once it was used", () => {
    assert.match(read("SettingsWindow.qml"), /fromIsland: true/);
    assert.match(read("shell.qml"), /IslandDropWindow \{\}/);
    // No island in sight, reduced motion, game mode or a software renderer: it
    // opens as any other window.
    assert.match(read("Common/IslandDrop.qml"),
        /if \(!item \|\| Theme\.reducedMotion \|\| GameMode\.active \|\| !item\.drawable [^]*?!Island\.inView\(name\) \|\| Island\.authenticating\(name\)\)\s*return null;/);
    assert.match(read("Bar/ClockIsland.qml"),
        /drawable: GraphicsInfo\.api !== GraphicsInfo\.Software && GraphicsInfo\.api !== GraphicsInfo\.Unknown/);
    // Hyprland hands the keyboard to what is under the pointer when a layer goes.
    assert.match(read("IslandDropWindow.qml"), /visible: IslandDrop\.used\n/);
    assert.equal([...read("Common/IslandDrop.qml").matchAll(/\bused = /g)].length, 1);
    const config = fs.readFileSync(path.join(hypr, "hyprland.lua"), "utf8");
    assert.match(config, /"window_flight", "island_drop", "window_light"/);
    assert.match(fs.readFileSync(path.join(hypr, "looknfeel.lua"), "utf8"), /qs-\(bar\|bar-popout\|island-drop\|/);
});
