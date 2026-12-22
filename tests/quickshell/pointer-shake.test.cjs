// Shake to find the pointer: what counts as a shake (the plugin's own
// detector, taken from titlebars-native-057.patch and compiled here), how
// desktop/hypr/pointer_shake.lua sets the plugin up, and the setting's way
// from Settings to the compositor. nix/tests/hyprland-pointer.nix shakes a
// real pointer.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { shellDir, load } = require("./shell.cjs");
const { luaBinary } = require("./keybindings-support.cjs");

const hypr = path.resolve(shellDir, "../hypr");
const read = relative => fs.readFileSync(path.join(shellDir, relative), "utf8");
const patch = fs.readFileSync(path.join(hypr, "titlebars-native-057.patch"), "utf8");
const source = patch.slice(patch.indexOf("+++ b/cybexosShake.cpp")).split("\n").slice(2)
    .filter(line => line.startsWith("+")).map(line => line.slice(1)).join("\n");
const H = load("SettingsHelpers.js");

function lua(driver) {
    const binary = luaBinary();
    assert.ok(binary, "Lua is required: run these tests through nix develop");
    const result = spawnSync(binary, ["-"], { encoding: "utf8", input: driver });
    assert.equal(result.status, 0, result.stderr);
    return result.stdout;
}

// pointer_shake.lua after `before`, with an `hl` double whose plugin records
// what it is told.
function setUp(before, after) {
    return lua(`
package.path = ${JSON.stringify(hypr)} .. "/?.lua;" .. package.path
local told, plugins = {}, { { name = "hyprbars" } }
local bars = { pointer_shake = function(spec) told[#told + 1] = spec return {} end }
hl = { get_loaded_plugins = function() return plugins end, plugin = { hyprbars = bars } }
${before}
local shake = require("pointer_shake")
${after}
`);
}

const tuning = Object.fromEntries(setUp("",
    'for key, value in pairs(shake.tuning) do print(key .. "=" .. value) end').trim().split("\n")
    .map(line => line.split("=")).map(([key, value]) => [key, Number(value)]));

const compiler = ["c++", "g++", "clang++"].find(name => spawnSync(name, ["--version"]).status === 0);

test("a shake makes the pointer large; ordinary movements don't", { skip: !compiler && "no C++ compiler" }, t => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "cybexos-tests.shake."));
    t.after(() => fs.rmSync(root, { recursive: true, force: true }));
    const piece = (start, end) => source.slice(source.indexOf(start), source.indexOf(end, source.indexOf(start)) + end.length);
    fs.writeFileSync(path.join(root, "shake.cpp"), `
#include <array>
#include <chrono>
#include <cmath>
#include <iostream>
${piece("using Clock", "MOST_TURNS = 16;")}
${piece("struct STuning", "\n};")}
${piece("class CSwings", "\n};")}
int main() {
  STuning tuning{.turns = ${tuning.turns}, .within = Millis(${tuning.within}), .swing = ${tuning.swing}};
  CSwings swings;
  long ms; double at; int shaken = 0;
  while (std::cin >> ms >> at)
    if (swings.turned(at, tuning.swing) && swings.shaken(Clock::time_point(Millis(ms)), tuning)) shaken++;
  std::cout << shaken;
}`);
    const built = spawnSync(compiler, ["-std=c++20", "-o", path.join(root, "shake"), path.join(root, "shake.cpp")], { encoding: "utf8" });
    assert.equal(built.status, 0, built.stderr);
    // A mouse that reports every 8 ms.
    const shakes = (seconds, at) => {
        let input = "";
        for (let ms = 0; ms <= seconds * 1000; ms += 8) input += `${ms} ${Math.round(at(ms / 1000))}\n`;
        return Number(spawnSync(path.join(root, "shake"), { input, encoding: "utf8" }).stdout);
    };
    const swing = (width, hertz) => s => 600 + width / 2 * Math.sin(2 * Math.PI * hertz * s);
    assert.ok(shakes(1, swing(200, 5)) > 0, "a quick shake");
    assert.ok(shakes(1, swing(60, 4)) > 0, "a small one");
    assert.ok(shakes(1, s => swing(300, 5)(s) + 400 * s), "one that wanders off");
    assert.equal(shakes(5, swing(500, 1.5)), 0, "to and fro at an ordinary pace");
    assert.equal(shakes(5, swing(20, 8)), 0, "a trembling hand");
    assert.equal(shakes(1, s => 2000 * s), 0, "a fast sweep");
    assert.equal(shakes(1, s => s < 0.3 ? 3000 * s : 900 - 60 * Math.sin(Math.min(1, (s - 0.3) * 4) * Math.PI)), 0,
        "a fast move that overshoots");
});

test("pointer_shake.lua hands the plugin the setting and every number", () => {
    assert.deepEqual(Object.keys(tuning).sort(), ["grow", "hold", "shrink", "size", "swing", "turns", "within"]);
    for (const field of Object.keys(tuning))
        assert.match(source, new RegExp(`(NUMBER|TIME)\\("${field}"\\)`), field);
    setUp("", `
assert(#told == 1 and told[1].enabled == true and told[1].size == 3.6)
__cybexos_pointer_shake = false
assert(shake.apply() == false and told[2].enabled == false)`);
    setUp("__cybexos_pointer_shake = false", "assert(#told == 1 and told[1].enabled == false)");
});

test("without the plugin, or with an older one, nothing happens", () => {
    setUp("bars.pointer_shake = nil", "assert(#told == 0 and shake.apply() == false)");
    setUp("plugins = {}", "assert(#told == 0 and shake.apply() == false)");
});

test("the compositor starts with the stored choice, on unless turned off", t => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "cybexos-tests.shake."));
    t.after(() => fs.rmSync(root, { recursive: true, force: true }));
    fs.mkdirSync(path.join(root, ".config/cybexos"), { recursive: true });
    const stored = settings => {
        fs.writeFileSync(path.join(root, ".config/cybexos/shell.json"), settings);
        return lua(`
local noop = function() end
local rule = function() return { set_enabled = noop } end
os.getenv = function(name) return name == "HOME" and ${JSON.stringify(root)} or nil end
hl = { config = noop, curve = noop, animation = noop, window_rule = noop, workspace_rule = rule, layer_rule = rule,
  get_config = noop, get_monitors = function() return {} end, on = function() return { remove = noop } end }
local applied = 0
dofile(${JSON.stringify(path.join(hypr, "looknfeel.lua"))})
io.write(tostring(__cybexos_pointer_shake))
-- A change reaches the plugin through the module, once that is there.
package.loaded.pointer_shake = { apply = function() applied = applied + 1 end }
cybexos_pointer_shake(false)
assert(__cybexos_pointer_shake == false and applied == 1)`);
    };
    assert.equal(stored("{}"), "true");
    assert.equal(stored(JSON.stringify(H.merge({ pointerShake: false }), null, 2)), "false");
    assert.equal(stored('{"pointerShake": "no"}'), "true");
    const entry = fs.readFileSync(path.join(hypr, "hyprland.lua"), "utf8");
    assert.match(entry, /"window_light", "pointer_shake" \}\) do\s+package\.loaded\[module\] = nil/);
    assert.ok(entry.indexOf('pcall(require, "workspaces")') < entry.indexOf('pcall(require, "pointer_shake")'),
        "workspaces.lua loads the plugin first");
});

test("the switch is stored, found and sent to the compositor", () => {
    assert.equal(H.defaults().pointerShake, true);
    assert.equal(H.merge({ pointerShake: false }).pointerShake, false);
    assert.equal(H.merge({ pointerShake: "no" }).pointerShake, true);
    const settings = read("Common/Settings.qml");
    assert.match(settings, /property bool pointerShake: defaults\.pointerShake/);
    assert.match(settings, /onPointerShakeChanged: \{\s+scheduleSave\(\);\s+applyPointerHiding\(\);/);
    const body = settings.match(/function pointerHidingLua\(\) \{([^]*?)\n    \}/)[1];
    const command = new Function("pointerHideTyping", "pointerHideIdle", "pointerShake", body);
    assert.equal(command(false, 0, true), "hl.config({ cursor = { hide_on_key_press = false, inactive_timeout = 0 } })"
        + "; if cybexos_pointer_shake then cybexos_pointer_shake(true) end");
    assert.match(command(true, 3, false), /cybexos_pointer_shake\(false\) end$/);
    assert.match(read("Settings/AppearancePage.qml"),
        /label: I18n\.tr\("Shake to find the pointer"\)\s+settingKey: "pointerShake"/);
    assert.ok(load("SettingsSearchData.js").ROWS.some(row => row.key === "pointerShake" && row.group === "Pointer"));
});

test("the plugin offers the shake, does nothing at rest, and always lets go of the pointer", () => {
    assert.match(patch, /addLuaFunction\(OMARCHY_FLOATING_PHANDLE, "hyprbars", "pointer_shake", ::cybexosShakeLua\)/);
    assert.match(patch, /\+  cybexosLightExit\(\);\n\+  cybexosShakeExit\(\);/);
    assert.match(source, /makeShared<CEventLoopTimer>\(std::nullopt,/, "the timer waits, disarmed");
    assert.match(source, /~CShake\(\) \{\s+stop\(\);/);
    for (const never of ["hasHeldButtons", "isConstrained", "isLocked", "shouldRenderCursor", "isSessionLocked"])
        assert.ok(source.slice(source.indexOf("static bool welcome()")).split("\n  }")[0].includes(never), never);
});
