import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import "Common"
import "Popovers"
import "Common/Format.js" as Format

// Volume / brightness OSD (design t3, shape 3a): a bottom-center pill —
// icon · blocked meter · mono % — on the overlay layer, no focus steal.
// The meter is the shared BlockMeter and fills block-by-block; mute goes
// red; the scroll wheel on the pill adjusts the value directly.
PanelWindow {
    id: root

    // Stay mapped through the fade-out; unmap once the pill is gone.
    visible: Osd.active || pill.opacity > 0.001
    screen: Screens.focused
    // Placement follows Cybex OS Settings; when pill and bar share an edge the
    // margin clears the bar zone instead of hugging the screen edge.
    readonly property bool atTop: Settings.osd === "top"
    readonly property int barClearance: Theme.barTopMargin + Theme.barHeight + 12
    readonly property bool sharesBarScreen: Screens.hasBar(root.screen)
    anchors {
        top: atTop
        bottom: !atTop
    }
    // PanelWindow.margins is a Quickshell group qmllint cannot resolve.
    // qmllint disable unqualified
    margins {
        top: atTop && Settings.position === "top" && sharesBarScreen ? barClearance : 12
        bottom: !atTop && Settings.position === "bottom" && sharesBarScreen ? barClearance : 12
    }
    // qmllint enable unqualified
    // Breathing room around the pill for the drop shadow and exit slide.
    readonly property int pad: 48
    implicitWidth: pill.implicitWidth + pad * 2
    implicitHeight: pill.implicitHeight + pad * 2
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "qs-osd"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    // Pointer input only over the pill; everything else falls through.
    mask: Region {
        item: pill
    }

    readonly property var audio: Osd.sink && Osd.sink.audio ? Osd.sink.audio : null
    readonly property bool volumeKind: Osd.kind === "volume"
    readonly property bool playerKind: Osd.kind === "player"
    readonly property bool muted: (volumeKind && audio !== null && audio.muted)
        || (playerKind && Media.muted)
    readonly property real value: volumeKind
        ? (audio ? audio.volume : 0)
        : playerKind ? Media.volume
        : Math.max(0, SysInfo.brightness) / 100

    // Smooth the level, then snap the meter to whole blocks below so the
    // fill advances block-by-block rather than sliding.
    property real shown: value

    // The level has to keep up with a held key.
    Behavior on shown {
        NumberAnimation {
            duration: Theme.reducedMotion ? 0 : Theme.brief
            easing.type: Easing.OutCubic
        }
    }

    // At the end of the volume range the pill gives 3 px in the direction
    // pushed and settles, once per key press.
    property real give: 0

    SequentialAnimation {
        id: limitNudge
        property int direction: 1

        NumberAnimation { target: root; property: "give"; to: 3 * limitNudge.direction; duration: Theme.steady / 3; easing.type: Easing.OutCubic }
        NumberAnimation { target: root; property: "give"; to: -limitNudge.direction; duration: Theme.steady / 3; easing.type: Easing.InOutSine }
        NumberAnimation { target: root; property: "give"; to: 0; duration: Theme.steady / 3; easing.type: Easing.OutSine }
    }

    Connections {
        target: Osd

        function onAtLimit(direction) {
            if (Theme.reducedMotion || limitNudge.running)
                return;
            limitNudge.direction = direction;
            limitNudge.start();
        }
    }

    RectangularShadow {
        visible: !Theme.glassActive
        transform: Translate { x: root.give }
        x: pill.x
        y: pill.y
        width: pill.width
        height: pill.height
        radius: pill.radius
        opacity: pill.opacity
        blur: Theme.scaled(16)
        spread: 0
        offset.y: Theme.scaled(4)
        color: Theme.shadowColor
    }

    Rectangle {
        id: pill

        x: root.pad
        // A transform, so the input region stays where it is.
        transform: Translate { x: root.give }
        // Reduced motion keeps the pill where it rests, so a fade-out never
        // starts with a jump.
        y: root.pad + (Osd.active || Theme.reducedMotion ? 0 : root.atTop ? -16 : 16)
        opacity: Osd.active ? 1 : 0
        implicitWidth: row.implicitWidth + Theme.scaled(10) + Theme.panelPadding
        implicitHeight: Math.max(Theme.controlHeight, row.implicitHeight + Theme.scaled(18))
        radius: height / 2
        color: Theme.panelSurface
        border.width: Math.max(1, Theme.surfaceBorderWidth)
        border.color: root.muted ? Theme.redBorder
            : Theme.surfaceBorderWidth > 0 ? Theme.surfaceBorderColor : Theme.popBorder

        // The OSD answers a key press, so it keeps the launcher's brisk
        // timing rather than a panel's (2026-11-24 review): a quick fade
        // and a short decelerating slide from the edge it sits against, with
        // no overshoot to wait for.
        Behavior on opacity {
            NumberAnimation {
                duration: Osd.active ? Theme.launcherFadeInDuration : Theme.popoutFadeOutDuration
                easing.type: Easing.OutCubic
            }
        }

        Behavior on y {
            NumberAnimation {
                duration: Osd.active ? Theme.launcherOpenDuration : Theme.launcherCloseDuration
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Osd.active ? Theme.launcherEnterCurve : Theme.launcherExitCurve
            }
        }

        // Delicate top glass skylight catch inside the floating OSD capsule.
        Rectangle {
            visible: Theme.glassActive
            anchors.fill: parent
            radius: parent.radius
            gradient: Gradient {
                GradientStop { position: 0.0; color: Theme.cardSheenTop }
                GradientStop { position: 0.55; color: "transparent" }
            }
        }

        Row {
            id: row
            x: Theme.scaled(10)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.scaled(10)

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.scaled(30)
                height: Theme.scaled(30)
                radius: width / 2
                color: root.muted ? Theme.redBgSoft
                    : Theme.accentAlpha(Theme.dark ? 0.16 : 0.12)
                border.width: Theme.glassActive ? 1 : 0
                border.color: root.muted ? Theme.redBorder
                    : Theme.accentAlpha(Theme.dark ? 0.34 : 0.24)

                Sym {
                    anchors.centerIn: parent
                    width: Theme.iconMedium
                    horizontalAlignment: Text.AlignHCenter
                    name: root.playerKind ? (root.muted ? "volume_off" : "music_note")
                        : root.volumeKind
                        ? (root.muted || root.value === 0 ? "volume_off" : root.value < 0.5 ? "volume_down" : "volume_up")
                        : "light_mode"
                    size: Theme.iconMedium
                    color: root.muted ? Theme.redText : Theme.accentText
                    // From the volume to the brightness is another display,
                    // not a change of this one.
                    blend: root.volumeKind || root.playerKind
                }
            }

            // Whose volume this is: the output's is unnamed, a player's is not.
            Text {
                visible: root.playerKind
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, Theme.scaled(140))
                text: Media.player ? Media.player.identity : ""
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightSemibold
                color: Theme.textMid
            }

            BlockMeter {
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.scaled(180)
                height: Theme.scaled(16)
                pillMode: true
                backlit: Theme.opticalEffects && !root.muted
                fillColor: root.muted ? Qt.rgba(232 / 255, 131 / 255, 122 / 255, 0.45) : Theme.accent
                value: root.shown
            }

            Item {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(Theme.scaled(48), pct.implicitWidth + unit.implicitWidth, muteLabel.implicitWidth)
                height: Math.max(pct.implicitHeight, muteLabel.implicitHeight)

                RollingText {
                    id: pct
                    visible: !root.muted
                    anchors.right: unit.left
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.volumeKind || root.playerKind
                        ? String(Math.round(root.value * 100))
                        : (SysInfo.brightness >= 0 ? String(SysInfo.brightness) : "--")
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.typography.osd
                    font.weight: Theme.weightSemibold
                    color: Theme.textHi
                }

                Text {
                    id: unit
                    visible: !root.muted
                    anchors.right: parent.right
                    anchors.baseline: pct.baseline
                    text: "%"
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.typography.osd
                    color: Theme.textLow
                }

                Text {
                    id: muteLabel
                    visible: root.muted
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: I18n.tr("MUTE")
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.typography.osd
                    font.weight: Theme.weightSemibold
                    color: Theme.redText
                }
            }
        }

        MouseArea {
            anchors.fill: parent
            onWheel: wheel => {
                const steps = wheel.angleDelta.y / 120;
                if (root.playerKind) {
                    Media.stepVolume(steps * 0.05);
                    Osd.showPlayer();
                } else if (root.volumeKind) {
                    Osd.pushVolume(steps > 0 ? 1 : -1);
                    if (root.audio)
                        root.audio.volume = Format.clamp01(root.audio.volume + steps * 0.05);
                } else if (SysInfo.brightness < 0) {
                    // Nothing has read the display yet (brightness is -1
                    // until something asks), and a step from there would
                    // land near zero. Ask now; the next notch acts on it.
                    SysInfo.refreshBrightness();
                    Osd.show("brightness");
                } else {
                    SysInfo.setBrightness(SysInfo.brightness + steps * 5);
                    Osd.show("brightness");
                }
            }
        }
        OpticalRim {
            anchors.fill: parent
            z: 50
            radius: pill.radius
            trackPointer: false
            rimStrength: 0.9
        }
    }
}
