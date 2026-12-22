// Windows grow out of the icon they were started from and go into the dock, or
// into the number of their workspace on the bar
// (Common/WindowFlights.qml): where the icons are, whose window to expect, and
// how Hyprland is told. tests/quickshell/window-motion.test.cjs holds the
// other end, desktop/hypr/window_flight.lua.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir, load } = require("./shell.cjs");

const D = load("DockHelpers.js"), W = load("WindowCommands.js");
const read = relative => fs.readFileSync(path.join(shellDir, relative), "utf8");
const measures = { padding: 6, itemGap: 2, itemSize: 48, separatorSize: 9, iconSize: 36, dockHeight: 60, offset: 8,
    lift: 2, hidden: false };

test("icons are counted from the middle of the dock's lower edge", () => {
    assert.deepEqual(D.iconPlaces(["app:a", "app:b", "app:c"], measures),
        { "app:a": { x: -50, y: -40 }, "app:b": { x: 0, y: -40 }, "app:c": { x: 50, y: -40 } });
    // The line between the pinned apps and the others takes room, not a place.
    const split = D.iconPlaces(["app:a", "|", "app:b"], measures);
    assert.deepEqual(Object.keys(split), ["app:a", "app:b"]);
    assert.equal(split["app:b"].x - split["app:a"].x, 50 + 11);
    assert.equal(split["app:a"].x + split["app:b"].x, 0);
    // Out of view, windows go over the edge where it would be.
    assert.equal(D.iconPlaces(["app:a"], { ...measures, hidden: true })["app:a"].y, -1, "on the screen, at its edge");
    assert.deepEqual(D.iconPlaces(undefined, measures), {});
});

test("every window of an app goes to that app's icon", () => {
    const places = { "app:a": { x: -25, y: -40 } };
    assert.deepEqual(D.windowPlaces([{ key: "app:a", windows: ["1f", "2f"] }, { key: "app:b", windows: ["3f"] }], places),
        [{ address: "1f", x: -25, y: -40 }, { address: "2f", x: -25, y: -40 }]);
});

test("a window is known by its app's id, its class or its program", () => {
    const entry = (id, startupClass, command, runInTerminal = false) => ({ id, startupClass, command, runInTerminal });
    assert.deepEqual(D.windowNames(entry("org.gnome.TextEditor", "", ["gnome-text-editor"]), [], "kitty"),
        { names: ["org.gnome.texteditor", "texteditor", "gnome-text-editor"], prefixes: [] });
    assert.deepEqual(D.windowNames(entry("com.onepassword.OnePassword", "1Password", ["/run/current-system/sw/bin/1password"]), [], "").names,
        ["com.onepassword.onepassword", "onepassword", "1password"]);
    assert.deepEqual(D.windowNames(entry("btop", "", ["btop"], true), [], "kitty").names, ["btop", "kitty"]);
    assert.ok(!D.windowNames(entry("spotify", "", ["env", "X=1", "spotify"]), [], "").names.includes("env"));
    assert.deepEqual(D.windowNames(entry("cybexos-webapp-mail", "", ["google-chrome"]),
        [{ id: "mail", url: "https://mail.example.com/box" }], "").prefixes[0], "chrome-mail.example.com__box-");
    assert.deepEqual(D.windowNames(null, null, ""), { names: [], prefixes: [] });
});

test("Hyprland is told with numbers and quoted names only", () => {
    assert.equal(W.flightDock("DP-1", 36, [{ address: "55aa", x: -25, y: -40.04 }]),
        'require("window_flight").dock("DP-1", { layer = "qs-dock", size = 36, icons = {["0x55aa"]={-25,-40}} })');
    assert.equal(W.flightDock("DP-1", 36, []), 'require("window_flight").dock("DP-1", { layer = "qs-dock", size = 36, icons = {} })');
    assert.equal(W.flightDock("DP-1", 36, [{ address: '1" }) os.exit(', x: 1, y: 1 }, { address: "5", x: NaN, y: 1 }]),
        'require("window_flight").dock("DP-1", { layer = "qs-dock", size = 36, icons = {} })');
    assert.equal(W.flightDock("a\nb", 36, []), "");
    assert.equal(W.flightBar("DP-1", 26, [{ id: 3, x: 80, y: 20.04 }]),
        'require("window_flight").bar("DP-1", { layer = "qs-bar", size = 26, places = {[3]={80,20}} })');
    assert.equal(W.flightBar("DP-1", 26, [{ id: "3] = os.exit(", x: 1, y: 1 }, { id: -98, x: 1, y: 1 }, { id: 4, x: 1, y: NaN }]),
        'require("window_flight").bar("DP-1", { layer = "qs-bar", size = 26, places = {} })');
    assert.equal(W.flightBar("a\nb", 26, []), "");
    const whose = { names: ["kitty", 'a"b'], prefixes: [] };
    assert.equal(W.flightStarted(whose, { layer: "qs-launcher", output: "DP-1", x: 40, y: 120, size: 36 }),
        'require("window_flight").started({ names = {"kitty","a\\"b"}, prefixes = {}, layer = "qs-launcher", output = "DP-1", '
        + "x = 40, y = 120, size = 36, edge = false })");
    assert.equal(W.flightStarted({ names: [], prefixes: [] }, { layer: "qs-dock", output: "DP-1", x: 1, y: 1, size: 36 }), "");
    assert.equal(W.flightStarted(whose, { layer: "qs-dock", output: "DP-1", x: Infinity, y: 1, size: 36 }), "");
});

test("the dock comes before the clicked icon, and nothing is said under Reduce motion", () => {
    const flights = read("Common/WindowFlights.qml");
    assert.match(flights, /if \(!entry \|\| Theme\.reducedMotion \|\| GameMode\.active\)\s+return;/);
    assert.match(flights, /const from = icon \? \{ layer: "qs-dock"[^}]*edge: true \}\s+: origin;/);
    // Where no dock is, the Dock singleton and its polling never start.
    assert.match(flights, /dock \? Dock\.terminalId : "kitty"/);
    const pointer = read("Common/Pointer.qml");
    assert.ok(pointer.indexOf("WindowFlights.started(desktopEntry, origin)") < pointer.indexOf("Quickshell.execDetached(context)"),
        "Hyprland knows before the window can be there");
    assert.match(read("DockWindow.qml"), /Component\.onDestruction: if \(placedOn !== ""\) WindowFlights\.setDock\(placedOn, null\)/);
    assert.match(read("DockWindow.qml"), /PauseAnimation \{ duration: WindowFlights\.drawn \? Theme\.calm - Theme\.quick : 0 \}/);
    assert.match(read("LauncherView.qml"), /LauncherProviders\.activate\(row, copyOnly === true, originOf\(row\)\)/);
});

test("the bar keeps what is minimized only where there is no dock", () => {
    const flights = read("Common/WindowFlights.qml"), bar = read("Bar/Workspaces.qml");
    assert.match(flights, /function barKeeps\(output\) \{ return output !== "" && docks\[output\] === undefined; \}/);
    assert.match(bar, /away: WindowFlights\.barKeeps\(root\.monitorName\)\s+\? DesktopWorkspaces\.minimizedOn\(wsId\) : 0/);
    assert.match(bar, /Component\.onDestruction: if \(placedOn !== ""\) WindowFlights\.setBar\(placedOn, null\)/);
    // A click, and a press by assistive technology, do the same.
    assert.match(bar, /onClicked: slot\.press\(\)/);
    assert.match(bar, /Accessible\.onPressAction: \{\s+workspaceState\.pulseCenter\(\);\s+press\(\);/);
    assert.match(bar, /if \(!focused \|\| away === 0 \|\| !DesktopWorkspaces\.restoreLast\(wsId\)\)\s+root\.focusWorkspace\(wsId\);/);
});

test("what the shell says, Hyprland's side understands", () => {
    const { spawnSync } = require("node:child_process");
    const { luaBinary } = require("./keybindings-support.cjs");
    const binary = luaBinary();
    assert.ok(binary, "Lua is required: run these tests through nix develop");
    const hypr = path.resolve(shellDir, "../hypr");
    const whose = D.windowNames({ id: "org.gnome.TextEditor", command: ["gnome-text-editor"] }, [], "kitty");
    const result = spawnSync(binary, ["-"], { encoding: "utf8", input: `
package.path = ${JSON.stringify(hypr)} .. "/?.lua;" .. package.path
local flown, layers, opened = {}, {
  ["qs-bar"] = { x = 0, y = 4, w = 2560, h = 40, mapped = true },
  ["qs-dock"] = { x = 1000, y = 1240, w = 560, h = 200, mapped = true },
  ["qs-launcher"] = { x = 900, y = 300, w = 760, h = 620, mapped = true },
}, nil
hl = { get_loaded_plugins = function() return { { name = "hyprbars" } } end,
  plugin = { hyprbars = { flight = function(spec) flown[#flown + 1] = spec return true end } },
  get_layers = function(query) assert(query.monitor == "DP-1") return { layers[query.namespace] } end,
  on = function(event, callback) if event == "window.open" then opened = callback end return { remove = function() end } end }
local flight = require("window_flight")
local function show(place) return place and ("%g %g %g %g"):format(place.x, place.y, place.w, place.h) or "nowhere" end
-- Hyprland's own objects are no tables.
local function object(fields) return debug.setmetatable(io.tmpfile(), { __index = fields }) end
local window = object({ address = "0x55AA", monitor = object({ name = "DP-1" }), workspace = object({ id = 3 }),
  class = "org.gnome.TextEditor", initial_class = "" })
${W.flightBar("DP-1", 26, [{ id: 2, x: 48, y: 20 }, { id: 3, x: 80, y: 20 }])}
print(show(flight.place(window)))
${W.flightDock("DP-1", 36, [{ address: "55aa", x: -25, y: -40 }])}
print(show(flight.place(window)))
layers["qs-dock"].x, layers["qs-dock"].w = 975, 610
print(show(flight.place(window)))
${W.flightDock("DP-1", 0, [])}
print(show(flight.place(window)))
${W.flightBar("DP-1", 1, [])}
print(show(flight.place(window)))
${W.flightStarted(whose, { layer: "qs-launcher", output: "DP-1", x: 40, y: 120, size: 36 })}
assert(opened(window)) print(show(flown[#flown])) assert(not opened(window), "once")
${W.flightStarted(whose, { layer: "qs-dock", output: "DP-1", x: 25, y: -40, size: 36, edge: true })}
assert(opened(window)) print(show(flown[#flown]))
layers["qs-launcher"] = nil
${W.flightStarted(whose, { layer: "qs-launcher", output: "DP-1", x: 40, y: 120, size: 36 })}
assert(not opened(window), "a surface that is gone has no place")
` });
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(result.stdout.trim().split("\n"), [
        "67 11 26 26", // no dock yet: the number of its workspace on the bar
        "1237 1382 36 36", // 25 left of the dock's middle, 40 above its lower edge
        "1237 1382 36 36", // the dock grew to both sides: the icon is where it was
        "67 11 26 26", // the dock went
        "nowhere",
        "922 402 36 36",
        "1287 1382 36 36"
    ]);
});
