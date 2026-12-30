// The Control Center and the menubar icons' panels (Popovers/Drawer, owner's
// design of 2026-12-29): their pure rules, and what the rest of the shell
// counts on. What a person can do with them is driven for real in
// tests/control-center.py.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir, load, untranslated } = require("./shell.cjs");

const drawerDir = path.join(shellDir, "Popovers", "Drawer");
const C = require(path.join(drawerDir, "ControlHelpers.js"));
const Tiles = load("ControlTiles.js");
const S = load("SettingsHelpers.js");
const R = load("PanelRegistryData.js");
const read = name => untranslated(fs.readFileSync(path.join(drawerDir, name), "utf8"));
const centre = read("DrawerPopover.qml");
const status = read("StatusPopover.qml");
const grid = read("TileGrid.qml");
const session = read("SessionPage.qml");
const notice = read("ControlNotice.qml");

test("only its own button opens the Control Center; every other icon has its own panel", () => {
    const icons = { audio: "sound", wifi: "network", bluetooth: "bluetooth", battery: "power",
        notifications: "notifications", tailscale: "network" };
    for (const [name, page] of Object.entries(icons)) {
        assert.equal(R.statusPage(name), page, name);
        assert.equal(R.edge(name), "", `${name} hangs under its own icon`);
    }
    assert.equal(R.statusPage("control"), "");
    assert.equal(R.byName("control").source, "Popovers/Drawer/DrawerPopover.qml");
    // Both draw the same pages, so one never has what the other lacks.
    for (const page of ["DrawerSound", "DrawerNetwork", "DrawerBluetooth", "DrawerPower"]) {
        assert.ok(centre.includes(`${page} {}`), `the Control Center has ${page}`);
        assert.ok(status.includes(`${page} {}`), `an icon opens ${page}`);
    }
    // The Control Center's own pages open in it, not as another panel.
    assert.doesNotMatch(centre, /Popouts\.openPanel/);
});

test("the line beside the battery says how long, or what it is doing", () => {
    const say = battery => C.batteryLine(battery).kind;
    assert.equal(say({ charging: false, pluggedIn: false, seconds: 22800 }), "left");
    assert.equal(say({ charging: false, pluggedIn: false, seconds: 0 }), "status", "no estimate yet");
    assert.equal(say({ charging: true, pluggedIn: true, seconds: 2520 }), "full");
    assert.equal(say({ charging: true, pluggedIn: true, seconds: 0 }), "status");
    assert.equal(say({ charging: false, pluggedIn: true, seconds: 900 }), "status", "held at its limit");
    assert.equal(C.batteryGlyph(78, false), "battery_5_bar");
    assert.equal(C.batteryGlyph(5, false), "battery_alert");
    assert.equal(C.batteryGlyph(5, true), "battery_charging_full");
    assert.deepEqual([79, 80, 90, NaN].map(value => C.severity(value, 80, 90)), [0, 1, 2, 0]);
});

test("the battery's line has a gap where nothing was read, and is faint where it is a guess", () => {
    const hour = (level, measured = true) => ({ level, measured });
    const line = C.chargeLine([hour(100), hour(50), hour(50, false), hour(0), hour(-1), hour(20)], 60, 102);
    // Edge to edge; the guessed hour is faint on both its sides.
    assert.deepEqual(line.read, [[[0, 1], [5, 1], [15, 51]], [[35, 101], [35, 101]], [[55, 81], [60, 81]]]);
    assert.deepEqual(line.guessed, [[[15, 51], [25, 51], [35, 101]]]);
    assert.equal(line.areas.length, 2, "nothing is drawn under the gap");
    for (const area of line.areas) {
        assert.equal(area[0][1], 102);
        assert.equal(area.at(-1)[1], 102);
    }
    assert.deepEqual(C.chargeLine([], 60, 102), { read: [], guessed: [], areas: [] });
    assert.deepEqual(C.chargeLine(undefined, 60, 102).areas, []);
});

test("the picture gives up height before anything has to scroll", () => {
    assert.equal(C.coverHeight(176, 96, 800, 470), 176);
    assert.equal(C.coverHeight(176, 96, 600, 470), 130);
    assert.equal(C.coverHeight(176, 96, 500, 470), 96, "never less than its words need");
    assert.equal(C.coverHeight(176, 96, 0, 470), 176, "no screen to fit yet");
    // The head and the foot stay; what is between them scrolls.
    const order = ["NowPlaying {", "id: bodyFlick", "ScrollChrome {", "id: foot\n"].map(part => centre.indexOf(part));
    assert.ok(order[0] > 0);
    assert.deepEqual(order, [...order].sort((a, b) => a - b), "layout and Tab order");
});

test("the tiles a person can choose are the ones there are", () => {
    assert.deepEqual(Object.keys(Tiles.TILES).sort(), [...S.CONTROL_TILE_IDS].sort());
    for (const id of S.CONTROL_TILE_IDS)
        assert.ok(grid.includes(`case "${id}":`), `${id} does something`);
    assert.equal(S.DEFAULT_CONTROL_TILES.length, 8, "two full rows");
    // The island's own first choice: nothing its header switches already.
    assert.equal(S.ISLAND_CONTROL_TILES.length, 8);
    assert.deepEqual(S.normalizeControlTiles(S.ISLAND_CONTROL_TILES), S.ISLAND_CONTROL_TILES, "all known, each once");
    for (const id of ["focus", "awake", "record"])
        assert.ok(!S.ISLAND_CONTROL_TILES.includes(id), id);
    assert.equal(S.shownControlTiles(S.DEFAULT_CONTROL_TILES, false, "island"), S.ISLAND_CONTROL_TILES);
    assert.equal(S.shownControlTiles(S.DEFAULT_CONTROL_TILES, false, "hug"), S.DEFAULT_CONTROL_TILES);
    assert.deepEqual(S.shownControlTiles(["focus"], true, "island"), ["focus"], "a person's own choice stays");
    assert.deepEqual(S.normalizeControlTiles(["night", "night", "nope", 3, "dark"]), ["night", "dark"]);
    assert.deepEqual(S.normalizeControlTiles([]), [], "none at all is a choice");
    assert.deepEqual(S.normalizeControlTiles("dark"), S.DEFAULT_CONTROL_TILES);
});

test("a tile shows what is in effect, and a press retries one that failed", () => {
    assert.match(grid, /case "night": return SysInfo\.nightLightEffective;/);
    assert.match(grid, /case "awake": return SysInfo\.idleInhibitEffective;/);
    assert.match(grid, /DrawerFormat\.togglePhase\(on, requested, pending, failureShown\)/);
    assert.match(grid, /root\.press\(modelData, DrawerFormat\.toggleTarget\(on, requested, pending\)\)/);
    assert.match(grid, /if \(target === SysInfo\.nightLight\)\s*SysInfo\.syncNightLight\(\);\s*else\s*SysInfo\.toggleNightLight\(\);/);
    assert.match(grid, /if \(target === SysInfo\.idleInhibited\)\s*SysInfo\.syncIdleInhibit\(\);\s*else\s*SysInfo\.toggleIdleInhibited\(\);/);
    assert.match(grid, /running: tile\.pending && root\.visible && !Theme\.reducedMotion/);
    // One from before the Control Center opened does not flash.
    assert.match(grid, /failureShown = settled && error !== "";/);
});

test("ending the session takes a held press, or an answered question", () => {
    assert.match(session, /if \(filled >= 1 && holding\) \{\s*holding = false;\s*root\.run\("shutdown"\);/);
    assert.match(session, /onReleased: shutdown\.release\(\)\s*onCanceled: shutdown\.release\(\)\s*onExited: shutdown\.release\(\)/);
    // A held key repeats; only its first press starts the hold.
    assert.match(session, /if \(!event\.isAutoRepeat\)\s*shutdown\.hold\(\);/);
    // A screen reader's press has no length, so it asks, and focus lands on Cancel.
    assert.match(session, /Accessible\.onPressAction: root\.ask\("shutdown"\)/);
    assert.match(session, /if \(root\.asking !== ""\)\s*cancel\.forceActiveFocus\(\);/);
    for (const action of ["logout", "reboot"])
        assert.match(session, new RegExp(`objectName: "session-${action}"[\\s\\S]{0,260}onPressed: root\\.ask\\("${action}"\\)`));
    assert.match(session, /onVisibleChanged: if \(!visible\) asking = ""/, "a question never outlives its page");
    assert.match(centre, /page === "session" && sessionItem\.dismiss\(\)\)\s*return true;/, "Escape answers it first");
});

test("a notice is for what is real, with one action", () => {
    // A failed check shows only once the updater answered and a check ran.
    assert.match(notice, /updateShown: Settings\.drawerOverview\.updates === true\s*&& updateService\.overviewVisible && \(!updateErrorOnly \|\| updateFailureReal\)/);
    assert.match(notice, /updateFailureReal: updateService\.statusLoaded && !updateService\.busy/);
    assert.match(notice,
        /updateErrorOnly: updateService\.error !== ""\s*&& !UpdatesHelpers\.overviewVisible\(updateService\.hasUpdates,\s*updateService\.nixosPending \? \{ request: updateService\.deployment\.request \}\s*: updateService\.deployment, ""\)/,
        "the same rule as Updates.overviewVisible, without the error");
    assert.match(notice, /restartPending: updateService\.page === "restart"/,
        "Restart… appears exactly where Software Update offers Restart Now");
    assert.doesNotMatch(notice, /Session\./, "it never restarts by itself");
    assert.equal((notice.match(/PanelButton \{/g) || []).length, 1);
    assert.match(notice, /PowerProfileState\.ready && !PowerProfileState\.powerSaver/, "Saver is offered only while it is off");
});

test("nothing runs for a panel that is not looked at", () => {
    assert.match(centre, /Claim \{\s*active: root\.visible\s*onClaimed: \{\s*SysInfo\.acquire\(\);/);
    // A page is there only while it shows, so its claims let go with it.
    assert.match(centre, /active: sub\.visible && root\.visible/);
    assert.match(read("DrawerProcesses.qml"), /Claim \{\s*active: root\.visible/);
    assert.match(read("DrawerSound.qml"), /enabled: root\.visible && !!Audio\.source && !Audio\.sourceMuted/);
});

test("one choice out of a few moves the focus before it chooses", () => {
    const segments = read("PanelSegments.qml");
    const focus = segments.indexOf("segments.itemAt(next).forceActiveFocus();");
    assert.ok(focus > 0 && focus < segments.indexOf("root.choose(next);"));
    assert.match(segments, /activeFocusOnTab: on \|\| \(!root\.anyChosen && index === 0\)/, "one Tab stop");
    assert.match(segments, /DrawerFormat\.segmentTarget\(event\.key, index, segments\.count\)/);
    assert.match(segments, /if \(entry !== undefined && entry\.value !== current\)/, "the chosen one asks for nothing");
});
