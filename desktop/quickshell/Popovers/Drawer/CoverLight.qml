import QtQuick
import QtQuick.Shapes
import "../../Common"

// The light a cover throws on the panel around it while it plays, and the one
// Ask Cybex's orb does: an ellipse of its colour that fades to nothing at its
// edge. It goes in the panel's `backdrop`, under everything.
Item {
    id: root

    property color colour: "transparent"
    // What it turns into on the way out; left alone, it only fades.
    property color middle: Qt.rgba(colour.r, colour.g, colour.b, colour.a * 0.66)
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
                GradientStop { position: 0.34; color: root.middle }
                GradientStop { position: 1; color: Qt.rgba(root.middle.r, root.middle.g, root.middle.b, 0) }
            }
            PathRectangle { width: round.width; height: round.height }
        }
    }
}
