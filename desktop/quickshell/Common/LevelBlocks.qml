pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "LevelBlocks.js" as Blocks

// The blocked bar (owner's design, 2026-12-29, docs/shell-states.md): how loud
// the sound and how bright the screen is, and nothing else. Twenty exact
// squares with sharp corners, one for every press of the keys, in the shell's
// own ink: no accent, no red. Muted, the lit ones go quiet.
//
// A square is a whole number of the screen's own pixels, and so is the space
// between two, so at 125 or 150 % every one of them is the same size with a
// clean edge.
Item {
    id: root

    property real value: 0 // 0..1
    property int block: Theme.px(12)
    property int gap: Theme.px(3)
    property bool dimmed: false
    property bool interactive: false
    // The least a drag or a key leaves: a screen never goes black.
    property real least: 0
    property real step: 0.05
    property color ink: Theme.textHi
    property color rest: Theme.textFaint
    property color track: Theme.hairline
    property string accessibleName: I18n.tr("Level")
    signal moved(real value)

    readonly property var window: root.QsWindow.window
    readonly property real ratio: window && window.devicePixelRatio > 0 ? window.devicePixelRatio : 1
    readonly property real side: Blocks.pixels(block, ratio)
    readonly property real space: Blocks.pixels(gap, ratio)
    readonly property int lit: Blocks.lit(value)
    // The squares follow the level one after the other.
    property real reach: lit

    Behavior on reach {
        enabled: root.visible && !Theme.reducedMotion
        NumberAnimation { duration: Theme.brief; easing.type: Easing.OutCubic }
    }

    implicitWidth: Blocks.COUNT * side + (Blocks.COUNT - 1) * space
    implicitHeight: side
    width: implicitWidth
    height: implicitHeight

    activeFocusOnTab: interactive
    Accessible.ignored: !interactive
    Accessible.role: Accessible.Slider
    Accessible.name: accessibleName
    Accessible.description: I18n.format("%1 percent", [Math.round(Math.max(0, Math.min(1, value)) * 100)])
    Accessible.onIncreaseAction: root.ask(root.value + root.step)
    Accessible.onDecreaseAction: root.ask(root.value - root.step)

    function ask(next) {
        const wanted = Blocks.held(next, root.least);
        if (wanted !== root.value)
            root.moved(wanted);
    }

    Keys.onPressed: event => {
        if (!root.interactive || event.modifiers & Qt.AltModifier)
            return;
        if (event.key === Qt.Key_Right || event.key === Qt.Key_Up)
            root.ask(Blocks.stepped(root.value, root.step));
        else if (event.key === Qt.Key_Left || event.key === Qt.Key_Down)
            root.ask(Blocks.stepped(root.value, -root.step));
        else if (event.key === Qt.Key_PageUp)
            root.ask(Blocks.stepped(root.value, root.step * 5));
        else if (event.key === Qt.Key_PageDown)
            root.ask(Blocks.stepped(root.value, -root.step * 5));
        else if (event.key === Qt.Key_Home)
            root.ask(0);
        else if (event.key === Qt.Key_End)
            root.ask(1);
        else
            return;
        event.accepted = true;
    }

    Repeater {
        model: Blocks.COUNT

        delegate: Rectangle {
            id: square
            required property int index
            objectName: "levelBlock"
            readonly property bool on: index < Math.round(root.reach)
            x: index * (root.side + root.space)
            width: root.side
            height: root.side
            radius: 0
            antialiasing: false
            color: !on ? root.track : root.dimmed ? root.rest : root.ink

            Behavior on color {
                ColorAnimation { duration: Theme.chipFadeDuration }
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        anchors.margins: -Theme.px(6)
        color: "transparent"
        border.width: Theme.focusWidth(root.activeFocus)
        border.color: Theme.focusRing
    }

    MouseArea {
        anchors.fill: parent
        anchors.topMargin: -Theme.px(12)
        anchors.bottomMargin: -Theme.px(12)
        enabled: root.interactive
        visible: root.interactive
        preventStealing: true
        cursorShape: Qt.PointingHandCursor
        onPressed: mouse => {
            root.forceActiveFocus();
            root.ask(mouse.x / root.width);
        }
        onPositionChanged: mouse => {
            if (pressed)
                root.ask(mouse.x / root.width);
        }
        onWheel: wheel => {
            if (wheel.angleDelta.y !== 0)
                root.ask(Blocks.stepped(root.value, wheel.angleDelta.y > 0 ? root.step : -root.step));
        }
    }
}
