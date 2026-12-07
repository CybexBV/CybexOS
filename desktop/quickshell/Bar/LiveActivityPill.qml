import QtQuick
import "../Common"

// The live activity on a chip of its own, for a bar with no clock on it.
// Normally the activity sits inside the clock pill (Cluster); this draws the
// same segment on the same filled chip the clock pill uses, so it reads as
// part of the bar rather than as a button.
Rectangle {
    id: root

    required property Bar host
    required property LiveActivity activity

    readonly property bool shown: activity.active && !host.activityInClock
    readonly property real pad: 5

    visible: shown
    width: shown ? segment.width + pad * 2 : 0
    height: Theme.chipHeight
    radius: Theme.chipRadius
    color: Theme.barChip
    anchors.verticalCenter: parent ? parent.verticalCenter : undefined

    LiveActivitySegment {
        id: segment
        x: root.pad
        host: root.host
        activity: root.activity
        rule: false
    }
}
