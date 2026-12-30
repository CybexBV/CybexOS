import QtQuick
import QtQuick.Shapes

// The island's surface: two shoulders that lean on the screen's edge, straight
// sides and round corners. It is one shape. Shoulders of their own next to a
// rectangle leave a line between them wherever they meet halfway a pixel.
Item {
    id: root

    property bool bottomEdge: false
    property real corner: Theme.px(16)
    property real shoulder: Theme.px(12)
    property real header: height
    property color wash: "transparent"
    // A custom bar colour can be the opposite of the panel palette. Keep
    // the clock on its own ink and surface even in that combination.
    // With no clock above a card, its surface reaches the screen edge,
    // including the shoulders. A shorter strip cannot contain their curves.
    readonly property bool split: header >= shoulder && Theme.barBg !== Theme.popoutBg
    property color surface: Theme.popoutSurface
    readonly property color fill: split ? Theme.barBg : surface
    // Of what the shape covers: all of it, or the clock's line on another surface.
    readonly property real reach: split ? Math.min(header, height) : height

    Rectangle {
        visible: root.split
        anchors.fill: parent
        color: Qt.tint(root.surface, Qt.alpha(root.wash, root.wash.a * 0.6))
        topLeftRadius: root.bottomEdge ? root.corner : 0
        topRightRadius: topLeftRadius
        bottomLeftRadius: root.bottomEdge ? 0 : root.corner
        bottomRightRadius: bottomLeftRadius
    }

    // Drawn for the top edge; the bottom one mirrors it.
    Shape {
        id: shape
        x: -root.shoulder
        width: root.width + 2 * root.shoulder
        height: root.height
        preferredRendererType: Shape.CurveRenderer
        transform: Scale {
            origin.y: root.height / 2
            yScale: root.bottomEdge ? -1 : 1
        }

        readonly property real start: root.shoulder
        readonly property real end: width - root.shoulder
        readonly property real bend: root.shoulder * 0.46

        ShapePath {
            fillColor: root.fill
            fillGradient: root.wash.a && !root.split ? artwork : null
            readonly property LinearGradient artwork: LinearGradient {
                x2: shape.width
                y2: shape.height * 0.45
                GradientStop { position: 0; color: Qt.tint(root.fill, root.wash) }
                GradientStop { position: 1; color: Qt.tint(root.fill, Qt.alpha(root.wash, root.wash.a * 0.12)) }
            }
            strokeWidth: -1
            startX: 0
            startY: 0
            PathCubic {
                control1X: root.shoulder - shape.bend; control1Y: 0
                control2X: shape.start; control2Y: shape.bend
                x: shape.start; y: root.shoulder
            }
            PathLine { x: shape.start; y: root.reach - under.radius }
            PathArc {
                x: shape.start + under.radius; y: root.reach
                radiusX: under.radius; radiusY: under.radius
                direction: PathArc.Counterclockwise
            }
            PathLine { x: shape.end - under.radius; y: root.reach }
            PathArc {
                x: shape.end; y: root.reach - under.radius
                radiusX: under.radius; radiusY: under.radius
                direction: PathArc.Counterclockwise
            }
            PathLine { x: shape.end; y: root.shoulder }
            PathCubic {
                control1X: shape.end; control1Y: shape.bend
                control2X: shape.end + shape.bend; control2Y: 0
                x: shape.width; y: 0
            }
            PathLine { x: 0; y: 0 }
        }

        // The edge, just inside of it, and none along the screen's.
        ShapePath {
            fillColor: "transparent"
            strokeColor: Theme.surfaceBorderColor
            strokeWidth: Theme.surfaceBorderWidth > 0 ? Theme.surfaceBorderWidth : -1
            capStyle: ShapePath.FlatCap
            startX: 0
            startY: -edge.half
            PathCubic {
                control1X: root.shoulder - shape.bend; control1Y: -edge.half
                control2X: shape.start + edge.half; control2Y: shape.bend
                x: shape.start + edge.half; y: root.shoulder
            }
            PathLine { x: shape.start + edge.half; y: root.height - edge.radius }
            PathArc {
                x: shape.start + edge.radius; y: root.height - edge.half
                radiusX: edge.radius - edge.half; radiusY: radiusX
                direction: PathArc.Counterclockwise
            }
            PathLine { x: shape.end - edge.radius; y: root.height - edge.half }
            PathArc {
                x: shape.end - edge.half; y: root.height - edge.radius
                radiusX: edge.radius - edge.half; radiusY: radiusX
                direction: PathArc.Counterclockwise
            }
            PathLine { x: shape.end - edge.half; y: root.shoulder }
            PathCubic {
                control1X: shape.end - edge.half; control1Y: shape.bend
                control2X: shape.end + shape.bend; control2Y: -edge.half
                x: shape.width; y: -edge.half
            }
        }
    }

    // A low island has no room for whole corners under its shoulders.
    function round(wanted, bottom) {
        return Math.max(0.01, Math.min(wanted, bottom - shoulder, width / 2));
    }
    QtObject {
        id: under
        readonly property real radius: root.round(root.corner - (root.height - root.reach), root.reach)
    }
    QtObject {
        id: edge
        readonly property real half: Theme.surfaceBorderWidth / 2
        readonly property real radius: Math.max(half + 0.01, root.round(root.corner, root.height))
    }
}
