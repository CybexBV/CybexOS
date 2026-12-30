import QtQuick
import "../Common"

// An earlier update in the history, which opens its build log.
Rectangle {
    id: root
    required property string title
    required property string detail
    signal triggered()
    implicitHeight: Theme.scaled(68)
    color: mouse.containsMouse ? Theme.hoverFill : "transparent"
    radius: Theme.chipRadius + 3
    activeFocusOnTab: true
    border.width: Theme.focusWidth(activeFocus)
    border.color: Theme.focusRing
    Accessible.role: Accessible.Button
    Accessible.name: title
    Accessible.description: detail
    Accessible.onPressAction: triggered()
    Keys.onReturnPressed: triggered()
    Keys.onSpacePressed: triggered()

    Rectangle {
        id: art
        x: Theme.scaled(18)
        anchors.verticalCenter: parent.verticalCenter
        width: Theme.scaled(36)
        height: width
        color: Island.styled ? "transparent" : Theme.chip
        radius: Theme.chipRadius
        Sym {
            anchors.centerIn: parent
            name: "stack-2"
            size: Theme.iconLarge
            color: Island.styled ? Island.appInk : Theme.textHi
        }
    }
    Column {
        anchors.left: art.right
        anchors.leftMargin: Theme.scaled(14)
        anchors.right: arrow.left
        anchors.rightMargin: Theme.scaled(6)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.scaled(2)
        Text {
            width: parent.width
            text: root.title
            color: Theme.textHi
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightBold
            textFormat: Text.PlainText
            elide: Text.ElideRight
        }
        Text {
            width: parent.width
            text: root.detail
            visible: text !== ""
            color: Theme.textDim
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            textFormat: Text.PlainText
            elide: Text.ElideRight
        }
    }
    Sym {
        id: arrow
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(16)
        anchors.verticalCenter: parent.verticalCenter
        name: "chevron-right"
        size: Theme.iconMedium
        color: Theme.textDim
    }
    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.triggered()
    }
}
