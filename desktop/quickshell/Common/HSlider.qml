pragma ComponentBehavior: Bound
import QtQuick
import "Format.js" as Format
import "SettingsHelpers.js" as SettingsHelpers

// The one slider in a window: a level cut into the tile it is on, filled up to
// where it stands, with the number in it (`readout`): the on-screen
// indicators' fader, thin (Indicators/IndicatorFader.qml). Continuous while
// `step` is 0, stepped otherwise (settings rows, all of which set one).
// `gradientTrack` renders the night-light warmth ramp, `hueTrack` the accent
// wheel, and `colorTrack` a caller-provided three-stop ramp; those have a mark
// where they stand instead of a fill.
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
    property color fill: Theme.accent
    // What it says at its end; a ramp has no room for it.
    property string readout: ""
    readonly property int trackHeight: Math.min(Theme.scaled(26), height)
    readonly property int trackRadius: Theme.concentricRadius(Theme.controlRowRadius, 2)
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

    readonly property bool ramp: gradientTrack || hueTrack || colorTrack
    readonly property color face: dimmed ? Theme.chipHover : Settings.highContrast ? Theme.textHi : fill
    readonly property color inkOnFace: dimmed ? Theme.textMid : Settings.highContrast ? Theme.background
        : Qt.colorEqual(fill, Theme.accent) ? Theme.textOnAccent
        : SettingsHelpers.foregroundFor(fill.toString()) === "#ffffff" ? "#ffffff" : "#10151f"

    // The number, in the ink that reads on what is behind it: it is there
    // twice, on the empty part and on the filled one.
    component Reading: Text {
        x: root.width - width - Theme.scaled(10)
        height: root.trackHeight
        verticalAlignment: Text.AlignVCenter
        visible: text !== ""
        text: root.readout
        textFormat: Text.PlainText
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        font.weight: Theme.weightSemibold
        font.features: Theme.tabularNumberFeatures
        Accessible.ignored: true
    }

    Rectangle {
        id: track
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width
        height: root.trackHeight
        radius: root.trackRadius
        color: root.ramp ? "transparent" : Theme.controlWell
        opacity: root.dimmed ? 0.45 : 1
        gradient: root.hueTrack ? hueGradient
            : root.gradientTrack ? warmGradient
            : root.colorTrack ? colorGradient : null

        Gradient {
            id: warmGradient
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "#ff8c3c" }
            GradientStop { position: 1; color: Theme.dark ? "#dfe7f5" : "#ffffff" }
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

        Reading {
            visible: !root.ramp && root.readout !== ""
            color: Theme.textMid
        }

        // The fill is the track's own shape, seen up to the value.
        Item {
            visible: !root.ramp
            width: Math.round(root.ratio * parent.width)
            height: parent.height
            clip: true

            Rectangle {
                width: root.width
                height: parent.height
                radius: root.trackRadius
                gradient: Gradient {
                    GradientStop { position: 0; color: root.dimmed ? root.face : Qt.tint(root.face, Qt.rgba(1, 1, 1, 0.1)) }
                    GradientStop { position: 1; color: root.face }
                }
            }

            Reading {
                color: root.inkOnFace
            }
        }
    }

    // On a ramp nothing is filled: a mark says where it stands.
    Rectangle {
        visible: root.ramp && !root.dimmed
        x: Math.round(root.ratio * (parent.width - width))
        anchors.verticalCenter: parent.verticalCenter
        width: Theme.scaled(6)
        height: root.trackHeight + Theme.scaled(4)
        radius: width / 2
        color: "#ffffff"
        border.width: 1
        border.color: Qt.rgba(0, 0, 0, 0.45)
    }

    Repeater {
        model: root.marks

        delegate: Rectangle {
            id: tick
            required property real modelData
            x: Math.round(Format.clamp01((tick.modelData - root.min) / (root.max - root.min)) * (root.width - width))
            y: Math.round((root.height + root.trackHeight) / 2) + 2
            width: 2
            height: 4
            radius: 1
            color: tick.modelData === root.value ? Theme.accentText : Theme.textFaint
            opacity: root.dimmed ? 0.45 : 1
        }
    }

    // One pixel clear of the track, so it is seen on the fill's colour too.
    Rectangle {
        anchors.centerIn: track
        width: track.width + (Theme.focusRingWidth + 1) * 2
        height: track.height + (Theme.focusRingWidth + 1) * 2
        radius: root.trackRadius + Theme.focusRingWidth + 1
        color: "transparent"
        visible: border.width > 0
        border.width: Theme.focusWidth(root.activeFocus)
        border.color: Theme.focusRing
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
