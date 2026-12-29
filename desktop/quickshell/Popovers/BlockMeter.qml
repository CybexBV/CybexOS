pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import "../Common"
import "../Common/Format.js" as Format

// Shared "blocked" meter (Lumen language): a strip of fixed-width blocks
// with the filled fraction overlaid in color. One component for every
// level in the shell — usage windows, volume/brightness, CPU/RAM/temp.
Item {
    id: root

    property real value: 0 // 0..1
    property color fillColor: Theme.accent
    property color trackColor: Theme.hairline
    property int blockWidth: 4
    property int gap: 2
    property bool interactive: false
    property bool dimmed: false
    property bool backlit: false
    // Smooth Liquid Glass pill bar mode (used by the floating volume/brightness
    // OSD so it visually matches the unified pill sliders).
    property bool pillMode: false
    property real step: 0.05
    property string accessibleName: I18n.tr("Level")
    signal moved(real value)

    implicitHeight: 10
    activeFocusOnTab: root.interactive && !root.dimmed && root.visible
    Accessible.ignored: !root.interactive
    Accessible.role: Accessible.Slider
    Accessible.name: root.accessibleName
    Accessible.description: I18n.format("%1 percent", [Math.round(Format.clamp01(root.value) * 100)])
    Accessible.onIncreaseAction: root.applyValue(root.value + root.step)
    Accessible.onDecreaseAction: root.applyValue(root.value - root.step)

    readonly property real pageStep: root.step > 0 ? root.step * 10 : 0.2

    function quantize(next) {
        const stepped = root.step > 0
            ? Math.round(next / root.step) * root.step : next;
        return Format.clamp01(stepped);
    }

    function applyValue(next) {
        const clamped = root.quantize(next);
        if (clamped !== root.value)
            root.moved(clamped);
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Left || event.key === Qt.Key_Down)
            root.applyValue(root.value - root.step);
        else if (event.key === Qt.Key_Right || event.key === Qt.Key_Up)
            root.applyValue(root.value + root.step);
        else if (event.key === Qt.Key_PageDown)
            root.applyValue(root.value - root.pageStep);
        else if (event.key === Qt.Key_PageUp)
            root.applyValue(root.value + root.pageStep);
        else if (event.key === Qt.Key_Home)
            root.applyValue(0);
        else if (event.key === Qt.Key_End)
            root.applyValue(1);
        else
            return;
        event.accepted = true;
    }

    // One rectangle per block, coloured by the side of the fill boundary it
    // sits on, plus a single rectangle for the block the boundary bisects.
    // The strip used to be built twice — a track row under a clipped fill row
    // — which cost 2N items for the same pixels; the Control Panel alone
    // instantiated ~380 of them on every open.
    readonly property int pitch: Math.max(1, root.blockWidth + root.gap)
    readonly property int blocks: Math.max(0, Math.ceil(root.width / root.pitch))
    readonly property int fillWidth: Math.round(
        Format.clamp01(root.value) * root.width)
    // Filled width of the bisected block; 0 when the boundary falls in a gap
    // or exactly on a block edge, in which case no partial block is drawn.
    readonly property int partialWidth: {
        const into = root.fillWidth - Math.floor(root.fillWidth / root.pitch) * root.pitch;
        return into > 0 && into < root.blockWidth ? into : 0;
    }
    readonly property int activeIndex: root.fillWidth <= 0 ? -1
        : root.partialWidth > 0 ? Math.floor(root.fillWidth / root.pitch)
        : Math.min(root.blocks - 1, Math.max(0, Math.floor((root.fillWidth - 1) / root.pitch)))
    readonly property real activeCenterX: root.activeIndex >= 0
        ? root.activeIndex * root.pitch + root.blockWidth * 0.5 : 0

    // Opt-in optical LED backlight under the filled bar and leading active
    // block (OsdWindow when Theme.opticalEffects is enabled). Rendered via
    // GPU-diffused RectangularShadow so the glow has no hard rim and runs at
    // 0 fps once the fill settles.
    RectangularShadow {
        readonly property color glowColor: root.fillColor
        visible: root.backlit && root.fillWidth > 0 && root.GraphicsInfo.api !== GraphicsInfo.Software
        x: 0
        y: 0
        width: Math.max(0, root.fillWidth)
        height: root.height
        radius: root.pillMode ? root.height / 2 : 2
        blur: 14
        spread: 1
        color: Qt.rgba(glowColor.r, glowColor.g, glowColor.b, Theme.dark ? 0.34 : 0.20)
    }

    RectangularShadow {
        readonly property color tipColor: Qt.lighter(root.fillColor, 1.32)
        visible: !root.pillMode && root.backlit && root.activeIndex >= 0 && root.GraphicsInfo.api !== GraphicsInfo.Software
        x: Math.max(0, Math.min(root.width - root.blockWidth,
            root.activeCenterX - root.blockWidth * 0.5))
        y: 0
        width: root.blockWidth
        height: root.height
        radius: 2
        blur: 18
        spread: 3
        color: Qt.rgba(tipColor.r, tipColor.g, tipColor.b, Theme.dark ? 0.72 : 0.44)

        Behavior on x {
            enabled: !Theme.reducedMotion
            NumberAnimation { duration: Theme.quick; easing.type: Easing.OutCubic }
        }
    }

    Rectangle {
        anchors.fill: parent
        anchors.margins: -4
        radius: root.pillMode ? root.height / 2 + 4 : 3
        color: "transparent"
        border.width: Theme.focusWidth(root.activeFocus)
        border.color: Theme.focusRing
    }

    // Smooth Liquid Glass pill bar mode (OSD).
    Rectangle {
        visible: root.pillMode
        anchors.fill: parent
        radius: height / 2
        clip: true
        color: Theme.dark ? Qt.rgba(0.03, 0.05, 0.09, 0.44) : Qt.rgba(0.08, 0.11, 0.18, 0.09)
        border.width: 1
        border.color: Theme.cardEdge

        Rectangle {
            visible: root.fillWidth > 0
            width: Math.min(parent.width, Math.max(parent.height, root.fillWidth))
            height: parent.height
            radius: height / 2
            color: root.fillColor

            Rectangle {
                visible: Theme.opticalEffects
                anchors.fill: parent
                radius: parent.radius
                gradient: Gradient {
                    GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0.38) }
                    GradientStop { position: 0.48; color: Qt.rgba(1, 1, 1, 0.08) }
                    GradientStop { position: 1.0; color: Qt.rgba(0, 0.08, 0.24, 0.24) }
                }
            }

            Rectangle {
                visible: Theme.opticalEffects && parent.width > parent.height
                x: parent.radius
                y: 1
                width: Math.max(0, parent.width - parent.radius * 2)
                height: 1
                color: Qt.rgba(1, 1, 1, 0.42)
            }
        }
    }

    Repeater {
        model: root.pillMode ? 0 : root.blocks

        Rectangle {
            id: block
            required property int index
            readonly property bool filled: block.x + block.width <= root.fillWidth
            readonly property bool leading: root.backlit && block.index === root.activeIndex
                && root.partialWidth === 0 && filled

            x: block.index * root.pitch
            width: root.blockWidth
            height: root.height
            radius: Math.min(2, width / 2)
            color: leading ? Qt.lighter(root.fillColor, Theme.dark ? 1.36 : 1.20)
                : filled ? root.fillColor : root.trackColor
        }
    }

    Rectangle {
        visible: !root.pillMode && root.partialWidth > 0
        x: root.fillWidth - root.partialWidth
        width: root.partialWidth
        height: root.height
        radius: Math.min(2, width / 2)
        color: root.backlit ? Qt.lighter(root.fillColor, Theme.dark ? 1.36 : 1.20) : root.fillColor
    }

    MouseArea {
        enabled: root.interactive && !root.dimmed
        visible: root.interactive
        anchors.fill: parent
        anchors.margins: -4
        cursorShape: Qt.PointingHandCursor
        onPressed: mouse => {
            root.forceActiveFocus();
            root.applyValue(mouse.x / root.width);
        }
        onPositionChanged: mouse => {
            if (pressed)
                root.applyValue(mouse.x / root.width);
        }
    }
}
