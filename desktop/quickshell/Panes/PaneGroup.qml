import QtQuick
import "../Common"

// Rows that belong together, on one tile (`PaneRow`, and what folds open
// under them). Hidden rows take no room.
Rectangle {
    id: root

    default property alias rows: column.data
    property alias spacing: column.spacing
    readonly property int inset: Theme.scaled(3)

    width: parent ? parent.width : implicitWidth
    implicitHeight: column.implicitHeight + inset * 2
    height: implicitHeight
    radius: Theme.controlTileRadius
    color: Theme.controlTile
    border.width: Theme.dark ? 0 : Theme.cardEdgeWidth
    border.color: Theme.cardEdge

    Column {
        id: column
        x: root.inset
        y: root.inset
        width: parent.width - root.inset * 2
    }
}
