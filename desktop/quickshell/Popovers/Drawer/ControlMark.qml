import QtQuick
import "../../Common"

// A switch's mark on the Control Center: on, a white glyph on the switch's
// own colour, as the Settings sidebar draws its pages; off, a quiet square.
Rectangle {
    id: root

    property string glyph: ""
    property real glyphSize: Theme.iconMedium
    property color tint: Theme.accent
    property bool on: false
    property bool ringed: false
    // In a list that reuses its rows: another mark is another thing, not a change.
    property bool still: false
    readonly property color face: Settings.highContrast ? Theme.textHi : tint

    height: width
    radius: Theme.scaled(width / Theme.contentScale * 0.31)
    color: on ? face : Theme.chipHover
    border.width: Theme.focusWidth(ringed)
    border.color: on ? "#ffffff" : Theme.focusRing

    Behavior on color {
        enabled: !root.still
        ColorAnimation { duration: Theme.chipFadeDuration }
    }

    Rectangle {
        anchors.fill: parent
        visible: root.on && !Settings.highContrast && root.border.width === 0
        radius: parent.radius
        gradient: Gradient {
            GradientStop { position: 0; color: Qt.lighter(root.tint, 1.18) }
            GradientStop { position: 1; color: root.tint }
        }
    }

    Sym {
        anchors.centerIn: parent
        name: root.glyph
        blend: !root.still
        animateColor: !root.still
        size: root.glyphSize
        color: !root.on ? Theme.textMid : Settings.highContrast ? Theme.background : "#ffffff"
    }
}
