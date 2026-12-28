import QtQuick
import "../../Common"

// The quiet slider inside a tray: one app's volume, the microphone, the
// warmth. A thin line and a knob, so the two faders above stay the loud ones.
Item {
    id: root

    property real value: 0
    property real step: 0.05
    property color fill: Theme.textMid
    // A level heard right now, drawn inside the filled part.
    property real peak: 0
    property string accessibleName: ""
    signal moved(real value)

    readonly property real level: Math.max(0, Math.min(1, value))
    readonly property real knob: Theme.scaled(14)

    implicitHeight: Theme.scaled(24)
    height: implicitHeight
    activeFocusOnTab: enabled
    opacity: enabled ? 1 : 0.5
    Accessible.role: Accessible.Slider
    Accessible.name: accessibleName
    Accessible.description: Math.round(level * 100) + "%"
    Accessible.onIncreaseAction: ask(value + step)
    Accessible.onDecreaseAction: ask(value - step)

    function ask(next) {
        const clamped = Math.max(0, Math.min(1, next));
        if (clamped !== root.value)
            root.moved(clamped);
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Right || event.key === Qt.Key_Up)
            root.ask(root.value + root.step);
        else if (event.key === Qt.Key_Left || event.key === Qt.Key_Down)
            root.ask(root.value - root.step);
        else if (event.key === Qt.Key_Home)
            root.ask(0);
        else if (event.key === Qt.Key_End)
            root.ask(1);
        else
            return;
        event.accepted = true;
    }

    Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width
        height: Theme.scaled(5)
        radius: height / 2
        color: Theme.chipHover

        Rectangle {
            width: handle.x + handle.width / 2
            height: parent.height
            radius: parent.radius
            color: root.fill

            Rectangle {
                width: Math.round(parent.width * Math.min(1, root.peak))
                height: parent.height
                radius: parent.radius
                color: Theme.ok
            }
        }
    }

    Rectangle {
        id: handle
        anchors.verticalCenter: parent.verticalCenter
        x: Math.round(root.level * (parent.width - width))
        width: root.knob
        height: root.knob
        radius: width / 2
        color: "#ffffff"
        border.width: root.activeFocus && Theme.focusVisible ? Theme.focusRingWidth : 1
        border.color: root.activeFocus && Theme.focusVisible ? Theme.focusRing : Qt.rgba(0, 0, 0, 0.2)
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        preventStealing: true

        function put(mouse) {
            root.ask((mouse.x - root.knob / 2) / Math.max(1, width - root.knob));
        }

        onPressed: mouse => {
            root.forceActiveFocus();
            put(mouse);
        }
        onPositionChanged: mouse => put(mouse)
        onWheel: wheel => root.ask(root.value + wheel.angleDelta.y / 120 * root.step)
    }
}
