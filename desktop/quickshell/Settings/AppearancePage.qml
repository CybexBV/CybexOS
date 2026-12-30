pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common" as Common
import "../Common/SettingsHelpers.js" as SettingsHelpers
import "../Common/ThemeHelpers.js" as ThemeHelpers
import "../Common/PointerHelpers.js" as PointerHelpers
import "../Common/WallpaperNames.js" as WallpaperNames

// The overview is also the destination for direct mode, glass and accent
// changes. Detail groups stay mounted so drafts and pending downloads
// survive Back, and search can find a row before its group is visible.
SettingsPage {
    id: page
    pageReset: detail === ""
    property bool compactLayout: false
    property string detail: ""
    property Item origin: null
    property real overviewY: 0
    readonly property var labels: ({
        alpine: I18n.tr("Alpine desktop"), themes: I18n.tr("Colour themes"),
        colours: I18n.tr("Colours"), text: I18n.tr("Text & size"),
        pointer: I18n.tr("Pointer"), access: I18n.tr("Accessibility"),
        effects: I18n.tr("Motion & effects")
    })
    readonly property string detailTitle: labels[detail] || ""

    component Destination: AppearanceLink {
        id: entry
        width: parent.width
        label: page.labels[destination] || ""
        onActivated: page.openDetail(destination, entry)
    }

    function openDetail(id, link) {
        Settings.highlightKey = "";
        origin = link;
        overviewY = contentY;
        detail = id;
        contentY = 0;
        page.forceActiveFocus();
    }

    Connections {
        target: Settings
        function onPageRequested(id) {
            if (id === "appearance" && page.detail !== "")
                page.backToOverview(false);
        }
    }

    function backToOverview(restoreFocus = true) {
        Settings.highlightKey = "";
        detail = "";
        column.forceLayout();
        contentY = Math.max(0, Math.min(overviewY, contentHeight - height));
        if (restoreFocus) {
            if (origin && origin.visible)
                origin.forceActiveFocus();
            else
                page.forceActiveFocus();
        }
        origin = null;
    }

    // Route the palette, launcher, Home and Ask Cybex by the actual row.
    // This also covers nested disclosures and plugin settings.
    onRevealing: row => {
        let id = "";
        for (let node = row; node && node !== column; node = node.parent) {
            const group = node as SettingsGroup;
            if (group && group.detailId !== "") {
                id = group.detailId;
                break;
            }
        }
        if (id !== detail) {
            if (detail === "")
                overviewY = contentY;
            origin = null;
            detail = id;
            column.forceLayout();
            contentY = 0;
        }
    }

    // Keep the shell's shipped accent in the preset model. The default is
    // intentionally referenced rather than repeated here so a future palette
    // refresh cannot leave the active color without a selected swatch.
    readonly property var accentChoices: [Settings.defaults.accent,
        "#dc1e37", "#52b4ff", "#70afff", "#2864c7", "#9ecbeb", "#a992e0", "#79b88b", "#d3b47e", "#e8837a"]
    // A custom hue gets a swatch of its own. Never lose the one tab stop.
    readonly property var swatches: ["wallpaper"].concat(accentChoices,
        accentChoices.includes(Settings.accent) ? [] : [Settings.accent])
    readonly property var accentNames: {
        const names = { "#dc1e37": I18n.tr("Cybex red"), "#52b4ff": I18n.tr("Bright blue"),
            "#70afff": I18n.tr("Aurora blue"), "#2864c7": I18n.tr("Lake blue"),
            "#9ecbeb": I18n.tr("Sky"), "#a992e0": I18n.tr("Lavender"), "#79b88b": I18n.tr("Sage"),
            "#d3b47e": I18n.tr("Sand"), "#e8837a": I18n.tr("Coral") };
        names[Settings.defaults.accent] = I18n.tr("Black and white");
        return names;
    }
    readonly property int accentHue: SettingsHelpers.hexHue(Settings.accent, 204)
    readonly property bool fixedPalette: Settings.paletteMode === "fixed"
    readonly property var paletteSwatches: [
        { label: I18n.tr("Surface"), color: Common.Palette.surface },
        { label: I18n.tr("Panel"), color: Theme.popBg },
        { label: I18n.tr("Group"), color: Common.Palette.surfaceContainerHigh },
        { label: I18n.tr("Primary"), color: Theme.accent },
        { label: I18n.tr("Outline"), color: Theme.stroke },
        { label: I18n.tr("Error"), color: Theme.red }
    ]
    readonly property string paletteStatus: Common.Palette.busy
        ? I18n.tr("Generating colours from the current wallpaper…")
        : Common.Palette.ready
        ? I18n.format("Generated from %1", [Settings.wall])
        : Common.Palette.error !== ""
        ? I18n.format("%1 · using the fixed accent", [Common.Palette.error])
        : I18n.tr("Waiting for the wallpaper palette")

    function accentName(value) {
        return page.accentNames[value] || value.toUpperCase();
    }

    function pickAccent(value) {
        if (value === "wallpaper") {
            if (fixedPalette)
                Settings.set("paletteMode", "wallpaper", "Accent");
        } else if (!fixedPalette) {
            // Moving away from the wallpaper and choosing a fixed accent
            // are one gesture. Undo returns to the previous source and hue.
            Settings.applyValues({ paletteMode: "fixed", accent: value }, "Accent",
                I18n.format("Applied %1. Undo available for eight seconds.", [accentName(value)]));
        } else if (Settings.accent !== value) {
            Settings.set("accent", value, detail === "" ? "Accent" : "");
        }
    }

    // The interface font dropdown draws each choice in its own face.
    function fontFamily(id) {
        const choice = Settings.fontChoices.find(entry => entry.id === id);
        return choice ? choice.family : Theme.fontMenu;
    }

    // Named themes: a gallery that draws each theme in its own colors
    // (ThemeGallery). Picking one sets mode, colors, bar and font in one
    // undoable step (Common/Themes.qml); a change made afterwards marks it
    // "(modified)".
    readonly property var themeState: Themes.current
    readonly property var themeReferences: ({
        dark: { background: Theme.darkBackground.toString(), surface: Theme.darkPopBg.toString(),
            raised: Theme.darkMenuBg.toString(), text: Theme.darkTextHi.toString(), dim: Theme.darkTextDim.toString() },
        light: { background: Theme.lightBackground.toString(), surface: Theme.lightPopBg.toString(),
            raised: Theme.lightMenuBg.toString(), text: Theme.lightTextHi.toString(), dim: Theme.lightTextDim.toString() }
    })
    property bool savingTheme: false

    function saveTheme() {
        if (Themes.saveCurrent(themeNameRow.text)) {
            page.savingTheme = false;
            themeNameRow.text = "";
        }
    }

    function revealFixedColors() {
        fixedColorScrollTimer.restart();
    }

    function revealFixedColorsNow() {
        page.revealFocus(accentHueRow);
    }

    // The pointer (Common/Pointer.qml): the themes on this computer, then
    // those it can download, and what the Pointer style row says about the
    // choice.
    readonly property var pointerInstalled: Pointer.themes.filter(theme =>
        theme.installed || theme.source === "bundled")
    readonly property var pointerDownloads: Pointer.themes.filter(theme =>
        !theme.installed && theme.downloadable)
    readonly property var pointerEntry: Pointer.resolved.entry
    readonly property string pointerName: pointerEntry ? pointerEntry.name : Pointer.resolved.chosen
    readonly property int pointerSizeLimit: PointerHelpers.sizeLimit(pointerEntry, Pointer.resolved.size)

    function pointerThemeName(id) {
        const theme = Pointer.entry(id);
        return theme ? theme.name : id;
    }

    // A failed download reads as one plain sentence; the helper's raw Nix
    // message waits behind the hint's "Details" (2026-11-24 review). The
    // helper's network failure (scripts/pointer.py) is said in the shell's
    // own words, so it is translated too; its other sentences are already
    // plain and name what went wrong, so they stay.
    readonly property string pointerFailureText: Pointer.failure.indexOf("Check the internet connection") !== -1
        ? (Pointer.failedTheme !== ""
            ? I18n.format("Couldn't download %1. Check your connection and try again.", [page.pointerThemeName(Pointer.failedTheme)])
            : I18n.tr("Couldn't download this pointer. Check your connection and try again."))
        : Pointer.failure

    readonly property string pointerStatus: {
        // Arch Linux has no binary cache: scripts/pointer.py fetches the
        // theme's verified archive from its maker instead.
        if (Pointer.downloading !== "")
            return OsBase.arch ? I18n.format("Downloading %1 and checking it…", [pointerThemeName(Pointer.downloading)])
                : I18n.format("Downloading %1 from the NixOS binary cache…", [pointerThemeName(Pointer.downloading)]);
        if (Pointer.removing !== "")
            return I18n.format("Removing %1…", [pointerThemeName(Pointer.removing)]);
        if (Pointer.failure !== "")
            return page.pointerFailureText;
        if (Pointer.applyError !== "")
            return I18n.format("The pointer could not be applied: %1", [Pointer.applyError]);
        if (!Pointer.loaded)
            return Pointer.listError !== "" ? Pointer.listError : I18n.tr("Looking for pointers…");
        if (Pointer.resolved.missing)
            return I18n.format("%1 is no longer installed · using %2", [Settings.pointerTheme, pointerName]);
        const source = !pointerEntry ? ""
            : pointerEntry.source === "download" ? (OsBase.arch ? I18n.tr("downloaded and checked by Cybex OS")
                : I18n.tr("downloaded from the NixOS binary cache"))
            : pointerEntry.source === "yours" ? I18n.tr("yours, from your icons folder")
            : pointerEntry.source === "system" ? I18n.tr("installed on this computer")
            : Settings.pointerTheme === "" ? I18n.tr("the default")
            : I18n.tr("included with Cybex OS");
        return source === "" ? pointerName : pointerName + " · " + source;
    }
    readonly property string pointerStatusTone: Pointer.downloading !== "" || Pointer.removing !== "" ? "active"
        : Pointer.failure !== "" || Pointer.applyError !== "" || Pointer.listError !== "" ? "error"
        : Pointer.resolved.missing ? "warning" : "info"

    Timer {
        id: fixedColorScrollTimer
        interval: Theme.expandDuration
        onTriggered: page.revealFixedColorsNow()
    }

    Column {
        id: column
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: page.detail === "" ? Theme.scaled(12) : Theme.settingsGroupSpacing

        // A prewarmed or closed page must not start desktop services just
        // to draw a preview. The narrow layout has its own sample below.
        Loader {
            visible: page.detail === "" && !page.compactLayout
            active: visible && Settings.panelInSight
            width: parent.width
            sourceComponent: DesktopPreview {}
        }

        SettingsGroup {
            id: quick
            flat: Island.styled
            width: parent.width
            visible: page.detail === ""
            rowSpacing: accentRow.narrow ? Theme.scaled(6) : 0
            padY: Theme.scaled(accentRow.narrow ? 6 : 3)

            Item {
                width: parent.width
                height: Math.max(modeRow.height, miniature.visible ? miniature.height + Theme.scaled(8) : 0)
                PreviewFrame {
                    id: miniature
                    objectName: "settingsMiniature"
                    anchors.verticalCenter: parent.verticalCenter
                    surround: Theme.dark ? Theme.popBg : Theme.menuBg
                    visible: page.compactLayout && parent.width > Theme.scaled(360, Theme.typeScale)
                    x: Theme.scaled(6)
                    width: Math.min(Theme.scaled(95), parent.width * 0.21)
                    height: width * 0.55
                    radius: Theme.scaled(6)
                    Image {
                        anchors.fill: parent
                        source: visible && Settings.panelInSight ? Wallpaper.current : ""
                        asynchronous: true
                        retainWhileLoading: true
                        sourceSize: Qt.size(320, 180)
                        fillMode: Image.PreserveAspectCrop
                    }
                    Rectangle {
                        visible: miniature.visible && Settings.panelInSight && !OmarchyPlugins.replacementActive
                        width: parent.width
                        height: Math.round(parent.height * 0.12)
                        y: Settings.position === "top" ? 0 : parent.height - height
                        color: Theme.barSurface
                    }
                    Rectangle {
                        width: parent.width * 0.46
                        height: parent.height * 0.52
                        anchors.centerIn: parent
                        radius: Theme.scaled(3)
                        color: Theme.panelSurface
                        border.width: 1
                        border.color: Theme.hairline
                        Rectangle {
                            x: parent.width * 0.12
                            y: parent.height * 0.22
                            width: parent.width * 0.45
                            height: Theme.scaled(3)
                            radius: height / 2
                            color: Theme.accent
                        }
                    }
                }
                PickerRow {
                    id: modeRow
                    objectName: "appearanceMode"
                    x: miniature.visible ? miniature.x + miniature.width + Theme.controlSpacing : 0
                    width: parent.width - x
                    anchors.verticalCenter: parent.verticalCenter
                    label: I18n.tr("Mode")
                    leadingGlyph: Island.styled && !narrow ? "moon" : ""
                    settingKey: "themeMode"
                    offerUndo: true
                    divider: false
                    model: [
                        { value: "light", label: I18n.tr("Light"), glyph: "sun" },
                        { value: "dark", label: I18n.tr("Dark"), glyph: "moon" },
                        { value: "auto", label: I18n.tr("Auto"), glyph: "sunset" }
                    ]
                    hint: Settings.themeMode === "auto" ? I18n.tr("Follows the system colour scheme") : ""
                }
            }

            SettingsRow {
                id: accentRow
                readonly property int swatchSize: Math.max(Theme.scaled(24), Theme.inlineActionHeight)
                readonly property real swatchesWidth: page.swatches.length * swatchSize
                    + (page.swatches.length - 1) * swatchFlow.spacing
                width: parent.width
                label: I18n.tr("Accent colour")
                leadingGlyph: Island.styled && !narrow ? "palette" : ""
                settingKey: "accent"
                resetLabel: "Accent"
                resetKeys: ["paletteMode", "accent"]
                dirty: Settings.accent !== Settings.defaults.accent || Settings.paletteMode !== Settings.defaults.paletteMode
                wideHeight: Math.max(Theme.panelRowHeight, swatchFlow.implicitHeight) + rowPad * 2
                narrowHeight: Theme.settingsStackOffset + swatchFlow.implicitHeight + Theme.scaled(4)
                narrowLabelInset: accentRow.undoWidth + coloursLink.width
                controlLeft: accentRow.narrow ? accentRow.labelWidth : swatchFlow.x
                hint: !page.fixedPalette && Common.Palette.error !== "" ? page.paletteStatus : ""
                hintTone: "error"

                SettingsAction {
                    id: coloursLink
                    objectName: "appearanceLink-colours"
                    x: accentRow.contentRight - width
                    y: accentRow.narrow ? 0 : (accentRow.lineHeight - height) / 2
                    compact: true
                    glyph: "dots"
                    text: I18n.tr("More colours")
                    onTriggered: page.openDetail("colours", coloursLink)
                }

                // One tab stop, including when a theme supplied a custom hue.
                Flow {
                    id: swatchFlow
                    width: accentRow.narrow
                        ? Math.max(0, accentRow.contentRight - accentRow.markInset)
                        : Math.min(accentRow.swatchesWidth, Math.max(0,
                            coloursLink.x - accentRow.labelWidth - Theme.controlSpacing))
                    x: accentRow.narrow ? accentRow.markInset : coloursLink.x - width - Theme.controlSpacing
                    y: accentRow.narrow ? Theme.settingsStackOffset : (accentRow.lineHeight - height) / 2
                    spacing: Theme.scaled(3)

                    Repeater {
                        id: swatchRepeater
                        // Keep the delegates alive when the optional custom hue
                        // appears or disappears, so arrow keys keep their focus.
                        model: page.accentChoices.length + 2
                        delegate: Item {
                            id: swatch
                            required property int index
                            readonly property string modelData: page.swatches[index] || ""
                            visible: modelData !== ""
                            readonly property bool wallpaper: modelData === "wallpaper"
                            readonly property bool selected: wallpaper ? !page.fixedPalette
                                : page.fixedPalette && Settings.accent === modelData
                            readonly property string name: wallpaper ? I18n.tr("Match wallpaper")
                                : I18n.format("%1 accent", [page.accentName(modelData)])
                            objectName: "appearanceSwatch-" + modelData
                            width: accentRow.swatchSize
                            height: width
                            activeFocusOnTab: selected
                            Accessible.role: Accessible.RadioButton
                            Accessible.name: name
                            Accessible.checked: selected
                            Accessible.onPressAction: page.pickAccent(modelData)
                            Keys.onPressed: event => {
                                let next = -1;
                                if (event.modifiers & Qt.AltModifier)
                                    return;
                                if (event.key === Qt.Key_Left || event.key === Qt.Key_Up)
                                    next = Math.max(0, index - 1);
                                else if (event.key === Qt.Key_Right || event.key === Qt.Key_Down)
                                    next = Math.min(page.swatches.length - 1, index + 1);
                                else if (event.key === Qt.Key_Home)
                                    next = 0;
                                else if (event.key === Qt.Key_End)
                                    next = page.swatches.length - 1;
                                else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                                        || event.key === Qt.Key_Space)
                                    next = index;
                                if (next >= 0) {
                                    swatchRepeater.itemAt(next).forceActiveFocus();
                                    page.pickAccent(page.swatches[next]);
                                    event.accepted = true;
                                }
                            }
                            Rectangle {
                                anchors.centerIn: parent
                                width: parent.width - Theme.scaled(9)
                                height: width
                                radius: width / 2
                                color: swatch.wallpaper || !swatch.modelData ? Theme.chip
                                    : SettingsHelpers.accentFor(swatch.modelData, Settings.effectiveMode)
                                border.width: 1
                                border.color: Theme.hairlineSoft
                                Common.Sym {
                                    anchors.centerIn: parent
                                    visible: swatch.wallpaper || swatch.selected
                                    name: swatch.wallpaper ? "photo" : "check"
                                    color: swatch.wallpaper ? Theme.icon : Theme.textOnAccent
                                    size: Theme.iconSmall
                                }
                            }
                            Rectangle {
                                anchors.fill: parent
                                anchors.margins: 1
                                radius: width / 2
                                color: "transparent"
                                border.width: swatch.selected ? 2 : 1
                                border.color: swatch.activeFocus ? Theme.focusRing : Theme.accentText
                                visible: swatch.selected || swatch.activeFocus || swatchMouse.containsMouse
                            }
                            SettingsTooltip {
                                visible: swatchMouse.containsMouse || Theme.focusWidth(swatch.activeFocus) > 0
                                text: swatch.wallpaper || swatch.modelData === Settings.defaults.accent ? swatch.name
                                    : swatch.name + " · " + swatch.modelData.toUpperCase()
                            }
                            MouseArea {
                                id: swatchMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    swatch.forceActiveFocus();
                                    page.pickAccent(swatch.modelData);
                                }
                            }
                        }
                    }
                }
            }
            SwitchRow {
                width: parent.width
                label: I18n.tr("Glass effect")
                settingKey: "glassEnabled"
                leadingGlyph: "droplet-half-2"
                offerUndo: true
                description: Settings.glassApplyError
                    ? I18n.tr("Panels changed, but the compositor blur could not be updated") : ""
                hintTone: Settings.glassApplyError ? "error" : "info"
                disabledReason: Settings.highContrast ? I18n.tr("Off while High contrast is on") : ""
            }
            SwitchRow {
                width: parent.width
                label: I18n.tr("Reduce motion")
                settingKey: "reducedMotion"
                leadingGlyph: "wave-sine"
                offerUndo: true
                description: !checked && Theme.reducedMotion
                    ? (Activity.powerSaver ? I18n.tr("Power saver is reducing motion")
                        : I18n.tr("Motion is reduced for this session")) : ""
            }
        }

        Grid {
            id: destinations
            visible: page.detail === ""
            width: parent.width
            columns: page.compactLayout || page.compact ? 1 : 2
            spacing: Theme.scaled(12)
            readonly property int groupWidth: Math.floor((width - (columns - 1) * spacing) / columns)

            SettingsGroup {
                width: destinations.groupWidth
                padY: Theme.scaled(3)
                rowSpacing: 0
                AppearanceLink {
                    width: parent.width
                    glyph: "layout-dashboard"
                    label: I18n.tr("Bar & Control Center")
                    destination: "bar"
                    onActivated: Settings.selectPage("bar")
                }
                AppearanceLink {
                    width: parent.width
                    glyph: "photo"
                    label: I18n.tr("Wallpaper")
                    destination: "wallpaper"
                    value: Settings.wall === "" ? I18n.tr("Cybex OS default")
                        : Settings.wall === "theme-alpine-lake.jpg" ? I18n.tr("Alpine lake")
                        : Settings.wall === "theme-alpine-aurora.jpg" ? I18n.tr("Aurora")
                        : WallpaperNames.label(Settings.wall)
                    onActivated: Settings.page = "wallpaper"
                }
                Destination {
                    destination: "alpine"
                    glyph: "sunset"
                }
                Destination {
                    destination: "themes"
                    glyph: "palette"
                    value: page.themeState.label
                }
            }
            SettingsGroup {
                width: destinations.groupWidth
                rowSpacing: 0
                padY: Theme.scaled(3)
                Destination {
                    destination: "text"
                    glyph: "heading"
                    value: Theme.fontMenu + " · " + I18n.format("%1 px", [Theme.metrics.fontBase])
                }
                Destination {
                    destination: "pointer"
                    glyph: "mouse"
                    value: page.pointerName
                }
                Destination {
                    destination: "access"
                    glyph: "eye"
                    value: Settings.highContrast ? I18n.tr("High contrast")
                        : Theme.reducedMotion ? I18n.tr("Reduce motion") : ""
                }
                Destination {
                    destination: "effects"
                    glyph: "sparkles"
                }
            }
        }

        SettingsGroup {
            width: parent.width
            title: I18n.tr("Alpine desktop")
            detailId: "alpine"
            visible: page.detail === detailId

            AlpineGallery {
                width: parent.width
            }
        }

        SettingsGroup {
            width: parent.width
            title: I18n.tr("Motion & effects")
            detailId: "effects"
            visible: page.detail === detailId

            SwitchRow {
                width: parent.width
                label: I18n.tr("Optical effects")
                settingKey: "opticalEffects"
                description: I18n.tr("Subtle glass rims, lighting and surface transitions")
                disabledReason: Settings.highContrast
                    ? I18n.tr("Off while High contrast is on")
                    : Activity.powerSaver
                    ? I18n.tr("Paused while Power saver is on")
                    : Theme.reducedMotion
                    ? I18n.tr("Off while Reduce motion is on") : ""
            }
        }

        SettingsGroup {
            width: parent.width
            title: I18n.tr("Accessibility")
            detailId: "access"
            visible: page.detail === detailId

            SwitchRow {
                width: parent.width
                label: I18n.tr("High contrast")
                settingKey: "highContrast"
                description: I18n.tr("Solid panels and stronger borders")
            }
            SwitchRow {
                width: parent.width
                label: I18n.tr("Reduce motion")
                settingKey: "reducedMotion"
                // The overview shows the effect in use. Keep the switch on
                // the saved choice and explain any temporary override.
                description: !checked && Theme.reducedMotion
                    ? (Activity.powerSaver ? I18n.tr("Power saver is reducing motion")
                        : I18n.tr("Motion is reduced for this session"))
                    : I18n.tr("Turns off panel, reveal and hover animations")
            }
        }

        SettingsGroup {
            width: parent.width
            title: I18n.tr("Colour themes")
            detailId: "themes"
            visible: page.detail === detailId

            ThemeGallery {
                id: themeGallery
                width: parent.width
                references: page.themeReferences
                onSaveRequested: {
                    page.savingTheme = !page.savingTheme;
                    if (page.savingTheme)
                        themeNameRow.focusField();
                }
            }
            SettingsRow {
                id: themeRow
                width: parent.width
                label: I18n.tr("Theme")
                settingKey: "theme"
                // Everything a theme sets, back to a fresh install's look.
                // The wallpaper stays.
                resetKeys: ThemeHelpers.RESET_KEYS
                dirty: {
                    void Settings.revision;
                    return ThemeHelpers.differsFromDefault(Settings, Settings.defaults);
                }
                hint: Themes.error !== "" ? Themes.error
                    : Themes.message !== "" ? Themes.message
                    : page.themeState.label + " · " + I18n.tr("sets mode, colours, bar and font together")
                hintTone: Themes.error !== "" ? "error" : "info"
                disabledReason: !Themes.loaded && Themes.busy ? "Loading themes…" : ""
                // Saving the current look is the gallery's last tile; a second
                // "Save current as theme…" button here said the same thing
                // twice (2026-11-24 review). With no control of its own, the
                // narrow row needs no control line under its label.
                narrowHeight: Theme.panelRowHeight
            }
            Common.Revealer {
                id: saveThemeReveal
                width: parent.width
                reveal: page.savingTheme

                // A Column between the revealer and its row, as under Accent
                // source: a row sized straight from the revealer it measures
                // is a binding loop.
                Column {
                    width: saveThemeReveal.width

                    FieldRow {
                        id: themeNameRow
                        width: parent.width
                        label: I18n.tr("Theme name")
                        placeholder: I18n.tr("My theme")
                        hint: I18n.tr("Keeps mode, colours, bar and font. The wallpaper is not included.")
                        onAccepted: page.saveTheme()

                        SettingsAction {
                            text: I18n.tr("Save")
                            glyph: "save"
                            enabled: !Themes.busy && ThemeHelpers.nameIn(themeNameRow.text) !== ""
                            onTriggered: page.saveTheme()
                        }
                        SettingsAction {
                            text: I18n.tr("Cancel")
                            onTriggered: page.savingTheme = false
                        }
                    }
                }
            }
        }

        SettingsGroup {
            width: parent.width
            title: I18n.tr("Text & size")
            detailId: "text"
            visible: page.detail === detailId

            // Replaces the sentence that spelled out the rendered size: the
            // bar and a popover, drawn at whatever the rows below produce.
            TextSizePreview {
                width: parent.width
            }
            SelectRow {
                width: parent.width
                label: I18n.tr("Interface font")
                settingKey: "font"
                model: Settings.fontChoices.map(choice => ({
                    value: choice.id, label: choice.label
                }))
                fontFor: value => page.fontFamily(value)
            }
            PickerRow {
                width: parent.width
                label: I18n.tr("Icon style")
                settingKey: "iconStyle"
                model: [
                    { value: "system", label: I18n.tr("System") },
                    { value: "terminal", label: I18n.tr("Terminal") }
                ]
            }
            PickerRow {
                width: parent.width
                label: I18n.tr("Text size")
                settingKey: "textScale"
                model: [
                    { value: "default", label: I18n.tr("Default") },
                    { value: "large", label: I18n.tr("Large") },
                    { value: "larger", label: I18n.tr("Larger") }
                ]
            }
            SliderRow {
                width: parent.width
                label: I18n.tr("Interface scale")
                settingKey: "shellScale"
                min: 75; max: 200; step: 5; unit: "%"
                marks: [100]
                hint: I18n.tr("Scales text and spacing together")
            }
            PickerRow {
                width: parent.width
                label: I18n.tr("Density")
                settingKey: "interfaceDensity"
                model: [
                    { value: "compact", label: I18n.tr("Compact") },
                    { value: "default", label: I18n.tr("Default") },
                    { value: "comfortable", label: I18n.tr("Comfortable") }
                ]
                hint: I18n.tr("Row height and touch-target size")
            }
            // The base size is what Text size and Interface scale multiply,
            // so it is rarely the control to reach for; a search for it
            // still opens the disclosure.
            SettingsDisclosure {
                width: parent.width
                text: I18n.tr("Advanced text options")
                keys: ["shellFontSize"]

                SliderRow {
                    width: parent.width
                    label: I18n.tr("Base font size")
                    settingKey: "shellFontSize"
                    min: 10; max: 24; step: 1
                    hint: I18n.tr("The size that Text size and Interface scale build on")
                }
            }
        }

        SettingsGroup {
            width: parent.width
            title: I18n.tr("Colours")
            detailId: "colours"
            visible: page.detail === detailId

            PickerRow {
                width: parent.width
                label: I18n.tr("Accent source")
                settingKey: "paletteMode"
                // Returning to the wallpaper restores the fixed accent too:
                // it is hidden under Wallpaper, and a reset should not leave
                // a changed value out of sight.
                resetKeys: ["paletteMode", "accent"]
                hint: Settings.paletteMode === "wallpaper"
                    ? "Follows the current wallpaper" : "Stays the same when the wallpaper changes"
                model: [
                    { value: "wallpaper", label: I18n.tr("Wallpaper") },
                    { value: "fixed", label: I18n.tr("Fixed") }
                ]
                onPicked: value => {
                    if (value === "fixed")
                        page.revealFixedColors();
                    else
                        fixedColorScrollTimer.stop();
                }
            }

            // The overview offers the presets. This row can pick any hue.
            Common.Revealer {
                id: fixedColorReveal
                width: parent.width
                reveal: page.fixedPalette

                Column {
                    width: fixedColorReveal.width
                    spacing: Theme.settingsRowSpacing

                    SliderRow {
                        id: accentHueRow
                        width: parent.width
                        label: I18n.tr("Accent hue")
                        min: 0; max: 359; step: 1; unit: "°"
                        value: page.accentHue
                        hueTrack: true
                        hint: page.accentNames[Settings.accent]
                            ? page.accentName(Settings.accent) + " · " + Settings.accent.toUpperCase()
                            : Settings.accent.toUpperCase()
                        // The overview carries the reset for this value.
                        dirty: false
                        resetKeys: []
                        onMoved: value => page.pickAccent(SettingsHelpers.hueToHex(value))
                    }
                }
            }

            // Wallpaper: the generated palette, read-only, where the presets
            // were. Its status line says what it was made from, or why it
            // fell back.
            Common.Revealer {
                id: wallpaperPaletteReveal
                width: parent.width
                reveal: !page.fixedPalette

                Column {
                    width: wallpaperPaletteReveal.width

                    SettingsRow {
                        id: paletteRow
                        width: parent.width
                        label: I18n.tr("Wallpaper palette")
                        hint: page.paletteStatus
                        hintTone: Common.Palette.error !== "" ? "error" : "info"
                        narrowLabelInset: paletteRow.undoWidth
                        controlLeft: paletteRow.narrow ? paletteRow.labelWidth : paletteContent.x

                        Row {
                            id: paletteContent
                            x: paletteRow.narrow ? paletteRow.markInset : paletteRow.contentRight - width
                            y: paletteRow.narrow
                                ? Theme.settingsStackOffset + (Theme.settingsControlHeight - height) / 2
                                : (paletteRow.lineHeight - height) / 2
                            spacing: Theme.scaled(5)

                            Repeater {
                                model: page.paletteSwatches
                                delegate: Rectangle {
                                    id: paletteChip
                                    required property var modelData
                                    width: Theme.scaled(18, Theme.typeScale); height: width
                                    radius: Theme.scaled(5)
                                    color: modelData.color
                                    border.width: 1
                                    border.color: Theme.stroke
                                    Accessible.role: Accessible.StaticText
                                    Accessible.name: I18n.format("%1 palette colour", [modelData.label])

                                    SettingsTooltip {
                                        visible: chipHover.hovered
                                        text: paletteChip.modelData.label
                                    }
                                    HoverHandler {
                                        id: chipHover
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // The pointer (docs/settings.md#pointer). Picking a theme, a size or a
        // hand applies at once and is what the next login starts with; a
        // theme that is not on this computer yet is downloaded first. Hiding
        // the pointer is Hyprland's, and Settings applies it.
        SettingsGroup {
            id: pointerGroup
            width: parent.width
            title: I18n.tr("Pointer")
            detailId: "pointer"
            visible: page.detail === detailId

            // A theme installed or removed by hand appears the next time the
            // page opens.
            Common.Claim {
                active: page.visible && Settings.panelOpen
                onClaimed: Pointer.refresh()
            }

            Text {
                width: parent.width
                text: I18n.tr("On this computer")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.weight: Theme.weightMedium
                color: Theme.textLow
            }
            PointerGallery {
                width: parent.width
                entries: page.pointerInstalled
            }
            Text {
                visible: page.pointerDownloads.length > 0
                width: parent.width
                topPadding: Theme.scaled(6)
                text: I18n.tr("Download")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.weight: Theme.weightMedium
                color: Theme.textLow
            }
            PointerGallery {
                visible: page.pointerDownloads.length > 0
                width: parent.width
                entries: page.pointerDownloads
            }
            SettingsRow {
                width: parent.width
                label: I18n.tr("Pointer style")
                settingKey: "pointerTheme"
                hint: page.pointerStatus
                hintDetail: Pointer.downloading === "" && Pointer.failure !== "" ? Pointer.failureDetail : ""
                hintTone: page.pointerStatusTone
            }
            Text {
                width: parent.width
                topPadding: Theme.scaled(4)
                leftPadding: Theme.settingsMarkInset
                text: I18n.tr("Try it: each place asks for its own pointer.")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textFaint
            }
            PointerTryPad {
                width: parent.width
                theme: page.pointerEntry
                mirrored: Settings.pointerLeftHanded && Pointer.resolved.leftAvailable
            }
            PickerRow {
                width: parent.width
                label: I18n.tr("Size")
                settingKey: "pointerSize"
                resetLabel: "Pointer size"
                model: [
                    { value: "default", label: I18n.tr("Default") },
                    { value: "large", label: I18n.tr("Large") },
                    { value: "larger", label: I18n.tr("Larger") },
                    { value: "largest", label: I18n.tr("Largest") }
                ]
                hint: page.pointerSizeLimit > 0
                    ? I18n.format("%1 px · %2 is drawn at most %3 px", [Pointer.resolved.size, page.pointerName, page.pointerSizeLimit])
                    : I18n.format("%1 px, multiplied by each display's scale", [Pointer.resolved.size])
            }
            SwitchRow {
                width: parent.width
                label: I18n.tr("Left-handed")
                settingKey: "pointerLeftHanded"
                resetLabel: "Left-handed pointer"
                description: I18n.format("Uses the mirrored %1", [page.pointerName])
                disabledReason: Pointer.loaded && !Pointer.resolved.leftAvailable
                    ? I18n.format("%1 has no left-handed version", [page.pointerName]) : ""
            }
            SwitchRow {
                width: parent.width
                label: I18n.tr("Hide while typing")
                settingKey: "pointerHideTyping"
                resetLabel: "Hide pointer while typing"
                description: I18n.tr("Comes back when the mouse moves")
            }
            PickerRow {
                width: parent.width
                label: I18n.tr("Hide when idle")
                settingKey: "pointerHideIdle"
                resetLabel: "Hide idle pointer"
                model: [
                    { value: 0, label: I18n.tr("Never") },
                    { value: 3, label: I18n.tr("3 s") },
                    { value: 10, label: I18n.tr("10 s") },
                    { value: 20, label: I18n.tr("20 s") }
                ]
                hint: Settings.pointerHideIdle > 0
                    ? I18n.format("After %1 seconds without moving", [Settings.pointerHideIdle])
                    : I18n.tr("The pointer stays visible")
            }
            SwitchRow {
                width: parent.width
                label: I18n.tr("Shake to find the pointer")
                settingKey: "pointerShake"
                resetLabel: "Shake to find the pointer"
                description: I18n.tr("Shake the mouse and the pointer grows for a moment")
                disabledReason: Theme.reducedMotion ? I18n.tr("Off while Reduce motion is on") : ""
            }
        }

        SettingsGroup {
            width: parent.width
            title: I18n.tr("Panels")
            detailId: "effects"
            visible: page.detail === detailId

            PickerRow {
                width: parent.width
                label: I18n.tr("Border")
                settingKey: "surfaceBorderMode"
                resetLabel: "Panel border"
                // The custom color only means something under Custom.
                resetKeys: ["surfaceBorderMode", "surfaceBorderColor"]
                model: [{ value: "accent", label: I18n.tr("Accent") }, { value: "subtle", label: I18n.tr("Subtle") },
                    { value: "custom", label: I18n.tr("Custom") }]
            }
            Common.Revealer {
                id: borderColorReveal
                width: parent.width
                reveal: Settings.surfaceBorderMode === "custom"

                SettingsTextRow {
                    width: borderColorReveal.width
                    label: I18n.tr("Border colour")
                    settingKey: "surfaceBorderColor"
                    resetLabel: "Panel border colour"
                    hexColor: true
                    placeholder: "#9ecbeb"
                }
            }
            SliderRow {
                width: parent.width
                label: I18n.tr("Border width")
                settingKey: "surfaceBorderWidth"
                resetLabel: "Panel border width"
                min: 0; max: 8; step: 1
            }
            SliderRow {
                width: parent.width
                label: I18n.tr("Border opacity")
                settingKey: "surfaceBorderOpacity"
                resetLabel: "Panel border opacity"
                min: 0; max: 100; step: 5; unit: "%"
                disabledReason: Settings.surfaceBorderWidth === 0 ? "No border at width 0" : ""
            }
            SliderRow {
                width: parent.width
                label: I18n.tr("Corners")
                settingKey: "surfaceCornerRadius"
                resetLabel: "Panel corners"
                min: 0; max: 30; step: 1
            }
        }

        PluginAppearance {
            width: parent.width
            detailId: "effects"
            visible: page.detail === detailId
        }

    }
}
