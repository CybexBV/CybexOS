pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/SettingsGuide.js" as Guide
import "../Common/SettingsSearchData.js" as SearchData
import "../Common/AssistantHelpers.js" as AssistantHelpers
import "../Common/AssistantTurnViews.js" as AssistantTurnViews

// The answer, under the question it answers (2026-11-26 redesign,
// docs/assistant.md). It stays until closed. The question keeps its own
// bubble on the right, whole up to three lines; the answer leads with its
// first sentence (AssistantMarkdown `lead`). What the turn left behind
// follows it in raised blocks: a failure and its one fix, a staged system
// change to review and apply, a routine it created, what it changed, each
// with its own Undo (AssistantChanges), and a new widget to add to the bar,
// or that it is on the bar already. Under the answer, "N steps" opens what
// the assistant did (AssistantSteps); a reply it gave without the conversation's earlier
// messages says so above it.
// Answer and blocks scroll together within `room`, the height the box may
// use above the bottom inset, their cut edge fading with More to
// read on. Quiet actions follow (Try again and Edit on a failed or stopped
// answer), then a field to answer in right here: Enter continues this
// conversation without the composer, and the agent's logo there picks who
// answers and how (AssistantModelPicker), in a popup over the answer, as in
// the mockup. The field is the conversation's draft (Assistant.draft), kept
// when the box closes, and takes a pasted image, a dropped file or the screen
// as the composer does (AssistantAttachments).
AssistantSurface {
    id: root
    objectName: "assistantReply"

    property real room: 400
    property bool pickerOpen: false
    readonly property var turn: Assistant.turn
    readonly property string turnId: turn ? turn.id || "" : ""
    readonly property bool failed: turn !== null && turn.status === "failed"
    readonly property string answerText: turn ? turn.text || "" : ""
    readonly property string prompt: turn ? turn.prompt || "" : ""
    readonly property var plugins: turn && turn.plugins ? turn.plugins : []
    readonly property var suggestion: turn && turn.status === "completed" && turn.suggestedSetting
        ? Guide.rowFor(SearchData.ROWS, turn.suggestedSetting) : null
    readonly property var installs: turn && turn.installs ? turn.installs : []
    // Software owns the result. A retry can reverse what the agent said
    // earlier. Keep the original in History, not above the new result.
    readonly property bool confirmsInstall: installs.length === 1 && !!installs[0].app
        && (installs[0].attempts > 1 || installs[0].state === "undone"
            || answerText.trim().replace(/[.!]$/, "") === I18n.format("%1 is ready", [installs[0].app.name]))
    readonly property var changes: turn && turn.changes ? turn.changes.filter(change => change.kind !== "system") : []
    readonly property var routinesMade: turn && turn.routines ? turn.routines : []
    readonly property var steps: turn && turn.steps ? turn.steps : []
    // Objects in the scrolling body that the actions below read. Qt 6.12's
    // incremental garbage collector can miss the JavaScript wrapper of an
    // object that only its parents keep alive, and an object's own
    // properties go with its wrapper: the steps view then reads as empty and
    // the "N steps" toggle disappears. Held here, it stays reachable.
    readonly property var held: [stepsView]
    readonly property bool contextLost: AssistantTurnViews.contextLost(turn)
    readonly property var widgetsOnBar: UserPlugins.enabledWidgets.map(widget => widget.id)
    // The answer is longer than the box shows: its edge fades and More reads on.
    readonly property bool overflowing: bodyFlick.contentHeight > bodyFlick.height + 1
    readonly property bool atEnd: bodyFlick.contentY + bodyFlick.height >= bodyFlick.contentHeight - 1
    // The build this turn staged, while the updater still holds it.
    readonly property bool staged: turn !== null && !!turn.staged
        && Updates.deployment.transaction === turn.staged
    readonly property string deploymentState: staged ? (Updates.deployment.state || "") : ""
    readonly property var closure: AssistantHelpers.closureChanges(
        staged ? Updates.deployment.changes || "" : "", 5)
    // What the quiet actions offer; the row reads these, not its buttons'
    // own visibility, which follows the row's.
    readonly property bool canSpeak: Assistant.speechAvailable && canCopy
    readonly property bool canCopy: !failed && !confirmsInstall && answerText !== ""
    readonly property bool canHandoff: turn !== null && turn.resumable === true
    readonly property bool canRetry: AssistantTurnViews.retryable(turn)
    readonly property bool hasExtras: failed || staged || routinesMade.length > 0 || changes.length > 0
        || plugins.length > 0 || installs.length > 0
    // Everything but the answer and its blocks, which take what is left of
    // the room, and never less than a few lines.
    readonly property real chromeHeight: padding * 2 + header.height
        + (question.visible ? question.height + spacing : 0)
        + (body.visible ? spacing : 0)
        + (actions.visible ? actions.height + spacing : 0)
        + (speechBar.visible ? speechBar.height + spacing : 0)
        + (attached.visible ? attached.height + spacing : 0)
        + (replyNotice.visible ? replyNotice.height + spacing : 0)
        + field.height + spacing
    // Everything above the field but the open picker's room, and where the
    // picker's top may reach: under the header, which keeps its Close, unless
    // the box's room is too short for that; then over the header too.
    readonly property real aboveField: header.height + spacing
        + (question.visible ? question.height + spacing : 0)
        + (body.visible ? body.height + spacing : 0)
        + (actions.visible ? actions.height + spacing : 0)
        + (speechBar.visible ? speechBar.height + spacing : 0)
        + (attached.visible ? attached.height + spacing : 0)
        + (replyNotice.visible ? replyNotice.height + spacing : 0)
    readonly property real pickerGap: Theme.scaled(8)
    readonly property real pickerTop: room - padding * 2 - header.height - spacing - pickerGap - field.height
        >= picker.naturalHeight ? header.height + spacing : 0
    // What a short answer lacks to hold the open picker above the field.
    readonly property real pickerRoom: pickerOpen ? Math.max(0, pickerTop + picker.height + pickerGap - aboveField) : 0

    onTurnIdChanged: {
        bodyFlick.contentY = 0;
        nightAction.changedHere = false;
    }
    // Shown, the field is this conversation's draft again; hidden (the box
    // closed, History open), it keeps its words for when it is back.
    onVisibleChanged: {
        pickerOpen = false;
        if (visible)
            Assistant.followReply();
    }
    // The window builds the reply the first time it opens, already shown.
    Component.onCompleted: {
        if (visible)
            Assistant.followReply();
    }

    Connections {
        target: Assistant

        function onDraftChanged() {
            root.syncField();
        }
    }

    function focusInput() {
        if (visible)
            replyInput.forceActiveFocus();
    }

    function syncField() {
        if (replyInput.text === Assistant.draft)
            return;
        replyInput.syncing = true;
        replyInput.text = Assistant.draft;
        replyInput.cursorPosition = replyInput.text.length;
        replyInput.syncing = false;
    }

    function sendReply() {
        const text = replyInput.text.trim();
        if (text === "")
            return;
        pickerOpen = false;
        // Sent, the draft empties; a question that could not go keeps its
        // words.
        Assistant.replyWith(text);
    }

    // The question back in the field, to change and send again.
    function editQuestion() {
        pickerOpen = false;
        Assistant.editQuestion();
        replyInput.forceActiveFocus();
        replyInput.cursorPosition = replyInput.text.length;
    }

    // Spoken, the reply goes through the composer, which listens.
    function talk() {
        pickerOpen = false;
        Assistant.draft = replyInput.text;
        Assistant.reply();
        Assistant.toggleMicrophone();
    }

    function togglePicker() {
        if (!AssistantHelpers.anyAgent(Assistant.agents)) {
            Settings.showPanel("assistant", Assistant.screenName);
            return;
        }
        Assistant.followReply();
        pickerOpen = !pickerOpen;
    }

    // The opened steps are the body's last block: scroll down to them, their
    // first step at the top when they are longer than the box shows.
    function showSteps() {
        scroller.to = Math.max(0, Math.min(stepsView.y, bodyFlick.contentHeight - bodyFlick.height));
        scroller.restart();
    }

    function readOn() {
        scroller.to = Math.min(bodyFlick.contentHeight - bodyFlick.height,
            bodyFlick.contentY + bodyFlick.height * 0.8);
        scroller.restart();
    }

    // ---- who answered ------------------------------------------------------------
    Item {
        id: header
        width: parent.width
        height: Theme.scaled(28)

        Row {
            anchors.left: parent.left
            anchors.right: close.left
            anchors.rightMargin: Theme.scaled(8)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.scaled(7)

            AssistantOrb {
                id: emblem
                objectName: "assistantReplyOrb"
                anchors.verticalCenter: parent.verticalCenter
            }

            Text {
                id: who
                anchors.verticalCenter: parent.verticalCenter
                text: I18n.tr("Ask Cybex")
                color: Theme.textHi
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.control
                font.weight: Theme.weightSemibold
            }

            BrandIcon {
                id: agentMark
                anchors.verticalCenter: parent.verticalCenter
                visible: name !== ""
                width: Theme.iconSmall
                height: Theme.iconSmall
                name: root.turn ? AssistantHelpers.AGENT_ICONS[root.turn.agent] || "" : ""
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, parent.width - emblem.width - who.width - 2 * parent.spacing
                    - (agentMark.visible ? agentMark.width + parent.spacing : 0))
                text: !root.turn ? ""
                    : (AssistantHelpers.AGENT_LABELS[root.turn.agent] || root.turn.agent || "")
                        + (root.turn.finishedAt > 0
                            ? " · " + AssistantHelpers.elapsedLabel(root.turn.finishedAt - root.turn.startedAt) : "")
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: Theme.textFaint
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.features: Theme.tabularNumberFeatures
            }
        }

        AssistantButton {
            id: close
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            glyph: "close"
            accessibleName: I18n.tr("Close the reply")
            controlHeight: Theme.scaled(28)
            color: "transparent"
            onTriggered: Assistant.closeReply()
        }
    }

    // ---- the question --------------------------------------------------------------
    Item {
        id: question
        width: parent.width
        visible: root.prompt !== ""
        height: visible ? bubble.height : 0

        Rectangle {
            id: bubble
            anchors.right: parent.right
            width: questionText.width + Theme.scaled(22)
            height: questionText.height + Theme.scaled(14)
            radius: Theme.assistantPopupRadius
            bottomRightRadius: Theme.assistantPointRadius
            color: Theme.accentBgSoft
            border.width: 1
            border.color: Theme.accentAlpha(0.24)

            Text {
                id: questionText
                x: Theme.scaled(11)
                y: Theme.scaled(7)
                width: Math.min(implicitWidth, question.width * 0.86 - Theme.scaled(22))
                text: root.prompt
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                maximumLineCount: 3
                elide: Text.ElideRight
                color: Theme.textHi
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
            }
        }
    }

    // ---- the answer ----------------------------------------------------------------
    Item {
        id: body
        width: parent.width
        visible: root.answerText !== "" || root.suggestion !== null || root.hasExtras || root.steps.length > 0 || root.contextLost
        height: visible ? bodyFlick.height : 0

        Flickable {
            id: bodyFlick
            objectName: "assistantReplyBody"
            width: parent.width
            height: Math.min(bodyColumn.implicitHeight,
                Math.max(Theme.scaled(72), root.room - root.chromeHeight))
            contentWidth: width
            contentHeight: bodyColumn.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentHeight > height

            Column {
                id: bodyColumn
                width: bodyFlick.width
                spacing: root.spacing

                // The service could not pick the conversation up again and
                // asked this one afresh: the agent did not have the
                // earlier messages.
                Row {
                    objectName: "assistantContextLost"
                    width: parent.width
                    visible: root.contextLost
                    spacing: Theme.scaled(7)

                    Sym {
                        id: lostGlyph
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
                        font.pixelSize: Theme.typography.metadata
                    }
                }

                AssistantMarkdown {
                    id: answer
                    objectName: "assistantAnswerBody"
                    width: parent.width
                    visible: root.answerText !== "" && !root.confirmsInstall
                    blockRadius: root.innerRadius
                    lead: true
                    // Hidden (while the next answer streams in, the box shut),
                    // the answer is not parsed and laid out on every word.
                    text: root.visible ? root.answerText : ""
                    color: Theme.textHi
                }

                // Only a row in the local Settings index can be offered.
                // The optional Night light control is the same local action
                // as the drawer tile. No agent-supplied command runs here.
                Column {
                    width: parent.width
                    visible: root.suggestion !== null
                    spacing: Theme.scaled(8)

                    Text {
                        width: parent.width
                        text: root.suggestion ? AssistantTools.guidePlace(root.suggestion).where : ""
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        color: Theme.textMid
                    }

                    Flow {
                        width: parent.width
                        spacing: Theme.scaled(8)
                        AssistantButton {
                            objectName: "assistantShowSetting"
                            glyph: "settings"
                            primary: !nightAction.visible || nightAction.canUndo
                            label: I18n.tr("Show in Settings")
                            onTriggered: {
                                const row = root.suggestion;
                                Assistant.hide();
                                Settings.showGuide(row, Assistant.screenName);
                            }
                        }
                        AssistantButton {
                            id: nightAction
                            objectName: "assistantNightLight"
                            property bool changedHere: false
                            property bool requested: false
                            visible: root.suggestion !== null && root.suggestion.key === "nightLight"
                            enabled: !SysInfo.nightLightPending
                            readonly property bool canUndo: changedHere && requested === Settings.nightLight
                                && !SysInfo.nightLightPending && !SysInfo.nightLightError
                            primary: !canUndo
                            glyph: canUndo ? "undo" : "nightlight"
                            label: canUndo ? I18n.tr("Undo")
                                : Settings.nightLight ? I18n.tr("Turn off") : I18n.tr("Turn on")
                            onTriggered: {
                                changedHere = !changedHere || requested !== Settings.nightLight;
                                requested = !Settings.nightLight;
                                SysInfo.toggleNightLight();
                            }
                        }
                    }

                    Text {
                        width: parent.width
                        objectName: "assistantNightResult"
                        visible: nightAction.visible && text !== ""
                        text: SysInfo.nightLightError || (nightAction.canUndo
                            ? (Settings.nightLight ? I18n.tr("Night light is on") : I18n.tr("Night light is off")) : "")
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                        color: SysInfo.nightLightError ? Theme.redText : Theme.ok
                    }
                }

                // What the turn left behind, under the answer.
                Column {
                    id: extras
                    width: parent.width
                    visible: root.hasExtras
                    spacing: Theme.scaled(8)

                    // Why it failed, and its one fix.
                    AssistantFailure {
                        width: parent.width
                        visible: root.failed
                        height: visible ? implicitHeight : 0
                        radius: root.innerRadius
                        answer: root.turn
                    }

                    // A system change built and checked by the updater, waiting for review.
                    Rectangle {
                        width: parent.width
                        visible: root.staged
                        height: visible ? stagedColumn.implicitHeight + Theme.scaled(22) : 0
                        radius: root.innerRadius
                        color: Theme.cardFill
                        border.width: 1
                        border.color: Theme.hairline

                        Column {
                            id: stagedColumn
                            x: Theme.scaled(11)
                            y: Theme.scaled(11)
                            width: parent.width - Theme.scaled(22)
                            spacing: Theme.scaled(9)

                            Row {
                                width: parent.width
                                spacing: Theme.scaled(10)

                                Rectangle {
                                    id: stagedMark
                                    width: Theme.scaled(32)
                                    height: width
                                    radius: Theme.assistantRowRadius
                                    color: Theme.chip

                                    Sym {
                                        anchors.centerIn: parent
                                        name: "deployed_code_update"
                                        size: Theme.iconMedium
                                        color: Theme.accentText
                                    }
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - stagedMark.width - parent.spacing
                                    text: root.deploymentState === "ready" ? I18n.tr("Staged change · built and checked")
                                        : root.deploymentState === "done" || root.deploymentState === "awaiting-boot"
                                            || root.deploymentState === "awaiting-login" ? I18n.tr("Applied")
                                        : Updates.deployment.phase || ""
                                    wrapMode: Text.Wrap
                                    color: Theme.textHi
                                    font.family: Theme.fontMenu
                                    font.pixelSize: Theme.typography.secondary
                                    font.weight: Theme.weightSemibold
                                }
                            }

                            // What the build adds, removes and changes, in a well.
                            Rectangle {
                                width: parent.width
                                visible: root.deploymentState === "ready" && root.closure.rows.length > 0
                                height: visible ? closureColumn.implicitHeight + Theme.scaled(14) : 0
                                radius: Theme.assistantRowRadius
                                color: Theme.well

                                Column {
                                    id: closureColumn
                                    x: Theme.scaled(9)
                                    y: Theme.scaled(7)
                                    width: parent.width - Theme.scaled(18)

                                    Repeater {
                                        model: root.deploymentState === "ready" ? root.closure.rows : []

                                        delegate: Text {
                                            required property var modelData
                                            width: closureColumn.width
                                            text: (modelData.kind === "added" ? "+ " : modelData.kind === "removed" ? "− " : "~ ")
                                                + modelData.name + "  " + modelData.change
                                            elide: Text.ElideRight
                                            color: modelData.kind === "added" ? Theme.ok
                                                : modelData.kind === "removed" ? Theme.redText : Theme.textMid
                                            font.family: Theme.fontMono
                                            font.pixelSize: Theme.typography.metadata
                                        }
                                    }
                                }
                            }

                            Text {
                                width: parent.width
                                visible: root.deploymentState === "awaiting-boot"
                                text: Updates.rebootRecommendation
                                wrapMode: Text.WordWrap
                                color: Theme.textLow
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.metadata
                            }

                            AssistantButton {
                                objectName: "assistantReviewChange"
                                width: parent.width
                                visible: root.deploymentState === "ready"
                                label: I18n.tr("Review change…")
                                primary: true
                                onTriggered: Assistant.reviewStagedChange()
                            }
                        }
                    }

                    // Routines this answer created: when they run, and their settings.
                    Repeater {
                        model: root.routinesMade

                        delegate: Rectangle {
                            id: routineCard
                            required property var modelData
                            width: extras.width
                            height: routineColumn.implicitHeight + Theme.scaled(20)
                            radius: root.innerRadius
                            color: Theme.cardFill
                            border.width: 1
                            border.color: Theme.hairline

                            Column {
                                id: routineColumn
                                x: Theme.scaled(11)
                                y: Theme.scaled(10)
                                width: parent.width - Theme.scaled(22)
                                spacing: Theme.scaled(3)

                                Row {
                                    spacing: Theme.scaled(6)

                                    Sym {
                                        anchors.verticalCenter: parent.verticalCenter
                                        name: "event"
                                        size: Theme.iconSmall
                                        color: Theme.accentText
                                    }
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: I18n.tr("Routine created")
                                        color: Theme.textHi
                                        font.family: Theme.fontMenu
                                        font.pixelSize: Theme.typography.secondary
                                        font.weight: Theme.weightSemibold
                                    }
                                }
                                Text {
                                    width: parent.width
                                    text: routineCard.modelData.title
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                    color: Theme.textMid
                                    font.family: Theme.fontMenu
                                    font.pixelSize: Theme.typography.metadata
                                }
                                Text {
                                    width: parent.width
                                    text: Assistant.routineLabel(routineCard.modelData) + " · "
                                        + (routineCard.modelData.notify === "always" ? I18n.tr("always tells you")
                                            : I18n.tr("tells you only when something needs attention"))
                                    wrapMode: Text.WordWrap
                                    color: Theme.textLow
                                    font.family: Theme.fontMenu
                                    font.pixelSize: Theme.typography.metadata
                                }
                                Row {
                                    topPadding: Theme.scaled(4)
                                    spacing: Theme.scaled(4)

                                    AssistantButton {
                                        label: I18n.tr("Edit")
                                        controlHeight: Theme.scaled(26)
                                        onTriggered: Assistant.showRoutines()
                                    }
                                    AssistantButton {
                                        label: I18n.tr("Run now")
                                        glyph: "play_arrow"
                                        controlHeight: Theme.scaled(26)
                                        onTriggered: Assistant.runRoutine(routineCard.modelData.id)
                                    }
                                }
                            }
                        }
                    }

                    Repeater {
                        model: root.installs
                        delegate: AssistantChangesInstall {
                            flat: root.installs.length === 1
                            required property var modelData
                            width: extras.width
                            install: modelData
                            turnId: root.turnId
                        }
                    }

                    // Everything the answer changed, each with its own Undo.
                    AssistantChanges {
                        width: parent.width
                        radius: root.innerRadius
                        changes: root.changes
                        hidden: root.installs.map(item => item.change).filter(Boolean)
                    }

                    // Widgets the turn created. They stay off until added.
                    Repeater {
                        model: root.plugins

                        delegate: Rectangle {
                            id: pluginRow
                            required property var modelData
                            // Added here, in Settings or with `cybex plugin enable`.
                            readonly property bool onBar: AssistantTurnViews.widgetOnBar(modelData.id,
                                Assistant.addedWidgets, root.widgetsOnBar)
                            width: extras.width
                            height: Theme.scaled(44)
                            radius: root.innerRadius
                            color: Theme.cardFill
                            border.width: 1
                            border.color: Theme.hairline

                            Sym {
                                id: pluginGlyph
                                anchors.left: parent.left
                                anchors.leftMargin: Theme.scaled(11)
                                anchors.verticalCenter: parent.verticalCenter
                                name: "widgets"
                                size: Theme.iconMedium
                                color: Theme.accentText
                            }

                            Column {
                                anchors.left: pluginGlyph.right
                                anchors.leftMargin: Theme.scaled(9)
                                anchors.right: pluginRow.onBar ? onBarLabel.left : addButton.left
                                anchors.rightMargin: Theme.scaled(8)
                                anchors.verticalCenter: parent.verticalCenter

                                Text {
                                    width: parent.width
                                    text: pluginRow.modelData.name || pluginRow.modelData.id
                                    elide: Text.ElideRight
                                    color: Theme.textHi
                                    font.family: Theme.fontMenu
                                    font.pixelSize: Theme.typography.secondary
                                }
                                Text {
                                    width: parent.width
                                    text: pluginRow.onBar ? pluginRow.modelData.id
                                        : I18n.format("%1 · off until added", [pluginRow.modelData.id])
                                    elide: Text.ElideRight
                                    color: Theme.textLow
                                    font.family: Theme.fontMono
                                    font.pixelSize: Theme.typography.metadata
                                }
                            }

                            AssistantButton {
                                id: addButton
                                objectName: "assistantAddWidget"
                                anchors.right: parent.right
                                anchors.rightMargin: Theme.scaled(7)
                                anchors.verticalCenter: parent.verticalCenter
                                visible: !pluginRow.onBar
                                label: I18n.tr("Add to bar")
                                primary: true
                                controlHeight: Theme.scaled(28)
                                onTriggered: Assistant.addWidget(pluginRow.modelData.id)
                            }

                            Row {
                                id: onBarLabel
                                objectName: "assistantWidgetOnBar"
                                anchors.right: parent.right
                                anchors.rightMargin: Theme.scaled(12)
                                anchors.verticalCenter: parent.verticalCenter
                                visible: pluginRow.onBar
                                spacing: Theme.scaled(5)

                                Sym {
                                    anchors.verticalCenter: parent.verticalCenter
                                    name: "check"
                                    size: Theme.iconSmall
                                    color: Theme.ok
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: I18n.tr("On the bar")
                                    color: Theme.textMid
                                    font.family: Theme.fontMenu
                                    font.pixelSize: Theme.typography.secondary
                                }
                            }
                        }
                    }

                }

                // What the assistant did, folded until asked for, under what the turn
                // left to act on, which stays in view above the fade. Its
                // toggle sits with the actions below.
                AssistantSteps {
                    id: stepsView
                    toggleShown: false
                    width: parent.width
                    // Opened, the list grows at the end: follow it into view.
                    onHeightChanged: if (open) Qt.callLater(root.showSteps)
                    blockRadius: root.innerRadius
                    steps: root.steps
                    turnId: root.turnId
                }
            }
        }

        NumberAnimation {
            id: scroller
            target: bodyFlick
            property: "contentY"
            duration: Theme.reducedMotion ? 0 : Theme.calm
            easing.type: Easing.OutCubic
        }

        // The cut edge fades into the box, opaque at the edge.
        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: Theme.scaled(40)
            visible: root.overflowing && !root.atEnd
            gradient: Gradient {
                GradientStop { position: 0; color: Qt.rgba(root.fill.r, root.fill.g, root.fill.b, 0) }
                GradientStop { position: 1; color: root.fill }
            }
        }

        AssistantButton {
            objectName: "assistantMore"
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            visible: root.overflowing && !root.atEnd
            glyph: "expand_more"
            label: I18n.tr("More")
            controlHeight: Theme.scaled(26)
            color: Theme.menuBg
            onTriggered: root.readOn()
        }
    }

    // ---- quiet actions ---------------------------------------------------------------
    // Ghost buttons, their words lined up with the answer's. Too many for
    // one line (a stopped answer offers them all, and Dutch words are long),
    // they wrap within the card.
    Flow {
        id: actions
        objectName: "assistantReplyActions"
        x: -Theme.scaled(6)
        width: parent.width + Theme.scaled(6)
        visible: root.canSpeak || root.canCopy || root.canHandoff || root.canRetry || stepsView.count > 0
        spacing: Theme.scaled(2)

        // A failed or stopped answer: the same question again, in this
        // conversation with the agent, model and effort it first went with
        // and without its images (Assistant.retry); or back in the field to
        // change first.
        AssistantButton {
            objectName: "assistantRetry"
            visible: root.canRetry
            glyph: "refresh"
            label: I18n.tr("Try again")
            accessibleName: I18n.tr("Ask the same question again")
            tip: I18n.tr("Ask the same question again, with the same model. Attached images are not sent again.")
            controlHeight: Theme.scaled(28)
            color: "transparent"
            enabled: Assistant.connected && !Assistant.busy
            onTriggered: {
                root.pickerOpen = false;
                Assistant.retry();
            }
        }

        AssistantButton {
            objectName: "assistantEditQuestion"
            visible: root.canRetry
            glyph: "edit"
            label: I18n.tr("Edit")
            accessibleName: I18n.tr("Edit the question")
            tip: I18n.tr("Edit the question")
            controlHeight: Theme.scaled(28)
            color: "transparent"
            onTriggered: root.editQuestion()
        }

        AssistantButton {
            id: speakButton
            visible: root.canSpeak
            label: Assistant.speaking ? I18n.tr("Stop") : I18n.tr("Speak")
            glyph: Assistant.speaking ? "stop" : "volume_up"
            controlHeight: Theme.scaled(28)
            color: "transparent"
            onTriggered: {
                if (Assistant.speaking)
                    Assistant.stopSpeaking();
                else
                    Assistant.speak();
            }
        }

        AssistantButton {
            id: copyButton
            objectName: "assistantCopyReply"
            visible: root.canCopy
            glyph: "content_copy"
            label: I18n.tr("Copy")
            accessibleName: I18n.tr("Copy the reply")
            tip: I18n.tr("Copy the reply")
            controlHeight: Theme.scaled(28)
            color: "transparent"
            onTriggered: Assistant.copyReply()
        }

        AssistantButton {
            id: handoffButton
            objectName: "assistantHandoff"
            visible: root.canHandoff
            glyph: "terminal"
            label: I18n.tr("Terminal")
            accessibleName: I18n.tr("Continue in a terminal")
            tip: I18n.tr("Continue in a terminal")
            controlHeight: Theme.scaled(28)
            color: "transparent"
            onTriggered: Assistant.handoff()
        }

        AssistantButton {
            objectName: "assistantStepsToggle"
            visible: stepsView.count > 0
            glyph: stepsView.open ? "expand_less" : "expand_more"
            label: stepsView.count === 1 ? I18n.tr("1 step") : I18n.format("%1 steps", [stepsView.count])
            accessibleName: stepsView.open ? I18n.tr("Hide steps") : I18n.tr("Show steps")
            tip: accessibleName
            controlHeight: Theme.scaled(28)
            color: "transparent"
            onTriggered: stepsView.open = !stepsView.open
        }
    }

    // Sentence by sentence while it is read aloud.
    Rectangle {
        id: speechBar
        width: parent.width
        height: 2
        radius: 1
        visible: Assistant.speaking && Assistant.speechCount > 0
        color: Theme.hairline

        Rectangle {
            width: parent.width * Math.min(1, (Assistant.speechIndex + 1) / Math.max(1, Assistant.speechCount))
            height: parent.height
            radius: 1
            color: Theme.accent

            Behavior on width {
                NumberAnimation { duration: Theme.chipFadeDuration }
            }
        }
    }

    // ---- who answers, and how ----------------------------------------------------------
    // Open, it floats over the answer, its tail on the logo, and a short
    // answer leaves it room above the field (pickerRoom); past what the box
    // may use, its choices scroll.
    Item {
        width: parent.width
        visible: root.pickerRoom > 0
        height: Math.max(0, root.pickerRoom - root.spacing)
    }

    AssistantModelPicker {
        id: picker
        parent: root
        width: Math.min(Theme.scaled(296), root.width - root.padding * 2)
        x: root.width - root.padding - width
        y: root.padding + field.y - root.pickerGap - height
        visible: root.pickerOpen
        radius: Theme.assistantPopupRadius
        continuing: true
        maximumHeight: root.room - root.padding * 2 - root.pickerTop - root.pickerGap - field.height
        tailSide: "bottom"
        tailX: root.padding + fieldButtons.x + agentButton.x + agentButton.width / 2 - x
        onCloseRequested: root.pickerOpen = false
    }

    // ---- what goes with the reply --------------------------------------------------------
    AssistantAttachments {
        id: attached
        width: parent.width
        blockRadius: root.innerRadius
    }

    // What just happened to the reply ("Wait a moment…", why it could not
    // go), by the field it is about, where the answer's scrolling never
    // takes it out of view.
    Text {
        id: replyNotice
        objectName: "assistantReplyNotice"
        width: parent.width
        visible: Assistant.notice !== "" && !root.installs.some(item => item.undoError === Assistant.notice)
        text: Assistant.notice
        wrapMode: Text.WordWrap
        color: Theme.textMid
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.metadata
    }

    // ---- the reply field ---------------------------------------------------------------
    Rectangle {
        id: field
        width: parent.width
        height: Math.max(Theme.scaled(40), replyFlick.height + Theme.scaled(16))
        radius: root.innerRadius
        color: Theme.well
        border.width: 1
        border.color: replyInput.activeFocus ? Theme.accent : Theme.hairline

        Behavior on border.color {
            ColorAnimation { duration: Theme.chipFadeDuration }
        }

        Flickable {
            id: replyFlick
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(12)
            anchors.right: fieldButtons.left
            anchors.rightMargin: Theme.scaled(6)
            anchors.verticalCenter: parent.verticalCenter
            height: Math.min(Theme.scaled(96), Math.max(Theme.scaled(22), replyInput.contentHeight))
            contentWidth: width
            contentHeight: Math.max(height, replyInput.contentHeight)
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            TextEdit {
                id: replyInput
                property bool syncing: false

                objectName: "assistantReplyField"
                width: replyFlick.width
                height: Math.max(replyFlick.height, contentHeight)
                wrapMode: TextEdit.Wrap
                selectByMouse: true
                color: Theme.textHi
                selectionColor: Theme.accentSoft
                selectedTextColor: Theme.textHi
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.control
                Accessible.name: I18n.tr("Reply…")
                Accessible.description: I18n.tr("Enter sends. Shift Enter inserts a newline.")
                Component.onCompleted: text = Assistant.draft

                onTextChanged: {
                    if (!syncing)
                        Assistant.draft = text;
                }

                onCursorRectangleChanged: {
                    if (cursorRectangle.y + cursorRectangle.height > replyFlick.contentY + replyFlick.height)
                        replyFlick.contentY = cursorRectangle.y + cursorRectangle.height - replyFlick.height;
                    else if (cursorRectangle.y < replyFlick.contentY)
                        replyFlick.contentY = cursorRectangle.y;
                }

                // Esc backs out one step: the picker, then the reply.
                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Escape) {
                        if (root.pickerOpen)
                            root.pickerOpen = false;
                        else
                            Assistant.closeReply();
                        event.accepted = true;
                    } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                        if (event.modifiers & Qt.ShiftModifier)
                            replyInput.insert(replyInput.cursorPosition, "\n");
                        else
                            root.sendReply();
                        event.accepted = true;
                    } else if (event.matches(StandardKey.Paste)) {
                        // A picture on the clipboard is attached; text pastes as usual.
                        // Every paste key: Ctrl+V, and Shift+Insert, which Super+V sends.
                        Assistant.pasteImage();
                    }
                }

                Text {
                    visible: replyInput.text === ""
                    width: parent.width
                    text: I18n.tr("Reply…")
                    elide: Text.ElideRight
                    color: Theme.textFaint
                    font: replyInput.font
                }
            }
        }

        Row {
            id: fieldButtons
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(6)
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Theme.scaled(5)
            spacing: Theme.scaled(2)

            AssistantAgentButton {
                id: agentButton
                open: root.pickerOpen
                onTriggered: root.togglePicker()
            }

            AssistantButton {
                objectName: "assistantReplyScreen"
                visible: Settings.assistantScreenContext
                glyph: "photo"
                accessibleName: Assistant.screenAttached ? I18n.tr("Remove the screenshot")
                    : I18n.tr("Attach the screen")
                color: Assistant.screenAttached ? Theme.chipHover : "transparent"
                enabled: !Assistant.capturing
                onTriggered: Assistant.toggleScreen()
            }

            AssistantButton {
                visible: Assistant.voiceAvailable
                glyph: "mic"
                accessibleName: I18n.tr("Talk instead of typing")
                color: "transparent"
                onTriggered: root.talk()
            }

            // Always there, as in the mockup; it sends once there is something to send.
            AssistantButton {
                objectName: "assistantReplySend"
                glyph: "arrow_upward"
                primary: true
                accessibleName: I18n.tr("Send")
                enabled: replyInput.text.trim() !== "" && Assistant.connected && !Assistant.busy
                    && Assistant.attachmentsReady
                onTriggered: root.sendReply()
            }
        }
    }

    // Dropped files and images go with the reply, as with the composer's question.
    DropArea {
        parent: root
        anchors.fill: parent
        keys: ["text/uri-list"]
        onDropped: drop => {
            if (drop.hasUrls) {
                Assistant.followReply();
                Assistant.attachUrls(drop.urls);
                drop.accept();
            }
        }
    }
}
