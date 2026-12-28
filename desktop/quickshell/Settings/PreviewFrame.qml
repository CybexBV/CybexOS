pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import "../Common"

// A picture with round corners. They are cut out of it, so what is behind the
// window's glass shows there. Qt's software renderer, which draws no effects,
// paints them over in the colour around it instead (`surround`).
Rectangle {
    id: frame
    property color surround: Theme.appSurface
    property color outline: Settings.highContrast ? Theme.textHi : Theme.cardEdge
    readonly property bool cuts: GraphicsInfo.api !== GraphicsInfo.Software && radius > 0

    clip: true
    radius: Theme.scaled(12)
    color: Theme.background
    layer.enabled: cuts
    layer.effect: MultiEffect {
        maskEnabled: true
        maskSource: shape
        maskThresholdMin: 0.5
        maskSpreadAtMin: 1
    }

    Rectangle {
        id: shape
        anchors.fill: parent
        visible: false
        radius: frame.radius
        color: "#ffffff"
        layer.enabled: frame.cuts
    }

    Rectangle {
        z: 1
        visible: !frame.cuts && frame.radius > 0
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
