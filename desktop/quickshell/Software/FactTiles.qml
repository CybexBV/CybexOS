pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../Common"

// What people want to know before they add an app, four short answers:
// [{label, value}].
CardGrid {
    id: root

    property var facts: []

    most: 4
    least: Theme.scaled(125)

    Repeater {
        model: root.facts
        delegate: Rectangle {
            id: fact
            required property var modelData
            objectName: "softwareFact"
            readonly property string text: modelData.label + ": " + modelData.value
            Layout.fillWidth: true
            Layout.fillHeight: true
            implicitHeight: words.implicitHeight + Theme.scaled(20)
            radius: Theme.controlTileRadius
            color: Theme.controlTile
            border.width: Theme.dark ? 0 : Theme.cardEdgeWidth
            border.color: Theme.cardEdge
            Accessible.role: Accessible.StaticText
            Accessible.name: text

            Column {
                id: words
                x: Theme.scaled(10)
                y: Theme.scaled(9.5)
                width: parent.width - x * 2
                spacing: Theme.scaled(2)
                Text {
                    width: parent.width
                    text: fact.modelData.label
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    color: Theme.textDim
                    Accessible.ignored: true
                }
                Text {
                    width: parent.width
                    text: fact.modelData.value
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    font.weight: Theme.weightSemibold
                    font.features: Theme.tabularNumberFeatures
                    color: Theme.textHi
                    Accessible.ignored: true
                }
            }
        }
    }
}
