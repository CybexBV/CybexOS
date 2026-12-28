import QtQuick
import "../Common"

// The answer that just came, under the question it answers
// (AssistantExchange). It stays until closed; the panel's line answers it
// right there, in the same conversation.
AssistantScroller {
    id: root

    property string stepsOf: ""
    readonly property string turnId: Assistant.turn ? Assistant.turn.id || "" : ""
    signal stepsRequested(var turn)
    signal edited()

    objectName: "assistantReply"

    onTurnIdChanged: toTop()
    // Shown, the line is this conversation's draft again; hidden (the panel
    // closed, the list open), it keeps its words for when it is back.
    onVisibleChanged: {
        if (visible)
            Assistant.followReply();
    }
    // The panel builds the reply the first time it opens, already shown.
    Component.onCompleted: {
        if (visible)
            Assistant.followReply();
    }

    AssistantExchange {
        width: parent.width
        turn: Assistant.turn
        live: true
        resumable: Assistant.turn !== null && Assistant.turn.resumable === true
        stepsOf: root.stepsOf
        onStepsRequested: turn => root.stepsRequested(turn)
        onRetried: Assistant.retry()
        onEdited: {
            Assistant.editQuestion();
            root.edited();
        }
    }
}
