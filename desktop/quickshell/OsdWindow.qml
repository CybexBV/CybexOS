import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import "Common"
import "Common/Format.js" as Format

// The bar that answers the volume and brightness keys (owner's design,
// 2026-12-29): a mark, twenty square blocks and the number, on the overlay
// layer, above the dock where there is one. It never takes the focus. Muted,
// the blocks go quiet and the number says so. The scroll wheel over it sets
// the level.
PanelWindow {
    id: root

    // Stay mapped through the fade-out; unmap once the pill is gone.
    visible: Osd.active || pill.opacity > 0.001
    screen: Screens.focused
    // Placement follows Cybex OS Settings. The compositor keeps it clear of
    // the menubar and the dock where they reserve their room; a menubar that
    // doesn't is cleared here.
    readonly property bool atTop: Settings.osd === "top"
    readonly property int clearance: Theme.px(32)
    readonly property bool overBar: !Settings.exclusive && !Settings.autoHide && Screens.hasBar(root.screen)
    readonly property int barClearance: clearance + Theme.barTopMargin + Theme.barHeight
    anchors {
        top: atTop
        bottom: !atTop
    }
    // PanelWindow.margins is a Quickshell group qmllint cannot resolve.
    // qmllint disable unqualified
    margins {
        top: (atTop && Settings.position === "top" && overBar ? barClearance : clearance) - pad
        bottom: (!atTop && Settings.position === "bottom" && overBar ? barClearance : clearance) - pad
    }
    // qmllint enable unqualified
    // Breathing room around the pill for the drop shadow and exit slide.
    readonly property int pad: 48
    implicitWidth: pill.implicitWidth + pad * 2
    implicitHeight: pill.implicitHeight + pad * 2
    exclusionMode: ExclusionMode.Normal
    exclusiveZone: 0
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
        blur: Theme.px(16)
        spread: 0
        offset.y: Theme.px(4)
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
        implicitWidth: row.implicitWidth + Theme.px(20) + Theme.px(22)
        implicitHeight: Theme.px(56)
        radius: height / 2
        color: Theme.panelSurface
        border.width: Math.max(1, Theme.surfaceBorderWidth)
        border.color: Theme.surfaceBorderWidth > 0 ? Theme.surfaceBorderColor : Theme.popBorder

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

        Row {
            id: row
            x: Theme.px(20)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.px(16)

            Sym {
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.px(22)
                horizontalAlignment: Text.AlignHCenter
                name: root.playerKind ? (root.muted ? "volume_off" : "music_note")
                    : root.volumeKind
                    ? (root.muted || root.value === 0 ? "volume_off" : root.value < 0.5 ? "volume_down" : "volume_up")
                    : "light_mode"
                size: Theme.type(22)
                color: Theme.textHi
                // From the volume to the brightness is another display,
                // not a change of this one.
                blend: root.volumeKind || root.playerKind
            }

            // Whose volume this is: the output's is unnamed, a player's is not.
            Text {
                visible: root.playerKind
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, Theme.px(140))
                text: Media.player ? Media.player.identity : ""
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightMedium
                color: Theme.textMid
            }

            LevelBlocks {
                objectName: "osdBlocks"
                anchors.verticalCenter: parent.verticalCenter
                block: Theme.px(14)
                value: root.value
                dimmed: root.muted
            }

            Item {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(Theme.px(40), most.advanceWidth, muteLabel.implicitWidth)
                height: Math.max(number.implicitHeight, muteLabel.implicitHeight)

                // The widest number, so nothing moves on the way to it.
                TextMetrics {
                    id: most
                    font: number.font
                    text: "100"
                }

                RollingText {
                    id: number
                    visible: !root.muted
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.volumeKind || root.playerKind
                        ? String(Math.round(root.value * 100))
                        : (SysInfo.brightness >= 0 ? String(SysInfo.brightness) : "–")
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.type(20)
                    font.weight: Theme.weightBold
                    font.features: Theme.tabularNumberFeatures
                    color: Theme.textHi
                }

                Text {
                    id: muteLabel
                    visible: root.muted
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: I18n.tr("Muted")
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    font.weight: Theme.weightMedium
                    color: Theme.textMid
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
    }
}
