import QtQuick
import "../Common"

// What was asked, in the person's own words: a bubble on the right with its
// corner towards them. The panel's width is its room.
Item {
    id: root

    property string words: ""
    // A long question keeps to a few lines; 0 shows all of it.
    property int most: 0

    visible: words !== ""
    height: visible ? bubble.height : 0

    Rectangle {
        id: bubble
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(2)
        width: text.width + Theme.scaled(24)
        height: text.height + Theme.scaled(15)
        radius: Theme.controlTileRadius
        bottomRightRadius: Theme.assistantPointRadius
        color: Theme.accentAlpha(Theme.dark ? 0.2 : 0.13)
        Accessible.role: Accessible.StaticText
        Accessible.name: root.words

        Text {
            id: text
            x: Theme.scaled(12)
            y: Theme.scaled(7)
            width: Math.min(implicitWidth, root.width * 0.82 - Theme.scaled(24))
            text: root.words
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            maximumLineCount: root.most > 0 ? root.most : 1000
            elide: Text.ElideRight
            color: Theme.textHi
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.control
        }
    }
}
