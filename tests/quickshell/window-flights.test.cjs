// Windows grow out of the icon they were started from and go into the dock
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
    assert.equal(D.iconPlaces(["app:a"], { ...measures, hidden: true })["app:a"].y, 18);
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
