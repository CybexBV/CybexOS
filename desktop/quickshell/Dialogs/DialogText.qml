import QtQuick
import "../Common"

// What a dialog has to say, on a tile of its own: plain words, and the
// technical reason under them, quieter.
Rectangle {
    id: root

    property string text: ""
    property string reason: ""
    property color ink: Theme.textHi
    default property alias more: column.data

    width: parent ? parent.width : implicitWidth
    implicitHeight: column.implicitHeight + Theme.scaled(22)
    height: implicitHeight
    radius: Theme.controlTileRadius
    color: Theme.controlTile

    Column {
        id: column
        x: Theme.scaled(13)
        y: Theme.scaled(11)
        width: parent.width - x * 2
        spacing: Theme.scaled(4)

        Text {
            width: parent.width
            text: root.text
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            lineHeight: 1.15
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            color: root.ink
            Accessible.role: Accessible.StaticText
            Accessible.name: text
        }
        Text {
            width: parent.width
            visible: text !== ""
            text: root.reason
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textDim
            Accessible.role: Accessible.StaticText
            Accessible.name: text
        }
    }
}
