pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// The panel's one line, always at its foot: ask, answer, ask something else
// while the assistant works, or search the conversations. What it holds
// belongs to what it is used for (`use`) and lives in Assistant, so it
// outlasts the panel:
//
//   "ask"     the draft of the conversation in view, with its attachments
//   "aside"   the question asked meanwhile, with its own
//   "search"  what History is searched for
//   "words"   nothing: what is said is written above, and a click here ends
//             the recording to change it first
//   "wait"    nothing: the assistant waits for a decision, or an app installs
//
// Enter sends, Shift+Enter breaks the line. What is at its end follows: who
// answers, the screen, the microphone, and once there are words, Send; while
// a question runs, Stop.
Rectangle {
    id: root

    property string use: "ask"
    // The line continues a conversation.
    property bool replying: false
    property bool pickerOpen: false
    readonly property bool typed: input.text.trim() !== ""
    readonly property bool typable: use === "ask" || use === "aside" || use === "search"
    readonly property bool typing: input.activeFocus
    // As Enter: while the assistant works, a question still goes alongside or
    // waits Up next, until one already waits beside a second.
    readonly property bool sendable: use === "words" ? Assistant.listening
        : use === "aside" ? typed
        : use === "ask" && Assistant.draft.trim() !== "" && Assistant.connected && Assistant.attachmentsReady
            && !Assistant.appOnly && !(Assistant.busy && Assistant.queue !== null && Assistant.sideBusy)

    signal submitted()
    signal pickerRequested()
    signal downPressed()
    signal talkRequested()

    objectName: "assistantLine"
    implicitHeight: Math.max(line.height, buttons.height) + (chips.visible ? chips.height + Theme.scaled(7) : 0)
        + Theme.scaled(12)
    height: implicitHeight
    radius: Theme.controlTileRadius
    color: Theme.controlWell
    border.width: input.activeFocus ? 1.5 : 0
    border.color: Theme.accentText

    // ---- what it holds --------------------------------------------------------
    function source() {
        return use === "aside" ? Assistant.asideDraft : use === "search" ? Assistant.historyQuery
            : use === "ask" ? Assistant.draft : "";
    }

    function keep(words) {
        if (use === "aside")
            Assistant.asideDraft = words;
        else if (use === "search")
            Assistant.historyQuery = words;
        else if (use === "ask")
            Assistant.draft = words;
    }

    function sync() {
        const words = source();
        if (input.text === words)
            return;
        input.syncing = true;
        input.text = words;
        input.cursorPosition = input.length;
        input.syncing = false;
    }

    function takeFocus() {
        input.forceActiveFocus();
    }

    function toEnd() {
        input.cursorPosition = input.length;
    }

    // A key pressed while something else in the panel had the keyboard.
    function type(words) {
        takeFocus();
        input.insert(input.cursorPosition, words);
    }

    onUseChanged: sync()
    Component.onCompleted: sync()

    Connections {
        target: Assistant

        function onDraftChanged() {
            root.sync();
        }
        function onAsideDraftChanged() {
            root.sync();
        }
        function onHistoryQueryChanged() {
            root.sync();
        }
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: root.typable || root.use === "words" ? Qt.IBeamCursor : Qt.ArrowCursor
        onClicked: {
            if (root.use === "words")
                Assistant.stopListening(false);
            else if (root.typable)
                root.takeFocus();
        }
    }

    // ---- what goes with it ----------------------------------------------------------
    AssistantAttachments {
        id: chips
        objectName: root.use === "aside" ? "assistantAsideAttachments" : "assistantAttachments"
        x: Theme.scaled(7)
        y: Theme.scaled(7)
        width: root.width - Theme.scaled(14)
        items: root.use === "aside" ? Assistant.asideAttachments : Assistant.attachments
        withScreen: root.use !== "aside"
        remove: root.use === "aside" ? id => Assistant.removeAsideAttachment(id) : id => Assistant.removeAttachment(id)
        visible: hasAny && (root.use === "ask" || root.use === "aside" || root.use === "words")
    }

    // ---- the words --------------------------------------------------------------------
    Flickable {
        id: line
        anchors.left: parent.left
        anchors.leftMargin: Theme.scaled(13)
        anchors.right: buttons.left
        anchors.rightMargin: Theme.scaled(6)
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.scaled(6)
        height: Math.max(Theme.scaled(33), Math.min(Theme.scaled(105), input.contentHeight + Theme.scaled(14)))
        contentWidth: width
        contentHeight: Math.max(height, input.contentHeight + Theme.scaled(14))
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height

        TextEdit {
            id: input
            property bool syncing: false

            objectName: "assistantField"
            y: Math.max(Theme.scaled(7), (line.height - contentHeight) / 2)
            width: line.width
            height: Math.max(line.height - y, contentHeight)
            wrapMode: TextEdit.Wrap
            readOnly: !root.typable
            enabled: root.typable
            activeFocusOnTab: root.typable
            selectByMouse: true
            color: Theme.textHi
            selectionColor: Theme.accentSoft
            selectedTextColor: Theme.textHi
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.subtitle
            Accessible.role: Accessible.EditableText
            Accessible.name: hint.text
            Accessible.description: root.use === "search" ? ""
                : I18n.tr("Enter sends. Shift Enter inserts a newline.")

            onTextChanged: {
                if (!syncing)
                    root.keep(text);
            }
            onActiveFocusChanged: {
                if (activeFocus)
                    Assistant.focusRequested = true;
            }
            onCursorRectangleChanged: {
                const top = y + cursorRectangle.y, end = top + cursorRectangle.height + Theme.scaled(7);
                if (end > line.contentY + line.height)
                    line.contentY = Math.min(end, line.contentHeight) - line.height;
                else if (top - Theme.scaled(7) < line.contentY)
                    line.contentY = Math.max(0, top - Theme.scaled(7));
            }

            // Esc is the panel's (AssistantPanel): it backs out one step.
            Keys.onPressed: event => {
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    if (event.modifiers & Qt.ShiftModifier && root.use !== "search")
                        input.insert(input.cursorPosition, "\n");
                    else
                        root.submitted();
                    event.accepted = true;
                } else if (event.key === Qt.Key_Down && root.use === "search") {
                    root.downPressed();
                    event.accepted = true;
                } else if (event.matches(StandardKey.Paste) && root.use === "ask") {
                    // A picture on the clipboard is attached; text pastes as usual.
                    // Every paste key: Ctrl+V, and Shift+Insert, which Super+V sends.
                    Assistant.pasteImage();
                }
            }

            Text {
                id: hint
                visible: input.text === "" && input.preeditText === ""
                width: parent.width
                text: {
                    switch (root.use) {
                    case "aside": return I18n.tr("Ask something else meanwhile…");
                    case "search": return I18n.tr("Search your conversations");
                    case "words": return Assistant.transcribing ? I18n.tr("Transcribing…")
                        : I18n.tr("Change the words before they go");
                    case "wait": return Assistant.appOnly ? I18n.tr("You can ask another question when Software finishes.")
                        : Assistant.waiting ? I18n.tr("It goes on once you have chosen")
                        : I18n.tr("One question at a time, and one that waits");
                    }
                    return !Assistant.connected ? I18n.tr("The assistant service is not running.")
                        : root.replying ? I18n.tr("Reply…")
                        : Assistant.voiceAvailable && Assistant.talkShortcut !== ""
                            ? I18n.format("Ask anything, or hold %1 and talk", [Assistant.talkShortcut])
                        : I18n.tr("Ask anything");
                }
                elide: Text.ElideRight
                color: Theme.textDim
                font: input.font
                Accessible.ignored: true
            }
        }
    }

    Row {
        id: buttons
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(6)
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.scaled(6)
        spacing: Theme.scaled(3)

        AssistantAgentButton {
            visible: root.use !== "search" && root.use !== "words"
            held: root.pickerOpen
            onTriggered: root.pickerRequested()
        }

        AssistantLineButton {
            objectName: "assistantScreenButton"
            visible: Settings.assistantScreenContext && root.use === "ask"
            glyph: "photo"
            accessibleName: Assistant.screenAttached ? I18n.tr("Remove the screenshot")
                : I18n.tr("Attach the screen")
            held: Assistant.screenAttached
            enabled: !Assistant.capturing
            onTriggered: Assistant.toggleScreen()
        }

        AssistantLineButton {
            objectName: "assistantTalkButton"
            visible: Assistant.voiceAvailable && root.use === "ask" && !root.typed
            glyph: "mic"
            accessibleName: I18n.tr("Talk instead of typing")
            onTriggered: root.talkRequested()
        }

        // Nothing typed: the running question can be stopped from here.
        AssistantLineButton {
            objectName: "assistantStop"
            visible: Assistant.busy && !root.typed && (root.use === "aside" || root.use === "wait") && !Assistant.appOnly
            round: true
            danger: true
            glyph: "stop"
            accessibleName: I18n.tr("Stop")
            onTriggered: Assistant.stop()
        }

        AssistantLineButton {
            objectName: "assistantSend"
            visible: root.typed && root.use !== "search" || root.use === "words" && Assistant.listening
            enabled: root.sendable
            round: true
            primary: true
            glyph: "arrow_upward"
            accessibleName: root.use === "words" ? I18n.tr("Ask Cybex") : I18n.tr("Send")
            onTriggered: root.submitted()
        }
    }
}
