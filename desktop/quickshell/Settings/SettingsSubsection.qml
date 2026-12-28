import QtQuick
import "../Common"

// Related content within a group. Leading space travels with the content
// through a Revealer, so a collapsed subsection leaves no empty spacer.
Item {
    id: root
    default property alias content: contentColumn.data
    property string title: ""
    // Rows already reserve the modified-state gutter; rich content opts in.
    property bool insetContent: false
    property int spacing: Theme.settingsRowSpacing
    implicitHeight: contentColumn.y + contentColumn.implicitHeight

    SectionHeader {
        id: heading
        // Its name stands where the rows' names do.
        x: Theme.settingsMarkInset - Theme.scaled(5)
        width: parent.width - x
        label: root.title
    }
    Column {
        id: contentColumn
        x: root.insetContent ? Theme.settingsMarkInset : 0
        y: heading.height
        width: Math.max(0, parent.width - x)
        spacing: root.spacing
    }
}
