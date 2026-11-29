pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// "What Whiz did" under an answer: the service records one line per tool he
// used (desktop/assistant/cybexos_assistant/steps.py, at most 60), folded
// behind a quiet "N steps" toggle that opens the numbered list, each step's
// file, command or place beside it in grey. The reply shows it; an answer in
// the conversation view can too (`steps` is the turn's own).
Column {
    id: root

    property var steps: []
    // The turn they belong to: another one starts folded.
    property string turnId: ""
    property bool open: false
    // The reply keeps its toggle with its other actions, under the answer,
    // so the folded steps take no room above the fade; it shows the list only.
    property bool toggleShown: true
    // A block across the box's width takes the box's inner corner.
    property real blockRadius: Theme.assistantBlockRadius
    readonly property int count: steps ? steps.length : 0

    visible: count > 0 && (toggleShown || open)
    spacing: Theme.scaled(4)

    onTurnIdChanged: open = false

    AssistantButton {
        objectName: root.toggleShown ? "assistantStepsToggle" : ""
        visible: root.toggleShown
        x: -Theme.scaled(6)
        glyph: root.open ? "expand_less" : "expand_more"
        label: root.count === 1 ? I18n.tr("1 step") : I18n.format("%1 steps", [root.count])
        accessibleName: root.open ? I18n.tr("Hide what Whiz did") : I18n.tr("Show what Whiz did")
        controlHeight: Theme.scaled(26)
        color: "transparent"
        onTriggered: root.open = !root.open
    }

    Rectangle {
        objectName: "assistantStepsList"
        width: root.width
        visible: root.open
        height: visible ? list.implicitHeight + Theme.scaled(16) : 0
        radius: root.blockRadius
        color: Theme.well
        border.width: 1
        border.color: Theme.hairline

        Column {
            id: list
            x: Theme.scaled(10)
            y: Theme.scaled(8)
            width: parent.width - Theme.scaled(20)
            spacing: Theme.scaled(4)

            Repeater {
                model: root.open ? root.steps : []

                delegate: Item {
                    id: step
                    required property var modelData
                    required property int index
                    readonly property string detail: modelData.detail || ""
                    width: list.width
                    height: Math.max(label.implicitHeight, detailText.implicitHeight)

                    Text {
                        id: number
                        width: Theme.scaled(18)
                        text: step.index + 1
                        horizontalAlignment: Text.AlignRight
                        color: Theme.textFaint
                        font.family: Theme.fontNumeric
                        font.pixelSize: Theme.typography.metadata
                        font.features: Theme.tabularNumberFeatures
                    }

                    Text {
                        id: label
                        x: number.width + Theme.scaled(8)
                        width: Math.min(implicitWidth, (step.width - x) * (step.detail !== "" ? 0.6 : 1))
                        text: I18n.tr(step.modelData.label || "")
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: Theme.textMid
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                    }

                    Text {
                        id: detailText
                        anchors.left: label.right
                        anchors.leftMargin: Theme.scaled(8)
                        anchors.right: parent.right
                        visible: step.detail !== ""
                        text: step.detail
                        textFormat: Text.PlainText
                        elide: Text.ElideMiddle
                        color: Theme.textFaint
                        font.family: Theme.fontMono
                        font.pixelSize: Theme.typography.metadata
                    }
                }
            }
        }
    }
}
