import QtQuick
import "../Common"

// Group related controls on one surface. Headings and permission notices
// stay outside the surface, and row dividers align with the labels.
Item {
    id: root

    default property alias content: contentColumn.data
    property string title: ""
    property bool flat: false
    // "admin": changing a row asks for an administrator; "restart": it also
    // builds a system change that applies after a restart. Said on the
    // heading before anything is touched, not discovered after an edit.
    property string changeTag: ""
    property int rowSpacing: Theme.settingsRowSpacing

    property int inset: Theme.scaled(8)
    property int padY: Theme.scaled(6)
    property string detailId: ""
    readonly property real headingHeight: title === "" ? 0 : heading.height
    readonly property int headingGap: title === "" ? 0 : Theme.settingsContentSpacing

    // Positioner height excludes hidden rows; childrenRect keeps their stale bounds.
    implicitHeight: headingHeight + headingGap + contentColumn.implicitHeight + 2 * padY

    SectionHeader {
        id: heading
        visible: root.title !== ""
        width: parent.width
        label: root.title
        tag: root.changeTag
    }

    Rectangle {
        id: surface
        visible: !root.flat
        y: root.headingHeight + root.headingGap
        width: root.width
        height: contentColumn.implicitHeight + root.padY * 2
        radius: Theme.scaled(Island.styled ? 16 : 12)
        color: Island.styled ? Theme.cardFill : Theme.dark ? Theme.popBg : Theme.menuBg
        border.color: Settings.highContrast ? Theme.textMid : Theme.hairlineSoft
        border.width: Island.styled ? 0 : 1
    }

    Column {
        id: contentColumn
        x: root.inset
        y: surface.y + root.padY
        width: Math.max(0, root.width - 2 * root.inset)
        spacing: root.rowSpacing
    }
}
