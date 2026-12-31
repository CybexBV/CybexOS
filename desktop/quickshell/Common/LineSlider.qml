import QtQuick

// The quiet slider: a thin line and a round knob that stands clear of it. One
// app's volume, the microphone, how warm the light is. The two levels the keys
// set have the blocked bar instead (LevelBlocks).
Item {
    id: root

    property real value: 0 // 0..1
    property real step: 0.05
    property color ink: Theme.textHi
    // A level heard right now, drawn along the lit part.
    property real peak: 0
    // A media player can paint a waveform in the same space as the line.
    property bool drawFill: true
    readonly property real fillWidth: Math.max(0, handle.x - clear)
    property string accessibleName: ""
    signal moved(real value)

    readonly property real level: Math.max(0, Math.min(1, value))
    readonly property real knob: Theme.px(16)
    readonly property real clear: Theme.px(4)

    implicitHeight: Theme.px(24)
    height: implicitHeight
    activeFocusOnTab: enabled
    Accessible.role: Accessible.Slider
    Accessible.name: accessibleName
    Accessible.description: I18n.format("%1 percent", [Math.round(level * 100)])
    Accessible.onIncreaseAction: ask(value + step)
    Accessible.onDecreaseAction: ask(value - step)

    function ask(next) {
        const clamped = Math.max(0, Math.min(1, next));
        if (clamped !== root.value)
            root.moved(clamped);
    }

    Keys.onPressed: event => {
        if (event.modifiers & Qt.AltModifier)
            return;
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
        visible: root.drawFill
        width: root.fillWidth
        height: Theme.px(3)
        radius: height / 2
        color: root.enabled ? root.ink : Theme.textDisabled

        Rectangle {
            visible: width > 0
            width: Math.round(parent.width * Math.min(1, root.peak))
            height: parent.height
            radius: parent.radius
            color: Theme.ok
        }
    }

    Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        anchors.right: parent.right
        width: Math.max(0, parent.width - handle.x - handle.width - root.clear)
        height: Theme.px(3)
        radius: height / 2
        color: Theme.hairline
    }

    Rectangle {
        id: handle
        anchors.verticalCenter: parent.verticalCenter
        x: Math.round(root.level * (parent.width - width))
        width: root.knob
        height: root.knob
        radius: width / 2
        color: root.enabled ? root.ink : Theme.textDisabled

        Rectangle {
            anchors.fill: parent
            anchors.margins: -(Theme.focusRingWidth + 1)
            radius: width / 2
            color: "transparent"
            border.width: Theme.focusWidth(root.activeFocus)
            border.color: Theme.focusRing
        }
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
        onWheel: wheel => root.ask(root.value + (wheel.angleDelta.y > 0 ? root.step : -root.step))
    }
}
