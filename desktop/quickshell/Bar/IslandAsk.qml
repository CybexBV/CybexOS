pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/AgentHelpers.js" as Helpers
import "../Popovers"

// What Claude Code or Codex asks, in the island: the command, the change or
// the question in full, and the answer. Everything that is allowed here can be
// read here; what is too long for that is only opened or refused.
Item {
    id: root

    required property Bar host
    required property var ask
    // How many there are, and whether this is the first of them.
    property int waiting: 1
    readonly property var given: ask?.ask ?? {}
    readonly property string kind: given.kind ?? ""
    readonly property var session: ask ? Agents.session(ask.key) : null
    readonly property var questions: kind === "questions" ? given.questions : []
    property int page: 0
    property var chosen: ({})
    readonly property var question: questions[page] ?? null
    readonly property bool oneTap: questions.length === 1 && !questions[0].many
    readonly property bool canAllow: ["command", "file", "address", "tool"].includes(kind) && given.cut !== true
    readonly property bool canDeny: ask !== null && !["plan", "elsewhere", "questions"].includes(kind)
    readonly property bool canOpen: ask !== null && Agents.canOpen(ask.key)
    readonly property string agentName: ask ? Helpers.SHORT[ask.agent] : ""

    signal answered()

    implicitHeight: body.height + 2 * Theme.px(10)

    // A click meant for the window behind it, or for the one before, is no
    // answer: the first half second counts for nothing.
    property bool armed: false
    onAskChanged: {
        page = 0;
        chosen = {};
        armed = false;
        arm.restart();
    }
    Timer {
        id: arm
        interval: 500
        running: true
        onTriggered: root.armed = true
    }

    function reply(what) {
        if (armed && ask) {
            Agents.answer(ask.id, what);
            answered();
        }
    }
    function pick(option) {
        if (!armed)
            return;
        chosen = Helpers.choose(chosen, page, question, option.id);
        if (oneTap)
            send();
    }
    function send() {
        const answers = Helpers.answers(questions, chosen);
        if (answers)
            reply({ answer: "choose", answers: answers });
    }

    readonly property string heading: {
        switch (kind) {
        case "command": return ask.tool === "apply_patch" ? I18n.tr("Make these changes?") : I18n.tr("Run this command?");
        case "file": return ask.tool === "Read" ? I18n.format("Read %1?", [Helpers.folder(given.path)])
            : I18n.format("Change %1?", [Helpers.folder(given.path)]);
        case "address": return I18n.tr("Open this address?");
        case "tool": return I18n.format("Use %1?", [ask.tool.replace(/^mcp__/, "").replace(/__/g, " · ")]);
        case "questions": return question ? question.question : "";
        case "plan": return I18n.tr("The plan is ready to read");
        }
        return I18n.format("%1 has a question", [agentName]);
    }
    readonly property string note: [kind === "file" ? given.path : kind === "questions" ? "" : given.note, given.rest]
        .filter(line => line).join("\n")

    Column {
        id: body
        x: Theme.px(14)
        y: Theme.px(10)
        width: parent.width - 2 * x
        spacing: Theme.px(8)

        Item {
            width: parent.width
            height: Theme.px(22)
            BrandIcon {
                id: brand
                width: Theme.px(16)
                height: width
                anchors.verticalCenter: parent.verticalCenter
                name: root.ask ? Helpers.BRANDS[root.ask.agent] : ""
            }
            Text {
                anchors.left: brand.right
                anchors.leftMargin: Theme.px(8)
                anchors.right: count.left
                anchors.rightMargin: Theme.px(8)
                anchors.verticalCenter: parent.verticalCenter
                text: root.session ? Helpers.NAMES[root.session.agent] + " · " + Helpers.title(root.session) : ""
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
                font.weight: Theme.weightMedium
                color: Theme.textLow
            }
            Text {
                id: count
                anchors.right: later.left
                anchors.rightMargin: text !== "" ? Theme.px(4) : 0
                anchors.verticalCenter: parent.verticalCenter
                text: root.waiting > 1 ? I18n.format("1 of %1", [root.waiting]) : ""
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
                font.features: Theme.tabularNumberFeatures
                color: Theme.textDim
            }
            IconButton {
                id: later
                objectName: "islandAskLater"
                anchors.right: parent.right
                anchors.rightMargin: -Theme.px(4)
                anchors.verticalCenter: parent.verticalCenter
                controlSize: Theme.px(24)
                symbol: "close"
                accessibleName: I18n.tr("Answer later")
                onTriggered: if (root.ask) Agents.fold(root.ask.id)
            }
        }

        Text {
            width: parent.width
            text: root.heading
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            maximumLineCount: 6
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightSemibold
            color: Theme.textHi
        }
        Text {
            visible: text !== ""
            width: parent.width
            text: root.note
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            maximumLineCount: 3
            elide: root.kind === "file" ? Text.ElideMiddle : Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textMid
        }

        // What it wants to do, word for word.
        Rectangle {
            visible: root.kind === "file" ? (root.given.edits ?? []).length > 0 : !!root.given.text
            width: parent.width
            height: Math.min(words.implicitHeight + 2 * Theme.px(8), Theme.px(168))
            radius: Theme.px(9)
            color: Theme.tile
            border.width: Theme.cardEdgeWidth
            border.color: Theme.cardEdge
            Flickable {
                id: scroll
                anchors.fill: parent
                anchors.margins: Theme.px(8)
                contentHeight: words.implicitHeight
                interactive: contentHeight > height
                boundsBehavior: Flickable.StopAtBounds
                clip: true
                Column {
                    id: words
                    width: scroll.width
                    spacing: Theme.px(4)
                    Code {
                        text: root.kind === "file" ? "" : root.given.text ?? ""
                    }
                    Repeater {
                        model: root.kind === "file" ? root.given.edits : []
                        delegate: Column {
                            id: edit
                            required property var modelData
                            width: words.width
                            spacing: Theme.px(2)
                            Code { text: edit.modelData.before; color: Theme.redText; font.strikeout: true }
                            Code { text: edit.modelData.after; color: Theme.ok }
                        }
                    }
                }
            }
            ScrollChrome {
                anchors.fill: parent
                target: scroll
                edgeColor: Theme.tile
            }
        }
        Text {
            visible: root.given.cut === true
            width: parent.width
            text: I18n.tr("Too long to show in full here. Read it in its own window.")
            wrapMode: Text.Wrap
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.amber
        }

        Column {
            visible: root.question !== null
            width: parent.width
            spacing: Theme.px(4)
            Repeater {
                model: root.question ? root.question.options : []
                delegate: Rectangle {
                    id: choice
                    required property var modelData
                    required property int index
                    readonly property bool on: (root.chosen[root.page] ?? []).includes(modelData.id)
                    objectName: "islandAskOption" + index
                    width: parent.width
                    height: Math.max(Theme.listRowHeight, option.implicitHeight + Theme.px(12))
                    radius: Theme.px(9)
                    color: on ? Theme.segmentSelected : pointed.over ? Theme.hoverFillStrong : Theme.tile
                    border.width: Theme.focusWidth(activeFocus) || (on ? 1 : Theme.cardEdgeWidth)
                    border.color: activeFocus ? Theme.focusRing : on ? Theme.accent : Theme.cardEdge
                    activeFocusOnTab: true
                    Accessible.role: root.question?.many ? Accessible.CheckBox : Accessible.RadioButton
                    Accessible.name: modelData.label
                    Accessible.description: modelData.note
                    Accessible.checked: on
                    Accessible.onPressAction: root.pick(modelData)
                    Keys.onPressed: event => {
                        if ([Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space].includes(event.key)) {
                            root.pick(modelData);
                            event.accepted = true;
                        }
                    }
                    Sym {
                        id: box
                        x: Theme.px(10)
                        anchors.verticalCenter: parent.verticalCenter
                        size: Theme.iconMedium
                        name: root.question?.many ? (choice.on ? "check_box" : "check_box_outline_blank")
                            : choice.on ? "radio_button_checked" : "radio_button_unchecked"
                        color: choice.on ? Theme.accentText : Theme.textLow
                    }
                    Column {
                        id: option
                        anchors.left: box.right
                        anchors.leftMargin: Theme.px(8)
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.px(10)
                        anchors.verticalCenter: parent.verticalCenter
                        Text {
                            width: parent.width
                            text: choice.modelData.label
                            textFormat: Text.PlainText
                            wrapMode: Text.Wrap
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.control
                            font.weight: Theme.weightMedium
                            color: Theme.textHi
                        }
                        Text {
                            visible: text !== ""
                            width: parent.width
                            text: choice.modelData.note
                            textFormat: Text.PlainText
                            wrapMode: Text.Wrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.secondary
                            color: Theme.textLow
                        }
                    }
                    PointerCheck {
                        id: pointed
                        host: root.host
                        target: choice
                        hovered: true
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.pick(choice.modelData)
                    }
                }
            }
        }

        Item {
            width: parent.width
            height: Theme.inlineActionHeight
            visible: root.canOpen || root.canDeny || root.questions.length > 0 && !root.oneTap
            ActionButton {
                objectName: "islandAskOpen"
                visible: root.canOpen
                glyph: "open_in_new"
                label: I18n.tr("Open window")
                fill: "transparent"
                tint: Theme.textMid
                onTriggered: Agents.open(root.ask.key)
            }
            Row {
                anchors.right: parent.right
                spacing: Theme.controlSpacing
                ActionButton {
                    objectName: "islandAskDeny"
                    visible: root.canDeny
                    label: I18n.tr("Don't allow")
                    tint: Theme.textHi
                    onTriggered: root.reply({ answer: "deny" })
                }
                ActionButton {
                    objectName: "islandAskAllow"
                    visible: root.canAllow
                    primary: true
                    label: I18n.tr("Allow")
                    onTriggered: root.reply({ answer: "allow" })
                }
                ActionButton {
                    visible: root.questions.length > 1 && root.page > 0
                    label: I18n.tr("Back")
                    onTriggered: root.page--
                }
                ActionButton {
                    objectName: "islandAskNext"
                    visible: root.questions.length > 0 && !root.oneTap
                    readonly property bool last: root.page === root.questions.length - 1
                    enabled: (root.chosen[root.page] ?? []).length > 0
                    primary: true
                    label: last ? I18n.tr("Answer") : I18n.format("Next · %1 of %2", [root.page + 1, root.questions.length])
                    onTriggered: {
                        if (last)
                            root.send();
                        else if (root.armed)
                            root.page++;
                    }
                }
            }
        }
    }

    component Code: Text {
        visible: text !== ""
        width: parent ? parent.width : 0
        textFormat: Text.PlainText
        wrapMode: Text.WrapAnywhere
        font.family: Theme.fontMono
        font.pixelSize: Theme.typography.secondary
        color: Theme.textHi
    }
}
