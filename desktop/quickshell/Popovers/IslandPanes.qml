import QtQuick
import "../Common"

// At compact widths keep both sets of controls in reading order.
Item {
    id: root
    property bool split: Island.active && width >= Theme.px(580)
    property real fraction: 0.39
    property real gap: Theme.px(40)
    property real spacing: Theme.px(12)
    readonly property alias firstColumn: left
    readonly property alias secondColumn: right
    property alias leading: left.data
    property alias trailing: right.data

    width: parent ? parent.width : 0
    implicitHeight: Math.max(left.height, right.y + right.height)
    Column {
        id: left
        width: root.split ? Math.round((root.width - root.gap) * root.fraction) : root.width
        spacing: root.spacing
    }
    Rectangle {
        visible: root.split
        x: left.width + Math.floor(root.gap / 2)
        width: 1
        height: parent.height
        color: Theme.stroke
    }
    Column {
        id: right
        x: root.split ? left.width + root.gap : 0
        y: root.split || !left.height || !height ? 0 : left.height + root.spacing
        width: parent.width - x
        spacing: root.spacing
    }
}
