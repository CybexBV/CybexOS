import QtQuick
import "../../Common"

// A row under the stage: a mark, a name and a quiet line under it. What it
// offers at its end are its children. The gap above it is its own, as the
// tray's below it is.
Item {
    id: root

    property string title: ""
    property string detail: ""
    // What a press does, for who can't see the row.
    property string accessibleName: title
    property string accessibleDetail: detail
    property real markSize: Theme.scaled(18)
    property alias mark: markSlot.data
    default property alias end: endSlot.data
    readonly property bool hovered: mouse.containsMouse
    signal pressed()

    width: parent ? parent.width : 0
    height: tile.y + tile.height
    implicitHeight: height
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: accessibleName
    Accessible.description: accessibleDetail
    Accessible.onPressAction: root.pressed()

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            root.pressed();
            event.accepted = true;
        }
    }

    Rectangle {
        id: tile
        y: Theme.controlGap
        width: parent.width
        height: Math.max(Theme.scaled(45), labels.implicitHeight + Theme.scaled(11))
        radius: Theme.controlTileRadius
        color: root.hovered ? Theme.controlTileHover : Theme.controlTile
        border.width: root.activeFocus && Theme.focusVisible ? Theme.focusRingWidth : Theme.cardEdgeWidth
        border.color: root.activeFocus && Theme.focusVisible ? Theme.focusRing : Theme.cardEdge

        Behavior on color {
            ColorAnimation { duration: Theme.chipFadeDuration }
        }

        MouseArea {
            id: mouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                root.forceActiveFocus();
                root.pressed();
            }
        }

        Item {
            id: markSlot
            x: Theme.scaled(11)
            anchors.verticalCenter: parent.verticalCenter
            width: root.markSize
            height: root.markSize
        }

        Column {
            id: labels
            anchors.left: markSlot.right
            anchors.leftMargin: Theme.scaled(10)
            anchors.right: endSlot.left
            anchors.rightMargin: Theme.controlSpacing
            anchors.verticalCenter: parent.verticalCenter

            Text {
                width: parent.width
                text: root.title
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightSemibold
                color: Theme.textHi
                Accessible.ignored: true
            }

            Text {
                width: parent.width
                text: root.detail
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textMid
                Accessible.ignored: true
            }
        }

        Item {
            id: endSlot
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(11)
            anchors.verticalCenter: parent.verticalCenter
            width: childrenRect.width
            height: childrenRect.height
        }
    }
}
