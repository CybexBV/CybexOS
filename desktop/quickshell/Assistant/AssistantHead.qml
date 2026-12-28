pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/AssistantHelpers.js" as AssistantHelpers
import "../Popovers/Drawer"

// The panel's first line: where the orb rests, what is going on in words, and
// the few things that are always possible there. It says the same thing the
// orb shows, so nothing under it needs a title of its own.
Item {
    id: root

    // What the panel shows (AssistantPanel).
    property string view: ""
    // The middle of the orb's place, and how large it is there.
    readonly property real spot: Theme.scaled(34)
    readonly property real spotX: Theme.scaled(2) + spot / 2
    readonly property real spotY: height / 2
    readonly property bool talking: view === "talk"

    readonly property var turn: Assistant.turn
    // The newest question of the conversation in view, from History.
    readonly property var last: {
        const turns = Assistant.thread ? Assistant.thread.turns || [] : [];
        return turns.length > 0 ? turns[turns.length - 1] : null;
    }
    readonly property var window: Assistant.attachments.find(item => item.kind === "window") ?? null
    readonly property int found: Assistant.historyRows.length

    height: Theme.scaled(39)

    // The conversation's name: its first question.
    function nameOf(turn) {
        if (!turn)
            return "";
        const row = Assistant.conversations.find(entry => entry.id === turn.conversation);
        return row ? row.title || turn.prompt || "" : turn.prompt || "";
    }

    // "Claude Code · 8 s"
    function answered(agent, turn) {
        const parts = [AssistantHelpers.AGENT_LABELS[agent] || agent || ""];
        if (turn && turn.finishedAt > 0)
            parts.push(AssistantHelpers.elapsedLabel(turn.finishedAt - turn.startedAt));
        return parts.filter(part => part !== "").join(" · ");
    }

    // What waits for the person, as the question it is.
    readonly property string choice: {
        const waiting = Assistant.approvals;
        if (waiting.length !== 1)
            return I18n.tr("It needs your answer");
        if (waiting[0].kind !== "install")
            return I18n.tr("Allow this?");
        const app = waiting[0].app || {};
        return I18n.format("Install %1?", [app.name || app.id || ""]);
    }

    readonly property string title: {
        switch (view) {
        case "talk": return Assistant.transcribing ? I18n.tr("Transcribing…") : I18n.tr("Listening");
        case "history": return I18n.tr("Conversations");
        case "setup": return I18n.tr("Who should answer?");
        case "thread": return Assistant.continuingRow ? Assistant.continuingRow.title || ""
            : Assistant.thread ? Assistant.thread.title || "" : "";
        case "reply": return turn && turn.status === "failed" ? I18n.tr("That didn't work") : nameOf(turn);
        case "work": return Assistant.waiting ? choice
            : turn && Assistant.busy && turn.step ? I18n.tr(turn.step) : I18n.tr("Thinking");
        }
        return I18n.tr("Ask Cybex");
    }

    readonly property string detail: {
        switch (view) {
        case "talk": return Assistant.transcribing ? ""
            : Assistant.voiceLatched || Assistant.talkShortcut === ""
                ? I18n.format("Press Enter to ask %1", [Assistant.askAgentLabel])
            : I18n.format("Let go of %1 to ask %2", [Assistant.talkShortcut, Assistant.askAgentLabel]);
        case "history": return Assistant.historyQuery.trim() !== ""
                ? (found === 1 ? I18n.tr("1 found") : I18n.format("%1 found", [found]))
            : Assistant.conversations.length === 0 ? I18n.tr("Kept on this computer")
            : Assistant.conversations.length === 1 ? I18n.tr("1 kept on this computer")
            : I18n.format("%1 kept on this computer", [Assistant.conversations.length]);
        case "setup": return I18n.tr("Ask Cybex uses an account you have");
        case "thread": return answered(Assistant.askAgent, last);
        case "reply": return answered(turn ? turn.agent : "", turn);
        case "work": return Assistant.waiting ? I18n.tr("It waits for you")
            : !Assistant.busy ? "" : [nameOf(turn), turn ? AssistantHelpers.elapsedLabel(Assistant.now - turn.startedAt) : ""]
                .filter(part => part !== "").join(" · ");
        }
        return !Assistant.connected ? I18n.tr("The assistant service is not running.")
            : Assistant.screenAttached ? I18n.format("%1 answers, and sees your screen", [Assistant.askAgentLabel])
            : window && window.app ? I18n.format("%1 answers, and sees %2", [Assistant.askAgentLabel, window.app])
            : I18n.format("%1 answers", [Assistant.askAgentLabel]);
    }

    Column {
        anchors.left: parent.left
        anchors.leftMargin: root.talking ? Theme.scaled(5) : Theme.scaled(2) + root.spot + Theme.scaled(10)
        anchors.right: buttons.left
        anchors.rightMargin: Theme.scaled(8)
        anchors.verticalCenter: parent.verticalCenter

        AnimatedText {
            objectName: "assistantTitle"
            width: parent.width
            text: root.title
            // Only a step gives way to the next: another view is another title.
            animateChange: root.view === "work"
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: Theme.textHi
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.heading
            font.weight: Theme.weightSemibold
            Accessible.role: Accessible.Heading
            Accessible.name: root.title
        }

        Text {
            objectName: "assistantDetail"
            width: parent.width
            visible: text !== ""
            text: root.detail
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: Theme.textMid
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.features: Theme.tabularNumberFeatures
        }
    }

    Row {
        id: buttons
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.scaled(5)

        HeadButton {
            objectName: "assistantNewButton"
            visible: root.view === "thread" || root.view === "reply"
            glyph: "add"
            accessibleName: I18n.tr("New question")
            onClicked: Assistant.newConversation()
        }

        HeadButton {
            objectName: "assistantClearButton"
            visible: root.view === "history" && Assistant.conversations.length > 0
            glyph: "delete"
            accessibleName: I18n.tr("Clear history…")
            held: Assistant.confirmingClear
            onClicked: Assistant.confirmingClear = !Assistant.confirmingClear
        }

        HeadButton {
            objectName: "assistantBackButton"
            visible: root.view === "history"
            glyph: "arrow_back"
            accessibleName: I18n.tr("Back")
            onClicked: Assistant.backFromHistory()
        }

        HeadButton {
            objectName: "assistantHistoryButton"
            visible: Assistant.connected && ["start", "thread", "work", "reply"].indexOf(root.view) !== -1
            glyph: "history"
            accessibleName: I18n.tr("Conversations")
            onClicked: Assistant.openHistory()
        }

        // The work goes on in the menubar's clock.
        HeadButton {
            objectName: "assistantMinimise"
            visible: root.view === "work" && !Assistant.waiting
            glyph: "remove"
            accessibleName: I18n.tr("Put it in the clock")
            onClicked: Assistant.hide()
        }

        HeadButton {
            objectName: "assistantClose"
            visible: root.view !== "work" || Assistant.waiting
            glyph: "close"
            accessibleName: root.talking ? I18n.tr("Cancel the recording") : I18n.tr("Close")
            onClicked: {
                if (root.talking)
                    Assistant.cancelListening();
                else
                    Assistant.hide();
            }
        }
    }
}
