pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/AssistantTurnViews.js" as AssistantTurnViews
import "../Popovers"

// While a question runs: the question, what was done for it so far with the
// step at hand turning, and the answer's latest lines as they come in. A
// decision it waits for, or an app being installed, takes the steps' place:
// nothing goes on until it is answered.
//
// Another question can be asked meanwhile in the panel's line
// (docs/assistant.md): it is answered alongside, looking only, and shows
// under this one; one that needs a change waits as "Up next" until the
// current one is done.
AssistantScroller {
    id: root
    objectName: "assistantWorking"

    readonly property var turn: Assistant.busy ? Assistant.turn : null
    readonly property var side: Assistant.busy ? Assistant.side : null
    readonly property var queued: Assistant.busy ? Assistant.queue : null
    readonly property var installs: turn && turn.installs ? turn.installs : []
    readonly property var approvals: Assistant.busy ? Assistant.approvals : []
    // An app is being installed: its card says how far it is.
    readonly property bool installing: installs.some(item => item.state === "installing" || item.state === "removing")
        && !Assistant.waiting
    // The service writes a step down as it starts, so the last one is what
    // happens now, except while it thinks.
    readonly property bool thinking: !turn || (turn.stepKind || "think") === "think"
    readonly property var done: {
        const steps = turn && turn.steps ? turn.steps : [];
        return thinking || Assistant.waiting ? steps : steps.slice(0, -1);
    }
    readonly property int shownSteps: 5
    readonly property int earlier: Math.max(0, done.length - shownSteps)

    follows: true
    spacing: Theme.controlGap

    // The step at hand turns in step with the orb (AssistantLight), at half
    // the screen's pace: each frame draws the glass behind the panel again.
    property real turned: 0
    Timer {
        interval: 33
        repeat: true
        running: root.visible && progress.visible && !Theme.reducedMotion
        onTriggered: root.turned = (root.turned + 360 * interval / Theme.turn) % 360
    }

    AssistantBubble {
        width: parent.width
        words: root.turn ? root.turn.prompt || "" : Assistant.asking
        most: 3
    }

    // ---- what it does ---------------------------------------------------------
    AssistantTile {
        id: progress
        objectName: "assistantProgress"
        visible: !Assistant.waiting && !root.installing
        height: visible ? implicitHeight : 0
        topInset: Theme.scaled(6)

        Text {
            width: parent.width
            height: visible ? Theme.scaled(24) : 0
            visible: root.earlier > 0
            verticalAlignment: Text.AlignVCenter
            text: root.earlier === 1 ? I18n.tr("1 earlier step") : I18n.format("%1 earlier steps", [root.earlier])
            color: Theme.textDim
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
        }

        Repeater {
            model: root.visible && !Assistant.waiting ? root.done.slice(-root.shownSteps) : []

            delegate: Step {
                required property var modelData
                label: I18n.tr(modelData.label || "")
                detail: modelData.detail || ""
                finished: true
            }
        }

        Step {
            label: root.turn && root.turn.step ? I18n.tr(root.turn.step) : I18n.tr("Thinking")
        }
    }

    component Step: Item {
        id: step
        property string label: ""
        property string detail: ""
        property bool finished: false

        width: parent ? parent.width : 0
        height: Theme.scaled(27)

        Item {
            id: mark
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.scaled(16, Theme.typeScale)
            height: width

            Sym {
                anchors.fill: parent
                name: step.finished ? "check" : "progress_activity"
                size: mark.width
                color: step.finished ? Theme.ok : Theme.accentText

                rotation: step.finished ? 0 : root.turned
            }
        }

        Text {
            id: words
            anchors.left: mark.right
            anchors.leftMargin: Theme.scaled(9)
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, (step.width - x) * (step.detail !== "" ? 0.62 : 1))
            text: step.label
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: step.finished ? Theme.textMid : Theme.textHi
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.control
            font.weight: step.finished ? Theme.weightMedium : Theme.weightSemibold
        }

        Text {
            anchors.left: words.right
            anchors.leftMargin: Theme.scaled(9)
            anchors.right: parent.right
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

    // ---- the answer as it comes in -----------------------------------------------------
    // Plain text (AssistantTurnViews.streamTail), its newest line at the foot
    // and older ones gone at the top. It grows a line at a time up to a few
    // lines, so the panel never jumps far.
    Item {
        id: stream
        objectName: "assistantStream"
        // Only the answer's end is read, not the whole of it on every few
        // words (the cut it makes is the same). Hidden, nothing is worked out.
        readonly property string tail: root.turn && !Assistant.waiting && !root.installing && root.visible
            ? AssistantTurnViews.streamTail(root.turn.text
                ? String(root.turn.text).slice(-4 * AssistantTurnViews.STREAM_TAIL) : "") : ""
        readonly property real cap: 5 * lines.lineSpacing
        x: Theme.scaled(5)
        width: parent.width - Theme.scaled(10)
        visible: tail !== ""
        height: visible ? Math.min(streamText.implicitHeight, cap) : 0
        clip: true
        Accessible.role: Accessible.StaticText
        Accessible.name: tail

        FontMetrics {
            id: lines
            font: streamText.font
        }

        Text {
            id: streamText
            y: stream.height - implicitHeight
            width: stream.width
            text: stream.tail
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.textMid
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.control
        }
    }

    // ---- what it waits for ---------------------------------------------------------------
    Repeater {
        model: root.approvals

        delegate: AssistantApproval {
            required property var modelData
            approval: modelData
        }
    }

    Repeater {
        model: root.installs

        delegate: AssistantInstall {
            required property var modelData
            install: modelData
            turnId: root.turn ? root.turn.id : ""
        }
    }

    // ---- asked meanwhile -----------------------------------------------------------
    AssistantBubble {
        width: parent.width
        words: root.side ? root.side.prompt || "" : ""
        most: 3
    }

    AssistantTile {
        objectName: "assistantSide"
        visible: root.side !== null
        height: visible ? implicitHeight : 0
        spacing: Theme.scaled(5)
        topInset: Theme.scaled(8)

        Item {
            width: parent.width
            height: Theme.scaled(25)

            Text {
                anchors.left: parent.left
                anchors.right: sideAction.left
                anchors.rightMargin: Theme.scaled(8)
                anchors.verticalCenter: parent.verticalCenter
                text: Assistant.sideBusy ? I18n.tr("Looking, alongside…")
                    : root.side && root.side.needsChange ? I18n.tr("Answered alongside · needs a change")
                    : I18n.tr("Answered alongside · only looked")
                elide: Text.ElideRight
                color: Theme.textDim
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.weight: Theme.weightSemibold
            }

            PanelButton {
                id: sideAction
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                quiet: true
                label: Assistant.sideBusy ? I18n.tr("Stop") : ""
                glyph: Assistant.sideBusy ? "" : "close"
                accessibleName: Assistant.sideBusy ? I18n.tr("Stop this question") : I18n.tr("Dismiss this answer")
                onTriggered: {
                    if (Assistant.sideBusy)
                        Assistant.stopSide();
                    else
                        Assistant.dismissSide();
                }
            }
        }

        AssistantMarkdown {
            objectName: "assistantSideAnswer"
            width: parent.width
            visible: text !== ""
            plain: root.side !== null && root.side.status === "failed"
            text: !root.side || !root.visible ? "" : root.side.status === "failed" ? root.side.error || ""
                : root.side.text || ""
            color: root.side && root.side.status === "failed" ? Theme.redText : Theme.textHi
        }

        Item {
            width: 1
            height: Theme.scaled(3)
        }
    }

    // ---- up next ------------------------------------------------------------------------
    AssistantTile {
        objectName: "assistantQueue"
        visible: root.queued !== null
        height: visible ? implicitHeight : 0
        topInset: Theme.scaled(3)

        AssistantFact {
            glyph: "schedule"
            tint: Theme.accent
            label: root.queued ? root.queued.text || "" : ""
            detail: root.stopping ? I18n.tr("Stop the current one?")
                : root.queued && root.queued.reason === "change" ? I18n.tr("Up next: it changes something, so it waits")
                : I18n.tr("Up next")

            PanelButton {
                label: root.stopping ? I18n.tr("Stop it") : I18n.tr("Run now")
                danger: root.stopping
                onTriggered: {
                    if (root.stopping)
                        Assistant.runQueuedNow();
                    root.stopping = !root.stopping;
                }
            }

            PanelButton {
                objectName: "assistantQueueRemove"
                label: root.stopping ? I18n.tr("Cancel") : I18n.tr("Remove")
                accessibleName: root.stopping ? I18n.tr("Cancel") : I18n.tr("Remove the waiting question")
                onTriggered: {
                    if (root.stopping)
                        root.stopping = false;
                    else
                        Assistant.removeQueued();
                }
            }
        }
    }

    // Asked once whether the current question may be stopped.
    property bool stopping: false
    onQueuedChanged: stopping = false
}
