import QtQuick
import "../Common"
import "../Popovers/Drawer"

// One thing worth telling on a tile of its own: a mark, what it is, what it
// means, and what to do about it.
Rectangle {
    id: root

    property string glyph: "info-circle"
    property color tint: "#525c72"
    property string title: ""
    property string text: ""
    property string action: ""
    property bool actionPrimary: false
    property bool busy: false
    property string actionName: "softwareNoticeAction"
    property string actionSpoken: action
    signal triggered()

    width: parent ? parent.width : implicitWidth
    // With large text the button goes under the words.
    readonly property bool tight: button.visible && width - button.width - mark.width < Theme.scaled(230)
    implicitHeight: Math.max(mark.height, copy.implicitHeight, button.visible && !tight ? button.height : 0)
        + (tight ? Theme.controlSpacing + button.height : 0) + Theme.scaled(19)
    height: implicitHeight
    radius: Theme.controlTileRadius
    color: Theme.controlTile
    border.width: Theme.dark ? 0 : Theme.cardEdgeWidth
    border.color: Theme.cardEdge

    ControlMark {
        id: mark
        x: Theme.scaled(10)
        anchors.verticalCenter: copy.verticalCenter
        width: Theme.scaled(29)
        glyph: root.glyph
        glyphSize: Theme.scaled(16, Theme.typeScale)
        tint: root.tint
        on: true
    }
    Column {
        id: copy
        anchors.left: mark.right
        anchors.leftMargin: Theme.scaled(10)
        anchors.right: button.visible && !root.tight ? button.left : parent.right
        anchors.rightMargin: Theme.scaled(11)
        y: root.tight ? Theme.scaled(9.5) : (root.height - implicitHeight) / 2
        spacing: Theme.scaled(1)
        Text {
            objectName: "softwareNoticeTitle"
            width: parent.width
            visible: text !== ""
            text: root.title
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightSemibold
            color: Theme.textHi
            Accessible.role: Accessible.Heading
            Accessible.name: text
        }
        Text {
            width: parent.width
            visible: text !== ""
            text: root.text
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            color: Theme.textMid
        }
    }
    SoftwareButton {
        id: button
        objectName: root.actionName
        visible: root.action !== ""
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(10)
        y: root.tight ? root.height - height - Theme.scaled(10) : (root.height - height) / 2
        big: true
        busy: root.busy
        enabled: !root.busy
        leads: root.actionPrimary
        text: root.action
        accessibleName: root.actionSpoken
        onTriggered: root.triggered()
    }
}
