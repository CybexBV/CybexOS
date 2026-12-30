pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Software" as SoftwareUi

// A disclosure on the reviewed update. Only this compact preview is built
// until the full list of versions is requested.
Rectangle {
    id: root
    required property string title
    required property string detail
    property var apps: []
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

    Row {
        id: art
        x: Theme.scaled(18)
        anchors.verticalCenter: parent.verticalCenter
        spacing: -Theme.scaled(9)
        Repeater {
            model: root.apps.slice(0, 3)
            delegate: SoftwareUi.AppIcon {
                required property var modelData
                objectName: "softwareUpdateRow"
                app: modelData.app || Software.appsByAttribute[modelData.name || ""] || null
                icon: (modelData.icon || "").replace(/^file:\/\//, "")
                name: modelData.title || modelData.name || ""
                size: Theme.scaled(33)
            }
        }
        Rectangle {
            visible: !root.apps.length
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
