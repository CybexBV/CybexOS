import QtQuick
import "../Common"

// A destination and its current value share one keyboard and pointer target.
Rectangle {
    id: link
    required property string label
    required property string glyph
    property string value: ""
    property string destination: ""
    property bool divider: y > 0
    signal activated()

    objectName: "appearanceLink-" + destination
    implicitHeight: Math.max(Theme.inlineActionHeight, Theme.panelRowHeight + Theme.scaled(10))
    radius: Theme.rowRadius
    color: mouse.pressed ? Theme.selectedFill : mouse.containsMouse ? Theme.hoverFill : "transparent"
    border.width: Theme.focusWidth(activeFocus)
    border.color: Theme.focusRing
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: value === "" ? label : I18n.format("%1, %2", [label, value])
    Accessible.onPressAction: activated()
    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            link.activated();
            event.accepted = true;
        }
    }

    Rectangle {
        visible: link.divider
        x: Theme.scaled(8)
        width: Math.max(0, link.width - x * 2)
        height: 1
        color: Theme.hairlineSoft
    }
    Sym {
        id: mark
        anchors.left: parent.left
        anchors.leftMargin: Theme.scaled(8)
        anchors.verticalCenter: parent.verticalCenter
        name: link.glyph
        size: Theme.iconMedium
        color: Theme.icon
    }
    Text {
        id: title
        anchors.left: mark.right
        anchors.leftMargin: Theme.controlSpacing
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(implicitWidth, Math.max(0, arrow.x - x - Theme.controlSpacing))
        text: link.label
        textFormat: Text.PlainText
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.control
        font.weight: Theme.weightMedium
        color: Theme.textHi
        elide: Text.ElideRight
    }
    Text {
        id: summary
        anchors.left: title.right
        anchors.leftMargin: Theme.controlSpacing
        anchors.right: arrow.left
        anchors.rightMargin: Theme.iconTextSpacing
        anchors.verticalCenter: parent.verticalCenter
        text: link.value
        textFormat: Text.PlainText
        horizontalAlignment: Text.AlignRight
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        color: Theme.textLow
        elide: Text.ElideRight
    }
    Sym {
        id: arrow
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(7)
        anchors.verticalCenter: parent.verticalCenter
        name: "chevron-right"
        size: Theme.iconSmall
        color: Theme.textFaint
    }
    MouseArea {
        id: mouse
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        hoverEnabled: true
        onClicked: {
            link.forceActiveFocus();
            link.activated();
        }
    }
    SettingsTooltip {
        visible: (title.truncated || summary.truncated) && (mouse.containsMouse || Theme.focusWidth(link.activeFocus) > 0)
        text: link.Accessible.name
    }
}
