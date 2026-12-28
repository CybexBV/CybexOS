import QtQuick
import "../../Common"

// A field of the event form under its name.
Column {
    id: root

    property string label: ""
    default property alias content: holder.data

    spacing: Theme.scaled(3)

    Text {
        width: parent.width
        leftPadding: Theme.scaled(2)
        text: root.label
        elide: Text.ElideRight
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.metadata
        font.weight: Theme.weightMedium
        color: Theme.textMid
        Accessible.ignored: true
    }

    Item {
        id: holder
        width: parent.width
        height: childrenRect.height
    }
}
