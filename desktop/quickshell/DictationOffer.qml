pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import "Common"
import "Common/PageColours.js" as PageColours
import "Common/SettingsHelpers.js" as SettingsHelpers
import "Popovers"

// After the first dictation that typed words (docs/dictation.md): offer the
// speech model that suits the languages (Parakeet for 25 European ones,
// Whisper turbo for the rest) and ask about a second language. It appears where the
// volume OSD sits, once the words are typed, and takes the keyboard only
// when clicked, so the window you dictated into keeps its focus. Settings →
// Assistant → Dictation holds the same choices afterwards.
PanelWindow {
    id: root

    readonly property bool shown: Dictation.offerShown
    visible: shown || card.opacity > 0.001
    screen: Screens.focused
    readonly property bool atTop: Settings.osd === "top"
    readonly property int barClearance: Theme.barTopMargin + Theme.barHeight + 12
    readonly property bool sharesBarScreen: Screens.hasBar(root.screen)
    // Clear of the welcome guide's resume pill, which sits at the bottom
    // while the guide is set aside (WelcomeWindow.qml).
    readonly property int welcomeClearance: !atTop && Welcome.open && Welcome.aside ? Theme.scaled(56) : 0
    anchors {
        top: atTop
        bottom: !atTop
    }
    // qmllint disable unqualified
    margins {
        top: atTop && Settings.position === "top" && sharesBarScreen ? barClearance : 12
        bottom: (!atTop && Settings.position === "bottom" && sharesBarScreen ? barClearance : 12) + welcomeClearance
    }
    // qmllint enable unqualified
    readonly property int pad: 48
    implicitWidth: card.width + pad * 2
    implicitHeight: card.height + pad * 2
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "qs-dictation-offer"
    WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    // Where it rests, not where it is on its way in.
    mask: Region {
        x: root.pad
        y: root.pad
        width: card.width
        height: card.height
    }

    readonly property string primary: Settings.modOpts.indicators.dictationPrimaryLanguage
    readonly property string secondary: Settings.modOpts.indicators.dictationSecondaryLanguage
    readonly property bool downloading: Dictation.download === "running"
    readonly property bool failed: Dictation.download === "failed"
    readonly property bool ready: Dictation.recommendedInstalled
    readonly property string sizeText: Math.round(Dictation.recommendedSize / 1048576) + " MB"

    // No second language, the system's own language when it is another one,
    // then a few common ones; every other language is in Settings.
    readonly property var languageChoices: {
        const system = String(Quickshell.env("LANG") || "").slice(0, 2);
        const codes = [];
        for (const code of [system, "nl", "de", "fr", "es"]) {
            if (code !== root.primary && codes.indexOf(code) === -1
                    && SettingsHelpers.DICTATION_LANGUAGES.indexOf(code) !== -1)
                codes.push(code);
        }
        if (root.secondary !== "off" && root.secondary !== root.primary
                && codes.indexOf(root.secondary) === -1)
            codes.unshift(root.secondary);
        return [{value: "off", label: I18n.tr("No")}].concat(codes.slice(0, 4).map(
            code => ({value: code, label: I18n.localeName(code)})));
    }

    // Closes itself a moment after the model is ready.
    Timer {
        id: readyClose
        interval: 2500
        onTriggered: Dictation.dismissOffer()
    }

    Connections {
        target: Dictation

        function onRecommendedInstalledChanged() {
            if (Dictation.recommendedInstalled && root.shown)
                readyClose.restart();
        }
    }

    RectangularShadow {
        visible: !Theme.glassActive
        x: card.x
        y: card.y
        width: card.width
        height: card.height
        radius: card.radius
        opacity: card.opacity
        blur: Theme.scaled(16)
        spread: 0
        offset.y: Theme.scaled(4)
        color: Theme.shadowColor
    }

    Rectangle {
        id: card

        x: root.pad
        // No travel under reduced motion: the fade-out must not start with a jump.
        y: root.pad + (root.shown || Theme.reducedMotion ? 0 : root.atTop ? -16 : 16)
        opacity: root.shown ? 1 : 0
        width: Math.min(Theme.scaled(435), (root.screen ? root.screen.width : 1280) - 64)
        height: column.implicitHeight + Theme.scaled(22)
        radius: Theme.controlPanelRadius
        color: Theme.panelSurface
        border.width: Math.max(1, Theme.surfaceBorderWidth)
        border.color: Theme.surfaceBorderWidth > 0 ? Theme.surfaceBorderColor : Theme.popBorder
        Accessible.role: Accessible.Dialog
        Accessible.name: I18n.tr("Make dictation more accurate")

        Behavior on opacity {
            NumberAnimation { duration: Theme.panelFadeDuration; easing.type: Easing.OutCubic }
        }
        Behavior on y {
            NumberAnimation {
                duration: Theme.panelMotionDuration
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.springCurve
            }
        }

        Keys.onEscapePressed: Dictation.dismissOffer()

        Column {
            id: column
            x: Theme.scaled(11)
            y: Theme.scaled(11)
            width: card.width - Theme.scaled(22)
            spacing: Theme.scaled(9)

            PanelHead {
                glyph: "mic"
                tint: PageColours.of("assistant")
                title: root.ready ? I18n.tr("The new speech model is ready")
                    : I18n.tr("Make dictation more accurate")
                detail: root.ready ? I18n.tr("Your next dictation uses it.")
                    : I18n.format("%1 download", [root.sizeText])
                // A download goes on without it.
                onClosed: Dictation.dismissOffer()
            }

            Text {
                visible: !root.ready
                x: Theme.scaled(5.4)
                width: parent.width - x * 2
                wrapMode: Text.Wrap
                text: Dictation.recommendedModel === "parakeet"
                    ? I18n.tr("Dictation uses the small speech model built into Cybex OS. A larger one recognises names, technical words and your languages much better, and is fast even without a graphics card. It runs on this computer: no recording leaves it.")
                    : I18n.tr("Dictation uses the small speech model built into Cybex OS. A larger one recognises names, technical words and other languages much better. It runs on this computer: no recording leaves it.")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                color: Theme.textMid
            }

            // ---- a second language
            Rectangle {
                visible: !root.ready
                width: parent.width
                height: language.implicitHeight + Theme.scaled(20)
                radius: Theme.controlTileRadius
                color: Theme.controlTile
                border.width: Settings.highContrast ? 1 : Theme.cardEdgeWidth
                border.color: Settings.highContrast ? Theme.stroke : Theme.cardEdge

                Column {
                    id: language
                    x: Theme.scaled(11)
                    y: Theme.scaled(10)
                    width: parent.width - x * 2
                    spacing: Theme.scaled(8)

                    Text {
                        width: parent.width
                        wrapMode: Text.Wrap
                        text: I18n.tr("Do you also dictate in another language?")
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.primary
                        font.weight: Theme.weightSemibold
                        color: Theme.textHi
                    }

                    SegmentedChoice {
                        accessibleName: I18n.tr("Second language")
                        segmentName: "offer-language-"
                        model: root.languageChoices
                        current: root.secondary
                        onChosen: code => Dictation.setSecondaryLanguage(code)
                    }

                    Text {
                        visible: root.secondary !== "off"
                        width: parent.width
                        wrapMode: Text.Wrap
                        text: I18n.tr("Dictation recognises which of your two languages you speak.")
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        color: Theme.textDim
                    }
                }
            }

            // ---- the download
            ProgressLine {
                visible: root.downloading
                x: Theme.scaled(5.4)
                width: parent.width - x * 2
                value: Dictation.downloadProgress / 100
                accessibleName: I18n.tr("Download progress")
            }

            Item {
                width: parent.width
                height: Math.max(Theme.scaled(27), going.implicitHeight)

                Rectangle {
                    id: mark
                    visible: root.failed
                    x: Theme.scaled(5.4)
                    anchors.verticalCenter: parent.verticalCenter
                    width: visible ? Theme.scaled(7) : 0
                    height: width
                    radius: width / 2
                    color: Theme.redText
                }

                Text {
                    id: going
                    anchors.left: mark.right
                    anchors.leftMargin: root.failed ? Theme.scaled(7) : 0
                    anchors.right: choices.left
                    anchors.rightMargin: Theme.controlGap
                    anchors.verticalCenter: parent.verticalCenter
                    wrapMode: Text.Wrap
                    text: root.downloading ? I18n.format("Downloading the speech model… %1%", [Dictation.downloadProgress])
                        : !root.failed ? ""
                        : Dictation.downloadError === "space" ? I18n.tr("There is not enough free disk space for the speech model.")
                        : Dictation.downloadError === "checksum" ? I18n.tr("The downloaded model did not match. Nothing was installed.")
                        : I18n.tr("The download did not finish. Check your connection and try again.")
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    font.features: Theme.tabularNumberFeatures
                    color: root.failed ? Theme.textHi : Theme.textMid
                    Accessible.role: root.failed ? Accessible.AlertMessage : Accessible.StaticText
                    Accessible.name: text
                }

                Row {
                    id: choices
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Theme.scaled(5)

                    PanelButton {
                        objectName: "offerLater"
                        visible: !root.ready
                        height: Theme.scaled(27)
                        quiet: !root.downloading
                        label: root.downloading ? I18n.tr("Cancel download") : I18n.tr("Not now")
                        onTriggered: {
                            if (root.downloading)
                                Dictation.cancelDownload();
                            else
                                Dictation.dismissOffer();
                        }
                    }

                    PanelButton {
                        objectName: "offerGo"
                        visible: !root.downloading
                        height: Theme.scaled(27)
                        primary: true
                        label: root.ready ? I18n.tr("Done")
                            : root.failed ? I18n.tr("Try again")
                            : I18n.tr("Download")
                        onTriggered: {
                            if (root.ready)
                                Dictation.dismissOffer();
                            else
                                Dictation.downloadRecommended();
                        }
                    }
                }
            }
        }

        OpticalRim {
            anchors.fill: parent
            z: 50
            radius: card.radius
        }
    }

    // Pointer vs keyboard modality for focus rings (Common/FocusModality).
    FocusModalityObserver {}
}
