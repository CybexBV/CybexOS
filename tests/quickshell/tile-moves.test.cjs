// Tiles that move together: what tile_moves.lua and M.move in workspaces.lua
// ask of Hyprland and of the titlebars plugin, the keys for it, and the
// plugin's own arithmetic, taken from titlebars-native-057.patch and compiled
// here. nix/tests/tiling-moves.py moves real windows.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { shellDir } = require("./shell.cjs");
const { luaBinary } = require("./keybindings-support.cjs");

const hypr = path.resolve(shellDir, "../hypr");
const read = name => fs.readFileSync(path.join(hypr, name), "utf8");
const patch = read("titlebars-native-057.patch");

// A file the patch adds, as the plugin compiles it.
function added(name) {
    const from = patch.indexOf(`+++ b/${name}\n`);
    assert.ok(from >= 0, name);
    const to = patch.indexOf("\n--- /dev/null", from);
    return patch.slice(from, to < 0 ? undefined : to).split("\n").slice(2)
        .filter(line => line.startsWith("+")).map(line => line.slice(1)).join("\n");
}

function lua(driver) {
    const binary = luaBinary();
    assert.ok(binary, "Lua is required: run these tests through nix develop");
    const result = spawnSync(binary, ["-"], { encoding: "utf8", input: driver });
    assert.equal(result.status, 0, result.stderr);
    return result.stdout;
}

// tile_moves.lua with an `hl` double: `asked` holds what the plugin was asked
// and `sent` what Hyprland was told, both in one order in `log`.
function moves(body, before = "") {
    return lua(`
package.path = ${JSON.stringify(hypr)} .. "/?.lua;" .. package.path
local log, listeners, plugins, answer, removed = {}, {}, { { name = "hyprbars" } }, true, 0
local bars = { moves = function(spec) log[#log + 1] = spec.how .. " " .. spec.window.address return answer end }
local shown = { id = 1, active = true, tiled_layout = "dwindle" }
local function tile(address, x, y, w, h, extra)
  local window = { address = address, at = { x = x, y = y }, size = { x = w, y = h }, workspace = shown, floating = false, fullscreen = 0, mapped = true }
  for key, value in pairs(extra or {}) do window[key] = value end
  return window
end
local windows = { tile("0xa", 10, 10, 600, 700), tile("0xb", 620, 10, 600, 340), tile("0xc", 620, 360, 600, 350) }
local active, result = windows[1], { ok = true }
hl = { get_loaded_plugins = function() return plugins end, plugin = { hyprbars = bars },
  get_active_window = function() return active end, get_windows = function() return windows end,
  dispatch = function(value) log[#log + 1] = value return result end,
  dsp = { layout = function(message) return "layout " .. message end,
    window = { swap = function(spec) return "swap " .. spec.direction .. " " .. spec.window.address end } },
  on = function(event, action) listeners[event] = action return { remove = function() removed = removed + 1 end } end }
local function did() local text = table.concat(log, "|") log = {} return text end
${before}
local m = require("tile_moves")
${body}`);
}

test("a tile is pushed in as it opens and out before it goes", () => {
    moves(`
listeners["window.open"](windows[1]); listeners["window.close"](windows[2])
assert(did() == "in 0xa|out 0xb")
assert(m.along(windows[3]) and did() == "along 0xc")
assert(not m.opened(nil) and did() == "")
-- A reload replaces the listeners rather than adding to them.
package.loaded.tile_moves = nil; require("tile_moves")
assert(removed == 2 and #__cybexos_tile_moves.subscriptions == 2)`);
});

test("Super+Shift+arrow trades places, and then lifts the one in use", () => {
    moves(`
assert(m.swap("right") and did() == "swap right 0xa|over 0xa")
active = windows[2]
assert(m.swap("down") and did() == "swap down 0xb|over 0xb")
assert(m.swap("left") and did() == "swap left 0xb|over 0xb")
-- In Scrolling it is brought into view as well.
shown.tiled_layout = "scrolling"
assert(m.swap("left") and did() == "swap left 0xb|layout fit_into_view|over 0xb")`);
});

test("with nothing further that way Hyprland isn't asked, and the tile only nudges", () => {
    const nudge = `package.loaded.tile_marks = { nudge = function(way) log[#log + 1] = "nudge " .. way end }`;
    moves(`
for _, way in ipairs({ "left", "up", "down" }) do assert(not m.swap(way) and did() == "nudge " .. way, way) end
-- Beside it, but on a workspace that isn't shown, floating, or behind a tab.
for _, change in ipairs({ { workspace = { id = 2, active = false } }, { floating = true }, { hidden = true }, { mapped = false } }) do
  local other = tile("0xd", 620, 10, 600, 700, change)
  windows = { windows[1], other }
  assert(not m.swap("right") and did() == "nudge right")
end
-- It thought there was one; Hyprland knows better.
windows = { windows[1], tile("0xe", 620, 10, 600, 700) }; result = { ok = false, error = "No window" }
assert(not m.swap("right") and did() == "swap right 0xa|nudge right")`, nudge);
    // Without the module, or with one that can't: nothing.
    moves(`assert(not m.swap("left") and did() == "")`);
    moves(`assert(not m.swap("left") and did() == "")`, "package.loaded.tile_marks = {}");
    moves(`assert(not m.swap("left"))`, 'package.loaded.tile_marks = { nudge = function() error("no") end }');
});

test("only tiles trade places, and a wrong word does nothing", () => {
    moves(`
for _, change in ipairs({ { floating = true }, { fullscreen = 1 } }) do
  active = tile("0xa", 10, 10, 600, 700, change)
  assert(not m.swap("right") and did() == "")
end
active = nil; assert(not m.swap("right"))
active = windows[1]
for _, way in ipairs({ "l", "", 1, true, {} }) do assert(not m.swap(way) and did() == "") end
assert(not m.swap(nil))`);
});

test("without the plugin, or with an older one, the keys do the same", () => {
    const quiet = `
listeners["window.open"](windows[1]); listeners["window.close"](windows[1])
assert(not m.along(windows[1]) and did() == "")
assert(m.swap("right") and did() == "swap right 0xa")`;
    moves(quiet, "plugins = {}");
    moves(quiet, "bars.moves = nil");
    moves(`assert(m.swap("right") and not m.opened(windows[1]))`, 'bars.moves = function() error("no") end');
    moves("assert(not m.opened(windows[1]))", "answer = false");
});

// ---- workspaces.lua ----------------------------------------------------------------

// M.move and M.send with everything around them doubled.
function taking(body) {
    const source = read("workspaces.lua");
    const from = source.indexOf("local function numbered("), to = source.indexOf("\nfunction M.next(");
    assert.ok(from > 0 && to > from);
    return lua(`
local log, M, state, preferences = {}, {}, { current = { ["DP-1"] = { slots = { 41, 42, 43, 44, 45, 46, 47, 48, 49, 50 } } } }, { mode = "shared" }
local data = { integer = function(value, low, high) return math.type(value) == "integer" and value >= low and value <= high end }
local window = { address = "0xa", workspace = { id = 1 }, monitor = { name = "DP-1" } }
local existing, focused = { [1] = true, [2] = true }, "DP-1"
local function say(text) log[#log + 1] = text end
local function live_window() return window end
local function target_monitor(name) return { name = name or focused } end
local function monitor_name(value) return value and value.name end
local function is_minimized() return false end
local function get_workspace(id) return existing[id] end
local function show(monitor, id) say("show " .. monitor.name .. " " .. id) end
local function perform_move(w, id, monitor) say("send " .. w.address .. " " .. id .. " " .. monitor.name) end
local function refresh() say("refresh") end
function M.focus_id(id) say("focus " .. id) end
package.loaded.tile_moves = { along = function(w) say("along " .. w.address) end }
hl = { get_active_monitor = function() return { name = focused } end, dispatch = function(value) say(value) end,
  dsp = { window = { move = function(spec) return "move " .. spec.workspace .. " " .. tostring(spec.follow) end } } }
${source.slice(from, to)}
local function did() local text = table.concat(log, "|") log = {} return text end
${body}`);
}

test("the keys take you along, and the shell's own moves don't", () => {
    taking(`
M.move(nil, 2); assert(did() == "move 2 true|refresh|along 0xa")
M.move(nil, 7); assert(did() == "move 7 true|refresh|along 0xa", "a new workspace, on this display")
M.move(nil, 7, "DP-2"); assert(did() == "show DP-2 7|move 7 true|refresh|along 0xa")
M.move(nil, 1); assert(did() == "focus 1", "there already")
M.send(nil, 2); assert(did() == "send 0xa 2 DP-1")
preferences.mode = "per-monitor"
M.move(nil, 3); assert(did() == "move 43 true|refresh|along 0xa")
M.send(nil, 3); assert(did() == "send 0xa 43 DP-1")
-- It went to another display: it isn't carried across.
hl.dispatch = function(value) say(value) window.monitor = { name = "DP-2" } end
M.move(nil, 4); assert(did() == "move 44 true|refresh")
window.monitor = { name = "DP-1" }; hl.dispatch = say
-- Only for show: it never stops the move.
package.loaded.tile_moves.along = function() error("no") end
M.move(nil, 5); package.loaded.tile_moves = nil; M.move(nil, 6)
assert(did() == "move 45 true|refresh|move 46 true|refresh")
for _, number in ipairs({ 0, 11, 1.5 }) do assert(not pcall(M.move, nil, number) and not pcall(M.send, nil, number)) end
assert(did() == "")`);
    assert.match(read("workspaces.lua"), /function M\.move_id\(target, workspace_id\)[^]*?\n {2}perform_move\(window, selected, monitor\)\nend/);
    assert.match(read("workspaces.lua"), /local function perform_move[^]*?follow = false[^]*?\nend/);
});

// ---- the keys ------------------------------------------------------------------------

test("shortcuts someone made before keep their keys", () => {
    const bindings = read("bindings.lua");
    assert.match(bindings, /SHIFT \+ ALT \+ " \.\. key, function\(\) require\("workspaces"\)\.send\(nil, number\)/);
    assert.match(bindings, /SHIFT \+ " \.\. direction, function\(\) require\("tile_moves"\)\.swap\(selected\)/);
    // helpers.resolve is what keybinding_preferences.lua does with a saved file.
    lua(`
package.path = ${JSON.stringify(hypr)} .. "/?.lua;" .. package.path
local helpers = require("keybinding_helpers")
local catalog = {
  { id = "windows.focus.left", keys = { "SUPER + left" }, editable = true },
  { id = "windows.swap.left", keys = { "SUPER + SHIFT + left" }, editable = true },
  { id = "workspaces.send.1", keys = { "SUPER + SHIFT + ALT + 1" }, editable = true } }
local rows = {}
local state = helpers.resolve(catalog, { v = 1, actions = { ["windows.focus.left"] = { keys = { "SUPER + SHIFT + left" } } },
  custom = { { id = "custom.mine", group = "Mine", label = "Mine", keys = { "SUPER + ALT + SHIFT + 1" }, run = { type = "command", command = "true" } } } })
for _, row in ipairs(state.actions) do rows[row.id] = row end
assert(rows["windows.focus.left"].keys[1] == "SUPER + SHIFT + left" and #rows["windows.swap.left"].keys == 0)
assert(#rows["workspaces.send.1"].keys == 0 and #state.custom[1].keys == 1)`);
});

// ---- the plugin -------------------------------------------------------------------------

const compiler = ["c++", "g++", "clang++"].find(name => spawnSync(name, ["--version"]).status === 0);

test("a tile goes out as far as it is pushed, and always out of sight", { skip: !compiler && "no C++ compiler" }, t => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "cybexos-tests.moves."));
    t.after(() => fs.rmSync(root, { recursive: true, force: true }));
    const flight = added("cybexosFlight.cpp"), moving = added("cybexosMoves.cpp");
    const between = (source, start, end) => {
        const from = source.indexOf(start), to = source.indexOf(end, from);
        assert.ok(from >= 0 && to > from, start);
        return source.slice(from, to);
    };
    fs.writeFileSync(path.join(root, "moves.cpp"), `
#include <algorithm>
#include <cassert>
#include <cmath>
struct Vector2D { double x = 0, y = 0; bool operator==(const Vector2D &) const = default;
  Vector2D operator+(const Vector2D &o) const { return {x + o.x, y + o.y}; } Vector2D operator*(double f) const { return {x * f, y * f}; } };
struct CBox { double x, y, w, h; };
${between(flight, "Vector2D sideOf(", "// ---- until here")}
${between(moving, "template <typename V> V beside(", "\nclass CCarried")}
const Vector2D RIGHT{1, 0}, LEFT{-1, 0}, BELOW{0, 1}, ABOVE{0, -1};
const CBox SCREEN{0, 0, 1280, 800};
bool near(double a, double b) { return std::abs(a - b) < 1e-9; }
// Where the tile is once it is out, and whether any of it still shows.
CBox out(CBox place, Vector2D side, double far) { return {place.x + side.x * far, place.y + side.y * far, place.w, place.h}; }
int main() {
  const CBox left{10, 48, 625, 742}, right{645, 48, 625, 742};
  assert(sideOf(right, left) == RIGHT && sideOf(left, right) == LEFT);
  assert(sideOf({10, 424, 625, 366}, {10, 48, 625, 366}) == BELOW && sideOf({10, 48, 625, 366}, {10, 424, 625, 366}) == ABOVE);
  assert(sideOf(left, left) == Vector2D{});                                  // over each other
  assert(sideOf({645, 424, 625, 366}, {10, 48, 625, 366}) == Vector2D{});    // only a corner
  // One that filled the screen makes room: both go by the same.
  assert(near(pushedBy(right, RIGHT, edgeOf(left, RIGHT), 1270, SCREEN), 635));
  // One with margins goes less far; the tile still starts beyond the screen.
  assert(near(pushedBy(right, RIGHT, edgeOf(left, RIGHT), 1088, SCREEN), 635));
  for (const auto &SIDE : {RIGHT, LEFT, BELOW, ABOVE})
    for (const double EDGE : {0., 30.}) {
      const CBox place{300, 200, 400, 300}, clip = cutOff(SCREEN, SIDE, edgeOf(place, SIDE) + EDGE);
      const double FAR = pushedBy(place, SIDE, 0, 0, clip);
      assert(near(FAR, (SIDE.x != 0 ? 400 : 300) + EDGE));
      assert(shared(out(place, SIDE, FAR), clip) == 0 && shared(out(place, SIDE, FAR - 1), clip) > 0);
      assert(near(shared(place, clip), 400 * 300));                          // in its place it is whole
      // Only that side is cut: nothing else of the screen is lost.
      assert(near(shared(SCREEN, clip), clip.w * clip.h) && near(edgeOf(clip, SIDE), edgeOf(place, SIDE) + EDGE));
      assert(near(edgeOf(clip, SIDE * -1), edgeOf(SCREEN, SIDE * -1)));
    }
  // A window that is taken along: beside its place by nothing while its
  // workspace comes, and never a leap when that turns round.
  const Vector2D none{}, slid{700, 0};
  assert(beside(true, none, slid, .3) == none);
  assert(beside(false, none, slid, 0) == none && beside(false, none, Vector2D{1304, 0}, 1) == (Vector2D{1304, 0}));
  const Vector2D half = beside(false, none, slid, .5);
  assert(beside(true, half, slid, 0) == half && beside(true, half, slid, 1) == none);
}`);
    const built = spawnSync(compiler, ["-std=c++20", "-o", path.join(root, "moves"), path.join(root, "moves.cpp")], { encoding: "utf8" });
    assert.equal(built.status, 0, built.stderr);
    const run = spawnSync(path.join(root, "moves"), { encoding: "utf8" });
    assert.equal(run.status, 0, run.stderr);
});

test("the plugin lets go of every window and picture before it goes", () => {
    const flight = added("cybexosFlight.cpp"), moving = added("cybexosMoves.cpp"), lifting = added("cybexosLift.cpp");
    const leaving = patch.slice(patch.indexOf("+  cybexosTabsExit();")).split("\n--- ")[0];
    assert.ok(leaving.indexOf("cybexosMovesExit();") < leaving.indexOf("cybexosFlightExit();"), "it uses the flight and the lift");
    assert.ok(leaving.indexOf("cybexosMovesExit();") < leaving.indexOf("cybexosLiftExit();"));
    const gone = moving.slice(moving.indexOf("void cybexosMovesExit() {"));
    for (const part of ["g_ticked.reset()", "g_drawing.reset()", "clearFloatingOffset()", "g_carried.clear()"]) assert.ok(gone.includes(part), part);
    // Hyprland takes no picture of a tile that is pushed out; the window gets
    // its own rule back whatever happens.
    assert.match(flight, /void cybexosFlightExit\(\) \{\n {2}for [^\n]*g_waiting[^\n]*\n {4}still\(WAITING\.window\.lock\(\), false\);/);
    assert.match(flight, /void cybexosPushTick\(\)[^]*?still\(WAITING\.window\.lock\(\), false\);\n {4}const auto PICTURE/);
    // At rest, a look at three empty lists.
    assert.match(moving, /void place\(\) \{\n {2}if \(!g_carried\.empty\(\)\)/);
    assert.match(lifting, /cybexosMovesCarry\(window\)/);
});
