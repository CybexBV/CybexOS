import QtQuick
import "../Common"

// How far something is: a line cut into the tile it is on.
Rectangle {
    id: root

    // From 0 to 1.
    property real value: 0
    property color fill: Theme.accent
    property string accessibleName: ""

    implicitWidth: Theme.scaled(180)
    implicitHeight: Theme.scaled(7)
    height: implicitHeight
    radius: height / 2
    color: Theme.controlWell
    Accessible.role: Accessible.ProgressBar
    Accessible.name: accessibleName
    Accessible.description: Math.round(Math.max(0, Math.min(1, value)) * 100) + "%"

    Rectangle {
        visible: root.value > 0
        width: Math.max(height, Math.round(parent.width * Math.max(0, Math.min(1, root.value))))
        height: parent.height
        radius: parent.radius
        color: root.fill

        Behavior on width {
            NumberAnimation { duration: Theme.chipFadeDuration; easing.type: Easing.OutCubic }
        }
    }
}
