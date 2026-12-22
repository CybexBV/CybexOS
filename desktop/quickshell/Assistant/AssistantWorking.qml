pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/AssistantHelpers.js" as AssistantHelpers
import "../Common/AssistantTurnViews.js" as AssistantTurnViews

// The pill while the agent works: what it is doing right now, how long it
// has taken and Stop, and under it the latest lines of the answer as it
// streams in. Anything it needs a decision on stacks underneath; the turn
// does not continue until it is answered.
//
// Under it, another question can be asked meanwhile (docs/assistant.md): it
// is answered alongside, looking only, and one that needs a change waits as
// "Up next" until the current one is done.
AssistantSurface {
    id: root
    objectName: "assistantWorking"

    readonly property var turn: Assistant.turn
    readonly property var side: Assistant.side
    readonly property var queued: Assistant.queue
    // Software now owns the install. Its card already provides progress
    // and minimise controls. Stopping the agent cannot cancel the worker.
    readonly property bool alone: !side && !queued
    readonly property bool singleInstall: alone && !!turn && !!turn.installs && turn.installs.length === 1
        && AssistantHelpers.appWorking(turn) && !Assistant.waiting
    readonly property bool singleReview: alone && Assistant.approvals.length === 1
        && Assistant.approvals[0].kind === "install" && !(turn.installs || []).length
    property bool expanded: false
    onSingleInstallChanged: if (!singleInstall) expanded = false
    readonly property bool showAside: expanded || Assistant.asideDraft !== "" || Assistant.asideAttachments.length > 0
    // Room for the side answer, which scrolls within it.
    property real room: 400
    padding: Theme.scaled(14)

    DropArea {
        parent: root
        anchors.fill: parent
        keys: ["text/uri-list"]
        onDropped: drop => {
            if (drop.hasUrls) {
                Assistant.attachUrls(drop.urls);
                drop.accept();
            }
        }
    }

    function focusInput() {
        if (!visible)
            return;
        if (Assistant.waiting || !asideInput.visible)
            root.forceActiveFocus();
        else
            asideInput.forceActiveFocus();
    }

    Connections {
        target: Assistant

        function onFocusComposer() {
            Qt.callLater(root.focusInput);
        }

        // The field's words live in Assistant (asideDraft): Ask Cybex puts its
        // question there, a question the service refused comes back there,
        // and they outlast this box.
        function onAsideDraftChanged() {
            if (asideInput.text !== Assistant.asideDraft) {
                asideInput.text = Assistant.asideDraft;
                asideInput.cursorPosition = asideInput.length;
            }
        }
    }

    Item {
        id: header
        visible: !root.singleInstall && !root.singleReview && !Assistant.appOnly
        width: parent.width
        height: Theme.scaled(32)

        Item {
            id: spinner
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(4)
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.iconMedium
            height: Theme.iconMedium

            Sym {
                anchors.fill: parent
                visible: !Assistant.waiting
                name: "progress_activity"
                size: Theme.iconMedium
                color: Theme.accentText

                RotationAnimator on rotation {
                    running: !Assistant.waiting && header.visible && !Theme.reducedMotion
                    from: 0
                    to: 360
                    duration: Theme.turn
                    loops: Animation.Infinite
                }
            }

            // Its own glyph: a stopped spinner would leave it tilted.
            Sym {
                anchors.fill: parent
                visible: Assistant.waiting
                name: "priority_high"
                size: Theme.iconMedium
                color: Theme.amber
            }
        }

        AnimatedText {
            anchors.left: spinner.right
            anchors.leftMargin: Theme.scaled(10)
            anchors.right: elapsed.left
            anchors.rightMargin: Theme.scaled(8)
            anchors.verticalCenter: parent.verticalCenter
            text: Assistant.waiting ? I18n.tr("Needs your answer")
                : root.turn && root.turn.step ? I18n.tr(root.turn.step) : I18n.tr("Thinking")
            elide: Text.ElideRight
            color: Theme.textHi
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
        }

        Text {
            id: elapsed
            anchors.right: historyButton.left
            anchors.rightMargin: Theme.scaled(6)
            anchors.verticalCenter: parent.verticalCenter
            text: root.turn ? AssistantHelpers.elapsedLabel(Assistant.now - root.turn.startedAt) : ""
            color: Theme.textLow
            font.family: Theme.fontNumeric
            font.pixelSize: Theme.typography.metadata
            font.features: Theme.tabularNumberFeatures
        }

        // Other conversations can be read while this one works.
        AssistantButton {
            id: historyButton
            anchors.right: minimiseButton.left
            anchors.rightMargin: Theme.scaled(4)
            anchors.verticalCenter: parent.verticalCenter
            glyph: "history"
            accessibleName: I18n.tr("History")
            color: "transparent"
            controlHeight: Theme.scaled(28)
            onTriggered: Assistant.openHistory()
        }

        AssistantButton {
            id: minimiseButton
            objectName: "assistantMinimise"
            anchors.right: stopButton.left
            anchors.rightMargin: Theme.scaled(4)
            anchors.verticalCenter: parent.verticalCenter
            glyph: "remove"
            accessibleName: I18n.tr("Minimise to the clock")
            color: "transparent"
            controlHeight: Theme.scaled(28)
            onTriggered: Assistant.hide()
        }

        AssistantButton {
            id: stopButton
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            label: I18n.tr("Stop")
            glyph: "stop"
            danger: true
            controlHeight: Theme.scaled(28)
            onTriggered: Assistant.stop()
        }
    }

    // Living cyan-blue silk ribbon while Ask Cybex thinks and streams so the
    // signature futuristic wave appears during typed turns too, stopping at
    // 0 fps once hidden, waiting or idle.
    AssistantVisualizer {
        id: thinkingRibbon
        x: -root.padding + 1
        width: parent.width + root.padding * 2 - 2
        height: visible ? Theme.scaled(36) : 0
        visible: header.visible && !Assistant.waiting && root.visible && Theme.opticalEffects
        level: 0.34
        running: visible
    }

    // Keep Stop and Minimise available even when app permissions, a second
    // question or several approvals need more than the remaining height.
    Flickable {
        id: tasks
        width: parent.width
        height: Math.min(contentHeight, Math.max(0, root.room - root.padding * 2
            - (header.visible ? header.height + root.spacing : 0)
            - (thinkingRibbon.visible ? thinkingRibbon.height + root.spacing : 0)))
        // Children determine contentHeight and inherit visibility. Hiding
        // at zero would prevent the first streamed line from appearing.
        contentWidth: width
        contentHeight: taskList.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height

        Column {
            id: taskList
            width: tasks.width
            spacing: root.spacing

            // ---- streaming answer --------------------------------------------------
            // The answer as it streams in, under the step and lined up with it: plain
            // text (AssistantTurnViews.streamTail), its newest line at the foot and
            // older ones fading out at the top. It grows a line at a time up to a
            // few lines, a share of the box's room, so the pill never jumps far.
            Item {
                id: stream
                objectName: "assistantStream"
                // Only the answer's end is read, not the whole of it on every few
                // words (the cut it makes is the same). Hidden, nothing is worked out.
                readonly property string tail: root.turn && !Assistant.waiting && !root.singleInstall && root.visible
                    ? AssistantTurnViews.streamTail(root.turn.text
                        ? String(root.turn.text).slice(-4 * AssistantTurnViews.STREAM_TAIL) : "") : ""
                readonly property real lineHeight: Math.ceil(streamText.font.pixelSize * 1.35)
                readonly property real cap: Math.max(lineHeight * 2, Math.min(lineHeight * 5, root.room * 0.3))
                readonly property real inset: Theme.scaled(4) + Theme.iconMedium + Theme.scaled(10)
                width: parent.width
                visible: tail !== ""
                height: visible ? Math.min(streamText.implicitHeight, cap) : 0
                clip: true
                Accessible.role: Accessible.StaticText
                Accessible.name: tail

                Behavior on height {
                    enabled: !Theme.reducedMotion
                    NumberAnimation { duration: Theme.brief; easing.type: Easing.OutCubic }
                }

                Text {
                    id: streamText
                    x: stream.inset
                    y: stream.height - implicitHeight
                    width: stream.width - stream.inset - Theme.scaled(8)
                    text: stream.tail
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    lineHeight: 1.1
                    color: Theme.textMid
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                }

                // Cut lines fade into the card's colour at this height.
                Rectangle {
                    id: streamFade
                    readonly property real along: Math.min(1, (root.padding + stream.y) / Math.max(1, root.height))
                    readonly property color ink: Qt.rgba(root.topFill.r + (root.fill.r - root.topFill.r) * along,
                        root.topFill.g + (root.fill.g - root.topFill.g) * along,
                        root.topFill.b + (root.fill.b - root.topFill.b) * along, 1)
                    width: parent.width
                    height: stream.lineHeight
                    visible: streamText.implicitHeight > stream.height + 1
                    gradient: Gradient {
                        GradientStop { position: 0; color: streamFade.ink }
                        GradientStop { position: 1; color: Qt.rgba(streamFade.ink.r, streamFade.ink.g, streamFade.ink.b, 0) }
                    }
                }
            }

            Repeater {
                model: Assistant.approvals

                delegate: AssistantApproval {
                    required property var modelData
                    width: root.width - root.padding * 2
                    radius: root.innerRadius
                    flat: root.singleReview
                    approval: modelData
                }
            }

            Repeater {
                model: root.turn && root.turn.installs ? root.turn.installs : []
                delegate: AssistantChangesInstall {
                    required property var modelData
                    width: root.width - root.padding * 2
                    flat: root.singleInstall
                    offerAside: root.singleInstall && Assistant.canAskAside && !root.showAside
                    onAskAside: {
                        Assistant.focusRequested = true;
                        root.expanded = true;
                        Qt.callLater(root.focusInput);
                    }
                    install: modelData
                    turnId: root.turn ? root.turn.id : ""
                }
            }

            // ---- asked meanwhile -----------------------------------------------------------
            Column {
                width: parent.width
                visible: root.side !== null
                spacing: Theme.scaled(6)

                Rectangle {
                    anchors.right: parent.right
                    width: Math.min(parent.width * 0.85, sideQuestion.implicitWidth + Theme.scaled(20))
                    height: sideQuestion.implicitHeight + Theme.scaled(12)
                    radius: Theme.assistantPopupRadius
                    bottomRightRadius: Theme.assistantPointRadius
                    color: Theme.chip

                    Text {
                        id: sideQuestion
                        x: Theme.scaled(10)
                        y: Theme.scaled(6)
                        width: Math.min(implicitWidth, root.width * 0.85 - Theme.scaled(36))
                        text: root.side ? root.side.prompt || "" : ""
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        color: Theme.textHi
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                    }
                }

                Item {
                    width: parent.width
                    height: Theme.scaled(22)

                    Rectangle {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        width: badge.implicitWidth + Theme.scaled(12)
                        height: Theme.scaled(20)
                        radius: height / 2
                        color: Theme.chip

                        Text {
                            id: badge
                            anchors.centerIn: parent
                            text: Assistant.sideBusy ? I18n.tr("Looking, alongside…")
                                : root.side && root.side.needsChange ? I18n.tr("Answered alongside · needs a change")
                                : I18n.tr("Answered alongside · only looked")
                            color: Theme.textMid
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.metadata
                            font.weight: Theme.weightSemibold
                        }
                    }

                    Row {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Theme.scaled(2)

                        AssistantButton {
                            visible: Assistant.sideBusy
                            label: I18n.tr("Stop")
                            controlHeight: Theme.scaled(22)
                            color: "transparent"
                            onTriggered: Assistant.stopSide()
                        }
                        AssistantButton {
                            visible: !Assistant.sideBusy
                            glyph: "close"
                            accessibleName: I18n.tr("Dismiss this answer")
                            controlHeight: Theme.scaled(22)
                            color: "transparent"
                            onTriggered: Assistant.dismissSide()
                        }
                    }
                }

                Flickable {
                    id: sideFlick
                    width: parent.width
                    height: Math.min(sideAnswer.implicitHeight, Math.max(Theme.scaled(80), root.room * 0.45))
                    contentWidth: width
                    contentHeight: sideAnswer.implicitHeight
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    interactive: contentHeight > height
                    visible: sideAnswer.text !== ""

                    AssistantMarkdown {
                        id: sideAnswer
                        width: sideFlick.width
                        blockRadius: root.innerRadius
                        plain: root.side !== null && root.side.status === "failed"
                        text: !root.side ? "" : root.side.status === "failed" ? root.side.error || ""
                            : root.side.text || ""
                        color: root.side && root.side.status === "failed" ? Theme.redText : Theme.textHi
                    }
                }
            }

            // ---- up next ------------------------------------------------------------------------
            Rectangle {
                width: parent.width
                visible: root.queued !== null
                height: visible ? queueColumn.implicitHeight + Theme.scaled(14) : 0
                radius: root.innerRadius
                color: "transparent"
                border.width: 1
                border.color: Theme.hairline

                Column {
                    id: queueColumn
                    x: Theme.scaled(10)
                    y: Theme.scaled(7)
                    width: parent.width - Theme.scaled(20) - queueActions.width
                    spacing: Theme.scaled(2)

                    Text {
                        width: parent.width
                        text: root.queued ? I18n.format("Up next · %1", [root.queued.text]) : ""
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        color: Theme.textHi
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                    }
                    Text {
                        width: parent.width
                        text: root.queued && root.queued.reason === "change"
                            ? I18n.tr("It changes something, so it waits for the current question.")
                            : I18n.tr("Queued until the current task finishes.")
                        wrapMode: Text.WordWrap
                        color: Theme.textFaint
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                    }
                }

                Row {
                    id: queueActions
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.scaled(4)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Theme.scaled(2)

                    AssistantButton {
                        label: confirmRun ? I18n.tr("Stop the current one?") : I18n.tr("Run now")
                        property bool confirmRun: false
                        controlHeight: Theme.scaled(24)
                        color: confirmRun ? Theme.redBgSoft : "transparent"
                        danger: confirmRun
                        onTriggered: {
                            if (confirmRun) {
                                confirmRun = false;
                                Assistant.runQueuedNow();
                            } else {
                                confirmRun = true;
                            }
                        }
                    }
                    AssistantButton {
                        glyph: "close"
                        accessibleName: I18n.tr("Remove the waiting question")
                        controlHeight: Theme.scaled(24)
                        color: "transparent"
                        onTriggered: Assistant.removeQueued()
                    }
                }
            }

            // ---- ask something else ---------------------------------------------------------------
            // What Ask Cybex attached to it, above the field, as the composer's are.
            AssistantAttachments {
                objectName: "assistantAsideAttachments"
                width: parent.width
                blockRadius: root.innerRadius
                items: Assistant.asideAttachments
                withScreen: false
                remove: id => Assistant.removeAsideAttachment(id)
                visible: hasAny && Assistant.canAskAside
            }

            Rectangle {
                width: parent.width
                visible: Assistant.canAskAside && (!root.singleInstall || root.showAside)
                height: visible ? Math.max(Theme.scaled(38), asideInput.contentHeight + Theme.scaled(14)) : 0
                radius: root.innerRadius
                color: Theme.well
                border.width: 1
                border.color: asideInput.activeFocus ? Theme.accent : Theme.hairline

                TextEdit {
                    id: asideInput
                    objectName: "assistantAsideInput"
                    anchors.left: parent.left
                    anchors.leftMargin: Theme.scaled(10)
                    anchors.right: asideSend.left
                    anchors.rightMargin: Theme.scaled(6)
                    anchors.verticalCenter: parent.verticalCenter
                    wrapMode: TextEdit.Wrap
                    color: Theme.textHi
                    selectionColor: Theme.accentSoft
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.control
                    Accessible.name: I18n.tr("Ask another question")
                    Component.onCompleted: text = Assistant.asideDraft
                    onTextChanged: {
                        if (Assistant.asideDraft !== text)
                            Assistant.asideDraft = text;
                    }
                    onActiveFocusChanged: {
                        if (activeFocus)
                            Assistant.focusRequested = true;
                    }
                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            root.sendAside();
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Escape) {
                            Assistant.focusRequested = false;
                            Assistant.workingOpen = false;
                            event.accepted = true;
                        }
                    }

                    Text {
                        visible: asideInput.text === ""
                        width: parent.width
                        text: I18n.tr("Ask something else…")
                        elide: Text.ElideRight
                        color: Theme.textFaint
                        font: asideInput.font
                    }
                }

                AssistantButton {
                    id: asideSend
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.scaled(5)
                    anchors.verticalCenter: parent.verticalCenter
                    visible: asideInput.text.trim() !== ""
                    glyph: "send"
                    primary: true
                    controlHeight: Theme.scaled(26)
                    accessibleName: I18n.tr("Send")
                    onTriggered: root.sendAside()
                }
            }

            Text {
                width: parent.width
                visible: Assistant.notice !== ""
                text: Assistant.notice
                wrapMode: Text.WordWrap
                color: Theme.textMid
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
            }
        }
    }

    function sendAside() {
        const text = asideInput.text.trim();
        if (text === "")
            return;
        asideInput.text = "";
        // A new question of its own: alongside, or up next.
        Assistant.send(text, true);
    }
}
