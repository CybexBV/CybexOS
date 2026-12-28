pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/AssistantHelpers.js" as AssistantHelpers
import "../Popovers"

// Who answers and how hard they think (docs/assistant.md), in the tray above
// the line, opened by the agent's logo there: the agent, its models, its
// effort and, for Codex, how fast. Every choice holds for this conversation
// only; Settings keeps the defaults. A conversation keeps the agent it
// started with.
Column {
    id: root

    // The line continues a conversation, whose agent is fixed.
    property bool continuing: false
    signal closeRequested()

    readonly property string agent: Assistant.askAgent
    readonly property var effortChoices: AssistantHelpers.effortChoices(agent) || []

    objectName: "assistantModelPicker"
    width: parent ? parent.width : 0
    spacing: Theme.scaled(6)

    function chooseAgent(id) {
        const status = Assistant.agents[id] || {};
        if (status.auth !== "ready") {
            root.closeRequested();
            Assistant.signIn(id);
            return;
        }
        Assistant.agentOverride = id === Assistant.agent ? "" : id;
        Assistant.modelOverride = "";
        Assistant.effortOverride = "";
        Assistant.fastOverride = -1;
    }

    Row {
        width: parent.width
        spacing: Theme.scaled(5)
        Accessible.role: Accessible.Grouping
        Accessible.name: I18n.tr("Who answers")

        Repeater {
            model: AssistantHelpers.AGENT_IDS

            delegate: Rectangle {
                id: choice
                required property string modelData
                readonly property var status: Assistant.agents[modelData] || {}
                readonly property string name: AssistantHelpers.AGENT_LABELS[modelData] || modelData
                readonly property bool checked: root.agent === modelData
                // What is the matter with it, else that it is ready.
                readonly property string word: status.available !== true ? I18n.tr("Not installed")
                    : status.auth !== "ready" ? I18n.tr("Sign in…")
                    : root.continuing && !checked ? I18n.format("Started with %1", [Assistant.askAgentLabel])
                    : I18n.tr("Signed in")

                objectName: "assistantAgent_" + modelData
                width: (root.width - Theme.scaled(5)) / 2
                height: words.implicitHeight + Theme.scaled(16)
                radius: Theme.controlRowRadius
                color: checked ? Theme.controlTileHover : mouse.containsMouse && enabled ? Theme.controlTile : "transparent"
                enabled: status.available === true && (!root.continuing || checked)
                opacity: enabled ? 1 : 0.5
                activeFocusOnTab: enabled && visible
                border.width: Theme.focusWidth(activeFocus)
                border.color: Theme.focusRing
                Accessible.role: Accessible.RadioButton
                Accessible.name: choice.name + ", " + choice.word
                Accessible.checked: choice.checked
                Accessible.onPressAction: if (choice.enabled) root.chooseAgent(choice.modelData)

                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                        root.chooseAgent(choice.modelData);
                        event.accepted = true;
                    }
                }

                BrandIcon {
                    id: mark
                    x: Theme.scaled(10)
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.scaled(18)
                    height: width
                    name: AssistantHelpers.AGENT_ICONS[choice.modelData] || ""
                }

                Column {
                    id: words
                    anchors.left: mark.right
                    anchors.leftMargin: Theme.scaled(9)
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.scaled(8)
                    anchors.verticalCenter: parent.verticalCenter

                    Text {
                        width: parent.width
                        text: choice.name
                        elide: Text.ElideRight
                        color: choice.checked ? Theme.textHi : Theme.textMid
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        font.weight: Theme.weightSemibold
                    }
                    Text {
                        width: parent.width
                        text: choice.word
                        elide: Text.ElideRight
                        color: Theme.textDim
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                    }
                }

                MouseArea {
                    id: mouse
                    anchors.fill: parent
                    enabled: choice.enabled
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.chooseAgent(choice.modelData)
                }
            }
        }
    }

    Setting {
        name: I18n.tr("Model")

        SegmentedChoice {
            segmentName: "assistantModel_"
            accessibleName: I18n.tr("Model")
            // A chosen model the list does not have shows as itself.
            model: AssistantHelpers.modelChoices(root.agent, Assistant.askModel).map(choice => ({ value: choice.value,
                label: choice.value === "default" ? I18n.tr("Default") : choice.label,
                spoken: choice.value === "default" ? I18n.format("%1's own", [Assistant.askAgentLabel])
                    : choice.unknown ? choice.label + ", " + I18n.tr("Not in the list") : choice.label }))
            current: Assistant.askModel === "" ? "default" : Assistant.askModel
            onChosen: value => Assistant.modelOverride = value
        }
    }

    Setting {
        visible: root.effortChoices.length > 0
        name: I18n.tr("Effort")

        SegmentedChoice {
            segmentName: "assistantEffort_"
            accessibleName: I18n.tr("Effort")
            model: root.effortChoices.map(choice => ({ value: choice.value, label: I18n.tr(choice.short),
                spoken: I18n.format("%1 effort", [I18n.tr(choice.label)]) }))
            current: Assistant.askEffort === "" ? "default" : Assistant.askEffort
            onChosen: value => Assistant.effortOverride = value
        }
    }

    // Codex only: quicker answers use the plan's limits faster.
    Setting {
        visible: root.agent === "codex" && Assistant.fastAvailable
        name: I18n.tr("Speed")

        SegmentedChoice {
            segmentName: "assistantFast_"
            accessibleName: I18n.tr("Speed")
            model: [{ value: false, label: I18n.tr("Normal") },
                { value: true, label: I18n.tr("Fast"), spoken: I18n.tr("Fast") + ": "
                    + I18n.tr("Quicker answers; uses your plan's limits faster") }]
            current: Assistant.askFast
            onChosen: value => Assistant.fastOverride = value ? 1 : 0
        }
    }

    Item {
        width: parent.width
        height: Math.max(note.implicitHeight, more.implicitHeight) + Theme.scaled(8)

        Text {
            id: note
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(5)
            anchors.right: more.left
            anchors.rightMargin: Theme.scaled(8)
            anchors.verticalCenter: parent.verticalCenter
            text: root.agent === "codex" && Assistant.askFast ? I18n.tr("Quicker answers; uses your plan's limits faster")
                : I18n.tr("Only for this conversation")
            wrapMode: Text.WordWrap
            color: Theme.textMid
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
        }

        LinkText {
            id: more
            objectName: "assistantDefaults"
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(6)
            anchors.verticalCenter: parent.verticalCenter
            text: I18n.tr("Change the default")
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightSemibold
            onClicked: {
                const screen = Assistant.screenName;
                Assistant.hide();
                Settings.showPanel("assistant", screen);
            }
        }
    }

    // The longest name before a choice, so all of them line up after it.
    readonly property real nameRoom: Math.max(Theme.scaled(62), Theme.scaled(14) + Math.ceil(Math.max(
        names.advanceWidth(I18n.tr("Model")), names.advanceWidth(I18n.tr("Effort")), names.advanceWidth(I18n.tr("Speed")))))

    FontMetrics {
        id: names
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        font.weight: Theme.weightSemibold
    }

    // A choice and its name before it; above it where there is no room.
    component Setting: Item {
        id: setting
        property string name: ""
        default property alias control: holder.data
        readonly property bool under: root.width < Theme.scaled(330)
        width: root.width
        height: visible ? holder.height + (under ? title.implicitHeight + Theme.scaled(3) : 0) : 0

        Text {
            id: title
            x: Theme.scaled(5)
            y: setting.under ? 0 : (setting.height - implicitHeight) / 2
            text: setting.name
            color: Theme.textDim
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightSemibold
        }

        Item {
            id: holder
            x: setting.under ? 0 : root.nameRoom
            y: setting.under ? title.implicitHeight + Theme.scaled(3) : 0
            width: setting.width - x
            height: childrenRect.height
        }
    }
}
