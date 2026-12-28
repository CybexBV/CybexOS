import QtQuick
import QtQuick.Effects
import "../Common"

// What floats over a page of Software: the bar with what you added, a message
// with Undo, a job's picker. It is solid: nothing blurs a page inside its own
// window, and its words would mix with the ones under it. Nothing around it is
// dimmed.
Rectangle {
    id: root

    radius: Theme.controlCardRadius
    color: Theme.menuBg
    border.width: 1
    border.color: Theme.dark ? Theme.stroke : Theme.cardEdge

    RectangularShadow {
        anchors.fill: parent
        z: -1
        radius: root.radius
        blur: Theme.scaled(26)
        offset.y: Theme.scaled(8)
        color: Theme.shadowColor
    }

    // A press on it stays on it.
    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
    }
}
