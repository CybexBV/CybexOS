pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import Quickshell.Wayland
import Quickshell.Widgets
import "../Common"

// The picture of a window, cut to round corners: in the window switcher, the
// overview and the dock's menu. Its app's icon stands there until the picture
// arrives, and for a minimized window, which has none.
//
// Hyprland is asked for a picture only while there is a `toplevel`; `live`
// keeps it up to date, otherwise it stays as it was.
Item {
    id: root

    // Hyprland's window (HyprlandToplevel), or null.
    property var toplevel: null
    property bool live: false
    // Covers all of the item and loses what doesn't fit, from its top on,
    // rather than taking on the item's shape.
    property bool fills: false
    property real radius: 0
    property color ground: Theme.controlTile
    property string icon: ""
    property real iconSize: Theme.scaled(36)
    // How much larger than laid out it is drawn right now.
    property real zoom: 1
    readonly property bool hasContent: view.hasContent

    Item {
        id: face

        anchors.fill: parent
        // The software renderer has no effects: its pictures stay square.
        layer.enabled: GraphicsInfo.api !== GraphicsInfo.Software && width >= 1 && height >= 1
        layer.smooth: true
        layer.mipmap: true
        // A window is many times larger than most of its pictures. One step
        // in between keeps its lines from breaking up, and is drawn only when
        // the window itself changes.
        readonly property real pixels: Screen.devicePixelRatio
        readonly property real shrink: view.hasContent ? view.sourceSize.width / Math.max(1, view.width * pixels) : 1
        readonly property real detail: root.zoom > 1 ? root.zoom : shrink > 6 && !root.live ? 4 : shrink > 2 ? 2 : 1
        layer.textureSize: Qt.size(Math.ceil(width * pixels * detail), Math.ceil(height * pixels * detail))
        layer.effect: RoundedCut { radius: root.radius }

        Rectangle {
            anchors.fill: parent
            color: root.ground
            radius: face.layer.enabled ? 0 : root.radius
        }

        IconImage {
            anchors.centerIn: parent
            visible: !view.hasContent && root.icon !== ""
            implicitSize: Math.min(root.iconSize, root.width * 0.6, root.height * 0.6)
            source: root.icon
            asynchronous: true
        }

        Item {
            anchors.fill: parent
            clip: root.fills && !face.layer.enabled

            ScreencopyView {
                id: view

                readonly property real sourceAspect: hasContent && sourceSize.height > 0
                    ? sourceSize.width / sourceSize.height : face.width / Math.max(1, face.height)

                x: (face.width - width) / 2
                width: root.fills ? Math.max(face.width, face.height * sourceAspect) : face.width
                height: root.fills ? width / sourceAspect : face.height
                captureSource: root.toplevel ? root.toplevel.wayland : null
                live: root.live
                paintCursor: false
            }
        }
    }
}
