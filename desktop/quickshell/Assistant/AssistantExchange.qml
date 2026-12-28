pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/AssistantTurnViews.js" as AssistantTurnViews
import "../Popovers"

// One question and its answer: the question's bubble, the answer led by its
// headline (AssistantMarkdown `lead`), or the red card when there is none,
// what it left behind (AssistantExtras) and one row of what can be done with
// it: the thing the answer is about, and quietly reading it out, copying it
// and going on in a terminal. "3 steps" at the end opens what the assistant
// did in the tray above the line.
//
// The latest answer (`live`) and every answer of a conversation opened from
// the list look the same; only the newest one can be asked again.
Column {
    id: root

    required property var turn
    // A conversation's turns leave their agent to the conversation.
    property string agent: turn ? turn.agent || "" : ""
    property bool latest: true
    // The answer that just came, with what it left behind.
    property bool live: false
    // The agent's session can be continued elsewhere.
    property bool resumable: false
    // Whose steps are out.
    property string stepsOf: ""

    readonly property string turnId: turn ? turn.id || "" : ""
    readonly property bool failed: turn !== null && turn.status === "failed"
    readonly property bool working: turn !== null && (turn.status === "running" || turn.status === "waiting")
    readonly property string answer: turn ? turn.text || "" : ""
    readonly property var installs: turn && turn.installs ? turn.installs : []
    // Software owns the result. A retry can reverse what the agent said
    // earlier. The original stays in the conversation, not above the new
    // result.
    readonly property bool confirmsInstall: live && installs.length === 1 && !!installs[0].app
        && (installs[0].attempts > 1 || installs[0].state === "undone"
            || answer.trim().replace(/[.!]$/, "") === I18n.format("%1 is ready", [installs[0].app.name]))
    readonly property bool contextLost: AssistantTurnViews.contextLost(turn)
    readonly property bool canCopy: !failed && !confirmsInstall && answer !== ""
    readonly property bool canSpeak: latest && Assistant.speechAvailable && canCopy
    readonly property bool canHandoff: latest && resumable && !failed
    // A stopped answer; a failed one has its own card.
    readonly property bool canRetry: latest && !failed && AssistantTurnViews.retryable(turn)
    readonly property int steps: turn && turn.steps ? turn.steps.length : 0
    readonly property bool suggests: live && extras.item !== null && (extras.item as AssistantExtras).suggestion !== null

    signal stepsRequested(var turn)
    signal retried()
    signal edited()

    spacing: Theme.scaled(8)

    AssistantBubble {
        width: root.width
        words: root.turn ? root.turn.prompt || "" : ""
        most: root.live ? 3 : 0
    }

    // The service could not pick the conversation up again and asked this one
    // afresh: the agent did not have the earlier messages.
    Row {
        objectName: root.live ? "assistantContextLost" : "assistantConversationContextLost"
        x: Theme.scaled(5)
        width: root.width - Theme.scaled(10)
        visible: root.contextLost
        spacing: Theme.scaled(7)

        Sym {
            id: lostGlyph
            y: Theme.scaled(1)
            name: "history"
            size: Theme.iconSmall
            color: Theme.amber
        }
        Text {
            width: parent.width - lostGlyph.width - parent.spacing
            text: I18n.tr("I lost track of our earlier messages, so I answered this one on its own.")
            wrapMode: Text.WordWrap
            color: Theme.textMid
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
        }
    }

    AssistantMarkdown {
        objectName: root.live ? "assistantAnswerBody" : ""
        x: Theme.scaled(5)
        width: root.width - Theme.scaled(10)
        visible: !root.failed && !root.working && !root.confirmsInstall && text !== ""
        outset: x
        lead: true
        // Hidden (while the next answer streams in, the panel shut), the
        // answer is not parsed and laid out on every word.
        text: !root.visible ? "" : root.turn && root.turn.status === "stopped" && root.answer === ""
            ? I18n.tr("Stopped.") : root.answer
        color: Theme.textHi
    }

    // Read in a conversation while it still runs: its answer is on its way.
    Text {
        x: Theme.scaled(5)
        visible: root.working
        text: I18n.tr("Working…")
        color: Theme.textMid
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.control
    }

    AssistantFailure {
        width: root.width
        visible: root.failed
        height: visible ? implicitHeight : 0
        answer: root.turn
        agent: root.agent
        latest: root.latest
        retryName: root.live ? "assistantRetry" : "assistantConversationRetry"
        editName: root.live ? "assistantEditQuestion" : "assistantConversationEdit"
        onRetried: root.retried()
        onEdited: root.edited()
    }

    Loader {
        id: extras
        width: root.width
        active: root.live
        visible: active && item !== null && (item as AssistantExtras).any
        sourceComponent: AssistantExtras {
            turn: root.turn
        }
    }

    // ---- what can be done with it ---------------------------------------------------
    Item {
        objectName: root.live ? "assistantReplyActions" : "assistantConversationActions"
        width: root.width
        visible: !root.working && (root.suggests || root.canRetry || root.canSpeak || root.canCopy && root.latest
            || root.canHandoff || root.steps > 0)
        height: visible ? Math.max(row.height, stepsButton.height) : 0

        // They wrap beside the steps rather than run into them.
        Flow {
            id: row
            width: parent.width - (stepsButton.visible ? stepsButton.width + Theme.scaled(6) : 0)
            spacing: Theme.scaled(3)

            PanelButton {
                objectName: "assistantShowSetting"
                visible: root.suggests
                height: Theme.scaled(27)
                primary: root.suggests && !(extras.item as AssistantExtras).acts
                label: I18n.tr("Show in Settings")
                onTriggered: {
                    const row = (extras.item as AssistantExtras).suggestion;
                    Assistant.hide();
                    Settings.showGuide(row, Assistant.screenName);
                }
            }

            PanelButton {
                objectName: root.live ? "assistantRetry" : "assistantConversationRetry"
                visible: root.canRetry
                height: Theme.scaled(27)
                primary: true
                label: I18n.tr("Try again")
                accessibleName: I18n.tr("Ask the same question again, with the same model. Attached images are not sent again.")
                enabled: Assistant.connected && !Assistant.busy
                onTriggered: root.retried()
            }

            PanelButton {
                objectName: root.live ? "assistantEditQuestion" : "assistantConversationEdit"
                visible: root.canRetry
                height: Theme.scaled(27)
                label: I18n.tr("Change the question")
                onTriggered: root.edited()
            }

            PanelButton {
                objectName: "assistantSpeak"
                visible: root.canSpeak
                height: Theme.scaled(27)
                quiet: true
                glyph: Assistant.speaking ? "stop" : "volume_up"
                accessibleName: Assistant.speaking ? I18n.tr("Stop reading") : I18n.tr("Read it out loud")
                onTriggered: {
                    if (Assistant.speaking)
                        Assistant.stopSpeaking();
                    else if (root.live)
                        Assistant.speak();
                    else
                        Assistant.speak(root.turn);
                }
            }

            PanelButton {
                id: copy
                property bool copied: false
                objectName: root.live ? "assistantCopyReply" : "assistantCopyAnswer"
                visible: root.canCopy && root.latest
                height: Theme.scaled(27)
                quiet: true
                glyph: copied ? "check" : "content_copy"
                accessibleName: copied ? I18n.tr("Copied") : I18n.tr("Copy the reply")
                onTriggered: {
                    if (root.live)
                        Assistant.copyReply();
                    else
                        Assistant.copyReply(root.turn);
                    copied = true;
                    copiedReset.restart();
                }

                Timer {
                    id: copiedReset
                    interval: Theme.seconds(1.6)
                    onTriggered: copy.copied = false
                }
            }

            PanelButton {
                objectName: "assistantHandoff"
                visible: root.canHandoff
                height: Theme.scaled(27)
                quiet: true
                glyph: "terminal"
                accessibleName: I18n.tr("Continue in a terminal")
                onTriggered: {
                    if (root.live)
                        Assistant.handoff();
                    else
                        Assistant.handoff(Assistant.continuing);
                }
            }
        }

        PanelButton {
            id: stepsButton
            readonly property bool out: root.stepsOf !== "" && root.stepsOf === root.turnId
            objectName: "assistantStepsToggle"
            anchors.right: parent.right
            visible: root.steps > 0
            height: Theme.scaled(27)
            quiet: true
            glyphLast: true
            glyph: out ? "expand_more" : "expand_less"
            label: root.steps === 1 ? I18n.tr("1 step") : I18n.format("%1 steps", [root.steps])
            accessibleName: out ? I18n.tr("Hide steps") : I18n.tr("Show steps")
            onTriggered: root.stepsRequested(root.turn)
        }
    }
}
