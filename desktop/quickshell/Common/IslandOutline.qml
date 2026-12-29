pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes

// Straight sides and two fixed-size shoulders. Changing the body dimensions
// doesn't retessellate the curves or scale a texture of the contents.
Item {
    id: root

    property bool bottomEdge: false
    property real corner: Theme.px(16)
    property real shoulder: Theme.px(12)
    property real header: height
    // A custom bar colour can be the opposite of the panel palette. Keep
    // the clock on its own ink and surface even in that combination.
    readonly property bool split: Theme.barBg !== Theme.popoutBg
    readonly property color fill: split ? Theme.barBg : Theme.popoutSurface

    Rectangle {
        anchors.fill: parent
        color: root.split ? Theme.popoutSurface : root.fill
        topLeftRadius: root.bottomEdge ? root.corner : 0
        topRightRadius: topLeftRadius
        bottomLeftRadius: root.bottomEdge ? 0 : root.corner
        bottomRightRadius: bottomLeftRadius
    }

    Rectangle {
        visible: root.split
        width: root.width
        height: Math.min(root.header, root.height)
        y: root.bottomEdge ? root.height - height : 0
        color: root.fill
        readonly property real extent: Math.max(0, root.corner - (root.height - height))
        topLeftRadius: root.bottomEdge ? extent : 0
        topRightRadius: topLeftRadius
        bottomLeftRadius: root.bottomEdge ? 0 : extent
        bottomRightRadius: bottomLeftRadius
    }

    // Stop the side strokes where the shoulders begin. A border around
    // the whole rectangle would leave two seams and a line at the edge.
    Item {
        anchors.fill: parent
        anchors.topMargin: root.bottomEdge ? 0 : root.shoulder
        anchors.bottomMargin: root.bottomEdge ? root.shoulder : 0
        clip: true
        Rectangle {
            width: parent.width
            height: root.height
            y: root.bottomEdge ? 0 : -root.shoulder
            color: "transparent"
            topLeftRadius: root.bottomEdge ? root.corner : 0
            topRightRadius: topLeftRadius
            bottomLeftRadius: root.bottomEdge ? 0 : root.corner
            bottomRightRadius: bottomLeftRadius
            border.color: Theme.surfaceBorderColor
            border.width: Theme.surfaceBorderWidth
        }
    }

    component Shoulder: HugCorner {
        id: wing
        y: root.bottomEdge ? root.height - height : 0
        bottomCorner: root.bottomEdge
        fillColor: root.fill
        cornerSize: root.shoulder
        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeColor: Theme.surfaceBorderColor
                strokeWidth: Theme.surfaceBorderWidth
                fillColor: "transparent"
                capStyle: ShapePath.FlatCap
                startX: wing.width
                startY: -Theme.surfaceBorderWidth / 2
                PathCubic {
                    control1X: wing.width * 0.46
                    control1Y: -Theme.surfaceBorderWidth / 2
                    control2X: -Theme.surfaceBorderWidth / 2
                    control2Y: wing.height * 0.46
                    x: -Theme.surfaceBorderWidth / 2
                    y: wing.height
                }
            }
        }
    }
    Shoulder { x: -width; rightCorner: true }
    Shoulder { x: root.width }
}
