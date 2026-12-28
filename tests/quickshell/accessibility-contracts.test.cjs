const test = require("node:test");
const { untranslated } = require("./shell.cjs");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir } = require("./shell.cjs");

// Quickshell's Cybex OS package embeds quickshell-coreplugin into the `qs`
// executable, so standalone qmltestrunner cannot instantiate these controls.
// Keep the pure-JS helper runtime tests in tests/qml and guard the shell-bound
// interaction contract here until the package exposes a loadable QML plugin.
function read(relative) {
    return untranslated(fs.readFileSync(path.join(shellDir, relative), "utf8"));
}

test("popover action primitives are keyboard and assistive-technology operable", () => {
    const link = read("Popovers/LinkText.qml");
    assert.match(link, /activeFocusOnTab:\s*enabled && visible/);
    assert.match(link, /Accessible\.role:\s*Accessible\.Button/);
    assert.match(link, /Accessible\.name:\s*accessibleName/);
    assert.match(link, /Qt\.Key_Return[\s\S]*Qt\.Key_Enter[\s\S]*Qt\.Key_Space/);
    assert.match(link, /font\.underline:\s*activeFocus/,
        "a keyboard-focused text action needs a visible focus state");

    // The shell's one long slider.
    const slider = read("Common/HSlider.qml");
    assert.match(slider, /Accessible\.role:\s*Accessible\.Slider/);
    assert.match(slider, /Accessible\.onIncreaseAction:\s*applyValue/);
    assert.match(slider, /Accessible\.onDecreaseAction:\s*applyValue/);
    for (const key of ["Left", "Right", "PageDown", "PageUp", "Home", "End"])
        assert.match(slider, new RegExp(`Qt\\.Key_${key}`));
});

test("every overflowed widget remains keyboard reachable with visible focus", () => {
    const overflow = read("Popovers/OverflowPopover.qml");
    assert.match(overflow, /activeFocusOnTab:\s*true/, "every tile must participate in sequential Tab focus");
    assert.match(overflow, /border\.width:\s*Theme\.focusWidth\(activeFocus\)/, "the keyboard's place needs a ring");
    assert.match(overflow, /Accessible\.role:\s*Accessible\.Button[\s\S]*Accessible\.name:\s*modelData\.label/);
    assert.match(overflow, /Qt\.Key_Return[\s\S]*Qt\.Key_Enter[\s\S]*Qt\.Key_Space/);
    // What a widget says now, for who can't see it.
    assert.match(overflow, /Accessible\.description:\s*tile\.face\[2\] !== ""/);
});

test("notification history exposes primary, action, disclosure, dismiss, and clear paths", () => {
    const card = read("Common/NotifCard.qml");
    const actions = read("Common/NotifActions.qml");
    const centre = read("Popovers/Drawer/DrawerNotifications.qml");
    const notes = read("Popovers/Drawer/ControlNotes.qml");

    assert.match(card, /activeFocusOnTab:\s*keyboardEnabled\s*\n/,
        "nonactivatable cards still need a keyboard entry point for code, links and snooze actions");
    assert.match(card, /Accessible\.role:\s*actionable \? Accessible\.Button : Accessible\.StaticText/);
    assert.match(card, /Qt\.Key_Delete[\s\S]*card\.closeRequested\(\)/);
    // A card standing for a folded group says its × clears them all.
    assert.match(card,
        /id:\s*closeButton[\s\S]*activeFocusOnTab:\s*card\.keyboardEnabled[\s\S]*Accessible\.name:\s*card\.groupCount > 1[\s\S]{0,240}"Dismiss %1 notifications from %2"[\s\S]{0,400}"Dismiss notification from %1"/);
    assert.match(card,
        /id:\s*textDisclosure[\s\S]*activeFocusOnTab:\s*visible && card\.keyboardEnabled[\s\S]*Accessible\.name:/);
    assert.match(actions,
        /activeFocusOnTab:\s*root\.keyboardEnabled && root\.reveal[\s\S]*Accessible\.name:\s*pillText\.text/);
    assert.match(actions, /hasFocusedAction:\s*focusedActions > 0/,
        "focus must keep contextual actions revealed after the pointer leaves");

    assert.match(centre, /keyboardEnabled:\s*true/);
    // The two newest on the Control Center, and all of them behind "more".
    assert.match(notes, /objectName: "notesClear"[\s\S]{0,400}onClicked: Notifs\.clearAll\(\)/);
    assert.match(notes, /sourceComponent: DrawerNotifications \{\}/);
    assert.match(notes, /activeFocusOnTab: true\s*Accessible\.role: Accessible\.Button\s*Accessible\.name: title/);
    assert.match(notes, /Qt\.Key_Delete\)\s*Notifs\.dismiss\(note\.modelData\)/);
    const primitive = read("Popovers/ActionButton.qml");
    assert.match(primitive, /activeFocusOnTab: enabled && visible && revealed/);
    assert.match(primitive, /Accessible\.onPressAction:/);
    assert.match(primitive, /Qt\.Key_Return[\s\S]*Qt\.Key_Enter[\s\S]*Qt\.Key_Space/);
    assert.match(primitive, /border\.width: Theme\.focusWidth\(activeFocus\)/);

});

test("Bluetooth and media panels announce state and expose one focusable action per control", () => {
    const bluetooth = read("Popovers/Drawer/DrawerBluetooth.qml");
    assert.match(bluetooth,
        /delegate: TrayRow \{[\s\S]*accessibleName: busy \?[\s\S]*onPressed: root\.activate\(modelData\)/);
    const row = read("Popovers/Drawer/TrayRow.qml");
    assert.match(row, /activeFocusOnTab: pressable\s*Accessible\.role: pressable \? Accessible\.Button : Accessible\.StaticText\s*Accessible\.name: accessibleName/);
    // The action and the device are one translatable sentence, not glued.
    for (const sentence of ["Working on %1…", "Disconnect %1", "Connect %1", "Pair %1"])
        assert.ok(bluetooth.includes(`I18n.format("${sentence}", [deviceName])`), sentence);
    assert.match(row, /Qt\.Key_Down \|\| event\.key === Qt\.Key_Up[\s\S]*nextItemInFocusChain\(event\.key === Qt\.Key_Down\)/);
    assert.match(bluetooth, /Accessible\.role:\s*Accessible\.AlertMessage/);

    const media = read("Popovers/MediaPopover.qml");
    assert.match(media, /function focusInitial\(\)[\s\S]*if \(!cover\.focusPlay\(\)\)\s*root\.forceActiveFocus\(\)/);
    assert.match(read("Popovers/Drawer/CoverKey.qml"),
        /activeFocusOnTab:\s*enabled[\s\S]*Accessible\.role:\s*toggle \? Accessible\.CheckBox : Accessible\.Button[\s\S]*Accessible\.checked:\s*toggle && on/);
    // Arrows act on playback wherever focus is: seek, skip with Shift, volume.
    assert.match(media, /Keys\.onPressed:[\s\S]*Qt\.Key_Right[\s\S]*Qt\.ShiftModifier[\s\S]*Media\.seekBy[\s\S]*Media\.stepVolume/);
    // The other players are a list of focusable rows, not a cycling switch.
    assert.match(read("Popovers/Music/MusicRow.qml"),
        /activeFocusOnTab:\s*true\s*Accessible\.role:\s*Accessible\.Button\s*Accessible\.name: accessibleName\s*Accessible\.description: accessibleDetail\s*Accessible\.onPressAction:\s*root\.pressed\(\)/);
    assert.match(read("Popovers/Music/OtherPlayer.qml"),
        /accessibleName:[^\n]*\n\s*accessibleDetail: title\s*onPressed: Media\.pin\(modelData\)\s*Keys\.onSpacePressed: root\.toggle\(\)/);
    assert.match(media, /Accessible\.role:\s*Accessible\.AlertMessage/);
    const chip = read("Bar/Modules/Media.qml");
    assert.match(chip, /id:\s*playButton[\s\S]*Accessible\.role:\s*Accessible\.Button[\s\S]*Accessible\.onPressAction/);
});

test("reduced-motion mode stops infinite activity loops instead of busy-looping at zero duration", () => {
    const theme = read("Common/Theme.qml");
    assert.match(theme, /Quickshell\.env\("QS_REDUCED_MOTION"\)/);
    assert.match(theme,
        /\(Quickshell\.env\("QS_REDUCED_MOTION"\) \|\| ""\)\.trim\(\)\.toLowerCase\(\)/,
        "an unset optional environment override must retain the default motion mode");
    assert.match(theme, /readonly property bool reducedMotion:/);

    for (const relative of [
        "Bar/Modules/Indicators.qml"
    ]) {
        const source = read(relative);
        const loops = [...source.matchAll(/(?:RotationAnimation|SequentialAnimation)[\s\S]*?loops:\s*Animation\.Infinite/g)];
        assert.ok(loops.length > 0, `${relative} no longer contains the loop this contract covers`);
        for (const match of loops)
            assert.match(match[0], /running:[^\n]*(?:\n\s*)?[^\n]*!Theme\.reducedMotion/,
                `${relative} has an infinite loop that ignores reduced motion`);
    }
});

test("the media chip's drifting title fades at its cut edges and never drifts under reduced motion", () => {
    // 2026-11-24 review: a drifting title was sliced at the clip edge.
    const chip = read("Bar/Modules/Media.qml");
    assert.match(chip, /readonly property bool drifting: \(mediaChip\.hovered \|\| mediaChip\.held\)\s*&& overflow > 0 && !Theme\.reducedMotion/);
    assert.match(chip, /elide: titleClip\.drifting \? Text\.ElideNone : Text\.ElideRight/,
        "at rest, and under reduced motion, the title ends in an ellipsis");
    assert.match(chip, /layer\.enabled: drifting\s*layer\.effect: MultiEffect \{\s*maskEnabled: true\s*maskSource: titleFade/);
    // A soft ramp, not MultiEffect's default hard cut at any alpha above 0.
    assert.match(chip, /maskThresholdMin: 0\.5\s*maskSpreadAtMin: 1\n/);
    assert.match(chip, /startFade: Math\.min\(fade, Math\.max\(0, -fullTitle\.x\)\) \/ span/);
    assert.match(chip, /endFade: Math\.min\(fade,\s*Math\.max\(0, titleClip\.overflow \+ fullTitle\.x\)\) \/ span/);
    // A new track's rise uses the shared tokens and is skipped under reduced motion.
    const slide = chip.slice(chip.indexOf("id: slideIn"), chip.indexOf("// ---- play / pause"));
    assert.doesNotMatch(slide, /duration:\s*\d/);
    assert.match(chip, /if \(!Theme\.reducedMotion && trackKey !== ""\)\s*slideIn\.restart\(\)/);
});

test("the reusable wallpaper picker exposes accessible selection and apply actions", () => {
    const picker = read("Settings/WallpaperPicker.qml");
    const grid = read("Settings/WallpaperGrid.qml");
    const preview = read("Settings/WallpaperPreviewPanel.qml");
    const online = read("Settings/WallpaperOnlineView.qml");
    assert.match(picker, /signal applied\(string fileName\)/);
    assert.match(picker, /signal escapeRequested\(\)/);
    assert.match(picker, /Keys.onEscapePressed/);
    assert.match(grid, /activeFocusOnTab: index === root.currentIndex/);
    assert.match(grid, /Accessible.role: Accessible.Button/);
    assert.match(grid, /Accessible.name:.*Select wallpaper %1/);
    assert.match(grid, /Accessible.selected: chosen/);
    for (const key of ["Left", "Right", "Up", "Down", "Return", "Enter"])
        assert.match(grid, new RegExp(`Qt.Key_${key}`));
    assert.match(grid, /root.selected\(modelData\)/);
    assert.doesNotMatch(grid, /Wallpaper.set|OnlineWallpapers.apply/);
    assert.match(preview, /id: useButton[\s\S]*primary: true[\s\S]*Use this wallpaper/);
    assert.match(preview, /anchors.bottom: useButton.top/,
        "the primary action remains visible while metadata scrolls");
    // The colour palette is one compact control that opens a swatch grid.
    const colour = read("Settings/WallpaperColourFilter.qml");
    assert.match(online, /WallpaperColourFilter \{[\s\S]*?current: OnlineWallpapers\.color/);
    assert.match(colour, /Accessible.role: Accessible.ComboBox[\s\S]*Accessible.name:.*Filter by colour"/);
    assert.match(colour, /Accessible.role: Accessible.RadioButton[\s\S]*Accessible.name:.*Filter by colour %1/);
    assert.match(colour, /activeFocusOnTab: index === grid.focusIndex/, "the grid is one tab stop");
    for (const key of ["Left", "Right", "Up", "Down", "Home", "End", "Return", "Enter", "Space"])
        assert.match(colour, new RegExp(`Qt.Key_${key}`));
    assert.match(colour, /closePolicy: Controls.Popup.CloseOnEscape/);
});
