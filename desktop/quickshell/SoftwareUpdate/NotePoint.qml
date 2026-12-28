import QtQuick
import "../Common"
import "../Popovers/Drawer"

// One thing Software Update has to say, on a tile of its own: its mark, what
// it is, and a line or two about it. What it can do about it (a `PaneButton`,
// its child) is at the end, or under the words where that is too narrow.
Rectangle {
    id: root

    property string glyph: ""
    property color tint: "#525c72"
    property string title: ""
    property string text: ""
    property color ink: Theme.textMid
    default property alias answer: end.data

    readonly property bool below: end.width > 0 && width - words.x - end.width - inset * 2 < Theme.scaled(190)
    readonly property real inset: Theme.scaled(10)
    readonly property real wordsHeight: Math.max(mark.height, words.implicitHeight)

    width: parent ? parent.width : implicitWidth
    implicitHeight: wordsHeight + inset * 2 + (below ? end.height + inset : 0)
    height: implicitHeight
    radius: Theme.controlTileRadius
    color: Theme.controlTile
    border.width: Theme.dark ? 0 : Theme.cardEdgeWidth
    border.color: Theme.cardEdge

    ControlMark {
        id: mark
        x: root.inset
        y: root.inset
        width: Theme.scaled(29)
        glyph: root.glyph
        tint: root.tint
        on: true
    }

    Column {
        id: words
        x: mark.x + mark.width + root.inset
        y: root.inset + Math.max(0, Math.round((mark.height - implicitHeight) / 2))
        width: Math.max(0, root.width - x - root.inset - (end.width > 0 && !root.below ? end.width + root.inset : 0))

        Text {
            width: parent.width
            visible: text !== ""
            text: root.title
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            lineHeight: 1.12
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightSemibold
            color: Theme.textHi
            Accessible.role: Accessible.StaticText
            Accessible.name: text
        }
        Text {
            width: parent.width
            visible: text !== ""
            text: root.text
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            lineHeight: 1.12
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            color: root.ink
            Accessible.role: Accessible.StaticText
            Accessible.name: text
        }
    }

    Row {
        id: end
        x: root.width - root.inset - width
        y: root.below ? root.inset * 2 + root.wordsHeight : Math.round((root.height - height) / 2)
        spacing: Theme.scaled(6)
    }
}
