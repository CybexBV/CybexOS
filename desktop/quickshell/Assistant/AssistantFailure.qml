import QtQuick
import "../Common"
import "../Common/AssistantHelpers.js" as AssistantHelpers
import "../Popovers"

// An answer that did not come, as a soft red card: whose it was, the agent's
// own message, and what helps: signing in again or starting the service when
// that is the matter, else the same question again, or changed first. Only
// the latest failure offers any of it; an older one is history.
AssistantTile {
    id: root

    // The failed turn: its error, its errorKind and, for the reply's, its agent.
    property var answer: null
    // A conversation's turns leave their agent to the conversation.
    property string agent: answer ? answer.agent || "" : ""
    property bool latest: true
    property string retryName: "assistantRetry"
    property string editName: "assistantEditQuestion"
    readonly property string kind: answer ? answer.errorKind || "" : ""
    readonly property var fixAction: latest && answer ? AssistantHelpers.errorAction(kind, agent) : null
    signal retried()
    signal edited()

    color: Theme.redBgSoft
    border.width: 0
    spacing: Theme.scaled(3)

    Text {
        width: parent.width
        text: Assistant.failureTitle(root.kind, root.agent)
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: Theme.textHi
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.title
        font.weight: Theme.weightSemibold
    }

    Text {
        width: parent.width
        text: root.answer ? root.answer.error || I18n.tr("Something went wrong.") : ""
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: Theme.textMid
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.control
    }

    Item {
        width: 1
        height: Theme.scaled(6)
        visible: root.latest
    }

    AssistantChoices {
        visible: root.latest

        PanelButton {
            objectName: "assistantFix"
            visible: root.fixAction !== null
            height: Theme.scaled(31)
            primary: true
            label: root.kind === "auth" ? I18n.tr("Sign in")
                : root.kind === "missing" ? I18n.tr("Assistant settings")
                : I18n.tr("Start the assistant")
            onTriggered: Assistant.fix(root.kind, root.agent)
        }

        PanelButton {
            objectName: root.retryName
            height: Theme.scaled(31)
            primary: root.fixAction === null
            label: I18n.tr("Try again")
            accessibleName: I18n.tr("Ask the same question again, with the same model. Attached images are not sent again.")
            enabled: Assistant.connected && !Assistant.busy
            onTriggered: root.retried()
        }

        PanelButton {
            objectName: root.editName
            height: Theme.scaled(31)
            label: I18n.tr("Change the question")
            onTriggered: root.edited()
        }
    }
}
