import QtQuick
import "../Common"

// Settings that belong together, on one tile. The heading and what a change
// asks for (an administrator, a restart) stay outside it.
Item {
    id: root

    default property alias content: contentColumn.data
    property string title: ""
    // "admin": changing a row asks for an administrator; "restart": it also
    // builds a system change that applies after a restart. Said on the
    // heading before anything is touched, not discovered after an edit.
    property string changeTag: ""
    property int rowSpacing: 0

    property int inset: Theme.scaled(3)
    property int padY: Theme.scaled(3)
    property string detailId: ""
    readonly property real headingHeight: title === "" ? 0 : heading.height

    // Positioner height excludes hidden rows; childrenRect keeps their stale bounds.
    implicitHeight: headingHeight + contentColumn.implicitHeight + 2 * padY

    SectionHeader {
        id: heading
        visible: root.title !== ""
        width: parent.width
        label: root.title
        tag: root.changeTag
    }

    Rectangle {
        id: surface
        y: root.headingHeight
        width: root.width
        height: contentColumn.implicitHeight + root.padY * 2
        radius: Theme.controlTileRadius
        color: Theme.controlTile
        border.color: Settings.highContrast ? Theme.textMid : Theme.cardEdge
        border.width: Settings.highContrast ? 1 : Theme.dark ? 0 : Theme.cardEdgeWidth
    }

    Column {
        id: contentColumn
        x: root.inset
        y: surface.y + root.padY
        width: Math.max(0, root.width - 2 * root.inset)
        spacing: root.rowSpacing
    }
}
