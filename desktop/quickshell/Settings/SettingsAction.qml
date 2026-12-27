import QtQuick
import "../Common"

// A settings button in one of three tiers (2026-11, docs/shell-states.md).
// Tertiary by default: copy and an icon on a hover layer. `secondary` gives
// it the chip and a hairline, for an action that matters but is not the next
// step. `primary` fills it with the accent for the one action a group, bar or
// dialog leads with (Apply, Keep changes, Add account); a group has at most
// one. `danger` inks a tertiary action red.
Rectangle {
    id: root

    property string text: ""
    property string glyph: ""
    property bool compact: false
    property bool danger: false
    property bool primary: false
    property bool secondary: false
    // Without the sheen and the glow around a fill: the password box, where
    // the buttons stay quieter than the field.
    property bool flat: false
    // The icon after the copy: a chevron that opens something below.
    property bool glyphAfter: false
    // An icon-only action names itself in a tip; a labeled one needs none.
    property string tooltip: compact ? text : ""
    signal triggered()

    // A disabled action keeps its shape but drops its call to action: a
    // primary trades the accent for the chip and hairline, and every tier's
    // copy and icon take textDisabled, dimmed but still about 3:1. A 0.4
    // fade of the accent fill left "Use this wallpaper" near-illegible
    // (2026-11 council review).
    readonly property bool accentFill: primary && enabled
    readonly property bool chipFill: secondary || (primary && !enabled)
    readonly property color ink: !enabled ? Theme.textDisabled
        : primary ? Theme.textOnAccent : danger ? Theme.redText : Theme.textMid
    // What the copy and the icon are drawn in, for a view that sets its own.
    property color labelInk: ink
    readonly property bool filled: primary || secondary
    readonly property bool ringShown: Theme.focusWidth(activeFocus) > 0
    // Every tier answers to at least a 32 px target, the quiet ones included,
    // without growing the 28 px chip the rows are laid out around.
    readonly property real hitInsetX: Math.min(0, (width - Theme.inlineActionHeight) / 2)
    readonly property real hitInsetY: Math.min(0, (height - Theme.inlineActionHeight) / 2)

    property int sidePadding: filled ? 12 : 8
    width: compact ? Theme.chipHeight : actionRow.implicitWidth + 2 * sidePadding
    height: Theme.chipHeight
    radius: Theme.chipRadius
    color: accentFill ? Theme.accent : chipFill ? Theme.chip : "transparent"
    // The keyboard ring replaces the secondary hairline while it shows. On the
    // accent fill an accent ring would vanish, so a primary takes textHi.
    border.width: ringShown ? Theme.focusRingWidth : chipFill ? 1 : 0
    border.color: ringShown ? (accentFill ? Theme.textHi : Theme.focusRing) : Theme.hairline
    scale: mouse.pressed && enabled && !Theme.reducedMotion ? 0.965 : 1.0
    activeFocusOnTab: enabled && visible

    Behavior on scale {
        NumberAnimation {
            duration: Theme.pressDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.springCurve
        }
    }

    Rectangle {
        visible: root.accentFill && !root.flat && Theme.opticalEffects
        anchors.fill: parent
        anchors.margins: -3
        z: -1
        radius: parent.radius + 3
        color: Theme.accentAlpha(Theme.dark ? 0.22 : 0.16)
    }

    Rectangle {
        visible: (root.accentFill || root.chipFill) && !root.flat && Theme.opticalEffects
        anchors.fill: parent
        radius: parent.radius
        gradient: Gradient {
            GradientStop {
                position: 0.0
                color: root.accentFill ? Qt.rgba(1, 1, 1, 0.34) : Theme.cardSheenTop
            }
            GradientStop {
                position: 0.55
                color: root.accentFill ? Qt.rgba(1, 1, 1, 0.04) : "transparent"
            }
            GradientStop {
                position: 1.0
                color: root.accentFill ? Qt.rgba(0, 0.08, 0.24, 0.22) : "transparent"
            }
        }
    }
    Accessible.role: Accessible.Button
    Accessible.name: root.text
    Accessible.onPressAction: {
        if (!root.enabled)
            return;
        actionState.pulseCenter();
        root.triggered();
    }

    SettingsTooltip {
        visible: root.tooltip !== "" && (mouse.containsMouse || root.ringShown)
        text: root.tooltip
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                || event.key === Qt.Key_Space) {
            if (!root.enabled)
                return;
            actionState.pulseCenter();
            root.triggered(); event.accepted = true;
        }
    }

    StateLayer {
        id: actionState
        anchors.fill: parent
        radius: parent.radius
        hovered: mouse.containsMouse
        pressed: mouse.pressed
        focused: root.activeFocus
        tint: root.primary ? Theme.textOnAccent : root.danger ? Theme.red : Theme.textHi
        pressPoint: Qt.point(mouse.mouseX + root.hitInsetX, mouse.mouseY + root.hitInsetY)
    }

    Row {
        id: actionRow
        anchors.centerIn: parent
        spacing: Theme.iconTextSpacing
        layoutDirection: root.glyphAfter ? Qt.RightToLeft : Qt.LeftToRight

        // One icon system. Undo, close and back used to be typographic arrows
        // drawn in the menu face, which only worked while that face happened
        // to carry them: JetBrains Mono has no ↺, so every reset control in
        // the workspace fell back to whatever glyph the fontconfig chain
        // offered. Tabler icons is a set the shell installs and checks.
        Sym {
            anchors.verticalCenter: parent.verticalCenter
            visible: root.glyph !== ""
            name: root.glyph
            size: Theme.iconSmall
            symWeight: 450
            color: root.labelInk
        }
        Text {
            visible: !root.compact
            text: root.text
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.control
            font.weight: root.primary ? Theme.weightSemibold : Theme.weightMedium
            color: root.labelInk
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        anchors.leftMargin: root.hitInsetX
        anchors.rightMargin: root.hitInsetX
        anchors.topMargin: root.hitInsetY
        anchors.bottomMargin: root.hitInsetY
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            root.forceActiveFocus();
            root.triggered();
        }
    }
}
