import QtQuick
import QtQuick.Controls as Controls
import "../../Common"

// A 32px glyph button for the drawer's footers and inline actions. A glyph
// is not a label, so every call site names itself.
Rectangle {
    id: root

    property string glyph: ""
    // Legacy plugin API: outlines are used regardless of this value.
    property real fill: 0
    property real glyphSize: Theme.iconMedium
    property color tint: Theme.textMid
    property string accessibleName: ""
    signal clicked()
    // Focus shows the name only for keyboard modality: the latched drawer
    // keeps its last focus, and reopening it must not wake a stale tooltip.
    Controls.ToolTip.visible: mouse.containsMouse || (activeFocus && FocusModality.keyboard)
    Controls.ToolTip.text: accessibleName

    readonly property int ringWidth: Theme.focusWidth(activeFocus)

    width: Theme.inlineActionHeight
    height: Theme.inlineActionHeight
    radius: Theme.rowRadius
    color: "transparent"
    opacity: enabled ? 1 : 0.4
    scale: mouse.pressed && enabled && !Theme.reducedMotion ? 0.94 : 1.0
    activeFocusOnTab: enabled && visible
    border.width: ringWidth > 0 ? ringWidth : (color.a > 0 ? Theme.cardEdgeWidth : 0)
    border.color: ringWidth > 0 ? Theme.focusRing : Theme.cardEdge
    Accessible.role: Accessible.Button
    Accessible.name: accessibleName
    Accessible.onPressAction: if (root.enabled) root.clicked()

    Behavior on scale {
        NumberAnimation {
            duration: Theme.pressDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.springCurve
        }
    }

    Rectangle {
        visible: Theme.glassActive && root.color.a > 0
        anchors.fill: parent
        radius: parent.radius
        gradient: Gradient {
            GradientStop { position: 0.0; color: Theme.cardSheenTop }
            GradientStop { position: 0.55; color: "transparent" }
        }
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                || event.key === Qt.Key_Space) {
            root.clicked();
            event.accepted = true;
        }
    }

    StateLayer {
        anchors.fill: parent
        radius: parent.radius
        hovered: mouse.containsMouse
        pressed: mouse.pressed
        focused: root.activeFocus
        tint: Theme.textHi
        pressPoint: Qt.point(mouse.mouseX, mouse.mouseY)
    }

    Sym {
        anchors.centerIn: parent
        name: root.glyph
        size: root.glyphSize
        color: mouse.containsMouse ? Theme.textHi : root.tint
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            root.forceActiveFocus();
            root.clicked();
        }
    }
}
