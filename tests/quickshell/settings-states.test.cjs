// Settings under the 2026-11 state system (docs/shell-states.md,
// docs/settings.md): where you are, where the keyboard is, what is on, and
// what to do next each have one look, and a narrow window reflows rather than
// elides. These guard the outcomes the real-engine captures were checked for.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { load, shellDir, untranslated } = require("./shell.cjs");

function read(relative) {
    return untranslated(fs.readFileSync(path.join(shellDir, relative), "utf8"));
}

test("the shared switch draws off, on, focus and disabled apart", () => {
    const toggle = read("Common/Toggle.qml");
    assert.match(toggle, /color: root\.checked \? \(root\.enabled \? Theme\.accent : Theme\.textDisabled\)\s+: Theme\.switchOffTrack/);
    assert.match(toggle, /border\.width: root\.checked \? 0 : 1\s+border\.color: root\.enabled \? Theme\.switchOffBorder : Theme\.textDisabled/,
        "an off track carries its own 1 px boundary");
    assert.match(toggle, /color: root\.checked \? \(root\.enabled \? Theme\.switchOnKnob : Theme\.background\)\s+: root\.enabled \? Theme\.switchOffKnob : Theme\.textDisabled/);
    assert.doesNotMatch(toggle, /Qt\.rgba\(1, 1, 1, 0\.12\)/, "the off track comes from the pack's tokens");
    // Focus is a ring of its own, never the track's border or a tint on it.
    assert.match(toggle, /border\.width: Theme\.focusWidth\(root\.activeFocus\)\s+border\.color: Theme\.focusRing/);
    assert.doesNotMatch(toggle, /focused: root\.activeFocus/);
    // A disabled switch is dimmed in the readable disabled ink (about 3:1,
    // state-tokens.test.cjs), not faded: a 45 % fade took its boundary below
    // 2:1 (2026-11 review).
    assert.doesNotMatch(toggle, /opacity:/);
    // Its rows no longer fade it a second time.
    assert.doesNotMatch(read("Settings/SwitchRow.qml"), /opacity:/);
    assert.doesNotMatch(read("Settings/PluginRow.qml"), /opacity: enabled \? 1 : 0\.45/);
    // A row inside a disabled group fades its control too; the reason stays.
    assert.match(read("Settings/SettingsRow.qml"), /controlOpacity: enabled \? 1 : 0\.45/);
});

test("an on switch's knob is white, except on an accent that would hide it", () => {
    const { contrastRatio } = load("SettingsHelpers.js");
    const theme = read("Common/Theme.qml");
    assert.match(theme, /switchOnKnob: SettingsHelpers\.contrastRatio\("#ffffff", accent\.toString\(\)\) >= 1\.9 \? "#ffffff" : accentFg/);
    assert.ok(contrastRatio("#ffffff", "#52b4ff") >= 1.9, "the brand's blue keeps it");
    assert.ok(contrastRatio("#ffffff", "#d8dbe2") < 1.9, "the Prompt theme's pale grey does not");
});

test("the shell's own windows are cut as round as they are drawn", () => {
    const radius = Number(read("Common/Theme.qml").match(/appWindowRadius: (\d+)/)[1]);
    const rule = fs.readFileSync(path.join(shellDir, "../hypr/looknfeel.lua"), "utf8")
        .match(/title = \[\[\^\(Cybex OS Settings\|Cybex OS Software\|Software Update\)\$\]\] \}, rounding = (\d+)/);
    assert.equal(Number(rule[1]), radius);
    assert.match(read("AppWindow.qml"), /OpticalRim \{[^}]*radius: Theme\.appWindowRadius/);
});

test("every shared switch is at least 24 px tall with a 32 px target", () => {
    // Claude Fable, 2026-11 review: "switches are about 32×18".
    const theme = read("Common/Theme.qml");
    const metrics = {};
    for (const name of ["switchPopover", "switchRow", "switchCompact"]) {
        const block = theme.match(new RegExp(`readonly property var ${name}: \\(\\{([\\s\\S]*?)\\}\\)`))[1];
        const track = block.match(/track: Qt\.size\((\d+), (\d+)\)/);
        metrics[name] = { width: Number(track[1]), height: Number(track[2]) };
        const box = block.match(/box: Qt\.size\((\d+),/);
        assert.ok(Number(box[1]) >= metrics[name].width + 6, `${name}: the box holds the track and its ring`);
    }
    for (const [name, track] of Object.entries(metrics)) {
        assert.ok(track.height >= 24, `${name} track is ${track.height} px tall`);
        const ratio = track.width / track.height;
        assert.ok(ratio >= 1.6 && ratio <= 1.8, `${name} keeps the switch proportions (${ratio.toFixed(2)})`);
    }
    assert.match(theme, /readonly property int switchHitMin: 32/);
    const toggle = read("Common/Toggle.qml");
    assert.match(toggle, /width: Math\.max\(root\.width, root\.ringWidth, Theme\.switchHitMin\)/);
    assert.match(toggle, /height: Math\.max\(root\.height, root\.ringHeight, Theme\.switchHitMin\)/);
    // The plugin kit's switch follows the same floor.
    const kit = read("Ui/ToggleSwitch.qml");
    assert.match(kit, /property int trackHeight: Math\.max\(24,/);
    assert.match(kit, /width: Math\.max\(parent\.width, 32\)\s+height: Math\.max\(parent\.height, 32\)/);
});

test("settings actions come in three tiers with a 32 px target", () => {
    const action = read("Settings/SettingsAction.qml");
    assert.match(action, /property bool secondary: false/);
    assert.match(action, /readonly property bool accentFill: primary && enabled/);
    assert.match(action, /readonly property bool chipFill: secondary \|\| \(primary && !enabled\)/);
    assert.match(action, /color: accentFill \? Theme\.accent : chipFill \? Theme\.controlTileHover/);
    assert.match(action, /border\.width: ringShown \? Theme\.focusRingWidth : chipFill && !Theme\.dark \? Theme\.cardEdgeWidth : 0/);
    assert.match(action, /border\.color: ringShown \? \(accentFill \? Theme\.textHi : Theme\.focusRing\) : Theme\.cardEdge/);
    // No glow around a fill and no sheen over it (owner's choice, 2026-12-28).
    for (const flat of ["Settings/SettingsAction.qml", "Common/Toggle.qml", "Common/HSlider.qml"])
        assert.doesNotMatch(read(flat), /opticalEffects/, flat);
    // Disabled reads as unavailable but stays readable: the textDisabled
    // token (about 3:1), never a fade of the accent fill.
    assert.match(action, /readonly property color ink: !enabled \? Theme\.textDisabled/);
    assert.doesNotMatch(action, /opacity: enabled \? 1 : 0\.4/);
    assert.match(action, /hitInsetY: Math\.min\(0, \(height - Theme\.inlineActionHeight\) \/ 2\)/);
    assert.match(action, /anchors\.topMargin: root\.hitInsetY/);
});

test("the sidebar separates selection from keyboard focus and the narrow view names every page", () => {
    const view = read("Settings/SettingsView.qml");
    assert.match(view, /component NavItem: Rectangle \{[\s\S]*?color: current \? Theme\.controlTileHover : navMouse\.containsMouse \? Theme\.controlTile : "transparent"/);
    assert.doesNotMatch(view.slice(view.indexOf("component NavItem"), view.indexOf("component NavGroup")),
        /focused: navItem\.activeFocus/, "keyboard focus on the rail is the ring alone");
    // Compact navigation offers every page by name, and a labelled button
    // for the keyboard to return to when the palette is dismissed.
    assert.match(view, /visible: \(navLabel\.truncated \|\| navItem\.pending\) && \(navMouse\.containsMouse\s*\|\| Theme\.focusWidth\(navItem\.activeFocus\) > 0\)/);
    assert.match(view, /WellField \{\s+id: searchBox[^]*?accessibleName: "Search settings"[^]*?label: "\/"/);
    assert.match(view, /input\.Keys\.onPressed: event => palette\.handleKey\(event\)/);
    assert.match(view, /id: browseAction[^]*?visible: root\.compactNav[^]*?text: "All settings"[^]*?onTriggered: root\.openPalette\(""/);
    assert.match(view, /if \(compactNav\)\s+return browseAction;/);
    assert.match(view, /PageIcon \{[^]*?pageId: navItem\.modelData\.id/);
    assert.match(read("Settings/SettingsPalette.qml"), /for \(const page of Settings\.pages\)\s+out\.push\(pageEntry\(page\)\)/);
    // Focus follows a selection that changed from elsewhere.
    assert.match(view, /function onPageChanged\(\) \{[\s\S]{0,400}?as NavItem;[\s\S]{0,200}?Theme\.focusVisible[\s\S]{0,200}?item\.forceActiveFocus\(\)/);
});

test("Home says what there is to look at, in one colour and one action each", () => {
    const home = read("Settings/HomePage.qml");
    assert.match(read("Settings/SettingsPage.qml"),
        /compactWidth: Theme\.scaled\(560, Theme\.typeScale\)\s+readonly property bool compact: columnWidth < compactWidth/);
    // Two by two, and under each other in a very narrow window.
    assert.match(home, /columns: page\.columnWidth < Theme\.scaled\(330, Theme\.typeScale\) \? 1 : 2/);
    // Storage decimal, memory in whole GiB, one percent format.
    assert.match(home, /"%1 free", \[SysInfoHelpers\.formatStorageBytes\(SysInfo\.rootFsAvailableBytes\)\]/);
    assert.match(home, /SysInfoHelpers\.formatIecBytes\(Math\.round\(SysInfo\.memTotalBytes \/ 1073741824\) \* 1073741824\)/);
    assert.doesNotMatch(home, /BackupHelpers\.formatBytes|" GB"|" %"/);
    // Memory has no page: no button semantics.
    assert.match(home, /glyph: "cpu"[^]*?pressable: false/);
    assert.match(read("Panes/PaneTile.qml"), /activeFocusOnTab: pressable && enabled && visible\s+Accessible\.role: pressable \? Accessible\.Button : Accessible\.StaticText/);
    // A finding keeps Welcome Ready's colours: red problem, amber suggestion.
    assert.match(home, /tone: check\.state === "problem" \? "red" : "amber"/);
    // Never "works" while something is wrong or nothing was checked yet.
    assert.match(home, /if \(Doctor\.report === null \|\| attention\.some\(item => item\.tone === "red"\)\)\s+return count > 0 \? things : "";/);
    assert.match(home, /"Updates not checked yet"/);
    // Nothing on Home is urgent enough for an accent fill.
    assert.equal((home.match(/primary: true/g) || []).length, 0);
});

test("waiting changes have one status, one Apply and headings that say what Apply does", () => {
    const view = read("Settings/SettingsView.qml");
    // No unqualified "Saved" beside "1 change waiting".
    assert.match(view, /\|\| \(\(Settings\.savePending \|\| justSaved\) && !changesChip\.pending\)/);
    assert.match(view, /ChangesChip \{\s+id: changesChip/);
    // One Review at a time: Home lists the waiting changes with their own
    // Review, so the chip steps back there; elsewhere its action is a
    // secondary beside the page's one primary (2026-11-24 review).
    assert.match(view, /hidden: Settings\.page === "home"/);
    const chip = read("Settings/ChangesChip.qml");
    assert.match(chip, /readonly property bool shown: pending && !hidden/);
    assert.doesNotMatch(chip, /color: Theme\.accent\n/);
    assert.doesNotMatch(chip, /Theme\.textOnAccent/);
    const sheet = read("Settings/ChangesSheet.qml");
    assert.doesNotMatch(sheet, /title: "Applies now"/);
    assert.match(sheet, /title: "Takes effect when you apply"/);
    assert.match(sheet, /title: "Takes effect after a restart"\s+\/\/[^\n]*\n\s+changeTag: "admin"/);
    // The scrim spans the whole window, rail included.
    assert.match(view, /ChangesSheet \{\s+id: changesSheet\s+objectName: "changesSheet"\s+anchors\.fill: parent/);
    assert.match(sheet, /SettingsSheet \{\s+anchors\.fill: parent/);
    const shared = read("Settings/SettingsSheet.qml");
    assert.match(shared, /Rectangle \{\s+anchors\.fill: parent\s+color: Theme\.scrim/);
    // One card as round as a panel, its answers in sight under what scrolls.
    assert.match(shared, /id: card[\s\S]*?radius: Theme\.controlPanelRadius/);
    assert.match(shared, /PanelHead \{/);
    assert.match(shared, /height: Math\.max\(0, \(foot\.visible \? foot\.y : card\.height\) - root\.margin - y\)/);
    for (const rel of ["AccountPicker", "ShortcutRecorder"])
        assert.match(read(`Settings/${rel}.qml`), /SettingsSheet \{/, rel);
    // The page's Apply bar steps back under the sheet; a trial stays.
    assert.match(sheet, /onOpenChanged: SettingsChanges\.reviewOpen = open/);
    assert.match(read("Settings/SettingsChanges.qml"), /property bool reviewOpen: false/);
    assert.match(read("Settings/ApplyBar.qml"), /visible: shown && \(trial \|\| !SettingsChanges\.reviewOpen\)/);
    // The rail's tip and name say what its dot means, in the chip's words.
    assert.match(view, /I18n\.format\("%1: changes waiting", \[navItem\.modelData\.label\]\)|"%1: changes waiting"/);
    assert.match(view, /Accessible\.name: navItem\.spokenName[\s\S]{0,800}?text: navItem\.spokenName/);
});

test("theme and pointer cards mark the choice apart from keyboard focus", () => {
    for (const rel of ["Settings/ThemeGallery.qml", "Settings/PointerGallery.qml"]) {
        const gallery = read(rel);
        assert.match(gallery, /border\.width: tile\.selected \? Theme\.selectedBorderWidth : 1\s+border\.color: tile\.selected \? Theme\.selectedMark : Settings\.highContrast \? Theme\.textMid : Theme\.cardEdge/, rel);
        assert.match(gallery, /anchors\.margins: -root\.edge[\s\S]{0,200}?border\.width: Theme\.focusWidth\(tile\.activeFocus\)\s+border\.color: Theme\.focusRing/, rel);
        // A line of the surface parts the ring, and the check, from a
        // picture drawn in the same accent.
        assert.match(gallery, /visible: tile\.selected\s+anchors\.fill: parent\s+anchors\.margins: Theme\.selectedBorderWidth[\s\S]{0,200}?border\.color: Theme\.popBg/, rel);
        assert.match(gallery, /color: Theme\.accent\s+border\.width: 2\s+border\.color: Theme\.popBg/, rel);
    }
    const themes = read("Settings/ThemeGallery.qml");
    assert.match(themes, /thumbHeight: root\.compact \? Theme\.scaled\(72\)/);
    assert.match(themes, /property bool compact: width < Theme\.scaled\(560, Theme\.typeScale\)/);
});

// 2026-11-24 council review: one way back, one primary, one name per thing,
// and focus rings that are the shared ring with concentric corners.
test("Back is there for one step deeper, and for the whole trail where there is no rail", () => {
    const view = read("Settings/SettingsView.qml");
    assert.match(view, /stepsBack: compactNav \? canGoBack : inDetail \|\| \(Settings\.page === "bar" && moduleSubPageActive\)/);
    assert.match(view, /id: backAction[\s\S]{0,300}?visible: root\.stepsBack/);
    // Alt+Left goes the whole way back in any window.
    assert.match(view, /Qt\.Key_Left && event\.modifiers & Qt\.AltModifier\) \{\s+goBack\(\);/);
    // A keyboard Back to a page without the button hands focus to the rail.
    assert.match(view, /if \(fromBack && !root\.stepsBack\)/);
});

test("Settings tiles mark the choice with the selected tile and focus with the shared ring", () => {
    const icons = read("Settings/ControlIconGroup.qml");
    // One card for every choice of this kind: raised with a ring in the
    // accent when chosen, the keyboard's ring inside that one.
    const card = read("Settings/SettingsCard.qml");
    assert.match(card, /color: selected \|\| hovered \? Theme\.controlTileHover : Theme\.controlWell/);
    assert.match(card, /border\.width: root\.selected \? Theme\.selectedBorderWidth/);
    assert.match(card, /border\.color: root\.selected \? Theme\.selectedMark/);
    assert.match(card, /radius: Theme\.concentricRadius\(root\.radius, inset\)/);
    assert.match(card, /border\.width: Theme\.focusWidth\(root\.ringed\)\s+border\.color: Theme\.focusRing/);
    assert.match(icons, /SettingsCard \{\s+anchors\.fill: parent\s+selected: tile\.selected\s+hovered: [\w.]+\s+ringed: tile\.activeFocus/);
    assert.match(icons, /delegate: SettingsCard \{\s+id: cell[\s\S]*?ringed: activeFocus/);
    assert.match(read("Settings/DictationPage.qml"), /component ChoiceCard: SettingsCard \{[\s\S]*?ringed: activeFocus/);
    assert.doesNotMatch(icons, /activeFocus \? (Theme\.accentText|1)|focused: (tile|cell)\.activeFocus/);
    // The prompt preview draws the mark without a tint effect.
    assert.match(icons, /Qt\.fontFamilies\(\)\.indexOf\("Cybex OS Symbols"\)/);
    assert.doesNotMatch(icons, /colorized: true/);
    const grid = read("Settings/WallpaperGrid.qml");
    assert.doesNotMatch(grid, /border\.width: cell\.chosen \|\| cell\.activeFocus/);
    assert.match(grid, /visible: cell\.chosen\s+border\.width: Theme\.selectedBorderWidth\s+border\.color: Theme\.selectedMark/);
    assert.match(grid, /radius: Theme\.concentricRadius\(tile\.radius, inset\)[\s\S]{0,160}?border\.width: Theme\.focusWidth\(cell\.activeFocus\)\s+border\.color: Theme\.focusRing/);
    // The check marks the wallpaper in use; the preview's button rests on it.
    assert.match(grid, /readonly property bool inUse: \(modelData\.fileName \|\| ""\) !== "" && modelData\.fileName === Settings\.wall/);
    assert.match(grid, /visible: cell\.inUse/);
    const preview = read("Settings/WallpaperPreviewPanel.qml");
    assert.match(preview, /readonly property bool applied: item !== null && \(item\.fileName \|\| ""\) !== ""\s+&& Settings\.wall === item\.fileName/);
    assert.match(preview, /root\.applied \? "In use"/);
    assert.match(preview, /enabled: root\.item !== null && !root\.busy && !root\.applied/);
    // Tags wrap to two whole lines; the metadata fades at the button's edge.
    assert.match(preview, /maximumLineCount: 2/);
    assert.match(preview, /ScrollChrome \{\s+anchors\.fill: scroll\s+target: scroll/);
});

test("technical detail waits behind Details and missing features say how to add them", () => {
    const hint = read("Settings/SettingsHint.qml");
    assert.match(hint, /onDetailChanged: detailOpen = false/);
    assert.match(hint, /id: detailToggle[\s\S]{0,900}?Accessible\.name: root\.detailOpen \? "Hide details" : "Show details"/);
    assert.match(hint, /visible: root\.detail !== "" && root\.detailOpen/);
    const appearance = read("Settings/AppearancePage.qml");
    assert.match(appearance, /"Couldn't download %1\. Check your connection and try again\."/);
    assert.match(appearance, /return page\.pointerFailureText;/);
    assert.match(appearance, /hintDetail: Pointer\.downloading === "" && Pointer\.failure !== "" \? Pointer\.failureDetail : ""/);
    const dictation = read("Settings/DictationPage.qml");
    assert.match(dictation, /StatusPlaceholder \{\s+shown: !Dictation\.available/);
    assert.match(dictation, /visible: !Dictation\.available && Dictation\.cpuSupported/);
    assert.match(dictation, /label: "cybex update stage local" \/\/ i18n: untranslated/);
    assert.match(dictation, /in \/etc\/nixos\/machine\.nix, set features\.developer to true, run the command below/);
    assert.doesNotMatch(dictation, /which this installation does not have/);
});
