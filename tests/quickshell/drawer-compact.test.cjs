const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir, untranslated } = require("./shell.cjs");

// The compact Control Center (Settings.compactControls, the approved 2026-12
// design). Off, the drawer keeps its tab strip and layout; on, a header,
// round toggles, plain sliders and a compact foot replace them while every
// tab, stat, update action, session action and keyboard path stays reachable.
const read = rel => untranslated(fs.readFileSync(
    path.join(shellDir, "Popovers", "Drawer", rel), "utf8"));
const drawer = read("DrawerPopover.qml");
const header = read("DrawerCompactHeader.qml");
const overview = read("DrawerOverview.qml");
const footer = read("DrawerSessionFooter.qml");
const tile = read("DrawerTile.qml");
const slider = read("DrawerSliderRow.qml");
const cards = read("DrawerConnectivityRow.qml");
const menu = read("DrawerMenu.qml");
const qmldir = fs.readFileSync(path.join(shellDir, "Popovers", "Drawer", "qmldir"), "utf8");

test("one setting switches the compact layout, off by default", () => {
    assert.match(drawer, /readonly property bool compact: Settings\.compactControls === true/,
        "a missing setting must read as off");
    assert.match(drawer, /DrawerTabs \{[\s\S]{0,60}?visible: !root\.compact/);
    assert.match(drawer, /DrawerCompactHeader \{[\s\S]{0,80}?visible: root\.compact/);
    assert.match(drawer, /DrawerSessionFooter \{[\s\S]{0,80}?compact: root\.compact/);
    assert.match(drawer, /DrawerOverview \{[\s\S]{0,40}?compact: root\.compact/);
    // The body budget subtracts whichever header shows.
    assert.match(drawer, /- root\.headerItem\.height - spacing/);
    assert.doesNotMatch(drawer, /- drawerTabs\.height/);
    for (const [name, source] of [["tile", tile], ["slider", slider], ["cards", cards],
        ["overview", overview], ["footer", footer]])
        assert.match(source, /property bool (compact|round|plain): false/,
            `${name} must default to the original layout`);
    assert.match(qmldir, /^DrawerCompactHeader DrawerCompactHeader\.qml$/m);
});

test("the header carries Settings and the session menu, or back and Close", () => {
    assert.match(header, /text: root\.titles\.overview/);
    assert.match(header, /"Control Center"/);
    assert.match(header, /Settings\.showPanel\(undefined, Popouts\.hostScreenName\)/);
    assert.match(header, /accessibleName: "Session and power"/);
    assert.match(header, /Accessible\.role: Accessible\.ButtonMenu/);
    assert.match(drawer, /onPowerMenuRequested: sessionFooter\.togglePowerMenu\(\)/);
    assert.match(drawer, /headerPowerOpener: compactHeader\.powerButton/);
    // Back returns to Overview through the same panel name space as the strip.
    assert.match(header, /PanelRegistry\.nameForTab\("overview"\)/);
    assert.match(header, /Accessible\.name: "Back to Control Center"/);
    assert.match(header, /accessibleName: "Close"[\s\S]{0,40}?onClicked: Popouts\.close\(\)/);
    // Escape leaves a detail tab before it closes the drawer, after the
    // session question and menus have had their turn.
    const escape = drawer.slice(drawer.indexOf("function handleEscape"));
    const order = ["sessionFooter.confirming", "sessionFooter.menuOpen",
        "root.compact && root.tab !== \"overview\""].map(marker => escape.indexOf(marker));
    assert.ok(order.every(index => index >= 0), `missing escape step: ${order}`);
    assert.deepEqual([...order].sort((a, b) => a - b), order);
});

test("every tab stays reachable without the strip", () => {
    // Wi-Fi and Bluetooth: separate switch and keyboard-reachable details.
    assert.match(cards, /id: openButton[\s\S]*?activeFocusOnTab: true/);
    assert.match(cards, /I18n\.format\("%1 details", \[card\.title\]\)/);
    assert.match(cards, /tabName: "wifi"/);
    assert.match(cards, /tabName: "bluetooth"/);
    // A hidden group moves its detail links into More.
    assert.match(footer, /root\.compact && !Settings\.drawerOverview\.tiles[^]*?id: "wifi"[^]*?id: "bluetooth"/);
    assert.match(footer, /root\.compact && !Settings\.drawerOverview\.sliders[^]*?id: "audio"/);
    assert.match(footer, /entries: root\.extraDetails\.concat/);
    // Sound from the volume row, Power and Notifications from the foot.
    assert.match(overview, /detailsName: root\.compact \? "Sound details" : ""/);
    assert.match(overview, /onDetails: Popouts\.openPanel\("audio", Popouts\.island\)/);
    assert.match(footer, /Popouts\.openPanel\("battery", Popouts\.island\)/);
    assert.match(footer, /Popouts\.openPanel\("notifications", Popouts\.island\)/);
    for (const name of ["audio", "battery", "notifications", "wifi", "bluetooth"])
        assert.ok(fs.readFileSync(path.join(shellDir, "Common", "PanelRegistryData.js"), "utf8")
            .includes(`name: "${name}"`), `${name} is no longer a drawer panel`);
});

test("the compact foot keeps lock, session questions and the More menu", () => {
    assert.match(footer, /visible: !root\.confirming && root\.compact/);
    assert.match(footer, /visible: !root\.confirming && !root\.compact/);
    assert.match(footer, /objectName: "compactLock"[\s\S]{0,160}?Session\.lock\(\)/);
    assert.match(footer, /opener: root\.compact \? compactMoreButton : moreButton/);
    // The Power menu hangs from the header's button and opens downward, and
    // a session question still returns focus to whichever button asked.
    assert.match(footer, /opener: root\.powerOpener\s+below: root\.powerOpener !== powerButton/);
    assert.match(menu, /y: below && opener \? opener\.height \+ Theme\.scaled\(6\) : -height - Theme\.scaled\(6\)/);
    assert.match(footer, /ask\(action, powerMenu\.opener\)/);
    assert.match(footer, /const opener = powerMenu\.opened \? powerMenu\.opener : moreMenu\.opener/);
    for (const id of ["sleep", "reboot", "shutdown", "logout", "settings", "shortcuts", "screenshot"])
        assert.match(footer, new RegExp(`id: "${id}"`), `${id} left the session menus`);
});

test("stats and the update card stay in the compact Overview", () => {
    assert.match(overview, /objectName: "compactSystemToggle"/);
    assert.match(overview, /DrawerSystemHero \{\s*visible: !root\.compact \|\| DrawerViewState\.compactSystem/);
    assert.match(overview, /&& \(!root\.compact \|\| DrawerViewState\.compactSystem\)/,
        "processes follow the compact system row");
    assert.doesNotMatch(overview.slice(overview.indexOf("objectName: \"overviewUpdates\""),
        overview.indexOf("objectName: \"overviewUpdates\"") + 200), /compact/,
        "the update card must not depend on the layout");
    assert.match(read("DrawerViewState.qml"), /property bool compactSystem: false/);
});

test("round toggles keep the tile's state, focus and failure behaviour", () => {
    for (const id of ["darkTile", "focusTile", "nightTile", "awakeTile"])
        assert.match(overview, new RegExp(`id: ${id}\\s+round: root\\.compact`));
    assert.match(tile, /color: !root\.round \? "transparent" : root\.on \? Theme\.accent : Theme\.chipHover/);
    assert.match(tile, /radius: width \/ 2/);
    assert.match(tile, /border\.width: root\.round \? Theme\.focusWidth\(root\.activeFocus\) : 0/);
    assert.match(tile, /Accessible\.role: Accessible\.CheckBox/);
    assert.match(tile, /name: root\.pending \? "progress_activity"\s+: root\.failing \? "error" : root\.glyph/);
});

test("plain sliders drop the capsule but keep mute and the reading", () => {
    assert.match(slider, /color: root\.plain \? "transparent" : Theme\.chip/);
    assert.match(slider, /visible: !root\.plain && root\.ready && root\.level01 > 0\.005/);
    assert.match(slider, /visible: root\.detailsName !== ""/);
    assert.match(overview, /iconClickable: true\s+plain: root\.compact/);
});
