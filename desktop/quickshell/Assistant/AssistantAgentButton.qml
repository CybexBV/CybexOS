import QtQuick
import "../Common"
import "../Common/AssistantHelpers.js" as AssistantHelpers

// The answering agent's logo at the end of the line: who answers the next
// question, and the way to change that, its model and its effort
// (AssistantModelPicker). Codex's Fast, when on, wears a small bolt on the
// logo. Its name says all of it: "Codex · Terra · High effort · Fast".
AssistantLineButton {
    id: root

    objectName: "assistantModelButton"
    brand: AssistantHelpers.AGENT_ICONS[Assistant.askAgent] || ""
    glyph: brand === "" ? "smart_toy" : ""
    accessibleName: I18n.format("%1. Change the agent, model or effort.", [Assistant.askSummary])
    // The open tray shows all of it; the name would sit on top of it.
    tip: held ? "" : Assistant.askSummary

    Rectangle {
        visible: Assistant.askFast
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: Theme.scaled(3)
        width: Theme.scaled(12)
        height: width
        radius: width / 2
        color: Theme.accent

        Sym {
            anchors.centerIn: parent
            name: "bolt"
            size: Theme.scaled(9)
            color: Theme.textOnAccent
        }
    }
}
