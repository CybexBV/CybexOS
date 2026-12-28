// What helps you see where you are between tiles: what tile_marks.lua makes of
// Super and an arrow, and the plugin's own arithmetic (where a carried tile
// lands, what a pulled gap moves), taken from titlebars-native-057.patch and
// compiled here. nix/tests/tiling-marks.py does it with real windows.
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

// tile_marks.lua with an `hl` double. `moves` says what the native focus move
// does; `asked` holds what the plugin was asked.
function marks(body, before = "") {
    const binary = luaBinary();
    assert.ok(binary, "Lua is required: run these tests through nix develop");
    const result = spawnSync(binary, ["-"], { encoding: "utf8", input: `
package.path = ${JSON.stringify(hypr)} .. "/?.lua;" .. package.path
local asked, moved, plugins, answer = {}, {}, { { name = "hyprbars" } }, true
local one, two = { address = "0x1" }, { address = "0x2" }
local active, monitor, moves = one, { name = "DP-1" }, function() end
local bars = { marks = function(spec) asked[#asked + 1] = spec return answer end }
hl = { get_loaded_plugins = function() return plugins end, plugin = { hyprbars = bars },
  get_active_window = function() return active end, get_active_monitor = function() return monitor end,
  dsp = { focus = function(spec) return function() moved[#moved + 1] = spec.direction moves(spec.direction) end end },
  dispatch = function(action) action() end }
${before}
local m = require("tile_marks")
${body}` });
    assert.equal(result.status, 0, result.stderr);
}

test("the frame goes from the window that had the focus to the one that has it", () => {
    marks(`
moves = function() active = two end
m.focus("right")
assert(#moved == 1 and moved[1] == "right" and #asked == 1)
assert(asked[1].from == one and asked[1].to == two and asked[1].nudge == nil)`);
});

test("with nothing further that way there is a nudge, but not when a monitor took the focus", () => {
    marks(`
m.focus("left")
assert(#moved == 1 and #asked == 1 and asked[1].to == one and asked[1].nudge == "left" and asked[1].from == nil)
assert(m.nudge("up") == true and asked[2].nudge == "up")
-- An empty monitor, where no window is in use; or one that Hyprland still calls the last one.
moves = function() active, monitor = nil, { name = "DP-2" } end
m.focus("right"); assert(#asked == 2)
active, monitor = one, { name = "DP-1" }
moves = function() monitor = { name = "DP-2" } end
m.focus("right"); assert(#asked == 2)
-- From an empty screen onto a window: it shows where that is.
active, moves = nil, function() active = two end
m.focus("left"); assert(#asked == 3 and asked[3].from == nil and asked[3].to == two)
active, moves = nil, function() end
m.focus("left"); assert(#asked == 3 and m.nudge("left") == false)`);
});

test("without the plugin, or with an older one, the focus moves as ever", () => {
    const quiet = `
moves = function() active = two end
m.focus("right"); assert(#moved == 1 and active == two)
m.focus("right"); assert(#moved == 2 and m.nudge("right") == false and #asked == 0)`;
    marks(quiet, "plugins = {}");
    marks(quiet, "bars.marks = nil");
    marks(quiet, 'bars.marks = function() error("no") end');
    marks("assert(m.nudge('left') == false)", "answer = false");
});

test("the arrows go through it, and Hyprland stops at the last window", () => {
    assert.match(read("bindings.lua"), /bind\(mainMod \.\. " \+ " \.\. direction, function\(\) require\("tile_marks"\)\.focus\(direction\) end,\s+\{ description = "Windows: Go to the one beside it" \}, "windows\.focus\." \.\. direction\)/);
    const look = read("looknfeel.lua");
    assert.match(look, /general = \{[^]*?no_focus_fallback = true,/);
    assert.match(look, /scrolling = \{ wrap_focus = false \},/);
    // It would react at the outer edges and on floating windows too, and pull both ways.
    assert.doesNotMatch(look, /resize_on_border/);
});

// ---- the plugin ------------------------------------------------------------------

const compiler = ["c++", "g++", "clang++"].find(name => spawnSync(name, ["--version"]).status === 0);

function compiled(t, main) {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "cybexos-tests.marks."));
    t.after(() => fs.rmSync(root, { recursive: true, force: true }));
    const source = added("cybexosMarks.cpp");
    const from = source.indexOf("// ---- the arithmetic"), to = source.indexOf("// ---- the end of the arithmetic");
    assert.ok(from > 0 && to > from);
    fs.writeFileSync(path.join(root, "marks.cpp"), `
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <vector>
namespace {
${source.slice(from, to)}
}
#define CHECK(what) do { if (!(what)) { std::fprintf(stderr, "line %d: %s\\n", __LINE__, #what); std::exit(1); } } while (0)
bool near(double a, double b) { return std::abs(a - b) < 1e-2; }
bool at(const SRect &box, double x, double y, double w, double h) { return near(box.x, x) && near(box.y, y) && near(box.w, w) && near(box.h, h); }
// One tile on the left, two above each other on the right: 0 1 2, in 1200 x 800.
STiles three() {
  STiles tiles(1);
  tiles[0].box = {0, 0, 1200, 800};
  insert(tiles, 0, {.stacked = false, .first = false}, {}); // 1, in pair 2
  insert(tiles, 1, {.stacked = true, .first = false}, {});  // 3, in pair 4
  tiles[rootOf(tiles, 0)].box = {0, 0, 1200, 800};
  arrange(tiles, rootOf(tiles, 0), {});
  return tiles;
}
int main() {
${main}
}`);
    const built = spawnSync(compiler, ["-std=c++23", "-Wall", "-Werror", "-Wno-unused-function", "-o", path.join(root, "marks"), path.join(root, "marks.cpp")], { encoding: "utf8" });
    assert.equal(built.status, 0, built.stderr);
    const run = spawnSync(path.join(root, "marks"), { encoding: "utf8" });
    assert.equal(run.status, 0, run.stderr);
}

test("a carried tile lands where Hyprland's Tiled layout puts it", { skip: !compiler && "no C++ compiler" }, t => {
    compiled(t, `
  // The half under the pointer: side by side when it is wider than high.
  const SRect wide{100, 100, 800, 400}, tall{100, 100, 300, 400}, square{0, 0, 400, 400};
  SHalf half = halfAt(wide, 499, 490, {});
  CHECK(!half.stacked && half.first);
  half = halfAt(wide, 500, 110, {});
  CHECK(!half.stacked && !half.first);
  half = halfAt(tall, 390, 299, {});
  CHECK(half.stacked && half.first);
  half = halfAt(tall, 110, 300, {});
  CHECK(half.stacked && !half.first);
  CHECK(halfAt(square, 0, 0, {}).stacked);
  // As someone may have set it: by the diagonals, wider before it is divided, or a side asked for.
  CHECK(halfAt(wide, 500, 120, {.smart = true}).stacked && !halfAt(wide, 120, 300, {.smart = true}).stacked);
  CHECK(halfAt(tall, 110, 110, {.multiplier = .5F}).stacked == false);
  for (const int way : {0, 1, 2, 3}) {
    half = halfAt(wide, 0, 0, {.way = way});
    CHECK(half.stacked == (way == 0 || way == 2) && half.first == (way == 0 || way == 3));
  }

  STiles tiles = three();
  CHECK(at(tiles[0].box, 0, 0, 600, 800) && at(tiles[1].box, 600, 0, 600, 400) && at(tiles[3].box, 600, 400, 600, 400));
  // Above the one on the left; the others stay.
  const int NEW = insert(tiles, 0, halfAt(tiles[0].box, 300, 100, {}), {});
  arrange(tiles, rootOf(tiles, NEW), {});
  CHECK(at(tiles[NEW].box, 0, 0, 600, 400) && at(tiles[0].box, 0, 400, 600, 400) && at(tiles[1].box, 600, 0, 600, 400));

  // Alone it is all there is; the second one halves the room there is by then.
  STiles one;
  const int FIRST = insert(one, -1, {}, {});
  one[rootOf(one, FIRST)].box = {180, 0, 840, 800};
  arrange(one, FIRST, {});
  CHECK(at(one[FIRST].box, 180, 0, 840, 800));
  const int SECOND = insert(one, FIRST, halfAt(one[FIRST].box, 1000, 10, {}), {.ratio = 1.2F});
  one[rootOf(one, SECOND)].box = {0, 0, 1200, 800};
  arrange(one, rootOf(one, SECOND), {});
  CHECK(at(one[SECOND].box, 720, 0, 480, 800) && at(one[FIRST].box, 0, 0, 720, 800));
  // Without preserve_split every pair is divided by its own shape again.
  STiles again = three();
  again[4].stacked = false;
  arrange(again, 2, {.preserve = false});
  CHECK(!again[4].stacked == !(400. * 2 > 600.));`);
});

test("over a column of the Scrolling layout, 30% at each edge makes a new one", { skip: !compiler && "no C++ compiler" }, t => {
    compiled(t, `
  CHECK(columnAt(90, 100, 1000) == eColumn::BEFORE && columnAt(399, 100, 1000) == eColumn::BEFORE);
  CHECK(columnAt(401, 100, 1000) == eColumn::INTO && columnAt(799, 100, 1000) == eColumn::INTO);
  CHECK(columnAt(801, 100, 1000) == eColumn::AFTER && columnAt(2000, 100, 1000) == eColumn::AFTER);`);
});

test("a pulled gap moves alone, and stops while something is left of both", { skip: !compiler && "no C++ compiler" }, t => {
    compiled(t, `
  STiles tiles = three();
  CHECK(near(pull(tiles, 2, 100), 100));
  arrange(tiles, 2, {});
  CHECK(at(tiles[0].box, 0, 0, 700, 800) && at(tiles[1].box, 700, 0, 500, 400) && at(tiles[3].box, 700, 400, 500, 400));
  CHECK(near(pull(tiles, 4, -60), -60));
  arrange(tiles, 2, {});
  CHECK(at(tiles[0].box, 0, 0, 700, 800) && at(tiles[1].box, 700, 0, 500, 340) && at(tiles[3].box, 700, 340, 500, 460));
  CHECK(near(pull(tiles, 2, 5000), 500 - LEAST));
  arrange(tiles, 2, {});
  CHECK(near(tiles[1].box.w, LEAST));
  CHECK(near(pull(tiles, 2, -5000), LEAST - 1200 + LEAST));

  // Four in a row, in two pairs: 0 and 1, 3 and 5. The middle gap moves, the two others stay.
  STiles row(1);
  insert(row, 0, {}, {}); // 1, in pair 2
  insert(row, 2, {}, {}); // 3, in pair 4
  insert(row, 3, {}, {}); // 5, in pair 6
  const int ROOT = rootOf(row, 0);
  row[ROOT].box = {0, 0, 1200, 300};
  arrange(row, ROOT, {});
  CHECK(at(row[0].box, 0, 0, 300, 300) && at(row[1].box, 300, 0, 300, 300) && at(row[3].box, 600, 0, 300, 300) && at(row[5].box, 900, 0, 300, 300));
  CHECK(near(pull(row, ROOT, -120), -120));
  arrange(row, ROOT, {});
  CHECK(at(row[0].box, 0, 0, 300, 300) && at(row[1].box, 300, 0, 180, 300) && at(row[3].box, 480, 0, 420, 300) && at(row[5].box, 900, 0, 300, 300));
  // Up to its neighbour, not through it.
  CHECK(near(pull(row, ROOT, -900), LEAST - 180));
  arrange(row, ROOT, {});
  CHECK(near(row[0].box.w, 300) && near(row[1].box.w, LEAST) && near(row[5].box.x, 900));
  // One that is smaller already doesn't jump.
  row[ROOT].box = {0, 0, 200, 300};
  arrange(row, ROOT, {});
  CHECK(std::abs(pull(row, ROOT, 0)) < 1e-9 && pull(row, ROOT, -50) <= 0);`);
});

test("the nudge and the frame keep the lengths of the mockup", { skip: !compiler && "no C++ compiler" }, t => {
    compiled(t, `
  CHECK(nudgeAt(0) == 0 && near(nudgeAt(.3), 5) && near(nudgeAt(.68), -1) && nudgeAt(1) == 0 && near(nudgeAt(.15), 2.5));
  for (double share = 0; share <= 1; share += .01) CHECK(nudgeAt(share) >= -1.001 && nudgeAt(share) <= 5.001);
  CHECK(frameAlpha(0, 0) == 0 && near(frameAlpha(.05, 0), .5) && frameAlpha(.1, 0) == 1 && frameAlpha(.6, 0) == 1 && near(frameAlpha(.81, 0), .5) && frameAlpha(1, 0) == 0 && frameAlpha(3, 0) == 0);
  // Asked for again while it shows: from what there is.
  CHECK(near(frameAlpha(0, .7), .7) && near(frameAlpha(.05, .7), .85));`);
});

test("the plugin takes back what it lent before it goes", () => {
    const source = added("cybexosMarks.cpp"), leaving = patch.slice(patch.indexOf("+  cybexosMovesExit();")).split("\n--- ")[0];
    assert.match(leaving, /\+ {2}cybexosMarksExit\(\);/);
    assert.match(source, /~CMarks\(\) \{\s+clear\(\);\s+g_pEventLoopManager->removeTimer\(m_timer\);\s+g_pEventLoopManager->removeTimer\(m_after\);/);
    const clear = source.slice(source.indexOf("  void clear() {")).split("\n  }\n")[0];
    for (const part of ["hideFrame();", "endNudge();", "carry(false, true);", "m_pulling = m_clears = false;", "point(SGap{}, true);"]) assert.ok(clear.includes(part), part);
    assert.match(source, /unsetOverride\(CURSOR_OVERRIDE_WINDOW_EDGE\)/);
    assert.match(source, /void cybexosMarksExit\(\) \{\s+g_marks\.reset\(\);[^]*removeAllOfType\(PASS\);[^]*g_shader\.reset\(\)/);
});
