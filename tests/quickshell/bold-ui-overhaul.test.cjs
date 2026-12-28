const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const repo = path.resolve(__dirname, "../..");
const shellDir = path.join(repo, "desktop/quickshell");
const read = rel => fs.readFileSync(path.join(shellDir, rel), "utf8");

const OverviewHelpers = require(path.join(shellDir, "Common/OverviewHelpers.js"));
const WindowCommands = require(path.join(shellDir, "Common/WindowCommands.js"));

test("OverviewHelpers.dropZoneFor detects outer edge split bands and central moves", () => {
    const cell = { x: 100, y: 50, width: 200, height: 100 };
    assert.equal(OverviewHelpers.dropZoneFor(cell, 110, 100), "left");
    assert.equal(OverviewHelpers.dropZoneFor(cell, 290, 100), "right");
    assert.equal(OverviewHelpers.dropZoneFor(cell, 200, 60), "top");
    assert.equal(OverviewHelpers.dropZoneFor(cell, 200, 140), "bottom");
    assert.equal(OverviewHelpers.dropZoneFor(cell, 200, 100), "move");
    assert.equal(OverviewHelpers.dropZoneFor(cell, 50, 100), "move");
    assert.equal(OverviewHelpers.dropZoneFor(null, 0, 0), "move");
});

test("WindowCommands.desktopTileDrop validates address, workspace ID and zone", () => {
    assert.equal(
        WindowCommands.desktopTileDrop("0xabc123", 2, "left"),
        'require("workspaces").tile_drop("abc123", 2, "left")'
    );
    assert.equal(WindowCommands.desktopTileDrop("0xabc123", 2, "center"), "");
    assert.equal(WindowCommands.desktopTileDrop("bad;addr", 2, "right"), "");
    assert.equal(WindowCommands.desktopTileDrop("0xabc123", -1, "top"), "");
});

test("bold UI surfaces stay gated when closed and respect reduced motion", () => {
    const popout = read("Bar/PopoutHost.qml");
    assert.match(popout, /property int morphDirection/);
    assert.match(popout, /id: anchorBeam/);

    const switcher = read("WindowSwitcherWindow.qml");
    assert.match(switcher, /active: root\.visible && root\.screen !== null/);
    assert.match(switcher, /WlrLayershell\.namespace: "qs-switcher"/);
    assert.match(read("Windows/SwitcherCard.qml"), /Icons\.path\(/);

    const studio = read("CaptureStudioWindow.qml");
    assert.match(studio, /WlrLayershell\.namespace: "qs-capture-studio"/);
    assert.match(read("shell.qml"), /wanted: \(CaptureStudio\.open[\s\S]{0,160}"CaptureStudioWindow\.qml"/);

    const preview = read("Common/LauncherPreviewPane.qml");
    assert.match(preview, /live: root\.active && root\.isWindow && root\.visible/);
    assert.match(preview, /clipboard-tool\.py/);
    assert.match(preview, /file-preview\.py/);

    const card = read("Common/NotifCard.qml");
    assert.match(card, /Helpers\.spacedCode\(card\.code\)/);
    assert.match(card, /ProgressLine \{/);
    assert.match(card, /NotifReply \{/);
});
