pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// What the assistant did for an answer, in the tray above the line: the
// service records one line per tool it used
// (desktop/assistant/cybexos_assistant/steps.py, at most 60), each with its
// file, command or place beside it in grey. A long list scrolls.
Flickable {
    id: root

    property var steps: []
    property real most: Theme.scaled(236)

    objectName: "assistantStepsList"
    width: parent ? parent.width : 0
    implicitHeight: Math.min(list.implicitHeight, most)
    height: implicitHeight
    contentWidth: width
    contentHeight: list.implicitHeight
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    interactive: contentHeight > height
    onStepsChanged: contentY = 0
    Accessible.role: Accessible.List

    Column {
        id: list
        width: root.width

        Repeater {
            model: root.steps

            delegate: Item {
                id: step
                required property var modelData
                readonly property string detail: modelData.detail || ""
                width: list.width
                height: Theme.scaled(27)
                Accessible.role: Accessible.ListItem
                Accessible.name: [label.text, detail].filter(part => part !== "").join(", ")

                Sym {
                    id: mark
                    x: Theme.scaled(5)
                    anchors.verticalCenter: parent.verticalCenter
                    name: "check"
                    size: Theme.scaled(16, Theme.typeScale)
                    color: Theme.ok
                }

                Text {
                    id: label
                    anchors.left: mark.right
                    anchors.leftMargin: Theme.scaled(9)
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(implicitWidth, (step.width - x) * (step.detail !== "" ? 0.62 : 1))
                    text: I18n.tr(step.modelData.label || "")
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: Theme.textMid
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.control
                }

                Text {
                    anchors.left: label.right
                    anchors.leftMargin: Theme.scaled(9)
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.scaled(5)
                    anchors.verticalCenter: parent.verticalCenter
                    visible: step.detail !== ""
                    text: step.detail
                    textFormat: Text.PlainText
                    elide: Text.ElideMiddle
                    horizontalAlignment: Text.AlignRight
                    color: Theme.textDim
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.typography.metadata
                }
            }
        }
    }
}
