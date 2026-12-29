import QtQuick
import "../Common"

// Round the crop on both renderers. Quickshell's shader-based clipping
// hides the entire preview under Qt's software renderer.
Rectangle {
    id: frame
    property color surround: Theme.appSurface
    property color outline: Settings.highContrast ? Theme.textHi : Theme.hairline
    clip: true
    radius: Theme.scaled(12)
    color: Theme.background

    Rectangle {
        z: 1
        visible: frame.radius > 0
        anchors.fill: parent
        anchors.margins: -frame.radius
        radius: frame.radius * 2
        color: "transparent"
        border.width: frame.radius
        border.color: frame.surround
    }
    Rectangle {
        z: 1
        anchors.fill: parent
        radius: frame.radius
        color: "transparent"
        border.width: 1
        border.color: frame.outline
    }
}
