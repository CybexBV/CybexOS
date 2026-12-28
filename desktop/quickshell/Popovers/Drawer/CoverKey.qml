import QtQuick
import "../../Common"

// A player's key on its cover: white on the picture, and the main one, play,
// the other way round. One that stays pressed takes `tint` while it is.
Rectangle {
    id: root

    property string glyph: ""
    property real glyphSize: Theme.scaled(17, Theme.typeScale)
    property string label: ""
    property string detail: ""
    property bool main: false
    property bool toggle: false
    property bool on: false
    property color tint: "#ffffff"
    readonly property color ink: main ? "#22143a" : on ? tint : "#ffffff"
    signal pressed()

    width: main ? Theme.scaled(34) : Theme.scaled(31)
    height: Theme.scaled(34)
    radius: main ? width / 2 : Theme.controlRowRadius
    color: main ? "#ffffff" : mouse.containsMouse ? Qt.rgba(1, 1, 1, 0.16) : "transparent"
    opacity: enabled ? 1 : 0.4
    scale: mouse.pressed && !Theme.reducedMotion ? 0.94 : 1
    activeFocusOnTab: enabled
    border.width: Theme.focusWidth(activeFocus)
    border.color: main ? ink : "#ffffff"
    Accessible.role: toggle ? Accessible.CheckBox : Accessible.Button
    Accessible.name: label
    Accessible.description: detail
    Accessible.checked: toggle && on
    Accessible.onPressAction: root.pressed()
    Accessible.onToggleAction: root.pressed()

    Behavior on scale {
        NumberAnimation { duration: Theme.pressDuration; easing.type: Easing.OutCubic }
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            root.pressed();
            event.accepted = true;
        }
    }

    Sym {
        anchors.centerIn: parent
        name: root.glyph
        blend: root.main || root.toggle
        size: root.glyphSize
        color: root.ink
    }

    // Where colours may not be told apart, on is more than a colour.
    Rectangle {
        visible: root.on && Settings.highContrast
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.scaled(3)
        width: Theme.scaled(4)
        height: width
        radius: width / 2
        color: root.ink
    }

    ControlTip {
        text: root.label
        wanted: mouse.containsMouse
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
}
