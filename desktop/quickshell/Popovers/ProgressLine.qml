import QtQuick
import "../Common"

// How far something is: a line cut into the tile it is on. Where nobody can
// tell, a short piece of it goes by instead (`value` below zero).
Rectangle {
    id: root

    // From 0 to 1; below zero, on its way without an end in sight.
    property real value: 0
    property color fill: Theme.accent
    property string accessibleName: ""

    implicitWidth: Theme.scaled(180)
    implicitHeight: Theme.scaled(7)
    height: implicitHeight
    radius: height / 2
    color: Theme.controlWell
    clip: value < 0
    Accessible.role: Accessible.ProgressBar
    Accessible.name: accessibleName
    Accessible.description: value < 0 ? I18n.tr("In progress") : Math.round(Math.max(0, Math.min(1, value)) * 100) + "%"

    Rectangle {
        visible: root.value > 0
        width: Math.max(height, Math.round(parent.width * Math.max(0, Math.min(1, root.value))))
        height: parent.height
        radius: parent.radius
        color: root.fill

        Behavior on width {
            NumberAnimation { duration: Theme.chipFadeDuration; easing.type: Easing.OutCubic }
        }
    }

    Rectangle {
        id: sweep
        visible: root.value < 0
        width: Math.round(parent.width * 0.32)
        height: parent.height
        radius: parent.radius
        color: root.fill
        x: Math.round((parent.width - width) / 2)

        // A loop's period, not a transition; still under Reduce motion.
        NumberAnimation on x {
            running: root.visible && sweep.visible && !Theme.reducedMotion
            from: -sweep.width
            to: root.width
            duration: Theme.sweep
            loops: Animation.Infinite
            easing.type: Easing.InOutQuad
        }
    }
}
