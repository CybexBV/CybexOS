// The Control Center (Popovers/Drawer, owner's design of 2026-12-28): its pure
// rules, and what the rest of the shell counts on. What a person can do with
// it is driven for real in tests/control-center.py.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir, load, untranslated } = require("./shell.cjs");

const drawerDir = path.join(shellDir, "Popovers", "Drawer");
const C = require(path.join(drawerDir, "ControlHelpers.js"));
const Tiles = load("ControlTiles.js");
const S = load("SettingsHelpers.js");
const N = load("NotifPolicy.js");
const read = name => untranslated(fs.readFileSync(path.join(drawerDir, name), "utf8"));
const drawer = read("DrawerPopover.qml");
const switches = read("ControlSwitches.qml");
const session = read("SessionTray.qml");
const notice = read("ControlNotice.qml");

test("every tray has a row to open under, and the panels among them a name", () => {
    const { PANELS, drawerTab } = load("PanelRegistryData.js");
    for (const [tray, panel] of Object.entries(C.PANELS)) {
        assert.equal(drawerTab(panel), tray, `${panel} opens the Control Center with ${tray} out`);
        assert.ok(PANELS.some(row => row.name === panel));
    }
    // Each named tray is drawn in the row that rule gives it.
    const rows = { head: "headTray", stage: "stageTray", links: "linksTray", switches: "switchesTray", foot: "footTray" };
    for (const [tray, slot] of Object.entries(C.SLOTS)) {
        const at = drawer.indexOf(`id: ${rows[slot]}`);
        const own = drawer.slice(at, drawer.indexOf("\n                }\n", at));
        assert.ok(at > 0 && own.includes(`name: "${tray}"`), `${tray} in ${rows[slot]}`);
    }
    assert.equal(C.slotFor("nothing"), "");
    assert.equal(C.panelFor("session"), "");
});

test("the first line says how long the battery lasts, or what it is doing", () => {
    const say = battery => C.batteryHeadline(battery).kind;
    assert.equal(say({ charging: false, pluggedIn: false, seconds: 22800 }), "left");
    assert.equal(say({ charging: false, pluggedIn: false, seconds: 0 }), "level", "no estimate yet");
    assert.equal(say({ charging: true, pluggedIn: true, seconds: 2520 }), "charging");
    assert.equal(say({ charging: true, pluggedIn: true, seconds: 0 }), "status");
    assert.equal(say({ charging: false, pluggedIn: true, seconds: 900 }), "status", "held at its limit");
});

test("a computer on mains power says only what needs doing", () => {
    assert.equal(C.concern({ disk: 0, memory: 0, heat: 0 }), "");
    assert.equal(C.concern({ disk: 2, memory: 2, heat: 0 }), "disk", "one thing at a time");
    assert.equal(C.concern({ memory: 1, heat: 2 }), "heat", "the worst first");
    assert.deepEqual([79, 80, 90, NaN].map(value => C.severity(value, 80, 90)), [0, 1, 2, 0]);
});

test("the glance shows the newest two sources and counts the rest", () => {
    const from = (key, app, urgency = 1) => ({ key, appName: app, desktopEntry: app, urgency });
    const fold = entries => N.historyFold(entries, {}, 2);
    const seen = C.glance(fold([from("a", "chat"), from("b", "mail"), from("c", "chat"), from("d", "news")]), 2);
    assert.deepEqual(seen.rows.map(row => [row.entry.key, row.count]), [["a", 2], ["b", 1]]);
    assert.equal(seen.more, 1, "the chat's second one stands behind its first");
    assert.deepEqual(C.glance(fold([]), 2), { rows: [], more: 0 });
});

test("the next appointment is the one to be on time for", () => {
    const now = 1000000, event = (startMs, endMs, extra = {}) => ({ startMs, endMs, ...extra });
    const later = event(now + 500, now + 900), going = event(now - 100, now + 100);
    assert.equal(C.nextEvent([later, going], now, now + 1000), going);
    assert.equal(C.nextEvent([later], now, now + 1000), later);
    assert.equal(C.nextEvent([later], now, now + 400), null, "too far off");
    assert.equal(C.nextEvent([event(now - 500, now)], now, now + 1000), null, "over");
    assert.equal(C.nextEvent([event(now - 1, now + 9, { allDay: true })], now, now + 1000), null);
    assert.equal(C.nextEvent(undefined, now, now + 1000), null);
});

test("a cover gives the colour that glows on it, whatever fills most of it", () => {
    const pixels = (...rows) => rows.flatMap(([count, ...rgb]) => Array(count).fill([...rgb, 255]).flat());
    const hue = seen => Math.round(seen.h * 360);
    // A small orange sun over large dark purple hills.
    const sunset = C.coverColour(pixels([200, 41, 18, 67], [40, 255, 138, 94]));
    assert.ok(hue(sunset) > 5 && hue(sunset) < 30, String(hue(sunset)));
    assert.ok(sunset.l > 0.6, "light enough for dark marks on it");
    const red = C.coverColour(pixels([10, 250, 20, 30], [10, 250, 30, 10]));
    assert.ok(hue(red) < 10 || hue(red) > 350, "hues either side of red do not average to blue");
    assert.equal(C.coverColour(pixels([64, 128, 128, 128])).s, 0, "a grey cover stays grey");
    assert.equal(C.coverColour([]).s, 0);
});

test("the fader's edge follows the tile's corner", () => {
    assert.equal(C.cornerInset(18, 18), 0);
    assert.equal(C.cornerInset(0, 18), 18);
    assert.ok(C.cornerInset(9, 18) > 2 && C.cornerInset(9, 18) < 3);
    assert.equal(C.cornerInset(5, 0), 0);
});

test("the switches a person can choose are the ones there are", () => {
    assert.deepEqual(Object.keys(Tiles.TILES).sort(), [...S.CONTROL_TILE_IDS].sort());
    for (const [id, tile] of Object.entries(Tiles.TILES)) {
        assert.match(tile.colour, /^#[0-9a-f]{6}$/, id);
        assert.ok(S.contrastRatio("#ffffff", tile.colour) >= 3, `a white mark reads on ${id}'s ${tile.colour}`);
        assert.ok(switches.includes(`case "${id}":`), `${id} does something`);
    }
    for (const colour of Object.values(Tiles.CONNECTIONS))
        assert.ok(S.contrastRatio("#ffffff", colour) >= 3, colour);
    assert.deepEqual(S.normalizeControlTiles(["night", "night", "nope", 3, "dark"]), ["night", "dark"]);
    assert.deepEqual(S.normalizeControlTiles([]), [], "none at all is a choice");
    assert.deepEqual(S.normalizeControlTiles("dark"), S.DEFAULT_CONTROL_TILES);
});

test("a switch shows what is in effect, and a press retries one that failed", () => {
    assert.match(switches, /case "night": return SysInfo\.nightLightEffective \|\| SysInfo\.nightLightWaiting;/);
    assert.match(switches, /case "awake": return SysInfo\.idleInhibitEffective;/);
    assert.match(switches, /DrawerFormat\.togglePhase\(on, requested, pending, failureShown\)/);
    assert.match(switches, /root\.press\(modelData, DrawerFormat\.toggleTarget\(on, requested, pending\)\)/);
    assert.match(switches, /if \(target === SysInfo\.nightLight\)\s*SysInfo\.syncNightLight\(\);\s*else\s*SysInfo\.toggleNightLight\(\);/);
    assert.match(switches, /if \(target === SysInfo\.idleInhibited\)\s*SysInfo\.syncIdleInhibit\(\);\s*else\s*SysInfo\.toggleIdleInhibited\(\);/);
    assert.match(switches, /running: tile\.pending && root\.visible && !Theme\.reducedMotion/);
    // One from before the Control Center opened does not flash.
    assert.match(switches, /failureShown = settled && error !== "";/);
});

test("ending the session takes a held press, or an answered question", () => {
    const held = [...session.matchAll(/\{ id: "(\w+)", glyph: "[\w-]+", label: "([^"]+)", hold: (true|false) \}/g)]
        .map(match => [match[1], match[3]]);
    assert.deepEqual(held, [["sleep", "false"], ["logout", "true"], ["reboot", "true"], ["shutdown", "true"]]);
    assert.match(session, /if \(filled >= 1 && holding\) \{\s*holding = false;\s*root\.run\(modelData\.id\);/);
    assert.match(session, /onReleased: action\.release\(\)\s*onCanceled: action\.release\(\)\s*onExited: action\.release\(\)/);
    // A held key repeats; only its first press starts the hold.
    assert.match(session, /if \(!event\.isAutoRepeat\)\s*action\.hold\(\);/);
    // A screen reader's press has no length, so it asks, and focus lands on Cancel.
    assert.match(session, /Accessible\.onPressAction: modelData\.hold \? root\.ask\(modelData\.id\) : root\.run\(modelData\.id\)/);
    assert.match(session, /if \(root\.asking !== ""\)\s*cancel\.forceActiveFocus\(\);/);
    assert.match(session, /onVisibleChanged: if \(!visible\) asking = ""/, "a question never outlives its tray");
    assert.match(drawer, /if \(tray === "session" && headTray\.answer\(\)\)\s*return true;/, "Escape answers it first");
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
    assert.equal((notice.match(/ActionButton \{/g) || []).length, 1);
    assert.match(notice, /PowerProfileState\.ready && !PowerProfileState\.powerSaver/, "Saver is offered only while it is off");
});

test("the header and footer stay, and only what is between them scrolls", () => {
    const order = ["ControlHead {", "DrawerArrival {", "id: bodyFlick", "ScrollChrome {", "id: foot\n"].map(part => drawer.indexOf(part));
    assert.deepEqual(order, [...order].sort((a, b) => a - b), "layout and Tab order");
    assert.ok(order[0] > 0);
    assert.match(drawer, /bodyHeight: Math\.min\(bodyFull, bodyLimit\)/);
    assert.match(drawer, /bodyFull: body\.implicitHeight \+ body\.settling/, "the card goes where the trays will end");
    assert.match(read("ControlTray.qml"), /length: Theme\.popoutMorphDuration/, "on the card's own spring");
    assert.match(fs.readFileSync(path.join(shellDir, "Bar/PopoutHost.qml"), "utf8"),
        /Spring \{ id: cardH; to: host\.renderedH; live: host\.morphs; length: Theme\.popoutMorphDuration \}/);
});

test("nothing runs for a Control Center that is not looked at", () => {
    assert.match(drawer, /Claim \{\s*active: root\.visible\s*onClaimed: \{\s*SysInfo\.acquire\(\);/);
    // The output's level holds a capture stream open.
    assert.match(drawer, /listening: root\.visible && volume\.shown && Media\.playing && Audio\.ready && !Audio\.muted\s*&& !Theme\.reducedMotion/);
    assert.match(read("SoundLevel.qml"), /enabled: root\.listening\s*\}\s*Timer \{\s*interval: 50\s*repeat: true\s*running: root\.listening/);
    assert.match(read("NowTile.qml"), /Claim \{\s*active: root\.visible && !root\.music\s*onClaimed: Calendar\.acquire\(\)/);
    assert.match(read("ControlTray.qml"), /visible: out\b/, "a closed tray is hidden, so its claims let go");
});
