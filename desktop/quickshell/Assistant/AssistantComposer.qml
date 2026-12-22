pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Services.Pipewire
import "../Common"
import "../Common/AssistantHelpers.js" as AssistantHelpers
import "../Common/AssistantTurnViews.js" as AssistantTurnViews

// Where a question is typed or spoken. Enter sends, Shift+Enter breaks the
// line and Esc closes (a recording is cancelled first). While listening, the
// microphone levels drive a ribbon. Partial words are local, and only the
// final transcript can be sent or added to the draft.
//
// A new conversation offers History, suggestions and the three most recent
// conversations. A continued one (Reply, or a row in History) shows its
// questions and answers above the field, each answer as the reply box shows
// one (the 2026-11-27 mockup): the question in its bubble, the answer led by
// its headline, a failure in its red block, and under it who answered and
// how long, with Speak, Copy and Terminal under the latest. `room` is the
// height the box may use, which that transcript scrolls within. The agent's
// logo in the field picks who answers and how (AssistantModelPicker), for
// this conversation, in a popup next to it: above a conversation's field,
// over the transcript, and below a new conversation's, over the suggestions.
// ••• opens the conversation's menu, a popup of its own.
AssistantSurface {
    id: root

    property real room: 400
    objectName: "assistantComposer"
    readonly property bool continuing: Assistant.continuing !== ""
    readonly property var thread: Assistant.thread
    // Keep suggestions compact. The full list is available in History.
    readonly property real recentRowHeight: Theme.scaled(38)
    readonly property real baseHeight: header.height + field.height + suggestionFlow.height
        + (agentLine.visible ? agentLine.height : 0) + (attached.visible ? attached.height + root.spacing : 0)
        + root.spacing * 5 + root.padding * 2 + Theme.scaled(64)
    // The picker opens towards the room: up over a conversation, down in a
    // new one, whose field is near the top.
    readonly property bool pickerAbove: root.continuing
    readonly property real popupGap: Theme.scaled(8)
    // Everything above the field but the open picker's room, and where the
    // picker's top may reach: under the header, which keeps Back and Close,
    // unless the box's room is too short for that; then over the header too.
    readonly property real aboveField: (setup.visible ? setup.height + root.spacing : 0)
        + (header.visible ? header.height + root.spacing : 0)
        + (transcriptFlick.visible ? transcriptFlick.height + root.spacing : 0)
        + (attached.visible ? attached.height + root.spacing : 0)
    readonly property real pickerTop: header.visible && root.room - root.padding * 2 - header.height
        - root.spacing - root.popupGap - field.height >= picker.naturalHeight ? header.height + root.spacing : 0
    readonly property real pickerRoom: root.pickerOpen && root.pickerAbove && picker.visible
        ? Math.max(0, root.pickerTop + picker.height + root.popupGap - root.aboveField) : 0
    // The menu and a downward picker float below their buttons; the box
    // grows to hold them.
    minimumHeight: Math.max(
        menu.visible ? root.padding + header.height + Theme.scaled(4) + menu.height + root.padding : 0,
        picker.visible && !root.pickerAbove
            ? root.padding + field.y + field.height + root.popupGap + picker.height + root.padding : 0)
    readonly property var recent: Assistant.conversations.slice(0, Math.max(0, Math.min(
        AssistantHelpers.RECENT_LIMIT, Math.floor((root.room - root.baseHeight) / root.recentRowHeight))))
    property bool menuOpen: false
    // The header, for the transcript's room: inside the ListView `header`
    // names the view's own header.
    readonly property Item headerBar: header
    // The agent, model and effort picker under the field.
    property bool pickerOpen: false
    onVisibleChanged: {
        if (visible && Assistant.focusRequested)
            Qt.callLater(root.focusInput);
        menuOpen = false;
        pickerOpen = false;
    }

    readonly property bool listening: Assistant.listening
    readonly property bool voice: listening || transcribing
    readonly property real level: listening ? peaks.peak : 0
    readonly property bool transcribing: Assistant.transcribing
    // The one suggestion that fits the moment, first, with why it is there.
    readonly property var situational: {
        const moment = Assistant.situation;
        if (!moment)
            return null;
        switch (moment.kind) {
        case "update-failed":
            return { text: I18n.tr("Why did the update fail?"), update: true, glyph: "warning",
                warn: true, reason: I18n.format("Software Update failed %1", [root.ago(moment.at)]) };
        case "kept":
            return { text: I18n.format("What's new in %1?", [moment.version]), glyph: "auto_awesome",
                reason: I18n.format("Cybex OS %1 was kept %2", [moment.version, root.ago(moment.at)]) };
        case "repeated":
            return { text: I18n.format("Why does “%1” keep happening?", [moment.summary]), glyph: "notifications",
                reason: I18n.format("%1 times in the last hour", [moment.count]) };
        }
        return null;
    }

    function ago(at) {
        const minutes = Math.max(0, Math.floor((Assistant.now - at) / 60000));
        return minutes < 1 ? I18n.tr("just now") : minutes === 1 ? I18n.tr("a minute ago")
            : I18n.format("%1 minutes ago", [minutes]);
    }

    // The newest notification of the last hour that is not the assistant's own, for
    // "Explain the latest notification".
    readonly property var lastNotification: {
        const latest = (Notifs.entries || []).find(entry => !AssistantHelpers.ownNotification(entry.appName)
            && (entry.displaySummary || entry.summary || "") !== "");
        if (!latest)
            return null;
        return Assistant.now - (latest.lastArrived || latest.arrived || 0) < AssistantHelpers.SITUATION_MS
            ? latest : null;
    }

    // First questions that show what the assistant does on this desktop: point at a
    // setting, explain what just happened, check the computer, find an app.
    // None of them changes anything until the person says so.
    readonly property var suggestions: {
        const list = [{ text: I18n.tr("Show me where to change the wallpaper") }];
        if (root.lastNotification)
            list.push({ text: I18n.tr("Explain the latest notification"), notification: true });
        list.push({ text: I18n.tr("Check this computer"), check: true },
            { text: I18n.tr("Find an app for editing photos") });
        if (Settings.assistantScreenContext)
            list.push({ text: I18n.tr("Explain what is on my screen"), screen: true });
        // Only three fixed ones after the moment's own.
        return root.situational ? [root.situational].concat(list.slice(0, 3)) : list;
    }

    // The latest notification goes with the question, as its own Ask Cybex
    // button sends it (Notifs.qml).
    function explainNotification() {
        const entry = root.lastNotification;
        if (!entry)
            return;
        const app = entry.displayAppName || entry.appName || "";
        const attached = Assistant.attach({ kind: "text", label: I18n.format("Notification · %1", [app]),
            text: [app, entry.displaySummary || entry.summary || "", entry.displayBody || entry.body || ""]
                .filter(line => line !== "").join("\n") });
        if (attached === "")
            return;
        Assistant.send(I18n.tr("Explain this notification: what happened, and do I need to do anything?"));
    }

    function focusInput() {
        if (!root.visible)
            return;
        if (root.voice)
            microphone.forceActiveFocus();
        else if (!Assistant.setupRequired)
            input.forceActiveFocus();
    }

    Component.onCompleted: {
        if (Assistant.focusRequested)
            Qt.callLater(root.focusInput);
    }

    onVoiceChanged: {
        if (voice) {
            menuOpen = false;
            pickerOpen = false;
        }
        if (Assistant.focusRequested)
            Qt.callLater(root.focusInput);
    }

    AssistantSetup {
        id: setup
        width: parent.width
        visible: Assistant.connected && Assistant.setupRequired
    }

    // Esc backs out one step at a time: the recording, the menu, then the box.
    function backOut() {
        if (Assistant.listening || Assistant.transcribing)
            Assistant.cancelListening();
        else if (root.pickerOpen)
            root.pickerOpen = false;
        else if (root.menuOpen)
            root.menuOpen = false;
        else
            Assistant.closeComposer();
    }

    Connections {
        target: Assistant

        function onFocusComposer() {
            Qt.callLater(root.focusInput);
        }

        function onDraftChanged() {
            if (input.text !== Assistant.draft) {
                input.syncing = true;
                input.text = Assistant.draft;
                input.cursorPosition = input.text.length;
                input.syncing = false;
            }
        }
    }

    // Calm ambient cyan-blue silk filament across the top of Ask Cybex while
    // open in typing mode so the futuristic wave greets every open; halts at
    // 0 fps when hidden, idle, or switched to the full voice ribbon.
    AssistantVisualizer {
        parent: root
        x: Math.round(root.radius * 0.75)
        y: 2
        width: Math.max(0, root.width - Math.round(root.radius * 1.5))
        height: Theme.scaled(22)
        visible: !root.voice && !Assistant.setupRequired && root.visible && Theme.opticalEffects
        opacity: input.activeFocus ? (input.text.length > 0 ? 0.72 : 0.50) : 0.30
        level: input.text.length > 0 ? 0.24 : 0.14
        running: visible

        Behavior on opacity {
            NumberAnimation { duration: Theme.chipFadeDuration }
        }
    }

    // ---- which conversation ----------------------------------------------------------
    Item {
        id: header
        width: parent.width
        height: Theme.scaled(28)
        visible: !root.voice

        AssistantButton {
            id: backButton
            x: -Theme.scaled(6)
            anchors.verticalCenter: parent.verticalCenter
            visible: root.continuing
            glyph: "arrow_back"
            accessibleName: I18n.tr("Back to History")
            controlHeight: Theme.scaled(28)
            color: "transparent"
            onTriggered: Assistant.openHistory()
        }

        Text {
            anchors.left: root.continuing ? backButton.right : parent.left
            anchors.leftMargin: root.continuing ? Theme.scaled(4) : 0
            anchors.right: headerActions.left
            anchors.rightMargin: Theme.scaled(8)
            anchors.verticalCenter: parent.verticalCenter
            text: !root.continuing ? I18n.tr("Ask Cybex")
                : Assistant.continuingRow ? Assistant.continuingRow.title
                : root.thread ? root.thread.title || "" : ""
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: Theme.textHi
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.control
            font.weight: Theme.weightSemibold
        }

        Row {
            id: headerActions
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.scaled(2)

            AssistantButton {
                visible: !root.continuing && Assistant.connected
                objectName: "assistantHistoryButton"
                glyph: "history"
                label: I18n.tr("History")
                controlHeight: Theme.scaled(28)
                color: "transparent"
                onTriggered: Assistant.openHistory()
            }

            AssistantButton {
                id: moreButton
                objectName: "assistantConversationMore"
                visible: root.continuing
                glyph: "more_horiz"
                accessibleName: I18n.tr("More for this conversation")
                // The open menu says it all; its name would sit on top of it.
                tip: root.menuOpen ? "" : accessibleName
                controlHeight: Theme.scaled(28)
                color: root.menuOpen ? Theme.chipHover : "transparent"
                onTriggered: {
                    root.pickerOpen = false;
                    root.menuOpen = !root.menuOpen;
                }
            }

            AssistantButton {
                glyph: "close"
                accessibleName: I18n.tr("Close")
                controlHeight: Theme.scaled(28)
                color: "transparent"
                onTriggered: Assistant.closeComposer()
            }
        }
    }

    // What can be done with the whole conversation: a small menu under •••.
    AssistantSurface {
        id: menu
        objectName: "assistantConversationMenu"
        parent: root
        z: 10
        width: Math.min(Theme.scaled(232), root.width - root.padding * 2)
        x: root.padding + headerActions.x + moreButton.x + moreButton.width - width
        y: root.padding + header.height + Theme.scaled(4)
        visible: root.continuing && root.menuOpen && !root.voice
        fill: Theme.menuBg
        radius: root.innerRadius
        padding: Theme.scaled(5)
        spacing: 0
        readonly property int rowRadius: Theme.assistantRowRadius

        MenuRow {
            visible: root.thread !== null && root.thread.resumable === true
            radius: menu.rowRadius
            glyph: "terminal"
            label: I18n.tr("Continue in a terminal")
            onChosen: {
                root.menuOpen = false;
                Assistant.handoff(Assistant.continuing);
            }
        }

        MenuRow {
            visible: root.thread !== null
            radius: menu.rowRadius
            glyph: "content_copy"
            label: I18n.tr("Copy conversation")
            onChosen: {
                root.menuOpen = false;
                Assistant.copyConversation();
            }
        }

        MenuRow {
            radius: menu.rowRadius
            glyph: "add"
            label: I18n.tr("New conversation")
            onChosen: {
                root.menuOpen = false;
                Assistant.newConversation();
            }
        }

        Rectangle {
            x: Theme.scaled(6)
            width: parent.width - Theme.scaled(12)
            height: Theme.scaled(9)
            color: "transparent"

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                height: 1
                color: Theme.hairline
            }
        }

        MenuRow {
            radius: menu.rowRadius
            glyph: "delete"
            label: I18n.tr("Delete conversation")
            danger: true
            onChosen: {
                root.menuOpen = false;
                const id = Assistant.continuing;
                Assistant.openHistory();
                Assistant.deleteConversation(id);
            }
        }
    }

    // One of the menu's actions.
    component MenuRow: Rectangle {
        id: menuRow
        property string glyph: ""
        property string label: ""
        property bool danger: false
        signal chosen()

        width: parent ? parent.width : 0
        height: visible ? Theme.scaled(32) : 0
        color: menuRowMouse.containsMouse || activeFocus && FocusModality.keyboard ? Theme.chipHover : "transparent"
        border.width: Theme.focusWidth(activeFocus)
        border.color: Theme.focusRing
        activeFocusOnTab: visible
        Accessible.role: Accessible.MenuItem
        Accessible.name: menuRow.label
        Accessible.onPressAction: menuRow.chosen()

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                menuRow.chosen();
                event.accepted = true;
            }
        }

        Row {
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(9)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.scaled(10)

            Sym {
                anchors.verticalCenter: parent.verticalCenter
                name: menuRow.glyph
                size: Theme.iconMedium
                color: menuRow.danger ? Theme.redText : Theme.textLow
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: menuRow.label
                color: menuRow.danger ? Theme.redText : Theme.textHi
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
            }
        }

        MouseArea {
            id: menuRowMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: menuRow.chosen()
        }
    }

    // ---- the conversation so far -----------------------------------------------------
    // Only the answers in view (and some around them) are built: the list
    // starts at the newest and runs from the bottom up, so a long
    // conversation opens with its last few answers laid out and earlier ones
    // arrive as it is scrolled back. Hidden, it holds no answers at all.
    ListView {
        id: transcriptFlick
        readonly property real chrome: root.headerBar.height + field.height + (agentLine.visible ? agentLine.height : 0)
            + (attached.visible ? attached.height + root.spacing : 0)
            + root.spacing * 4 + root.padding * 2 + Theme.scaled(24)
        readonly property var turns: root.thread ? root.thread.turns || [] : []
        readonly property string agent: root.thread ? root.thread.agent || "" : ""
        width: parent.width
        visible: root.continuing && root.thread !== null && !root.voice && !Assistant.setupRequired
        // The answers' height, taken up once the list has laid them out: laid
        // out from the bottom, the list places them by its own height, so a
        // height bound straight to its content height fed back into itself.
        property real fitHeight: 0
        height: visible ? Math.max(Theme.scaled(60), Math.min(fitHeight, root.room - chrome)) : 0
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height
        verticalLayoutDirection: ListView.BottomToTop
        spacing: Theme.scaled(14)
        cacheBuffer: 400
        model: visible ? turns.slice().reverse() : []
        // The latest answer is where reading resumes. Once the change has
        // settled: positioning lays the list out, which changes its content
        // height, which its height follows.
        function settle() {
            positionViewAtBeginning();
        }
        function fit() {
            fitHeight = contentHeight;
        }
        onContentHeightChanged: Qt.callLater(fit)
        onHeightChanged: Qt.callLater(settle)
        onCountChanged: Qt.callLater(settle)

        delegate: Column {
            id: exchange
            required property var modelData
            required property int index
            readonly property bool failed: modelData.status === "failed"
            readonly property bool active: modelData.status === "running" || modelData.status === "waiting"
            // The list runs from the bottom up, newest first (transcriptFlick).
            readonly property bool latest: index === 0
            readonly property string answer: modelData.text || ""
            readonly property bool canCopy: !exchange.failed && exchange.answer !== ""
            // The latest answer, failed or stopped, can be asked again.
            readonly property bool canRetry: exchange.latest && AssistantTurnViews.retryable(exchange.modelData)
            width: transcriptFlick.width
            spacing: Theme.scaled(8)

            // The question, on the right, in the reply's bubble.
            Item {
                width: parent.width
                height: bubble.height

                Rectangle {
                    id: bubble
                    anchors.right: parent.right
                    width: question.width + Theme.scaled(22)
                    height: question.height + Theme.scaled(14)
                    radius: Theme.assistantPopupRadius
                    bottomRightRadius: Theme.assistantPointRadius
                    color: Theme.accentBgSoft
                    border.width: 1
                    border.color: Theme.accentAlpha(0.24)

                    Text {
                        id: question
                        x: Theme.scaled(11)
                        y: Theme.scaled(7)
                        width: Math.min(implicitWidth, exchange.width * 0.86 - Theme.scaled(22))
                        text: exchange.modelData.prompt || ""
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        color: Theme.textHi
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                    }
                }
            }

            // Answered without the conversation's earlier messages,
            // as the reply says it.
            Row {
                objectName: "assistantConversationContextLost"
                width: parent.width
                visible: AssistantTurnViews.contextLost(exchange.modelData)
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

            // The answer as the reply box shows it, led by its headline.
            AssistantMarkdown {
                width: parent.width
                blockRadius: root.innerRadius
                visible: !exchange.failed && !exchange.active && text !== ""
                lead: true
                text: exchange.modelData.status === "stopped" && exchange.answer === ""
                    ? I18n.tr("Stopped.") : exchange.answer
                color: Theme.textHi
            }

            AssistantFailure {
                width: parent.width
                visible: exchange.failed
                height: visible ? implicitHeight : 0
                radius: root.innerRadius
                answer: exchange.modelData
                agent: transcriptFlick.agent
                offersFix: exchange.latest
            }

            // What the assistant did for it, folded until asked for.
            AssistantSteps {
                width: parent.width
                blockRadius: root.innerRadius
                visible: count > 0 && !exchange.active
                steps: exchange.modelData.steps || []
                turnId: exchange.modelData.id || ""
            }

            // Still running: quiet words and the assistant's three dots.
            Row {
                visible: exchange.active
                spacing: Theme.scaled(8)

                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Theme.scaled(3)

                    Repeater {
                        model: 3

                        delegate: Rectangle {
                            id: dot
                            required property int index
                            width: Theme.scaled(5)
                            height: width
                            radius: width / 2
                            color: Theme.accentText
                            opacity: 0.35

                            SequentialAnimation on opacity {
                                running: exchange.active && root.visible && !Theme.reducedMotion
                                loops: Animation.Infinite
                                PauseAnimation { duration: dot.index * Theme.steady }
                                NumberAnimation { to: 1; duration: Theme.calm }
                                NumberAnimation { to: 0.35; duration: Theme.slow }
                                PauseAnimation { duration: (2 - dot.index) * Theme.steady }
                            }
                        }
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: I18n.tr("Working…")
                    color: Theme.textLow
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                }
            }

            // Under the answer: the latest one's quiet actions, and
            // who answered and how long.
            Item {
                width: parent.width
                visible: !exchange.active && exchange.modelData.finishedAt > 0
                height: !visible ? 0 : quietActions.visible ? Math.max(Theme.scaled(28), quietActions.height)
                    : Theme.scaled(18)

                // Wraps beside who answered rather than run into it
                // (a stopped answer with words has all of them).
                Flow {
                    id: quietActions
                    objectName: "assistantConversationActions"
                    x: -Theme.scaled(6)
                    width: parent.width - answeredBy.width - Theme.scaled(2)
                    anchors.verticalCenter: parent.verticalCenter
                    visible: exchange.latest && (exchange.canCopy || exchange.canRetry)
                    spacing: Theme.scaled(2)

                    // As the reply offers them: the same question
                    // again in this conversation, or back in the
                    // field to change first.
                    AssistantButton {
                        objectName: "assistantConversationRetry"
                        visible: exchange.canRetry
                        glyph: "refresh"
                        label: I18n.tr("Try again")
                        accessibleName: I18n.tr("Ask the same question again")
                        tip: I18n.tr("Ask the same question again, with the same model. Attached images are not sent again.")
                        controlHeight: Theme.scaled(28)
                        color: "transparent"
                        enabled: Assistant.connected && !Assistant.busy
                        onTriggered: {
                            root.pickerOpen = false;
                            root.menuOpen = false;
                            Assistant.retry(exchange.modelData);
                        }
                    }

                    AssistantButton {
                        objectName: "assistantConversationEdit"
                        visible: exchange.canRetry
                        glyph: "edit"
                        label: I18n.tr("Edit")
                        accessibleName: I18n.tr("Edit the question")
                        tip: I18n.tr("Edit the question")
                        controlHeight: Theme.scaled(28)
                        color: "transparent"
                        onTriggered: {
                            Assistant.editQuestion(exchange.modelData);
                            input.forceActiveFocus();
                            input.cursorPosition = input.text.length;
                        }
                    }

                    AssistantButton {
                        visible: Assistant.speechAvailable && exchange.canCopy
                        label: Assistant.speaking ? I18n.tr("Stop") : I18n.tr("Speak")
                        glyph: Assistant.speaking ? "stop" : "volume_up"
                        controlHeight: Theme.scaled(28)
                        color: "transparent"
                        onTriggered: {
                            if (Assistant.speaking)
                                Assistant.stopSpeaking();
                            else
                                Assistant.speak(exchange.modelData);
                        }
                    }

                    AssistantButton {
                        objectName: "assistantCopyAnswer"
                        visible: exchange.canCopy
                        glyph: "content_copy"
                        label: I18n.tr("Copy")
                        accessibleName: I18n.tr("Copy the reply")
                        tip: I18n.tr("Copy the reply")
                        controlHeight: Theme.scaled(28)
                        color: "transparent"
                        onTriggered: Assistant.copyReply(exchange.modelData)
                    }

                    // Beside Try again and Edit it would crowd who
                    // answered; the ••• menu still offers it.
                    AssistantButton {
                        visible: exchange.canCopy && !exchange.canRetry && root.thread !== null
                            && root.thread.resumable === true
                        glyph: "terminal"
                        label: I18n.tr("Terminal")
                        accessibleName: I18n.tr("Continue in a terminal")
                        tip: I18n.tr("Continue in a terminal")
                        controlHeight: Theme.scaled(28)
                        color: "transparent"
                        onTriggered: Assistant.handoff(Assistant.continuing)
                    }
                }

                Row {
                    id: answeredBy
                    objectName: "assistantConversationAnsweredBy"
                    anchors.right: parent.right
                    // Level with the first row of actions.
                    y: Math.max(0, ((quietActions.visible ? Theme.scaled(28) : parent.height) - implicitHeight) / 2)
                    spacing: Theme.scaled(5)

                    BrandIcon {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: name !== ""
                        width: Theme.iconSmall
                        height: Theme.iconSmall
                        name: AssistantHelpers.AGENT_ICONS[transcriptFlick.agent] || ""
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: (AssistantHelpers.AGENT_LABELS[transcriptFlick.agent] || "")
                            + " · " + AssistantHelpers.elapsedLabel(exchange.modelData.finishedAt
                                - exchange.modelData.startedAt)
                        color: Theme.textFaint
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                        font.features: Theme.tabularNumberFeatures
                    }
                }
            }
        }
    }

    // Earlier answers fade out under the header as they scroll away, into
    // the card's own colour there (it fades from topFill to fill).
    Rectangle {
        id: transcriptFade
        readonly property real along: Math.min(1, (root.padding + transcriptFlick.y) / Theme.scaled(140))
        readonly property color ink: Qt.rgba(root.topFill.r + (root.fill.r - root.topFill.r) * along,
            root.topFill.g + (root.fill.g - root.topFill.g) * along,
            root.topFill.b + (root.fill.b - root.topFill.b) * along, 1)
        parent: root
        x: root.padding
        y: root.padding + transcriptFlick.y
        width: transcriptFlick.width
        height: Theme.scaled(24)
        visible: transcriptFlick.visible && !transcriptFlick.atYBeginning
        gradient: Gradient {
            GradientStop { position: 0; color: transcriptFade.ink }
            GradientStop { position: 1; color: Qt.rgba(transcriptFade.ink.r, transcriptFade.ink.g, transcriptFade.ink.b, 0) }
        }
    }

    // The microphone is never implicit. A tap can return dictated words
    // to the editable field, or send them through the selected provider.
    Column {
        id: microphone
        width: parent.width
        visible: root.voice
        spacing: Theme.scaled(5)
        Keys.onEscapePressed: Assistant.cancelListening()
        Keys.onReturnPressed: if (Assistant.voiceLatched) Assistant.stopListening(true)
        Keys.onEnterPressed: if (Assistant.voiceLatched) Assistant.stopListening(true)

        Item {
            width: parent.width
            height: Theme.scaled(30)
            Row {
                anchors.left: parent.left
                anchors.right: cancelVoice.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.scaled(7)
                Sym {
                    anchors.verticalCenter: parent.verticalCenter
                    name: root.listening ? "mic" : "graphic_eq"
                    size: Theme.iconMedium
                    color: Theme.accentText
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.listening ? I18n.tr("Listening") : I18n.tr("Transcribing…")
                    color: Theme.accentText
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.control
                    font.weight: Theme.weightMedium
                    Accessible.role: Accessible.StaticText
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.listening
                    text: AssistantHelpers.elapsedLabel(Assistant.now - Assistant.listenStartedAt)
                    color: Theme.textLow
                    font.family: Theme.fontNumeric
                    font.pixelSize: Theme.typography.metadata
                }
            }
            AssistantButton {
                id: cancelVoice
                anchors.right: parent.right
                glyph: "close"
                label: microphone.width > Theme.scaled(330) ? I18n.tr("Cancel") : ""
                accessibleName: I18n.tr("Cancel the recording")
                color: "transparent"
                onTriggered: Assistant.cancelListening()
            }
        }

        AssistantVisualizer {
            objectName: "assistantRibbon"
            x: -root.padding + 1
            width: parent.width + root.padding * 2 - 2
            height: Theme.scaled(84)
            visible: root.listening
            level: root.level
            running: root.listening
        }

        Item {
            id: previewViewport
            objectName: "assistantPreviewViewport"
            width: parent.width
            height: Math.min(previewText.implicitHeight, 3 * previewMetrics.lineSpacing)
            visible: previewText.text !== ""
            clip: true
            FontMetrics { id: previewMetrics; font: previewText.font }
            Text {
                id: previewText
                objectName: "assistantPreview"
                width: parent.width
                anchors.bottom: parent.bottom
                text: [Assistant.draft.trim(), Assistant.preview].filter(Boolean).join(" ")
                textFormat: Text.PlainText
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.Wrap
                color: Theme.textHi
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.display
            }
        }
    }

    // ---- what goes with the question ----------------------------------------------
    // The screenshot and the chips, as the reply shows them. They stay while
    // listening: push-to-talk sends at once, and they go with what is said.
    AssistantAttachments {
        id: attached
        width: parent.width
        blockRadius: root.innerRadius
        visible: hasAny && !Assistant.setupRequired
    }

    Item {
        width: parent.width
        visible: root.listening
        height: Theme.scaled(34)

        AssistantButton {
            id: typeInstead
            anchors.left: parent.left
            glyph: "edit"
            label: parent.width > Theme.scaled(370) ? I18n.tr("Type instead") : ""
            accessibleName: I18n.tr("Edit before sending")
            color: "transparent"
            onTriggered: Assistant.stopListening(false)
        }
        Text {
            anchors.left: typeInstead.right
            anchors.leftMargin: Theme.scaled(6)
            anchors.right: sendVoice.left
            anchors.rightMargin: Theme.scaled(10)
            anchors.verticalCenter: parent.verticalCenter
            horizontalAlignment: Text.AlignRight
            text: I18n.format("Text to %1", [Assistant.askAgentLabel])
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: Theme.textMid
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
        }
        AssistantButton {
            id: sendVoice
            anchors.right: parent.right
            label: Assistant.voiceLatched ? I18n.tr("Ask Cybex") : I18n.tr("Release to send")
            glyph: "arrow_upward"
            controlHeight: parent.height
            primary: true
            onTriggered: Assistant.stopListening(true)
        }
    }

    // What a short conversation lacks to hold the open picker above the field.
    Item {
        width: parent.width
        visible: root.pickerRoom > 0
        height: Math.max(0, root.pickerRoom - root.spacing)
    }

    // ---- the field ---------------------------------------------------------------
    Rectangle {
        id: field
        visible: !Assistant.setupRequired && !root.voice
        width: parent.width
        height: Math.max(Theme.scaled(40), inputArea.height + Theme.scaled(16))
        radius: root.innerRadius
        color: Theme.well
        border.width: 1
        border.color: input.activeFocus ? Theme.accent : Theme.cardEdge

        Behavior on border.color {
            ColorAnimation { duration: Theme.chipFadeDuration }
        }

        // Soft luminous focus halo around the Ask Cybex composer field.
        Rectangle {
            visible: input.activeFocus && Theme.opticalEffects
            anchors.fill: parent
            anchors.margins: -3
            z: -1
            radius: parent.radius + 3
            color: Theme.accentAlpha(Theme.dark ? 0.16 : 0.12)
        }

        Item {
            id: inputArea
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(12)
            anchors.right: buttons.left
            anchors.rightMargin: Theme.scaled(6)
            anchors.verticalCenter: parent.verticalCenter
            height: Math.min(Theme.scaled(110), Math.max(Theme.scaled(22), input.contentHeight))

            Flickable {
                id: inputFlick
                anchors.fill: parent
                visible: !root.voice
                contentWidth: width
                contentHeight: Math.max(height, input.contentHeight)
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                TextEdit {
                    id: input
                    property bool syncing: false

                    objectName: "assistantComposerField"
                    width: inputFlick.width
                    height: Math.max(inputFlick.height, contentHeight)
                    wrapMode: TextEdit.Wrap
                    selectByMouse: true
                    color: Theme.textHi
                    selectionColor: Theme.accentSoft
                    selectedTextColor: Theme.textHi
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.control
                    Accessible.name: I18n.tr("Ask the Cybex OS Assistant")
                    Accessible.description: I18n.tr("Enter sends. Shift Enter inserts a newline.")
                    Component.onCompleted: text = Assistant.draft

                    onTextChanged: {
                        if (!syncing)
                            Assistant.draft = text;
                    }
                    onActiveFocusChanged: {
                        if (activeFocus)
                            Assistant.focusRequested = true;
                    }
                    onCursorRectangleChanged: {
                        if (cursorRectangle.y + cursorRectangle.height
                                > inputFlick.contentY + inputFlick.height)
                            inputFlick.contentY = cursorRectangle.y
                                + cursorRectangle.height - inputFlick.height;
                        else if (cursorRectangle.y < inputFlick.contentY)
                            inputFlick.contentY = cursorRectangle.y;
                    }

                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Escape) {
                            root.backOut();
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            if (event.modifiers & Qt.ShiftModifier)
                                input.insert(input.cursorPosition, "\n");
                            else
                                Assistant.send();
                            event.accepted = true;
                        } else if (event.matches(StandardKey.Paste)) {
                            // A picture on the clipboard is attached; text pastes as usual.
                            // Every paste key: Ctrl+V, and Shift+Insert, which Super+V sends.
                            Assistant.pasteImage();
                        }
                    }

                    Text {
                        visible: input.text === ""
                        width: parent.width
                        text: !Assistant.connected ? I18n.tr("The assistant service is not running.")
                            : root.continuing ? I18n.tr("Reply…")
                            : I18n.tr("Ask Cybex OS anything…")
                        elide: Text.ElideRight
                        color: Theme.textFaint
                        font: input.font
                    }
                }
            }

        }

        Row {
            id: buttons
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(6)
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Theme.scaled(5)
            spacing: Theme.scaled(2)

            AssistantAgentButton {
                id: agentButton
                visible: !root.voice
                open: root.pickerOpen
                onTriggered: {
                    root.menuOpen = false;
                    if (!AssistantHelpers.anyAgent(Assistant.agents))
                        Settings.showPanel("assistant", Assistant.screenName);
                    else
                        root.pickerOpen = !root.pickerOpen;
                }
            }

            AssistantButton {
                visible: Settings.assistantScreenContext && !root.voice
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
                onTriggered: Assistant.toggleMicrophone()
            }

            // Always there, as in the reply's field; it sends once there is
            // something to send.
            AssistantButton {
                objectName: "assistantComposerSend"
                visible: !root.voice
                glyph: "arrow_upward"
                primary: true
                accessibleName: I18n.tr("Send")
                // As Enter: while the assistant works, a question still goes alongside
                // or waits Up next, until one already waits beside a second.
                enabled: Assistant.draft.trim() !== "" && Assistant.connected && Assistant.attachmentsReady
                    && !Assistant.appOnly && !(Assistant.busy && Assistant.queue !== null && Assistant.sideBusy)
                onTriggered: Assistant.send()
            }
        }
    }

    // ---- who answers, and how ----------------------------------------------------------
    // A popup next to the logo, floating over what is under or above it.
    AssistantModelPicker {
        id: picker
        parent: root
        width: Math.min(Theme.scaled(296), root.width - root.padding * 2)
        x: root.width - root.padding - width
        y: root.pickerAbove ? root.padding + field.y - root.popupGap - height
            : root.padding + field.y + field.height + root.popupGap
        visible: root.pickerOpen && !Assistant.setupRequired && !root.voice
        radius: Theme.assistantPopupRadius
        continuing: root.continuing
        maximumHeight: root.pickerAbove
            ? root.room - root.padding * 2 - root.pickerTop - root.popupGap - field.height
            : root.room - root.padding * 2 - field.y - field.height - root.popupGap
        tailSide: root.pickerAbove ? "bottom" : "top"
        tailX: root.padding + buttons.x + agentButton.x + agentButton.width / 2 - x
        onCloseRequested: root.pickerOpen = false
    }

    // ---- first questions -----------------------------------------------------------
    Flow {
        id: suggestionFlow
        width: parent.width
        spacing: Theme.scaled(6)
        visible: Assistant.draft === "" && !root.continuing
            && !root.voice && Assistant.connected && !Assistant.setupRequired

        Repeater {
            model: root.suggestions

            delegate: Rectangle {
                id: chip
                required property var modelData
                readonly property bool moment: !!chip.modelData.reason
                width: Math.min(suggestionFlow.width, chipContent.implicitWidth + Theme.scaled(18))
                height: Theme.scaled(26)
                radius: height / 2
                color: chipMouse.containsMouse ? Theme.chipHover : Theme.chip
                activeFocusOnTab: true
                border.width: activeFocus ? Theme.focusRingWidth : moment ? 1 : Theme.cardEdgeWidth
                border.color: activeFocus ? Theme.focusRing
                    : moment ? (chip.modelData.warn ? Theme.amber : Theme.accentText) : Theme.cardEdge

                Rectangle {
                    visible: Theme.glassActive
                    anchors.fill: parent
                    radius: parent.radius
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: Theme.cardSheenTop }
                        GradientStop { position: 0.6; color: "transparent" }
                    }
                }
                Accessible.onPressAction: activate()
                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                        activate();
                        event.accepted = true;
                    }
                }
                function activate() {
                    if (chip.moment)
                        Assistant.useSituation();
                    if (chip.modelData.check)
                        Assistant.checkSystem();
                    else if (chip.modelData.notification)
                        root.explainNotification();
                    else if (chip.modelData.update)
                        Assistant.askAboutUpdate();
                    else if (chip.modelData.screen)
                        Assistant.askAboutScreen(chip.modelData.text);
                    else
                        Assistant.send(chip.modelData.text);
                }
                Accessible.role: Accessible.Button
                Accessible.name: chip.modelData.text
                Accessible.description: chip.modelData.reason || ""

                Row {
                    id: chipContent
                    anchors.centerIn: parent
                    spacing: Theme.scaled(4)

                    Sym {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: chip.moment
                        name: chip.modelData.glyph || ""
                        size: Theme.iconSmall
                        color: chip.modelData.warn ? Theme.amber : Theme.accentText
                    }
                    Text {
                        id: chipText
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(implicitWidth, suggestionFlow.width - Theme.scaled(40))
                        text: chip.modelData.text
                        elide: Text.ElideRight
                        color: chip.moment ? Theme.textHi : Theme.textMid
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                    }
                }

                MouseArea {
                    id: chipMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: chip.activate()
                }
            }
        }
    }

    // Why the first suggestion is there.
    Row {
        visible: suggestionFlow.visible && root.situational !== null
        spacing: Theme.scaled(5)

        Sym {
            anchors.verticalCenter: parent.verticalCenter
            name: "schedule"
            size: Theme.iconSmall
            color: Theme.textFaint
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: root.situational ? root.situational.reason : ""
            color: Theme.textFaint
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
        }
    }

    // ---- the last three conversations ---------------------------------------------------
    Column {
        width: parent.width
        visible: !root.continuing && root.recent.length > 0 && !root.voice
            && !root.transcribing && Assistant.connected && !Assistant.setupRequired
        spacing: 0

        Rectangle {
            width: parent.width
            height: 1
            color: Theme.hairline
            opacity: 0.6
        }

        Text {
            width: parent.width
            topPadding: Theme.scaled(8)
            bottomPadding: Theme.scaled(2)
            text: I18n.tr("Recent")
            color: Theme.textLow
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
            font.weight: Theme.weightSemibold
        }

        Repeater {
            model: root.recent

            delegate: AssistantConversationRow {
                required property var modelData
                required property int index
                width: root.width - root.padding * 2
                radius: Theme.assistantRowRadius
                row: modelData
                showPreview: index === 0
                onOpened: Assistant.openConversation(modelData.id)
            }
        }

        AssistantButton {
            anchors.right: parent.right
            visible: Assistant.conversations.length > root.recent.length
            label: I18n.format("All conversations (%1)", [Assistant.conversations.length])
            glyph: "arrow_forward"
            controlHeight: Theme.scaled(26)
            color: "transparent"
            onTriggered: Assistant.openHistory()
        }
    }

    // The service starts with the session; this is for one that stopped.
    AssistantButton {
        visible: !Assistant.connected
        label: I18n.tr("Start the assistant")
        glyph: "play_arrow"
        onTriggered: Assistant.fix("service")
    }

    Claim { active: root.visible && !Keybindings.loaded; onClaimed: Keybindings.refresh() }

    // ---- how to talk ------------------------------------------------------------------
    Item {
        id: agentLine
        width: parent.width
        height: Theme.scaled(22)
        // Nothing to say takes no room.
        visible: !Assistant.setupRequired && !root.voice && hint.text !== ""

        Text {
            id: hint
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(2)
            anchors.right: provider.left
            anchors.rightMargin: Theme.scaled(8)
            anchors.verticalCenter: parent.verticalCenter
            elide: Text.ElideRight
            text: Assistant.notice !== "" ? Assistant.notice
                : Assistant.busy ? I18n.tr("Another question is in progress.")
                // The logo says who continues; the keys are as in a new box.
                : root.continuing ? ""
                : Assistant.voiceAvailable && Assistant.talkShortcut !== ""
                    ? I18n.format("Hold %1 to talk", [Assistant.talkShortcut])
                : I18n.tr("Enter sends · Esc closes")
            color: Assistant.notice !== "" ? Theme.textMid : Theme.textFaint
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
        }

        Text {
            id: provider
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: Assistant.askAgentLabel
            textFormat: Text.PlainText
            color: Theme.textMid
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
        }
    }

    // Dropped files and images go with the question.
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

    // The microphone's level, only while recording.
    PwObjectTracker {
        objects: root.listening && Pipewire.defaultAudioSource ? [Pipewire.defaultAudioSource] : []
    }

    PwNodePeakMonitor {
        id: peaks
        node: Pipewire.defaultAudioSource
        enabled: root.listening && Dictation.recording
    }
}
