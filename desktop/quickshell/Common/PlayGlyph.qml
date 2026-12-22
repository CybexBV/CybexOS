pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes

// Filled play and pause marks. The Tabler outlines read as "00" and an empty
// triangle at the sizes the bar chip and the media panel use them, so these
// two are drawn solid; every other icon stays a Sym outline.
//
// It is one mark with two forms: the triangle, cut down its middle, opens
// into the two bars and closes again. At rest it is still.
Item {
    id: root

    property bool playing: false
    property real size: 14
    property color color: Theme.icon

    implicitWidth: size
    implicitHeight: size
    Accessible.ignored: true

    // 0 is the triangle, 1 the bars.
    property real form: playing ? 1 : 0
    // False while the mark is being made: what it starts as is no change.
    property bool settled: false
    Component.onCompleted: settled = true

    Behavior on form {
        enabled: root.settled && root.visible && !Theme.reducedMotion
        NumberAnimation {
            duration: Theme.blendDuration + 30
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.easeOutCurve
        }
    }

    Behavior on color {
        ColorAnimation { duration: Theme.chipFadeDuration }
    }

    // The bars sit on whole pixels; their corners are the outline's round
    // joins, which soften the triangle's too.
    readonly property real barWidth: Math.max(2, Math.round(size * 0.24))
    readonly property real barHeight: Math.round(size * 0.78)
    readonly property real barGap: Math.max(2, Math.round(size * 0.2))
    readonly property real barLeft: Math.round((size - barWidth * 2 - barGap) / 2)
    readonly property real barTop: Math.round((size - barHeight) / 2)
    readonly property real outline: between(Math.max(1, size * 0.1), Math.max(1, barWidth / 3) * 2)
    readonly property real inset: outline / 2

    function between(triangle, bars) {
        return triangle + (bars - triangle) * form;
    }

    component Half: ShapePath {
        id: half

        // The four corners in each form, clockwise from the top left. The
        // triangle's are fractions of the size, nudged right so its visual
        // weight sits at the centre.
        required property list<real> triangle
        required property real left

        readonly property real x0: root.between(root.size * triangle[0], left + root.inset)
        readonly property real x1: root.between(root.size * triangle[2], left + root.barWidth - root.inset)

        strokeColor: root.color
        strokeWidth: root.outline
        joinStyle: ShapePath.RoundJoin
        fillColor: root.color
        startX: x0
        startY: root.between(root.size * triangle[1], root.barTop + root.inset)

        PathLine {
            x: half.x1
            y: root.between(root.size * half.triangle[3], root.barTop + root.inset)
        }
        PathLine {
            x: half.x1
            y: root.between(root.size * (1 - half.triangle[3]), root.barTop + root.barHeight - root.inset)
        }
        PathLine {
            x: half.x0
            y: root.between(root.size * (1 - half.triangle[1]), root.barTop + root.barHeight - root.inset)
        }
        PathLine { x: half.startX; y: half.startY }
    }

    // Play is a triangle from (0.28, 0.14) to (0.88, 0.5), cut at 0.58.
    Shape {
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer

        Half {
            triangle: [0.28, 0.14, 0.58, 0.32]
            left: root.barLeft
        }
        Half {
            triangle: [0.58, 0.32, 0.88, 0.5]
            left: root.barLeft + root.barWidth + root.barGap
        }
    }
}
