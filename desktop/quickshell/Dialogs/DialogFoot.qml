import QtQuick
import "../Common"

// The last line of a dialog: how it stands, in words, and the buttons that
// answer it (`DialogButton`s, its children). The words go above the buttons,
// and the buttons above each other, where they do not fit side by side.
Item {
    id: root

    property string text: ""
    property color ink: Theme.textDim
    default property alias buttons: row.data

    // More room above it than between the tiles.
    property real lead: Theme.scaled(3)
    readonly property real across: {
        let total = 0;
        for (const button of row.visibleChildren)
            total += button.width + (total > 0 ? row.spacing : 0);
        return total;
    }
    readonly property real noteHeight: text === "" ? 0 : note.implicitHeight
    readonly property bool stacked: text !== "" && natural.advanceWidth > width - row.width - Theme.controlSpacing
        && width - row.width < Theme.scaled(150)

    width: parent ? parent.width : implicitWidth
    implicitHeight: lead + (stacked ? noteHeight + Theme.controlSpacing + row.height : Math.max(noteHeight, row.height))
    height: implicitHeight

    // How wide the words are on one line.
    TextMetrics {
        id: natural
        font: note.font
        text: root.text
    }

    Text {
        id: note
        objectName: "dialogNote"
        x: Theme.scaled(2)
        y: root.lead + (root.stacked ? 0 : Math.round((root.height - root.lead - root.noteHeight) / 2))
        width: Math.max(0, root.width - x - (root.stacked ? 0 : row.width + Theme.controlSpacing))
        visible: text !== ""
        text: root.text
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        color: root.ink
        Accessible.role: Accessible.StaticText
        Accessible.name: text
    }

    Grid {
        id: row
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        columns: root.across > root.width ? 1 : Math.max(1, visibleChildren.length)
        horizontalItemAlignment: Grid.AlignRight
        spacing: Theme.scaled(5)
    }
}
