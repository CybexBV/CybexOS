pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/SettingsHelpers.js" as SettingsHelpers

// Style: the choices on the left, and on the right a preview drawn with the
// desktop's live theme, so every choice shows as it is made. Dark and Light
// are the two large words the installer's Base step has for its systems, the
// one chosen lit; where the colours come from is one of three lines.
//
// Each choice here is single and carries the installer's round mark. The
// accent ring is keyboard focus only, and only while the keyboard drives the
// guide (2026-11-24 review).
Item {
    id: root
    // Black and white leads: it is the standard accent, and follows the mode.
    readonly property var accents: [Settings.defaults.accent, "#dc1e37", "#52b4ff", "#a992e0", "#79b88b", "#d3b47e", "#e8837a"]
    // Where the accent comes from: the wallpaper, an unmodified theme, or
    // a colour of the person's own.
    readonly property string source: Settings.paletteMode === "wallpaper" ? "wallpaper"
        : Themes.current.value !== "" && !Themes.current.modified ? "theme" : "accent"
    // One name per family ("Catppuccin", not each flavour).
    readonly property var themeNames: Themes.entries.filter(entry => entry.id !== "cybexos")
        .map(entry => String(entry.name).split(" ")[0])
        .filter((name, index, names) => names.indexOf(name) === index)
    Component.onCompleted: { if (!Themes.loaded) Themes.refresh(); }

    function useAccent(colour) {
        // Fixed palettes are also used by named themes. Leave the preset
        // explicitly, back to the default (Cybex OS) surface colours, even when
        // this accent already matches the preset's accent.
        Settings.set("theme", "");
        Settings.set("themePalette", Settings.defaults.themePalette);
        Settings.set("paletteMode", "fixed");
        Settings.set("accent", colour);
    }

    component Option: Item {
        id: option
        property string value: ""
        property string glyph: ""
        property string title: ""
        default property alias body: bodySlot.data
        signal chosen()
        width: parent ? parent.width : 0
        height: Math.max(Kiosk.px(64), texts.implicitHeight + Kiosk.px(20))
        activeFocusOnTab: true
        Accessible.role: Accessible.RadioButton
        Accessible.name: title
        Accessible.checkable: true
        Accessible.checked: root.source === value
        Accessible.onPressAction: option.chosen()
        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                if (!event.isAutoRepeat) option.chosen();
                event.accepted = true;
            }
        }
        Rectangle {
            anchors.fill: parent
            anchors.margins: Kiosk.px(4)
            anchors.leftMargin: -Kiosk.px(10)
            anchors.rightMargin: -Kiosk.px(10)
            radius: Kiosk.px(12)
            color: "transparent"
            border.width: Math.max(1, Kiosk.px(2))
            border.color: Kiosk.accent
            visible: option.activeFocus && FocusModality.keyboard
        }
        Rectangle { width: parent.width; height: Kiosk.hair; color: Kiosk.line }
        MouseArea { id: optionMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: option.chosen() }
        KioskIcon {
            id: glyphIcon
            anchors.verticalCenter: parent.verticalCenter
            name: option.glyph
            designSize: 24
            color: radio.checked || optionMouse.containsMouse ? Kiosk.ink : Kiosk.fog
        }
        Column {
            id: texts
            anchors.left: glyphIcon.right
            anchors.leftMargin: Kiosk.px(16)
            anchors.right: radio.left
            anchors.rightMargin: Kiosk.px(12)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Kiosk.px(1)
            KioskText {
                width: parent.width
                text: option.title
                size: 20
                font.weight: Font.Medium
                elide: Text.ElideRight
            }
            Item {
                id: bodySlot
                width: parent.width
                height: childrenRect.height
            }
        }
        KioskRadio {
            id: radio
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            checked: root.source === option.value
        }
    }

    KioskIntro {
        title: I18n.tr("Make it feel like home.")
        lead: I18n.tr("Light or dark, your colours and comfortable text. Your desktop changes as you choose.")
    }

    Column {
        id: controls
        x: Kiosk.px(56)
        y: Kiosk.px(246)
        width: Kiosk.px(556)
        Row {
            spacing: Kiosk.px(56)
            bottomPadding: Kiosk.px(18)
            Repeater {
                model: [{value: "dark", label: I18n.tr("Dark")}, {value: "light", label: I18n.tr("Light")}]
                delegate: Item {
                    id: mode
                    required property var modelData
                    readonly property bool chosen: Settings.effectiveMode === modelData.value
                    implicitWidth: word.implicitWidth + Kiosk.px(14) + modeRadio.width
                    implicitHeight: Kiosk.px(58)
                    activeFocusOnTab: true
                    Accessible.role: Accessible.RadioButton
                    Accessible.name: modelData.label
                    Accessible.checkable: true
                    Accessible.checked: chosen
                    Accessible.onPressAction: Settings.set("themeMode", modelData.value)
                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            Settings.set("themeMode", mode.modelData.value);
                            event.accepted = true;
                        }
                    }
                    KioskFocusRing { visible: mode.activeFocus; gap: 8; baseRadius: Kiosk.px(6) }
                    KioskText {
                        id: word
                        x: -Kiosk.px(size * 0.05)
                        anchors.verticalCenter: parent.verticalCenter
                        text: mode.modelData.label
                        size: 62
                        font.weight: Font.Bold
                        font.letterSpacing: -Kiosk.px(size * 0.05)
                        color: mode.chosen ? Kiosk.ink : modeMouse.containsMouse ? Kiosk.unchosenHover : Kiosk.unchosen
                    }
                    KioskRadio {
                        id: modeRadio
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        checked: mode.chosen
                    }
                    MouseArea {
                        id: modeMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Settings.set("themeMode", mode.modelData.value)
                    }
                }
            }
        }
        Option {
            value: "wallpaper"
            glyph: "image"
            title: I18n.tr("From your wallpaper")
            onChosen: Settings.set("paletteMode", "wallpaper")
            WallpaperSwatches {
                visible: Settings.paletteMode === "wallpaper"
                size: 24
            }
            KioskText {
                visible: Settings.paletteMode !== "wallpaper"
                width: parent.width
                text: I18n.tr("Colours picked from the picture you chose")
                size: 16
                tone: "fog"
                elide: Text.ElideRight
            }
        }
        Option {
            value: "theme"
            glyph: "palette"
            title: I18n.tr("A Cybex OS theme")
            onChosen: Welcome.openSheet("theme")
            KioskText {
                width: parent.width
                text: root.source === "theme" ? Themes.current.label
                    : root.themeNames.length > 3 ? I18n.format("%1 and more", [root.themeNames.slice(0, 3).join(", ")])
                    : root.themeNames.join(", ")
                size: 16
                tone: "fog"
                elide: Text.ElideRight
            }
        }
        Option {
            value: "accent"
            glyph: "circle-dot"
            title: I18n.tr("One accent colour")
            onChosen: root.useAccent(Settings.accent)
            Row {
                spacing: Kiosk.px(12)
                topPadding: Kiosk.px(4)
                Repeater {
                    model: root.accents
                    delegate: Rectangle {
                        id: accent
                        required property string modelData
                        readonly property bool chosen: root.source === "accent" && Settings.accent === modelData
                        width: Kiosk.px(24)
                        height: width
                        radius: width / 2
                        color: SettingsHelpers.accentFor(modelData, Settings.effectiveMode)
                        border.width: chosen ? Kiosk.px(2) : Kiosk.hair
                        border.color: chosen ? Kiosk.bg : "#24ffffff"
                        activeFocusOnTab: true
                        Accessible.role: Accessible.RadioButton
                        Accessible.name: I18n.format("Use accent %1", [modelData === Settings.defaults.accent
                            ? I18n.tr("Black and white") : modelData])
                        Accessible.checkable: true
                        Accessible.checked: chosen
                        Accessible.onPressAction: accent.use()
                        function use() {
                            root.useAccent(accent.modelData);
                        }
                        Keys.onPressed: event => {
                            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                accent.use();
                                event.accepted = true;
                            }
                        }
                        Rectangle {
                            visible: accent.chosen
                            anchors.fill: parent
                            anchors.margins: -Kiosk.px(2)
                            radius: width / 2
                            color: "transparent"
                            border.width: Math.max(1, Kiosk.px(2))
                            border.color: Kiosk.ink
                        }
                        KioskFocusRing { visible: accent.activeFocus; gap: 6; baseRadius: accent.radius }
                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -Kiosk.px(3)
                            cursorShape: Qt.PointingHandCursor
                            onClicked: accent.use()
                        }
                    }
                }
            }
        }
        Rectangle { width: parent.width; height: Kiosk.hair; color: Kiosk.line }
        Row {
            topPadding: Kiosk.px(14)
            spacing: Kiosk.px(24)
            KioskText {
                anchors.verticalCenter: sizes.verticalCenter
                text: I18n.tr("Text size")
                size: 18
                tone: "fog"
            }
            KioskSegmented {
                id: sizes
                label: I18n.tr("Text size")
                model: [{value: "default", label: I18n.tr("Default")}, {value: "large", label: I18n.tr("Large")},
                    {value: "larger", label: I18n.tr("Larger")}]
                current: Settings.textScale
                onPicked: value => Settings.set("textScale", value)
            }
            Row {
                anchors.verticalCenter: sizes.verticalCenter
                leftPadding: Kiosk.px(14)
                spacing: Kiosk.px(14)
                KioskToggle {
                    large: true
                    label: I18n.tr("Glass effect")
                    checked: Settings.glassEnabled && !Settings.highContrast
                    enabled: !Settings.highContrast
                    onToggled: Settings.set("glassEnabled", !Settings.glassEnabled)
                }
                KioskText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: I18n.tr("Glass")
                    size: 19
                    Accessible.ignored: true
                }
            }
        }
    }

    Column {
        id: preview
        x: Kiosk.px(684)
        y: Kiosk.px(250)
        width: Kiosk.px(540)
        DesktopPreview {
            width: parent.width
            height: Math.round(width * 9.6 / 16)
            detailed: true
        }
        Row {
            topPadding: Kiosk.px(10)
            spacing: Kiosk.px(9)
            KioskKeycap { anchors.verticalCenter: hold.verticalCenter; small: true; text: I18n.tr("Spacebar") }
            KioskText { id: hold; text: I18n.tr("Hold to look at your desktop"); tone: "fog" }
        }
    }

    KioskFooter {
        onNext: Welcome.move(1)
        KioskText {
            readonly property string problem: Welcome.error || Themes.error
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            text: problem !== "" ? problem : Settings.highContrast ? I18n.tr("Glass is off while High contrast is on.")
                : I18n.tr("You will find all of this again in Settings, under Appearance.")
            size: 17
            tone: problem !== "" ? "amber" : "fog"
            wrapMode: Text.WordWrap
        }
    }
}
