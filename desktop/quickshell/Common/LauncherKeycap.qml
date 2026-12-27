import QtQuick

// A key as a small cap: a row's shortcut, the footer's hints, the menu.
Rectangle {
    property string label: ""

    width: Math.max(height, caption.implicitWidth + Theme.scaled(10))
    height: Theme.scaled(18)
    radius: Theme.scaled(5)
    color: Theme.chip
    border.width: 1
    border.color: Theme.cardEdge

    Text {
        id: caption
        anchors.centerIn: parent
        text: parent.label
        textFormat: Text.PlainText
        font.family: Theme.fontNumeric
        font.pixelSize: Theme.typography.metadata
        font.weight: Theme.weightMedium
        color: Theme.textMid
    }
}
