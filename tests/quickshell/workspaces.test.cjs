const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir, load } = require("./shell.cjs");

const Motion = load("WorkspaceMotion.js");

function read(rel) {
    return fs.readFileSync(path.join(shellDir, rel), "utf8");
}

test("workspace states restore the accent-number-and-dot hierarchy", () => {
    const workspaces = read("Bar/Workspaces.qml");
    const theme = read("Common/Theme.qml");

    assert.match(workspaces, /property color markInk: Theme\.barWsCurrent\b[\s\S]*?color: root\.markInk\b/,
        "the current lozenge needs the semantic accent role");
    assert.match(workspaces, /property color markForeground: Theme\.barWsCurrentFg[\s\S]*?slot\.focused\s*\?\s*root\.markForeground/,
        "numbered current workspaces need a foreground derived from the lozenge");
    assert.match(workspaces, /showNumber:\s*root\.numbered && exists/,
        "number mode must keep empty workspaces as dots");
    assert.match(workspaces, /showNumber[\s\S]{0,120}?Theme\.barChip : "transparent"/,
        "occupied numbers rest directly on the slab and gain only a hover fill");
    assert.match(workspaces, /exists\s*\?\s*Theme\.barWsOccupied\s*:\s*Theme\.barWsEmpty/,
        "dot slots need a dedicated occupied tone");
    for (const token of ["barWsCurrent", "barWsCurrentFg", "barWsCurrentGlow",
                         "barWsOccupied", "barWsEmpty"])
        assert.match(theme, new RegExp(`readonly property color ${token}:`),
            `${token} must be a semantic theme token`);
    assert.match(theme, /barWsCurrent:\s*barAccent\b/);
    assert.match(theme, /barWsCurrentFg:\s*barAccentFg\b/);
    assert.match(theme, /barWsOccupied:\s*barTextLow\b/);
    // Empty dots read a step stronger than the decorative barDotDim
    // (2026-11 review), on light and dark bars alike.
    const alphas = token => {
        const body = theme.match(new RegExp(`readonly property color ${token}:([^\\n]*\\n[^\\n]*)`))[1];
        return [...body.matchAll(/Qt\.rgba\([01], [01], [01], ([0-9.]+)\)/g)].map(match => Number(match[1]));
    };
    const empty = alphas("barWsEmpty");
    const dim = alphas("barDotDim");
    assert.equal(empty.length, 2);
    assert.equal(dim.length, 2);
    assert.ok(empty[0] > dim[0] && empty[1] > dim[1], `${empty} over ${dim}`);
    assert.match(workspaces,
        /exists \? I18n\.format\("Workspace %1, occupied", \[label\]\)\s*: I18n\.format\("Workspace %1, empty", \[label\]\)/,
        "assistive output must announce the same distinction shown visually");
    // Shape carries it too: an occupied place is filled, an empty one a ring.
    assert.match(workspaces, /border\.width: slot\.hollow \? 1\.5 : 0/);
    assert.match(workspaces, /border\.color: slot\.focused \? root\.markForeground : Theme\.barWsEmpty/);
    // How a workspace arranges its windows is chosen in the Control Center.
    assert.doesNotMatch(workspaces, /cycleLayout|setLayout/);
});

test("workspace cells and hide-empty geometry stay deterministic", () => {
    // A 32 px pointer cell per workspace, the shell's target floor.
    assert.equal(Motion.CELL_WIDTH, 32);
    assert.deepEqual(Motion.visibleIds(5, [1, 3], 1, false), [1, 2, 3, 4, 5]);
    assert.deepEqual(Motion.visibleIds(5, [1, 3], 1, true), [1, 3]);
    assert.deepEqual(Motion.visibleIds(5, [1, 3], 4, true), [1, 3, 4]);
    assert.deepEqual(Motion.indicatorBounds([1, 3, 4], 3), { left: 34, right: 62 });
    assert.equal(Motion.indicatorBounds([1, 3], 2), null);
});

test("the pager snaps structural changes and animates only focus transitions", () => {
    const workspaces = read("Bar/Workspaces.qml");
    assert.match(workspaces, /width:\s*WorkspaceMotion\.CELL_WIDTH/);
    assert.match(workspaces, /height:\s*Theme\.chipHeight/);
    assert.match(workspaces,
        /x:\s*index \* WorkspaceMotion\.CELL_WIDTH[\s\S]{0,320}?z:\s*2/,
        "workspace content must stack above the travelling accent chip");
    assert.match(workspaces, /Spring \{ id: leftEdge;/);
    assert.match(workspaces, /Spring \{ id: rightEdge;/);
    assert.match(workspaces, /if \(way === 0\) \{\s+leftEdge\.jump\(\);\s+rightEdge\.jump\(\);/);
    assert.match(workspaces, /onStructureKeyChanged:[\s\S]{0,100}?snapRequested = true/);
    assert.match(workspaces,
        /function onModOptsChanged\(\)[\s\S]{0,100}?snapRequested = true/);
    assert.match(workspaces, /Component\.onCompleted:[\s\S]{0,140}?settleIndicator\(false\)/);
    assert.match(workspaces, /Accessible\.onPressAction/);
    assert.match(workspaces, /Theme\.barRed/);
    assert.match(workspaces, /visible:\s*slot\.showNumber/);
});

test("the scratchpad and other special workspaces never become numbered pips", () => {
    // Hyprland lists special workspaces with negative ids next to the
    // numbered ones; Super+minus creates special:scratchpad (-98).
    const listed = [
        { id: 3, name: "3" }, { id: -98, name: "special:scratchpad" },
        { id: 1, name: "1" }, { id: -99, name: "special:special" },
        { id: 7, name: "special:odd" }, null, { id: 2.5 }
    ];
    assert.deepEqual(Motion.regularIds(listed), [1, 3]);
    // Quickshell hands QML an array-like list, not an Array.
    assert.deepEqual(Motion.regularIds({ length: 2, 0: { id: 4 }, 1: { id: -98 } }), [4]);
    assert.deepEqual(Motion.regularIds(undefined), []);
    assert.deepEqual(Motion.visibleIds(5, Motion.regularIds(listed), -98, true), [1, 3],
        "a focused special workspace adds no slot");
    assert.equal(Motion.indicatorBounds(Motion.visibleIds(5, [1, 3], -98, false), -98), null);

    const workspaces = read("Bar/Workspaces.qml");
    assert.match(workspaces,
        /readonly property var existingIds: WorkspaceMotion\.regularIds\(Hyprland\.workspaces\.values\)/);
    assert.match(workspaces,
        /readonly property int slots: Math\.max\(Settings\.modOpts\.ws\.minSlots, \.\.\.existingIds\)/,
        "slots count numbered workspaces only");
    assert.doesNotMatch(workspaces, /Hyprland\.workspaces\.values\.map\(workspace => workspace\.id\)/);
});
