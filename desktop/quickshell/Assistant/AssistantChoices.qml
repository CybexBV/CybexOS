import QtQuick
import "../Common"

// The buttons at the foot of a card, on the right with the main one last,
// and a quiet word about them on the left. Where they do not fit beside each
// other (long words, a narrow screen) they go under each other and the word
// goes.
Item {
    id: root

    default property alias buttons: row.data
    property string note: ""
    // What the buttons ask for beside each other: a Flow only knows how wide
    // it was laid out.
    readonly property real natural: {
        let total = 0;
        for (let i = 0; i < row.children.length; i++) {
            const child = row.children[i];
            if (child.visible && child.width > 0)
                total += child.width + (total > 0 ? row.spacing : 0);
        }
        return total;
    }

    width: parent ? parent.width : 0
    height: row.height

    Text {
        anchors.left: parent.left
        anchors.right: row.left
        anchors.rightMargin: Theme.scaled(8)
        anchors.verticalCenter: parent.verticalCenter
        visible: root.note !== "" && root.width - root.natural > Theme.scaled(110)
        text: root.note
        textFormat: Text.PlainText
        wrapMode: Text.WordWrap
        maximumLineCount: 2
        elide: Text.ElideRight
        color: Theme.textDim
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
    }

    Flow {
        id: row
        anchors.right: parent.right
        width: Math.min(root.natural + 1, root.width)
        spacing: Theme.scaled(6)
        layoutDirection: Qt.RightToLeft
    }
}
