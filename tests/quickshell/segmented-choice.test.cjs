// Popovers/SegmentedChoice.qml: the one segmented choice of the popovers,
// which the power profiles, DNS, Focus and Night light use.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir, untranslated } = require("./shell.cjs");
const read = name => untranslated(fs.readFileSync(path.join(shellDir, "Popovers", name), "utf8"));
const choice = read("SegmentedChoice.qml");

test("a segmented choice is one accessible radio group with one Tab stop", () => {
    assert.match(choice, /Accessible\.role: pages \? Accessible\.PageTabList : Accessible\.Grouping\s*Accessible\.name: accessibleName/);
    assert.match(choice, /Accessible\.role: root\.pages \? Accessible\.PageTab : Accessible\.RadioButton\s*Accessible\.checked: on/);
    assert.match(choice, /Accessible\.onPressAction: root\.choose\(index\)/);
    assert.match(choice, /activeFocusOnTab: !root\.pages && \(on \|\| \(!root\.anyChosen && index === 0\)\)/);
    // The chosen one is a raised segment, never an accent fill.
    assert.match(choice, /color: on \? Theme\.segmentSelected : "transparent"/);
    assert.match(choice, /radius: Theme\.concentricRadius\(root\.radius, root\.inset\)/);
    assert.match(choice, /ringWidth: Theme\.focusWidth\(activeFocus\)\s*border\.width: ringWidth > 0 \? ringWidth : on && Settings\.highContrast[^\n]*\s*border\.color: ringWidth > 0 \? Theme\.focusRing/);
    assert.match(choice, /if \(entry !== undefined && \(repeats \|\| entry\.value !== current\)\)\s*root\.chosen\(entry\.value\);/,
        "choosing what is already chosen asks for nothing");
    assert.match(choice, /property bool repeats: false/, "unless its owner wants to hear it (Software's tabs)");
});

test("its keys move the focus before the choice", () => {
    // activeFocusOnTab follows the choice. Committing first asked Qt to clear
    // it on the item that still held focus, which it refuses.
    assert.match(choice,
        /const next = DrawerFormat\.segmentTarget\(event\.key, index, segments\.count\);\s*if \(next < 0\)\s*return;\s*if \(next !== index\)\s*segments\.itemAt\(next\)\.forceActiveFocus\(\);\s*else\s*segmentState\.pulseCenter\(\);\s*root\.choose\(next\);\s*event\.accepted = true;/);
    assert.match(choice, /onClicked: \{\s*if \(!root\.pages\)\s*segment\.forceActiveFocus\(\);\s*root\.choose\(segment\.index\);/);
});

test("the power profiles, DNS and the switches' choices are it", () => {
    const power = read("Drawer/DrawerPower.qml"), network = read("Drawer/DrawerNetwork.qml"), tray = read("Drawer/SwitchTray.qml");
    assert.match(power, /SegmentedChoice \{[\s\S]{0,120}accessibleName: "Power mode"\s*current: PowerProfileState\.profile/);
    assert.match(power, /PowerProfileState\.hasPerformanceProfile\s*\? \[\{ value: PowerProfileState\.performanceValue/);
    assert.match(network, /SegmentedChoice \{[\s\S]{0,200}accessibleName: "DNS"/);
    assert.match(network, /onChosen: provider => NetworkDetails\.setDns\(provider, \[\]\)/);
    assert.equal((tray.match(/SegmentedChoice \{/g) || []).length, 3);
});
