pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import "../Common"

// The card the composer, the working pill, History and the reply share.
// Opaque on purpose: the assistant's layer is not blurred (a full-output
// surface would pay for blurring every pixel), so glass here would only
// lower contrast over whatever window happens to be underneath.
//
// Use the panel's own background for contrast over any wallpaper. Only
// nested popups such as the model picker point to a specific control.
// Corners (2026-11-27, the approved mockup's): the box takes the panels'
// corner, a block across its width (a field, a card, the red block)
// `innerRadius`, and the rest the Theme.assistant*Radius family: popups and
// question bubbles, segment tracks, rows and buttons. Small chips are pills.
Rectangle {
    id: root

    default property alias content: column.data
    property real padding: Theme.scaled(16)
    property alias spacing: column.spacing
    readonly property int innerRadius: Theme.assistantBlockRadius
    // The card's own colour; a card raised inside the box takes the menus'.
    property color fill: Theme.popBg
    property real tailX: width / 2
    property string tailSide: ""
    property bool shadow: true
    // Room a popup floating inside the card needs below its content (the
    // model picker opening downwards, the conversation's menu): the card
    // grows to hold it, so the layer's input region, which follows the
    // card, covers the popup too.
    property real minimumHeight: 0

    readonly property real tailWidth: Theme.scaled(18)
    readonly property real tailHeight: Theme.scaled(8)
    readonly property real tailCenter: Math.max(radius + tailWidth / 2 + 2,
        Math.min(width - radius - tailWidth / 2 - 2, tailX))
    readonly property color topFill: Qt.tint(fill, Theme.dark ? Qt.rgba(0.65, 0.85, 1.0, 0.07) : Qt.rgba(1, 1, 1, 0.78))
    readonly property color tailFill: tailSide === "bottom" ? fill : topFill
    readonly property color shadowInk: Theme.dark ? Qt.rgba(0, 0, 0, 1) : Qt.rgba(0.08, 0.12, 0.3, 1)

    implicitHeight: Math.max(minimumHeight, column.implicitHeight + padding * 2)
    radius: Theme.panelRadius
    color: fill
    gradient: Gradient {
        GradientStop { position: 0; color: root.topFill }
        GradientStop { position: Math.min(1, Theme.scaled(140) / Math.max(1, root.height)); color: root.fill }
    }
    border.width: 1
    border.color: Theme.popBorder

    // The shadow: wider, fainter corners further down, under the card.
    Repeater {
        model: root.shadow ? [{ spread: 1, drop: 1, alpha: 0.16 }, { spread: 3, drop: 3, alpha: 0.09 },
            { spread: 7, drop: 7, alpha: 0.055 }, { spread: 12, drop: 12, alpha: 0.035 },
            { spread: 19, drop: 18, alpha: 0.02 }] : []

        delegate: Rectangle {
            id: shade
            required property var modelData
            readonly property real spread: Theme.scaled(shade.modelData.spread)
            z: -1
            x: -shade.spread
            y: -shade.spread + Theme.scaled(shade.modelData.drop)
            width: root.width + shade.spread * 2
            height: root.height + shade.spread * 2
            radius: root.radius + shade.spread
            color: Qt.rgba(root.shadowInk.r, root.shadowInk.g, root.shadowInk.b,
                shade.modelData.alpha * (Theme.dark ? 1 : 0.55))
        }
    }

    // The sheen along the top edge, fading out before the corners.
    Rectangle {
        x: root.radius
        y: 1
        width: Math.max(0, root.width - root.radius * 2)
        height: 1
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "transparent" }
            GradientStop { position: 0.5; color: Theme.dark ? Qt.rgba(0.84, 0.94, 1.0, 0.24) : Qt.rgba(1, 1, 1, 0.92) }
            GradientStop { position: 1; color: "transparent" }
        }
    }

    // The tail. It overlaps the card by a pixel, so its base hides the
    // card's own border there; only its two sloping sides are outlined.
    Shape {
        id: tail
        readonly property bool down: root.tailSide === "bottom"
        visible: root.tailSide !== ""
        x: root.tailCenter - root.tailWidth / 2
        y: down ? root.height - 1 : -root.tailHeight + 1
        width: root.tailWidth
        height: root.tailHeight
        preferredRendererType: Shape.CurveRenderer

        ShapePath {
            fillColor: root.tailFill
            strokeColor: Theme.popBorder
            strokeWidth: 1
            joinStyle: ShapePath.RoundJoin
            startX: 0
            startY: tail.down ? 0 : root.tailHeight
            PathLine { x: root.tailWidth / 2 - Theme.scaled(2); y: tail.down ? root.tailHeight - Theme.scaled(1.5) : Theme.scaled(1.5) }
            PathQuad {
                x: root.tailWidth / 2 + Theme.scaled(2)
                y: tail.down ? root.tailHeight - Theme.scaled(1.5) : Theme.scaled(1.5)
                controlX: root.tailWidth / 2
                controlY: tail.down ? root.tailHeight : 0
            }
            PathLine { x: root.tailWidth; y: tail.down ? 0 : root.tailHeight }
        }
    }

    Column {
        id: column
        x: root.padding
        y: root.padding
        width: root.width - root.padding * 2
        spacing: Theme.scaled(10)
    }

    OpticalRim {
        anchors.fill: parent
        z: 50
        radius: root.radius
        rimStrength: 1.15
        grainStrength: 0.7
    }
}
