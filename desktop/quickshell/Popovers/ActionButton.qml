import QtQuick
import "../Common"

// The small pill button the T3 pages use for every inline action — Expand,
// Approve, Snooze, Stop, and the rest.
//
// It existed three times, once per page, as near-identical `component Action:`
// declarations that had drifted apart: 18/16/14px of side padding, a default
// tint of textLow or textMid, 0.4 or 0.45 opacity when disabled, and three
// different guards on `activeFocusOnTab`. The differences that are design
// (padding, tint) are properties; the ones that were drift are settled here.
//
// Each page keeps a local `component Action: ActionButton { … }` carrying its
// own defaults, so none of the 21 call sites had to change.
//
// The popovers draw two button styles (docs/shell-states.md, "Popovers"):
// `primary` for the one action a panel exists for — solid accent, the
// accent's own ink, 14 px either side — and the quiet chip fill for the rest.
// A primary button sets neither `fill` nor `tint`.
Rectangle {
    id: root

    property string label: ""
    property bool primary: false
    // An optional glyph before the label, such as "add".
    property string glyph: ""
    property color tint: primary ? Theme.textOnAccent : Theme.textLow
    property color fill: primary ? Theme.accent : Theme.hoverFill
    // On the accent fill the ring is the accent's own ink: an accent-coloured
    // ring would vanish into a pale accent such as the Prompt theme's grey.
    property color focusColor: primary ? Theme.textOnAccent : Theme.accentText
    property string fontFamily: Theme.fontMenu
    property int buttonRadius: Theme.chipRadius
    // The side padding, both sides together.
    property real hPadding: primary ? 28 : 18
    // False while the row this sits in is collapsed: a hidden action must not
    // be reachable by Tab. Was the one real behavioural difference between the
    // three copies, and the strictest reading is the correct one.
    property bool revealed: true

    signal triggered()

    width: content.implicitWidth + hPadding
    height: Theme.inlineActionHeight
    radius: buttonRadius
    color: fill
    opacity: enabled ? 1 : 0.4
    activeFocusOnTab: enabled && visible && revealed
    Accessible.role: Accessible.Button
    Accessible.name: label
    Accessible.onPressAction: {
        if (root.enabled && root.revealed) {
            actionState.pulseCenter();
            root.triggered();
        }
    }
    border.width: Theme.focusWidth(activeFocus)
    border.color: focusColor

    Keys.onPressed: event => {
        if (!root.enabled)
            return;
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                || event.key === Qt.Key_Space) {
            actionState.pulseCenter();
            root.triggered();
            event.accepted = true;
        }
    }

    StateLayer {
        id: actionState
        anchors.fill: parent
        radius: parent.radius
        hovered: actionMouse.containsMouse && root.enabled
        pressed: actionMouse.pressed
        focused: root.activeFocus
        tint: root.tint
        pressPoint: Qt.point(actionMouse.mouseX, actionMouse.mouseY)
    }

    Row {
        id: content
        anchors.centerIn: parent
        // A glyph's ink sits inside its square slot; a step left keeps the
        // pair optically centred.
        anchors.horizontalCenterOffset: root.glyph !== "" ? -1 : 0
        spacing: Theme.iconTextSpacing

        Sym {
            visible: root.glyph !== ""
            anchors.verticalCenter: parent.verticalCenter
            name: root.glyph
            size: Theme.iconMedium
            color: root.tint
        }

        Text {
            id: labelText
            anchors.verticalCenter: parent.verticalCenter
            text: root.label
            font.family: root.fontFamily
            font.pixelSize: Theme.typography.control
            font.weight: Theme.weightSemibold
            color: root.tint
        }
    }

    MouseArea {
        id: actionMouse
        anchors.fill: parent
        enabled: root.enabled
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: { root.forceActiveFocus(); root.triggered(); }
    }
}
