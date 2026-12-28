import QtQuick
import "../Common"

// A tile on the panel: what an answer changed, a question's card, the
// conversations of a day. Its content is a column inside it.
Rectangle {
    id: root

    default property alias content: column.data
    property alias spacing: column.spacing
    property real inset: Theme.scaled(12)
    property real topInset: inset

    width: parent ? parent.width : 0
    implicitHeight: column.implicitHeight + topInset * 2
    height: implicitHeight
    radius: Theme.controlTileRadius
    color: Theme.controlTile
    border.width: Theme.cardEdgeWidth
    border.color: Theme.cardEdge

    Column {
        id: column
        x: root.inset
        y: root.topInset
        width: root.width - root.inset * 2
    }
}
