import QtQuick
import "Common"

// What is in a window that drips out of the clock's island (AppWindow.fromIsland,
// Common/IslandDrop.qml). While it falls the window is cut off to what the shape
// has room for, on a ground of its own: glass needs a blur behind it, which
// comes back only once the window is in its place. The window itself takes `ink`
// for its colour, and an alpha channel (surfaceFormat.opaque: false): it is seen
// through meanwhile.
Item {
    id: sheet

    required property AppWindow host
    // The window's own colour.
    required property color surface
    readonly property color ink: ground.visible ? "transparent" : surface
    default property alias contents: inside.data

    readonly property bool dropping: host.dropping
    readonly property rect cut: IslandDrop.cut
    x: dropping ? cut.x : 0
    y: dropping ? cut.y : 0
    width: dropping ? cut.width : host.width
    height: dropping ? cut.height : host.height
    clip: dropping

    Connections {
        target: sheet.Window.window
        enabled: sheet.dropping

        function onAfterAnimating() { IslandDrop.painting(); }
        function onFrameSwapped() { IslandDrop.painted(); }
    }

    Rectangle {
        id: ground
        property real solid: sheet.dropping ? 1 : 0
        anchors.fill: parent
        visible: sheet.dropping || solid > 0
        color: Qt.tint(sheet.surface, Qt.alpha(Theme.background, solid))
        Behavior on solid {
            enabled: Theme.glassActive && !Theme.reducedMotion
            // Quick to go, for the shape closes over it in no time.
            NumberAnimation { duration: sheet.dropping ? Theme.quick : Theme.calm; easing.type: Easing.OutCubic }
        }
    }

    Item {
        id: inside
        x: -sheet.x
        y: -sheet.y
        width: sheet.host.width
        height: sheet.host.height
    }
}
