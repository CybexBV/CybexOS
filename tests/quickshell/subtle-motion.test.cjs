// The small one-shot animations: the light on a window's edge
// (desktop/hypr/window_light.lua and the titlebars plugin), the dock icon that
// waits for its window, the bell, the charger, the volume limit and the
// workspace marks. And the second round (2026-12-22): the screen melting
// between dark and light, dimming before a lock and going black before the
// session ends (ScreenCover), the place a window was sent to, blending icons,
// the dock making room, dismissed notifications and turning pages. What they
// share: each plays once and stops, and nothing moves under Reduce motion.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { shellDir, load } = require("./shell.cjs");
const { luaBinary } = require("./keybindings-support.cjs");

const hypr = path.resolve(shellDir, "../hypr");
const read = relative => fs.readFileSync(path.join(shellDir, relative), "utf8");
const D = load("DockHelpers.js");
const M = load("MotionHelpers.js");

// Runs `driver` after window_light.lua, with an `hl` double whose plugin
// records every light it is asked for.
function windowLight(driver) {
    const lua = luaBinary();
    assert.ok(lua, "Lua is required: run these tests through nix develop");
    const result = spawnSync(lua, ["-"], { encoding: "utf8", input: `
package.path = ${JSON.stringify(hypr)} .. "/?.lua;" .. package.path
local played, listeners, timers, removed, clock = {}, {}, {}, 0, 1000
local plugins = { { name = "hyprbars" } }
local config = {
  ["group.col.border_active"] = { colors = { "0xff52b4ff" }, angle = 0 },
  ["general.col.inactive_border"] = { colors = { "0xff2a2e37" }, angle = 0 },
}
os.time = function() return clock end
local bars = { light = function(spec) played[#played + 1] = spec; return true end }
hl = { plugin = setmetatable({}, { __index = function(_, key)
    assert(key == "hyprbars" and #plugins > 0, "plugin namespace read before the native registry")
    return bars
  end }),
  get_loaded_plugins = function() return plugins end,
  get_config = function(key) return config[key] end,
  timer = function(callback, options) assert(options.type == "oneshot"); timers[#timers + 1] = callback end,
  on = function(event, callback)
    listeners[event] = callback
    return { remove = function() removed = removed + 1 end }
  end }
local function window(changes)
  local value = { address = "0x1", mapped = true, hidden = false, active = false, size = { x = 900, y = 600 } }
  for key, entry in pairs(changes or {}) do value[key] = entry end
  return value
end
local function urgent(value)
  listeners["window.urgent"](value)
  while #timers > 0 do table.remove(timers, 1)() end
end
local light = require("window_light")
${driver}
print("LIGHT_OK")
` });
    assert.equal(result.status, 0, result.stderr || result.stdout);
    assert.match(result.stdout, /LIGHT_OK/);
}

test("an opened window gets one light in the theme's accent, brighter on a dark desktop", () => {
    windowLight(`
listeners["window.open"](window())
assert(#played == 1 and played[1].effect == "open" and played[1].window.address == "0x1")
assert(played[1].edge == "rgba(90cfffff)", played[1].edge)
assert(played[1].glow == "rgba(52b4ff43)", played[1].glow)
config["general.col.inactive_border"] = { colors = { "0xffd0d4dc" } }
config["group.col.border_active"] = { colors = { "0xff0a66c2" } }
listeners["window.open"](window())
assert(played[2].edge == "rgba(0a66c2ff)", "a light desktop keeps the accent itself")
config = {}
listeners["window.open"](window())
assert(played[3].glow == "rgba(52b4ff43)", "without a theme the vendor accent lights")
`);
});

test("windows too small, hidden or gone, and Optical effects off, stay plain", () => {
    windowLight(`
listeners["window.open"](window({ size = { x = 120, y = 400 } }))
listeners["window.open"](window({ size = { x = 400, y = 60 } }))
listeners["window.open"](window({ hidden = true }))
listeners["window.open"](window({ mapped = false }))
light.opened(nil)
__cybexos_optical_effects = false
listeners["window.open"](window())
urgent(window())
assert(#played == 0)
__cybexos_optical_effects = true
listeners["window.open"](window())
assert(#played == 1)
`);
});

test("without the plugin, or with one that has no light, windows simply open", () => {
    windowLight(`
bars.light = nil
assert(light.opened(window()) == false)
plugins = {}
assert(light.opened(window()) == false and light.asked(window()) == false)
`);
});

test("only a window left waiting asks for attention, and not again within four seconds", () => {
    windowLight(`
urgent(window({ active = true }))
assert(#played == 0, "an app that is being focused is marked urgent on the way")
urgent(window())
assert(#played == 1 and played[1].effect == "attention" and played[1].edge == "rgba(ffc266ff)" and played[1].glow == nil)
clock = clock + 3
urgent(window())
assert(#played == 1)
urgent(window({ address = "0x2" }))
assert(#played == 2, "another window has its own say")
clock = clock + 4
urgent(window())
assert(#played == 3)
-- A reload loads the module again; the old subscriptions go.
package.loaded.window_light = nil
require("window_light")
assert(removed == 2)
`);
});

test("the plugin offers the light, and the border no longer turns an invisible gradient", () => {
    const patch = fs.readFileSync(path.join(hypr, "titlebars-native-057.patch"), "utf8");
    assert.match(patch, /addLuaFunction\(OMARCHY_FLOATING_PHANDLE, "hyprbars", "light", ::cybexosLightLua\)/);
    assert.match(patch, /^\+set\(SRC [^)]*\bcybexosLight\.cpp\b/m);
    // A window on its way in is drawn in a buffer that cuts the glow off square.
    assert.match(patch, /hasActiveTransformers\(\)\)\n\+\s+m_glowFrom = m_progress->value\(\);/);
    // Finished, it draws nothing and asks for no frame.
    assert.match(patch, /if \(!m_progress \|\| !m_progress->isBeingAnimated\(\)\)\n\+    return;/);
    const look = fs.readFileSync(path.join(hypr, "looknfeel.lua"), "utf8");
    assert.match(look, /leaf = "borderangle", enabled = false/);
    const entry = fs.readFileSync(path.join(hypr, "hyprland.lua"), "utf8");
    assert.match(entry, /pcall\(require, "window_light"\)/);
    assert.ok(entry.indexOf('pcall(require, "workspaces")') < entry.indexOf('pcall(require, "window_light")'),
        "workspaces.lua loads the plugin first");
});

test("Settings sends Reduce motion and Optical effects to the compositor together", () => {
    const settings = read("Common/Settings.qml");
    assert.match(settings, /if \(typeof applyMotion === "function"\)\s+applyMotion\(\);/, "also once the file is read");
    const expression = settings.match(/readonly property string motionCommand: ([^]*?)\n    property/)[1];
    const command = (reducedMotion, opticalEffects, highContrast) =>
        new Function("reducedMotion", "opticalEffects", "highContrast", `return ${expression};`)(
            reducedMotion, opticalEffects, highContrast);
    assert.equal(command(false, true, false), "cybexos_reduced_motion(false); "
        + "if cybexos_optical_effects then cybexos_optical_effects(true) end");
    assert.match(command(true, true, true), /^cybexos_reduced_motion\(true\);.*cybexos_optical_effects\(false\) end$/);
    assert.match(command(false, false, false), /cybexos_optical_effects\(false\) end$/);
});

test("a launched app waits in the dock only until its first window", () => {
    const app = (key, running) => ({ key, running });
    const apps = [app("app:kitty", false), app("app:folio", true)];
    assert.deepEqual(D.stillStarting(["app:kitty", "app:folio", "app:gone", "app:kitty"], apps), ["app:kitty"]);
    assert.deepEqual(D.stillStarting(["app:kitty"], [app("app:kitty", true)]), []);
    assert.deepEqual(D.stillStarting(undefined, undefined), []);
    const dock = read("Common/Dock.qml");
    assert.match(dock, /id: startingTimeout\s+interval: 8000\s+onTriggered: root\.starting = \[\]/);
    // Check the signal follows the launch for external apps, built-in
    // windows and personal replacements of the packaged entries.
    const launch = read("Common/Pointer.qml").match(/^    function launch\([^]*?^    }/m)[0];
    const events = [];
    const context = {
        WindowFlights: { started(entry, origin) { events.push([entry.id, origin]); } },
        launched(id) { events.push(id); },
        Qt: { callLater(fn) { fn(); } },
        Software: { show() { events.push("software"); } },
        Updates: { show() { events.push("updates"); } },
        PointerHelpers: load("PointerHelpers.js"), current: "", AppEnvironment: { scoped: argv => argv },
        Quickshell: { execDetached(task) { events.push(Array.from(task.command)); } }
    };
    require("node:vm").runInNewContext(launch, context);
    context.launch({id: "folio", command: ["folio"]}, undefined, "dock");
    assert.deepEqual(events.splice(0), [["folio", "dock"], ["folio"], "folio"]);
    for (const [id, effect] of [["cybexos-software", "software"], ["cybexos-software-update", "updates"]]) {
        context.launch({id, command: [id]}, undefined, "dock");
        assert.deepEqual(events.splice(0), [[id, "dock"], effect, id]);
        context.launch({id, command: [id, "--custom"]}, undefined, "dock");
        assert.deepEqual(events.splice(0), [[id, "dock"], [id, "--custom"], id]);
    }
});

test("the volume keys and the shell agree on the events", () => {
    const bindings = fs.readFileSync(path.join(hypr, "bindings.lua"), "utf8");
    const osd = read("Common/Osd.qml");
    for (const event of ["cybexos-volume-up", "cybexos-volume-down"]) {
        assert.ok(bindings.includes(`"${event}"`), event);
        assert.ok(osd.includes(`"${event}"`), event);
    }
    const body = osd.match(/function pushVolume\(direction\) \{([^]*?)\n    \}/)[1];
    const push = (volume, direction) => {
        const seen = [];
        new Function("sink", "show", "active", "atLimit", "direction", body)(
            { audio: { volume } }, kind => seen.push(kind), true, way => seen.push(way), direction);
        return seen;
    };
    assert.deepEqual(push(1, 1), ["volume", 1]);
    assert.deepEqual(push(0, -1), ["volume", -1]);
    assert.deepEqual(push(0.95, 1), [], "a real change shows itself");
    assert.deepEqual(push(1, -1), []);
});

test("nothing loops: every one of these plays once, and none under Reduce motion", () => {
    for (const file of ["Bar/BarIcon.qml", "Bar/BarChip.qml", "Bar/Modules/Notifications.qml",
        "Bar/Modules/Battery.qml", "Bar/Workspaces.qml", "Common/OsdLevel.qml", "WindowSwitcherWindow.qml", "DockWindow.qml"])
        assert.doesNotMatch(read(file), /Animation\.Infinite/, file);
    assert.match(read("Bar/BarIcon.qml"), /function swing\(\) \{\s+if \(!Theme\.reducedMotion\)/);
    assert.match(read("Bar/BarChip.qml"), /function sweep\(\) \{\s+if \(!Theme\.opticalEffects\)\s+return;/);
    assert.match(read("Bar/BarChip.qml"), /onFinished: sweepLoader\.active = false/);
    assert.match(read("Bar/Workspaces.qml"), /urgent && !focused && !Theme\.reducedMotion/);
    assert.match(read("Common/OsdLevel.qml"), /if \(Theme\.reducedMotion \|\| limitNudge\.running\)\s+return;/);
    assert.match(read("DockWindow.qml"), /readonly property bool starting: root\.lift/);
    assert.match(read("WindowSwitcherWindow.qml"), /Spring \{\s+id: frame/, "which Reduce motion stops (spring.test.cjs)");
});

test("a row that leaves keeps its place among those that stay", () => {
    assert.deepEqual(M.withLeaving(["a", "b", "c"], ["a", "c"]), ["a", "b", "c"]);
    assert.deepEqual(M.withLeaving(["a", "b", "c"], ["c"]), ["a", "b", "c"]);
    assert.deepEqual(M.withLeaving(["a", "b"], []), ["a", "b"]);
    // The new order leads; what comes at the same moment is not displaced.
    assert.deepEqual(M.withLeaving(["a", "|", "x"], ["a", "y", "|", "z"]), ["a", "y", "|", "x", "z"]);
    assert.deepEqual(M.withLeaving([], ["a"]), ["a"]);
    assert.deepEqual(M.withLeaving(undefined, undefined), []);
});

test("pages turn the way the person goes", () => {
    const tabs = ["overview", "sound", "network", "notifications"];
    assert.equal(M.direction(tabs, "sound", "network"), 1);
    assert.equal(M.direction(tabs, "network", "sound"), -1);
    assert.equal(M.direction(tabs, "sound", "sound"), 0);
    // The compact Control Center: every tab hangs under the overview.
    const moved = ["notifications", "network", "overview"];
    assert.equal(M.direction(moved, "overview", "notifications", "overview"), 1);
    assert.equal(M.direction(moved, "network", "overview", "overview"), -1);
    assert.equal(M.direction(moved, "notifications", "network", "overview"), 1);
});

test("a window sent to a numbered workspace is told from one that is hidden", () => {
    assert.equal(M.windowMovedTo("55d0c8a1b2c0,3,3"), 3);
    assert.equal(M.windowMovedTo("55d0c8a1b2c0,-98,special:cybexos-minimized"), 0);
    assert.equal(M.windowMovedTo("55d0c8a1b2c0"), 0);
    assert.equal(M.windowMovedTo(undefined), 0);
});

test("levels of one meter blend in place, other marks also grow in", () => {
    assert.ok(M.sameMeter("wifi-2", "wifi"));
    assert.ok(M.sameMeter("volume", "volume-2"));
    assert.ok(!M.sameMeter("bell", "bell-off"));
    assert.ok(!M.sameMeter("wifi", "volume"));
});

test("dark and light change behind the cover when the shell offers one", () => {
    const settings = read("Common/Settings.qml");
    const body = settings.match(/\n    function set\(key, value, undoLabel\) \{([^]*?)\n    \}/)[1];
    const run = (transition, key, value, label = "") => {
        const done = [];
        const set = (...change) => done.push(change);
        new Function("key", "value", "modeTransition", "themeMode", "SettingsHelpers", "root", "setNow", "undoLabel", body)(
            key, value, transition, "dark", { normalizeKey: (_, given) => given }, { setNow: set }, set, label);
        return done;
    };
    let held = null;
    const cover = change => { held = change; };
    const pending = run(cover, "themeMode", "light", "Mode");
    assert.deepEqual(pending, [], "waits for the cover");
    held();
    assert.deepEqual(pending, [["themeMode", "light", "Mode"]], "Undo remains available after the transition");
    held = null;
    assert.deepEqual(run(cover, "themeMode", "dark"), [["themeMode", "dark", ""]], "no change, no cover");
    assert.deepEqual(run(cover, "accent", "#52b4ff"), [["accent", "#52b4ff", ""]]);
    assert.deepEqual(run(null, "themeMode", "light"), [["themeMode", "light", ""]]);
    assert.equal(held, null);
    assert.match(read("shell.qml"), /Settings\.modeTransition = change => ScreenCover\.through\(change\)/);
});

test("nothing can stay in front of the screen", () => {
    const cover = read("Common/ScreenCover.qml");
    assert.match(cover, /id: stillLimit; interval: 800; onTriggered: root\.changeBehind\(\)/);
    assert.match(cover, /id: holdLimit; interval: 800; onTriggered: root\.melt\(\)/);
    assert.match(cover, /dimLimit\.interval = \(length \+ 20\) \* 1000/);
    assert.match(cover, /id: blackLimit; interval: 25000; onTriggered: root\.clear\(\)/);
    assert.match(cover, /if \(NetworkOverlayState\.authenticationActive\)\s+root\.clear\(\)/, "a password prompt is seen");
    assert.match(cover, /!Theme\.opticalEffects \|\| GameMode\.active/);
    assert.match(cover, /if \(Theme\.reducedMotion \|\| GameMode\.active\)\s+return false;/);
    const window = read("ScreenCoverWindow.qml");
    assert.match(window, /mask: ScreenCover\.black \? null : passThrough/, "clicks pass through a dimmed screen");
    assert.match(window, /keyboardFocus: WlrKeyboardFocus\.None/);
    // Hyprland's first picture can be empty; a later one is waited for, and
    // nothing opaque sits behind it that would turn an empty one black.
    assert.match(window, /readonly property int enough: 3/);
    assert.match(window, /still\.frames === still\.enough\)\s+ScreenCover\.stillShown\(\)/);
    // Hyprland would otherwise pop the cover in like any other layer.
    const look = fs.readFileSync(path.join(hypr, "looknfeel.lua"), "utf8");
    assert.match(look, /name = "quickshell-no-animation",\s+match = \{ namespace = [^\n]*\|cover\)/);
});

test("the second round also plays once, and stops under Reduce motion", () => {
    for (const file of ["Common/ScreenCover.qml", "ScreenCoverWindow.qml", "Common/PageEnter.qml", "Common/PageLeave.qml",
        "Common/PlayGlyph.qml", "Common/Sym.qml", "Popovers/Drawer/DrawerNotifications.qml",
        "Popovers/Drawer/DrawerPopover.qml"])
        assert.doesNotMatch(read(file), /Animation\.Infinite|loops:/, file);
    assert.match(read("Common/Sym.qml"), /if \(blend && visible [^]*?!Theme\.reducedMotion/);
    assert.match(read("Common/Sym.qml"), /property bool blend: false/, "a list that reuses its rows does not blend");
    assert.match(read("Common/PlayGlyph.qml"), /enabled: root\.settled && root\.visible && !Theme\.reducedMotion/);
    for (const page of ["Common/PageEnter.qml", "Common/PageLeave.qml"])
        assert.match(read(page), /if \(Theme\.reducedMotion \|\| !way\)/, page);
    assert.match(read("Bar/Workspaces.qml"), /event\.name !== "movewindowv2" \|\| Theme\.reducedMotion \|\| GameMode\.active/);
    assert.match(read("DockWindow.qml"), /drawnKeys = lift \? MotionHelpers\.withLeaving\(drawnKeys, keys\) : keys;/);
    assert.match(read("Popovers/Drawer/DrawerNotifications.qml"), /if \(!visible \|\| Theme\.reducedMotion\)\s+return fold\.entries;/);
});
