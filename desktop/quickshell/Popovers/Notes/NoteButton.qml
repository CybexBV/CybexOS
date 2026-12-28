import QtQuick
import "../../Common"

// The panel's small buttons, without the lighting of ActionButton: `primary`
// for the one thing to do, a tile for the rest.
Rectangle {
    id: root

    property string label: ""
    property bool primary: false
    signal triggered()

    width: name.implicitWidth + Theme.scaled(20)
    height: Theme.scaled(26)
    radius: Theme.concentricRadius(Theme.controlRowRadius, Theme.scaled(2))
    color: primary ? Theme.accent : mouse.containsMouse ? Theme.controlTileHover : Theme.controlTile
    opacity: enabled ? 1 : 0.45
    scale: mouse.pressed && enabled && !Theme.reducedMotion ? 0.96 : 1
    activeFocusOnTab: enabled && visible
    border.width: Theme.focusWidth(activeFocus)
    border.color: primary ? Theme.textOnAccent : Theme.focusRing
    Accessible.role: Accessible.Button
    Accessible.name: label
    Accessible.onPressAction: if (root.enabled) root.triggered()

    Behavior on color {
        ColorAnimation { duration: Theme.chipFadeDuration }
    }
    Behavior on scale {
        NumberAnimation { duration: Theme.pressDuration; easing.type: Easing.OutCubic }
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            root.triggered();
            event.accepted = true;
        }
    }

    Rectangle {
        anchors.fill: parent
        visible: root.primary && mouse.containsMouse
        radius: parent.radius
        color: Qt.rgba(1, 1, 1, 0.14)
    }

    Text {
        id: name
        anchors.centerIn: parent
        text: root.label
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        font.weight: Theme.weightSemibold
        color: root.primary ? Theme.textOnAccent : Theme.textHi
        Accessible.ignored: true
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.triggered()
    }
}
