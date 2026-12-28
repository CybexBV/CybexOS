import QtQuick
import QtQuick.Shapes
import "../../Common"

// The light a cover throws on the panel around it while it plays: an ellipse
// of its colour that fades to nothing at its edge. It goes in the panel's
// `backdrop`, under everything.
Item {
    id: root

    property color colour: "transparent"
    property bool lit: false
    property real strength: 0.24

    visible: opacity > 0 && Theme.opticalEffects
    opacity: lit ? strength : 0

    Behavior on opacity {
        enabled: !Theme.reducedMotion
        NumberAnimation { duration: Theme.slow }
    }

    Shape {
        id: round
        width: root.width
        height: root.width
        preferredRendererType: Shape.CurveRenderer
        transform: Scale { yScale: root.height / Math.max(1, root.width) }

        ShapePath {
            strokeWidth: -1
            fillGradient: RadialGradient {
                centerX: round.width / 2
                centerY: round.height / 2
                focalX: centerX
                focalY: centerY
                centerRadius: round.width / 2
                GradientStop { position: 0; color: root.colour }
                GradientStop { position: 1; color: Qt.rgba(root.colour.r, root.colour.g, root.colour.b, 0) }
            }
            PathRectangle { width: round.width; height: round.height }
        }
    }
}
