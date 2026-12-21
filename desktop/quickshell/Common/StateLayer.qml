pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects

// Tactile Apple-style liquid-glass state overlay shared by shell controls.
// Visual only: the owning control keeps its MouseArea, focus semantics, and
// press scale while this component provides quiet glass luminance lifts, a
// whisper-thin specular hover rim, and a brief localized sheen on press (no
// expanding Material circle ripple).
Item {
    id: root

    property bool hovered: false
    property bool pressed: false
    property bool focused: false
    property color tint: Theme.textHi
    property real radius: 0
    property bool rippleEnabled: true
    property point pressPoint: Qt.point(width / 2, height / 2)
    readonly property Item rippleMaskItem: sheenMask

    function pulseAt(x, y) {
        if (!rippleEnabled || Theme.reducedMotion || width <= 0 || height <= 0)
            return;
        const px = Math.max(0, Math.min(width, x));
        const py = Math.max(0, Math.min(height, y));
        sheen.centerX = px;
        sheen.centerY = py;
        sheen.diameter = Math.max(width, height) * 1.15;
        sheenAnimation.restart();
    }

    function pulseCenter() {
        pulseAt(width / 2, height / 2);
    }

    onPressedChanged: {
        if (pressed)
            pulseAt(pressPoint.x, pressPoint.y);
    }

    // Soft glass luminance fill on hover / press / keyboard focus.
    Rectangle {
        anchors.fill: parent
        radius: root.radius
        color: root.tint
        opacity: root.pressed || (root.focused && FocusModality.keyboard) ? Theme.statePressedOpacity
            : root.hovered ? Theme.stateHoverOpacity : 0

        Behavior on opacity {
            NumberAnimation { duration: Theme.chipFadeDuration / 2; easing.type: Easing.OutCubic }
        }
    }

    // Whisper-thin specular rim catch when hovering under optical effects.
    Rectangle {
        anchors.fill: parent
        radius: root.radius
        color: "transparent"
        border.width: 1
        border.color: root.tint
        opacity: Theme.opticalEffects && (root.hovered || root.pressed) ? (root.pressed ? 0.22 : 0.12) : 0

        Behavior on opacity {
            NumberAnimation { duration: Theme.chipFadeDuration; easing.type: Easing.OutCubic }
        }
    }

    // Soft localized luminance bloom under the pointer on press, clipped to
    // the control's rounded corner without an expanding ring edge.
    Item {
        id: sheenLayer
        anchors.fill: parent
        visible: sheen.opacity > 0.001
        layer.enabled: visible
        layer.effect: MultiEffect {
            maskEnabled: true
            maskSource: root.rippleMaskItem
        }

        Rectangle {
            id: sheen

            property real centerX: root.width / 2
            property real centerY: root.height / 2
            property real diameter: Math.max(root.width, root.height)

            x: centerX - diameter / 2
            y: centerY - diameter / 2
            width: diameter
            height: diameter
            radius: diameter / 2
            opacity: 0
            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.rgba(root.tint.r, root.tint.g, root.tint.b, 0.22) }
                GradientStop { position: 1.0; color: Qt.rgba(root.tint.r, root.tint.g, root.tint.b, 0.0) }
            }
        }
    }

    Rectangle {
        id: sheenMask
        anchors.fill: parent
        radius: root.radius
        color: "white"
        visible: false
        layer.enabled: sheenLayer.visible
    }

    SequentialAnimation {
        id: sheenAnimation

        PropertyAction { target: sheen; property: "opacity"; value: 0.9 }
        NumberAnimation {
            target: sheen
            property: "opacity"
            to: 0
            duration: Theme.pressDuration + 40
            easing.type: Easing.OutCubic
        }
    }
}
