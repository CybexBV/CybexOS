// How windows move: the springs and lengths looknfeel.lua gives Hyprland, what
// window_flight.lua makes of what the shell tells it, the flight in
// workspaces.lua, and the plugin's own arithmetic, taken from
// titlebars-native-057.patch and compiled here. nix/tests/window-motion.nix
// moves real windows.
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

// ---- looknfeel.lua -------------------------------------------------------------

function look(version) {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "cybexos-tests.motion."));
    try {
        const rows = lua(`
local noop = function() end
local rule = function() return { set_enabled = noop } end
os.getenv = function(name) return name == "HOME" and ${JSON.stringify(root)} or nil end
hl = { config = noop, window_rule = noop, workspace_rule = rule, layer_rule = rule, get_config = noop,
  get_monitors = function() return {} end, on = function() return { remove = noop } end,
  version = ${version === undefined ? "nil" : `function() return ${JSON.stringify(version)} end`},
  curve = function(name, spec) print(table.concat({ "curve", name, spec.type, tostring(spec.stiffness), tostring(spec.damping), tostring(spec.mass) }, "|")) end,
  animation = function(spec) print(table.concat({ "animation", spec.leaf, tostring(spec.enabled), tostring(spec.speed), tostring(spec.bezier),
    tostring(spec.spring), tostring(spec.style) }, "|")) end }
dofile(${JSON.stringify(path.join(hypr, "looknfeel.lua"))})`).trim().split("\n").map(line => line.split("|"));
        return {
            curves: Object.fromEntries(rows.filter(row => row[0] === "curve").map(row => [row[1], row.slice(2)])),
            leaves: Object.fromEntries(rows.filter(row => row[0] === "animation")
                .map(([, leaf, enabled, speed, bezier, spring, style]) => [leaf, { enabled, speed: Number(speed), bezier, spring, style }]))
        };
    } finally {
        fs.rmSync(root, { recursive: true, force: true });
    }
}

const MOVING = ["windows", "windowsIn", "windowsMove", "workspaces", "specialWorkspace"];

test("windows and workspaces hang on one spring where Hyprland has springs", () => {
    for (const version of ["0.57.2", "v0.58.0", "1.0.0"]) {
        const { curves, leaves } = look(version);
        for (const leaf of MOVING)
            assert.equal(leaves[leaf].spring, "cybexWindow", `${version} ${leaf}`);
        assert.equal(leaves.windowsIn.style, "popin 87%");
        assert.equal(leaves.workspaces.style, "slide");
        assert.equal(leaves.specialWorkspace.style, "slidevert");
        const [type, stiffness, damping, mass] = curves.cybexWindow;
        assert.equal(type, "spring");
        // It passes its place by less than 1 part in 300: 2 px on 600.
        const ratio = damping / (2 * Math.sqrt(stiffness * mass));
        assert.ok(ratio < 1 && Math.exp(-Math.PI * ratio / Math.sqrt(1 - ratio ** 2)) < 1 / 300, String(ratio));
    }
});

test("an older Hyprland is never told of a spring", () => {
    for (const version of ["0.56.2", undefined, "unknown"]) {
        const { curves, leaves } = look(version);
        assert.ok(Object.values(curves).every(([type]) => type === "bezier"), String(version));
        assert.ok(Object.values(leaves).every(leaf => leaf.spring === "nil"));
        for (const leaf of MOVING)
            assert.ok(curves[leaves[leaf].bezier], leaf);
    }
});

test("every other movement takes one of the six lengths, and no curve is left over", () => {
    for (const version of ["0.57.2", "0.56.2"]) {
        const { curves, leaves } = look(version);
        for (const [leaf, { enabled, speed, bezier, spring }] of Object.entries(leaves)) {
            if (enabled !== "true" || spring !== "nil") continue;
            assert.ok([0.9, 1.4, 2.1, 3.2, 4.8, 7.2].includes(speed), `${leaf}: ${speed}`);
            assert.ok(bezier === "linear" || curves[bezier], `${leaf}: ${bezier}`);
        }
        const used = new Set(Object.values(leaves).flatMap(leaf => [leaf.bezier, leaf.spring]));
        for (const name of Object.keys(curves)) assert.ok(used.has(name), name);
        for (const leaf of ["windowsOut", "fadeOut", "layersOut", "fadeLayersOut", "fadePopupsOut"])
            assert.equal(leaves[leaf].speed, 1.4, leaf);
    }
});

// ---- window_flight.lua -----------------------------------------------------------

// The module with an `hl` double; `moved` holds what the plugin was asked, and
// `clock` the seconds since the start.
function flight(body, before = "") {
    return lua(`
package.path = ${JSON.stringify(hypr)} .. "/?.lua;" .. package.path
local clock, moved, listeners, plugins, answer = 100, {}, {}, { { name = "hyprbars" } }, true
local open = io.open
io.open = function(name, ...)
  if name ~= "/proc/uptime" then return open(name, ...) end
  return { read = function() return clock .. ".00 5.00" end, close = function() end }
end
local bars = { flight = function(spec) moved[#moved + 1] = spec return answer end }
hl = { get_loaded_plugins = function() return plugins end, plugin = { hyprbars = bars },
  on = function(event, action) listeners[event] = action return { remove = function() listeners[event] = nil end } end }
local function window(class, extra)
  local w = { class = class, initial_class = class, address = "0xAB12", monitor = { name = "DP-1" } }
  for key, value in pairs(extra or {}) do w[key] = value end
  return w
end
local spot = { x = 10, y = 20, w = 48, h = 48 }
local function record(extra)
  local r = { names = { "org.gnome.TextEditor" }, x = 10, y = 20, w = 48, h = 48 }
  for key, value in pairs(extra or {}) do r[key] = value end
  return r
end
${before}
local f = require("window_flight")
${body}`);
}

test("the first window of an announced app grows out of its icon, once", () => {
    flight(`
assert(f.started(record()))
assert(not f.opened(window("kitty")) and #moved == 0)
listeners["window.open"](window("org.gnome.texteditor"))
assert(#moved == 1 and moved[1].how == "open" and moved[1].x == 10 and moved[1].w == 48 and moved[1].window.class == "org.gnome.texteditor")
assert(not f.opened(window("org.gnome.texteditor")) and #moved == 1)
-- By the class it had first, and by a prefix.
f.started(record())
assert(f.opened(window("changed", { initial_class = "ORG.GNOME.TextEditor" })))
f.started(record({ names = {}, prefixes = { "Chrome-mail.example.com__" } }))
assert(not f.opened(window("chrome-mail.example.org__-Default")))
assert(f.opened(window("chrome-mail.example.com__-Default")))`);
});

test("an announcement ends with its time, and a later one replaces it", () => {
    flight(`
f.started(record()); clock = 107; assert(f.opened(window("org.gnome.texteditor")))
f.started(record()); clock = 116; assert(not f.opened(window("org.gnome.texteditor")))
f.started(record({ seconds = 20 })); clock = 130; assert(f.opened(window("org.gnome.texteditor")))
f.started(record()); f.started(record({ x = 500 }))
assert(f.opened(window("org.gnome.texteditor")) and moved[#moved].x == 500)
assert(not f.opened(window("org.gnome.texteditor")))
-- Never more than a handful: the oldest goes.
for i = 1, 40 do f.started(record({ names = { "app-" .. i } })) end
assert(#__cybexos_window_flight.started <= 8)
assert(not f.opened(window("app-1")) and f.opened(window("app-40")))`);
});

test("a call that makes no sense does nothing, and never raises", () => {
    flight(`
local nan, inf = 0/0, 1/0
for _, spec in ipairs({ 1, "x", {}, record({ x = nan }), record({ y = inf }), record({ w = 0 }), record({ h = -4 }), record({ w = 1e9 }),
    record({ x = "10" }), record({ names = "kitty" }), record({ names = { 5 } }), record({ names = { ("a"):rep(300) } }),
    record({ names = {}, prefixes = {} }), record({ names = { "" } }), record({ seconds = 0 }), record({ seconds = nan }), record({ seconds = 1e6 }) }) do
  assert(f.started(spec) == false)
end
assert(f.started() == false and #__cybexos_window_flight.started == 0)
for _, output in ipairs({ 1, "", ("x"):rep(200) }) do assert(f.dock(output, {}) == false) end
assert(f.dock("DP-1", "all") == false)
assert(f.dock("DP-1", { [5] = spot, ["0xZZ"] = spot, ["0xab12"] = { x = 1 }, ["0xAB13"] = spot }))
assert(not f.leaves(window("a")) and f.leaves(window("a", { address = "0xab13" })))
assert(not f.leaves(nil) and not f.returns(nil) and not f.opened(nil) and not f.leaves({}))`);
});

test("the dock's list is each output's own, whole, and gone when it is empty", () => {
    flight(`
assert(f.dock("DP-1", { ["0xab12"] = spot }) and f.dock("DP-2", { ["0xcd34"] = spot }))
assert(f.leaves(window("a")) and moved[1].how == "leave" and moved[1].y == 20)
assert(f.returns(window("a")) and moved[2].how == "restore")
assert(f.left(window("a")) and moved[3].how == "gone" and moved[3].x == nil)
assert(not f.leaves(window("a", { monitor = { name = "DP-2" } })), "another output's dock")
f.dock("DP-1", { ["0xcd34"] = spot })
assert(not f.leaves(window("a")))
f.dock("DP-1", {}); f.dock("DP-2")
assert(next(__cybexos_window_flight.docks) == nil)
f.dock("DP-1", { ["0xab12"] = spot }); listeners["monitor.removed"]({ name = "DP-1" })
assert(not f.leaves(window("a")))`);
});

test("without the plugin, or with an older one, windows open and go as before", () => {
    const quiet = `
f.dock("DP-1", { ["0xab12"] = spot }); f.started(record())
assert(not f.leaves(window("a")) and not f.returns(window("a")) and not f.left(window("a")))
assert(not f.opened(window("org.gnome.texteditor")) and #moved == 0)`;
    flight(quiet, "plugins = {}");
    flight(quiet, "bars.flight = nil");
    flight(`f.dock("DP-1", { ["0xab12"] = spot }); assert(not f.leaves(window("a")))`, "answer = false");
    flight(`f.dock("DP-1", { ["0xab12"] = spot }); assert(not f.leaves(window("a")))`, 'bars.flight = function() error("no") end');
});

test("every way to minimize and restore passes the flight, in the right order", () => {
    const entry = read("hyprland.lua"), workspaces = read("workspaces.lua");
    assert.match(entry, /"window_flight",[^}]*\}\) do\s+package\.loaded\[module\] = nil/);
    assert.ok(entry.indexOf('pcall(require, "workspaces")') < entry.indexOf('pcall(require, "window_flight")'),
        "workspaces.lua loads the plugin first, and floats a new window before it flies");
    const body = name => workspaces.match(new RegExp(`\\nfunction M\\.${name}\\(target\\)([^]*?)\\nend\\n`))[1];
    const order = (text, ...parts) => parts.reduce((from, part) => {
        const at = text.indexOf(part, from);
        assert.ok(at >= 0, part);
        return at;
    }, 0);
    order(body("minimize"), 'flight("leaves"', "fullscreen_state", "workspace = MINIMIZED", 'if flew then flight("left"');
    order(body("restore"), "workspace = tostring(row.workspace)", "floating.place", "fullscreen_state", 'flight("returns"');
    assert.equal(workspaces.match(/workspace = MINIMIZED,/g).length, 1, "only M.minimize hides a window");
});

// ---- the plugin ------------------------------------------------------------------

const compiler = ["c++", "g++", "clang++"].find(name => spawnSync(name, ["--version"]).status === 0);

test("a speed keeps its direction, and a window its proportions", { skip: !compiler && "no C++ compiler" }, t => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "cybexos-tests.motion."));
    t.after(() => fs.rmSync(root, { recursive: true, force: true }));
    const piece = (source, start, end) => source.slice(source.indexOf(start), source.indexOf(end, source.indexOf(start)) + end.length);
    fs.writeFileSync(path.join(root, "motion.cpp"), `
#include <cassert>
#include <cmath>
struct V { double x, y; };
struct CBox { double x, y, w, h; };
${piece(added("cybexosMotion.cpp"), "template <typename V> float carried", "\n}")}
${piece(added("cybexosFlight.cpp"), "CBox insideIcon", "\n}")}
${piece(added("cybexosFlight.cpp"), "CBox between", "\n}")}
bool near(double a, double b) { return std::abs(a - b) < 1e-4; }
int main() {
  assert(near(carried(3.F, V{100, 0}, V{200, 0}), 1.5)); // twice as far, the same pixels a second
  assert(near(carried(3.F, V{100, 0}, V{-50, 0}), -6));  // turned back: away from the new goal at first
  assert(near(carried(3.F, V{100, 0}, V{0, 80}), 0));    // square to it: nothing goes that way
  assert(near(carried(3.F, V{60, 80}, V{60, 80}), 3));
  assert(carried(3.F, V{100, 0}, V{.2, .1}) == 0.F);     // there already
  const CBox icon{100, 700, 48, 48}, wide = insideIcon(icon, {0, 0, 960, 480}), tall = insideIcon(icon, {0, 0, 300, 600});
  assert(near(wide.w, 48) && near(wide.h, 24) && near(wide.x, 100) && near(wide.y, 712));
  assert(near(tall.w, 48) && near(tall.h, 96) && near(tall.y + tall.h / 2, 724));
  const CBox half = between({0, 0, 960, 480}, wide, .5);
  assert(near(half.w / half.h, 2) && near(half.x, 50));
}`);
    const built = spawnSync(compiler, ["-std=c++20", "-o", path.join(root, "motion"), path.join(root, "motion.cpp")], { encoding: "utf8" });
    assert.equal(built.status, 0, built.stderr);
    const run = spawnSync(path.join(root, "motion"), { encoding: "utf8" });
    assert.equal(run.status, 0, run.stderr);
});

test("a row that is let go rests with whole windows, and a flick never goes back", { skip: !compiler && "no C++ compiler" }, t => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "cybexos-tests.row."));
    t.after(() => fs.rmSync(root, { recursive: true, force: true }));
    const strip = added("cybexosStrip.cpp");
    fs.writeFileSync(path.join(root, "row.cpp"), `
#include <algorithm>
#include <cassert>
#include <cmath>
#include <optional>
#include <utility>
#include <vector>
using Columns = std::vector<std::pair<double, double>>;
${strip.match(/^constexpr double (GIVE|CARRY|FLICK) = .*$/gm).join("\n")}
${strip.slice(strip.indexOf("double restingPlace("), strip.indexOf("\n}", strip.indexOf("double restingPlace(")) + 2)}
${strip.match(/^double givesWay\(.*$/m)[0]}
int main() {
  const Columns halves{{0, 500}, {500, 1000}, {1000, 1500}, {1500, 2000}};
  const auto rest = [&](double at, double speed) { return restingPlace(halves, 1000, 0, 1000, at, speed); };
  assert(rest(240, 0) == 0 && rest(260, 0) == 500 && rest(740, -300) == 500); // the nearest, never halfway a window
  assert(rest(60, 500) == 500 && rest(960, -500) == 500);                      // a flick, however short
  assert(rest(200, 3000) == 1000 && rest(900, -9000) == 0);                    // far, but not past the ends
  assert(rest(1200, 800) == 1000 && rest(1200, 0) == 1000 && rest(-90, -800) == 0);
  const Columns thirds{{0, 667}, {667, 1334}, {1334, 2001}};
  assert(restingPlace(thirds, 1000, 0, 1001, 300, 0) == 334);                  // the second at the end of the screen
  assert(restingPlace(Columns{{0, 1400}}, 1000, 0, 400, 390, 0) == 400);       // wider than the screen
  assert(restingPlace(Columns{{0, 600}}, 1000, -200, -200, 70, 900) == -200);  // a row that fits stays in the middle
  assert(givesWay(10, 1000) > 5 && givesWay(10, 1000) < 5.5 && givesWay(400, 1000) < 200 && givesWay(1e6, 1000) < 1000);
}`);
    const built = spawnSync(compiler, ["-std=c++20", "-o", path.join(root, "row"), path.join(root, "row.cpp")], { encoding: "utf8" });
    assert.equal(built.status, 0, built.stderr);
    const run = spawnSync(path.join(root, "row"), { encoding: "utf8" });
    assert.equal(run.status, 0, run.stderr);
});

test("the plugin takes back every callback and picture before it goes", () => {
    const begun = [...patch.matchAll(/^\+  cybexos(\w+)Init\(\);$/gm)].map(match => match[1]);
    assert.ok(begun.length >= 6, begun.join());
    for (const part of [...begun, "Flight", "Light", "Shake"])
        assert.match(patch, new RegExp(`^\\+  cybexos${part}Exit\\(\\);$`, "m"), part);
    const motion = added("cybexosMotion.cpp"), flying = added("cybexosFlight.cpp"), lifting = added("cybexosLift.cpp");
    const gone = motion.slice(motion.indexOf("~CMotion()")).split("\n  }\n")[0];
    for (const variable of ["positionAnimation", "sizeAnimation", "m_renderOffset", "m_alpha"]) assert.ok(gone.includes(variable), variable);
    assert.match(flying, /void cybexosFlightExit\(\) \{[^]*finish\(\);[^]*cleanupForMonitor[^]*clear\(\);/);
    assert.match(lifting, /~CLifter\(\) \{[^]*?rest\(\);/);
    assert.match(lifting, /removeAllOfType\("CCybexosLiftShadow"\)/);
    // Hyprland's own tab bars are back on every window before the class of ours is gone.
    const tabs = added("cybexosTabs.cpp");
    assert.match(tabs.slice(tabs.indexOf("void cybexosTabsExit()")), /g_listeners\.clear\(\);[^]*seat\([^)]*, false\);[^]*g_strips\.clear\(\);/);
    // A picture keeps what its window was: never in a shared screen when that isn't.
    assert.match(flying, /\.noScreenShare = window->m_ruleApplicator->noScreenShare\(\)/);
});

test("the plugin is built from every file the patch adds", () => {
    const sources = patch.match(/^\+set\(SRC (.*)\)$/m)[1].split(" ");
    for (const [, name] of patch.matchAll(/^\+\+\+ b\/(cybexos\w+\.cpp)$/gm)) assert.ok(sources.includes(name), name);
});
