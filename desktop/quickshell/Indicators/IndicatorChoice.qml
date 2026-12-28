pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// One of a few, just switched (the keyboard layout): all of them beside each
// other, with the raised one moved to what is in use now.
Rectangle {
    id: root

    // [{ label, on }]
    property var model: []
    property real most: Theme.scaled(400)
    property bool eased: true

    readonly property real inset: Theme.scaled(3)
    // Every segment as wide as the widest label, or a share of the most.
    readonly property real share: Math.min(Math.ceil(widest.width) + Theme.scaled(26),
        (most - inset * 2) / Math.max(1, model.length))
    readonly property int chosen: Math.max(0, model.findIndex(entry => entry.on))

    implicitHeight: Theme.scaled(42)
    implicitWidth: share * model.length + inset * 2
    radius: Theme.controlMarkRadius
    color: Theme.controlWell
    Accessible.role: Accessible.StaticText
    Accessible.name: model.length > 0 ? model[chosen].label : ""

    // The widest of them, as wide as it wants to be.
    Column {
        id: widest
        visible: false

        Repeater {
            model: root.model

            Text {
                required property var modelData
                text: modelData.label
                textFormat: Text.PlainText
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightSemibold
            }
        }
    }

    Rectangle {
        visible: root.model.length > 0
        x: root.inset + root.chosen * root.share
        y: root.inset
        width: root.share
        height: parent.height - root.inset * 2
        radius: Theme.concentricRadius(root.radius, root.inset)
        color: Theme.controlTileHover
        border.width: Theme.dark ? 0 : Theme.cardEdgeWidth
        border.color: Theme.cardEdge

        Behavior on x {
            enabled: root.eased
            NumberAnimation {
                duration: Theme.expandDuration
                easing.type: Easing.OutCubic
            }
        }
    }

    Repeater {
        model: root.model

        Text {
            required property var modelData
            required property int index
            x: root.inset + index * root.share + Theme.scaled(8)
            width: root.share - Theme.scaled(16)
            height: root.height
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: modelData.label
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightSemibold
            color: modelData.on ? Theme.textHi : Theme.textMid
            Accessible.ignored: true
        }
    }
}
