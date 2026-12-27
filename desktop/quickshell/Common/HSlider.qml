pragma ComponentBehavior: Bound
import QtQuick
import "Format.js" as Format

// The one slider: 4px track, 10px knob. Continuous while `step` is 0 (the
// media seek bar), stepped otherwise (settings rows, all of which set one).
// `gradientTrack` renders the night-light warmth ramp, `hueTrack` the accent
// wheel, and `colorTrack` a caller-provided three-stop ramp; all omit the
// ordinary progress fill.
//
// Merged from the popover and settings copies for the same reason as
// Common/Toggle.qml: the popover one had no Accessible or Keys handling at
// all, inside a surface that does take keyboard focus.
Item {
    id: root

    property real value: 0
    property real min: 0
    property real max: 1
    property real step: 0
    property bool dimmed: false
    // Unified macOS Liquid Glass capsule track across Control Center,
    // popovers, and Settings.
    property bool pillStyle: true
    property bool gradientTrack: false
    property bool hueTrack: false
    property bool colorTrack: false
    property color trackStart: "#000000"
    property color trackMiddle: "#808080"
    property color trackEnd: "#ffffff"
    // Recommended values, drawn as ticks under the track. A pointer drag
    // that passes within a step of one settles on it, so a preset is easy
    // to land on without taking over the rest of the range.
    property var marks: []
    property string accessibleName: "Slider"
    signal moved(real value)

    readonly property real ratio: Format.clamp01((value - min) / (max - min))
    // Arrow keys and assistive increments move by `step`. A continuous slider
    // has no grain of its own, so it moves by a twentieth of its range —
    // without this a focusable seek bar would ignore the keyboard entirely.
    readonly property real nudge: step > 0 ? step : (max - min) / 20
    readonly property real pageNudge: step > 0 ? step * 10 : (max - min) / 5

    height: Theme.controlHeight
    activeFocusOnTab: !dimmed
    Accessible.role: Accessible.Slider
    Accessible.name: accessibleName
    Accessible.description: String(value)
    Accessible.onIncreaseAction: applyValue(value + nudge)
    Accessible.onDecreaseAction: applyValue(value - nudge)

    function quantize(v) {
        const stepped = root.step > 0 ? Math.round(v / root.step) * root.step : v;
        return Math.max(root.min, Math.min(root.max, stepped));
    }

    function snapToMark(v) {
        const reach = Math.max(root.step, (root.max - root.min) / 60);
        for (const mark of root.marks) {
            if (Math.abs(v - mark) <= reach)
                return mark;
        }
        return v;
    }

    function apply(x) {
        applyValue(snapToMark(root.min + (x / root.width) * (root.max - root.min)));
    }

    function applyValue(next) {
        const clamped = quantize(next);
        if (clamped !== root.value)
            moved(clamped);
    }

    Keys.onPressed: event => {
        if (event.modifiers & Qt.AltModifier)
            return; // Leave Alt+Left to the window's Back action.
        if (event.key === Qt.Key_Left || event.key === Qt.Key_Down)
            applyValue(value - nudge);
        else if (event.key === Qt.Key_Right || event.key === Qt.Key_Up)
            applyValue(value + nudge);
        else if (event.key === Qt.Key_PageDown)
            applyValue(value - pageNudge);
        else if (event.key === Qt.Key_PageUp)
            applyValue(value + pageNudge);
        else if (event.key === Qt.Key_Home)
            applyValue(min);
        else if (event.key === Qt.Key_End)
            applyValue(max);
        else
            return;
        event.accepted = true;
    }

    readonly property int trackHeight: pillStyle
        ? Math.min(Theme.scaled(22), Math.max(Theme.scaled(16), height - Theme.scaled(6))) : 6
    readonly property real trackRadius: trackHeight / 2

    // Subtle outer glow along the filled pill track when optical effects are active.
    Rectangle {
        visible: root.pillStyle && !root.dimmed && Theme.opticalEffects && root.ratio > 0.02
            && !root.gradientTrack && !root.hueTrack && !root.colorTrack
        anchors.verticalCenter: parent.verticalCenter
        x: -2
        width: Math.min(parent.width + 4, Math.max(root.trackHeight + 4, handle.x + handle.width + handle.inset + 4))
        height: root.trackHeight + 6
        radius: height / 2
        color: Theme.accentAlpha(Theme.dark ? 0.16 : 0.12)
    }

    Rectangle {
        id: track
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width
        height: root.trackHeight
        radius: root.trackRadius
        clip: root.pillStyle
        color: root.gradientTrack || root.hueTrack || root.colorTrack
            ? "transparent"
            : root.pillStyle
                ? (Theme.dark ? Qt.rgba(0.03, 0.05, 0.09, 0.42) : Qt.rgba(0.08, 0.11, 0.18, 0.09))
                : Theme.chipHover
        border.width: root.pillStyle ? 1 : (root.gradientTrack || root.hueTrack || root.colorTrack ? 0 : 1)
        border.color: root.pillStyle ? Theme.cardEdge : Theme.hairlineSoft
        opacity: root.dimmed ? 0.45 : 1
        gradient: root.hueTrack ? hueGradient
            : root.gradientTrack ? warmGradient
            : root.colorTrack ? colorGradient : null

        Gradient {
            id: warmGradient
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "#ff8c3c" }
            GradientStop { position: 1; color: Theme.hairline }
        }

        Gradient {
            id: hueGradient
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: "#df9f9f" }
            GradientStop { position: 0.167; color: "#dfdf9f" }
            GradientStop { position: 0.333; color: "#9fdf9f" }
            GradientStop { position: 0.5; color: "#9fdfdf" }
            GradientStop { position: 0.667; color: "#9f9fdf" }
            GradientStop { position: 0.833; color: "#df9fdf" }
            GradientStop { position: 1.0; color: "#df9f9f" }
        }

        Gradient {
            id: colorGradient
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: root.trackStart }
            GradientStop { position: 0.5; color: root.trackMiddle }
            GradientStop { position: 1; color: root.trackEnd }
        }

        Rectangle {
            visible: !root.gradientTrack && !root.hueTrack && !root.colorTrack
            width: root.pillStyle
                ? (root.ratio > 0 ? Math.min(parent.width, Math.max(height, handle.x + handle.width + handle.inset)) : 0)
                : Math.max(root.ratio > 0 ? height : 0, root.ratio * parent.width)
            height: parent.height
            radius: root.trackRadius
            color: root.dimmed ? Theme.textLow : Theme.accent

            Rectangle {
                visible: Theme.opticalEffects && !root.dimmed
                anchors.fill: parent
                radius: parent.radius
                gradient: Gradient {
                    GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, root.pillStyle ? 0.38 : 0.30) }
                    GradientStop { position: 0.48; color: Qt.rgba(1, 1, 1, root.pillStyle ? 0.08 : 0.0) }
                    GradientStop { position: 1.0; color: Qt.rgba(0, 0.08, 0.24, root.pillStyle ? 0.24 : 0.0) }
                }
            }

            // Crisp top specular catch inside the liquid-glass capsule fill.
            Rectangle {
                visible: root.pillStyle && Theme.opticalEffects && !root.dimmed && parent.width > parent.height
                x: parent.radius
                y: 1
                width: Math.max(0, parent.width - parent.radius * 2)
                height: 1
                color: Qt.rgba(1, 1, 1, 0.42)
            }
        }
        // Subtle glass dome sheen on gradient/hue/color pill tracks.
        Rectangle {
            visible: root.pillStyle && Theme.opticalEffects && !root.dimmed
                && (root.gradientTrack || root.hueTrack || root.colorTrack)
            anchors.fill: parent
            radius: parent.radius
            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0.24) }
                GradientStop { position: 0.5; color: "transparent" }
                GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.16) }
            }
        }
    }

    Repeater {
        model: root.marks

        delegate: Rectangle {
            id: tick
            required property real modelData
            x: Math.round(handle.inset + Format.clamp01((tick.modelData - root.min) / (root.max - root.min))
                * Math.max(0, root.width - handle.restSize - handle.inset * 2) + handle.restSize / 2 - width / 2)
            y: Math.round((root.height + root.trackHeight) / 2) + 2
            width: 2
            height: 4
            radius: 1
            color: tick.modelData === root.value ? Theme.accentText : Theme.textFaint
            opacity: root.dimmed ? 0.45 : 1
        }
    }

    Rectangle {
        id: handleGlow
        visible: !root.dimmed && Theme.opticalEffects && (sliderMouse.containsMouse || sliderMouse.pressed)
        x: handle.x - 4
        y: handle.y - 4
        width: handle.width + 8
        height: handle.height + 8
        radius: height / 2
        color: Theme.accentGlow
        opacity: sliderMouse.pressed ? 0.48 : 0.26

        Behavior on opacity {
            NumberAnimation { duration: Theme.chipFadeDuration }
        }
    }

    Rectangle {
        id: handle

        readonly property int restSize: root.pillStyle ? root.trackHeight - 4 : 14
        readonly property int pressW: root.pillStyle ? restSize + 4 : 8
        readonly property int pressH: root.pillStyle ? restSize - 2 : 18
        readonly property int inset: root.pillStyle ? 2 : 0

        visible: !root.dimmed
        x: Math.round(inset + root.ratio * Math.max(0, parent.width - width - inset * 2))
        anchors.verticalCenter: parent.verticalCenter
        width: sliderMouse.pressed ? pressW : restSize
        height: sliderMouse.pressed ? pressH : restSize
        radius: Math.min(width, height) / 2
        color: "#ffffff"
        border.width: root.activeFocus && Theme.focusVisible ? Theme.focusRingWidth : 1
        border.color: root.activeFocus && Theme.focusVisible ? Theme.focusRing
            : Qt.rgba(0, 0, 0, Theme.dark ? 0.28 : 0.16)

        // Subtle curved glass highlight on the white handle capsule.
        Rectangle {
            visible: Theme.opticalEffects
            anchors.fill: parent
            anchors.margins: 1
            radius: Math.max(0, parent.radius - 1)
            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0.95) }
                GradientStop { position: 1.0; color: Qt.rgba(0.86, 0.92, 0.98, 0.65) }
            }
        }

        Behavior on width {
            NumberAnimation {
                duration: Theme.pressDuration
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.springCurve
            }
        }

        Behavior on height {
            NumberAnimation {
                duration: Theme.pressDuration
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.springCurve
            }
        }
    }

    MouseArea {
        id: sliderMouse
        anchors.fill: parent
        enabled: !root.dimmed
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onPressed: mouse => {
            root.forceActiveFocus();
            root.apply(mouse.x);
        }
        onPositionChanged: mouse => {
            if (pressed)
                root.apply(mouse.x);
        }
    }
}
