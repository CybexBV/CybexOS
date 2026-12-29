import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import "Common"

// The bar that answers the volume and brightness keys (owner's design,
// 2026-12-29): a mark, twenty square blocks and the number, on the overlay
// layer, above the dock where there is one. It never takes the focus. Muted,
// the blocks go quiet and the number says so. The scroll wheel over it sets
// the level.
PanelWindow {
    id: root

    // Stay mapped through the fade-out; unmap once the pill is gone.
    visible: shown || pill.opacity > 0.001
    screen: Screens.focused
    // The clock's island shows it where that is in view.
    readonly property bool shown: Osd.active && !Island.showsLevels(Screens.focused ? Screens.focused.name : "")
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

    RectangularShadow {
        visible: !Theme.glassActive
        transform: Translate { x: level.give }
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
        transform: Translate { x: level.give }
        // Reduced motion keeps the pill where it rests, so a fade-out never
        // starts with a jump.
        y: root.pad + (root.shown || Theme.reducedMotion ? 0 : root.atTop ? -16 : 16)
        opacity: root.shown ? 1 : 0
        implicitWidth: level.implicitWidth + Theme.px(20) + Theme.px(22)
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
                duration: root.shown ? Theme.launcherFadeInDuration : Theme.popoutFadeOutDuration
                easing.type: Easing.OutCubic
            }
        }

        Behavior on y {
            NumberAnimation {
                duration: root.shown ? Theme.launcherOpenDuration : Theme.launcherCloseDuration
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.shown ? Theme.launcherEnterCurve : Theme.launcherExitCurve
            }
        }

        OsdLevel {
            id: level
            x: Theme.px(20)
            anchors.verticalCenter: parent.verticalCenter
        }

        MouseArea {
            anchors.fill: parent
            onWheel: wheel => level.turn(wheel.angleDelta.y / 120)
        }
    }
}
