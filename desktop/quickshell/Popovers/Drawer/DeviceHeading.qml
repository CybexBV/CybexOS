import QtQuick
import "../../Common"

Column {
    id: root
    required property string glyph
    required property string title
    required property string detail
    property color ink: Island.ink
    width: parent.width
    spacing: Theme.px(6)
    bottomPadding: Theme.px(12)

    Rectangle {
        width: Theme.px(62)
        height: width
        radius: width / 2
        color: Qt.alpha(root.ink, 0.13)
        Sym {
            anchors.centerIn: parent
            name: root.glyph
            size: Theme.type(32)
            color: root.ink
        }
    }
    Text {
        topPadding: Theme.px(6)
        width: parent.width
        text: root.title
        textFormat: Text.PlainText
        maximumLineCount: 2
        wrapMode: Text.Wrap
        elide: Text.ElideRight
        font.family: Theme.fontMenu
        font.pixelSize: Theme.type(24)
        font.weight: Theme.weightBold
        color: Theme.textHi
    }
    Text {
        visible: text !== ""
        width: parent.width
        text: root.detail
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.primary
        color: Theme.textMid
    }
}
