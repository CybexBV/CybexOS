import QtQuick
import "../Common"

// What a thing to choose among a few pictures or words lies on, in a tile:
// cut into it, and raised with a ring in the accent once it is the chosen
// one. The keyboard's ring lies inside that one, so both show.
Rectangle {
    id: root

    property bool selected: false
    property bool hovered: false
    property bool ringed: false

    radius: Theme.controlRowRadius
    color: selected || hovered ? Theme.controlTileHover : Theme.controlWell

    Behavior on color {
        ColorAnimation { duration: Theme.chipFadeDuration }
    }

    // Over what it holds, so a picture never covers it.
    Rectangle {
        z: 1
        anchors.fill: parent
        radius: root.radius
        color: "transparent"
        border.width: root.selected ? Theme.selectedBorderWidth : Settings.highContrast ? 1 : 0
        border.color: root.selected ? Theme.selectedMark : Theme.textMid
    }
    Rectangle {
        z: 1
        readonly property int inset: root.selected ? Theme.selectedBorderWidth + 1 : 0
        anchors.fill: parent
        anchors.margins: inset
        radius: Theme.concentricRadius(root.radius, inset)
        color: "transparent"
        border.width: Theme.focusWidth(root.ringed)
        border.color: Theme.focusRing
    }
}
