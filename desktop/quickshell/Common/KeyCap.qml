import QtQuick

// A key as a small cap: a shortcut, or a hint for what a key does here.
Rectangle {
    property string label: ""
    property int textSize: Theme.typography.metadata
    property color ink: Theme.textMid
    readonly property real implicitLabel: caption.implicitWidth

    width: Math.max(height, caption.implicitWidth + Theme.scaled(11))
    height: Theme.scaled(17)
    radius: Theme.scaled(5)
    color: Theme.controlTileHover
    // By day it is white on white: an edge says where it is.
    border.width: Theme.dark ? 0 : Theme.cardEdgeWidth
    border.color: Theme.cardEdge

    Text {
        id: caption
        anchors.centerIn: parent
        text: parent.label
        textFormat: Text.PlainText
        font.family: Theme.fontMenu
        font.pixelSize: parent.textSize
        font.weight: Theme.weightSemibold
        color: parent.ink
    }
}
