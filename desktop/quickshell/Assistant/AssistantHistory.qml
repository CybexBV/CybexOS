pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "../Common"
import "../Common/AssistantHelpers.js" as AssistantHelpers
import "../Popovers"

// Every conversation kept on this computer (docs/assistant.md), a tile per
// day, newest first; the panel's line searches their questions and answers. A
// row opens its conversation to read and continue; Delete removes one, with
// Undo until the panel closes; Clear removes every one after asking here.
Item {
    id: root

    property real viewport: implicitHeight
    readonly property var groups: AssistantHelpers.groupConversations(Assistant.historyRows, Assistant.today)
    // The groups as one list, each day's heading before its conversations,
    // keyed so a refresh keeps the rows it still holds.
    readonly property var entries: {
        const flat = [];
        for (const group of root.groups) {
            flat.push({ heading: true, group: group.group, first: flat.length === 0, key: "group:" + group.group });
            group.rows.forEach((row, index) => flat.push({ heading: false, row: row, key: "row:" + row.id,
                first: index === 0, last: index === group.rows.length - 1 }));
        }
        return flat;
    }
    readonly property bool searching: Assistant.historyQuery.trim() !== ""
    readonly property real extra: (toast.visible ? toast.height + Theme.controlGap : 0)
        + (confirm.visible ? confirm.height + Theme.controlGap : 0)

    objectName: "assistantHistory"
    implicitHeight: list.contentHeight + extra
    height: viewport

    function groupLabel(group) {
        switch (group) {
        case "today": return I18n.tr("Today");
        case "yesterday": return I18n.tr("Yesterday");
        case "week": return I18n.tr("Earlier this week");
        default: return I18n.tr("Older");
        }
    }

    // Enter in the line opens the first one found.
    function openFirst() {
        const first = root.entries.find(entry => !entry.heading);
        if (first)
            Assistant.openConversation(first.row.id);
    }

    function focusFirst() {
        for (let i = 0; i < root.entries.length; i++) {
            if (root.entries[i].heading)
                continue;
            list.positionViewAtIndex(i, ListView.Contain);
            // The row is the first thing Tab reaches in its entry.
            const entry = list.itemAtIndex(i);
            const row = entry ? entry.nextItemInFocusChain(true) : null;
            if (row)
                row.forceActiveFocus();
            return;
        }
    }

    // Asked once, here in the panel, above what it is about.
    AssistantTile {
        id: confirm
        visible: Assistant.confirmingClear
        height: visible ? implicitHeight : 0
        color: Theme.redBgSoft
        border.width: 0
        spacing: Theme.scaled(5)

        Text {
            width: parent.width
            text: Assistant.conversations.length === 1 ? I18n.tr("Clear the conversation?")
                : I18n.format("Clear all %1 conversations?", [Assistant.conversations.length])
            wrapMode: Text.Wrap
            color: Theme.textHi
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.title
            font.weight: Theme.weightSemibold
        }

        Text {
            readonly property var running: Assistant.busy && Assistant.busyConversation !== ""
                ? Assistant.conversations.find(row => row.id === Assistant.busyConversation) ?? null : null
            width: parent.width
            text: I18n.tr("This removes your conversations from this computer. This can’t be undone.")
                + (running ? " " + I18n.format("“%1” is still working and will be stopped. A change it already staged stays in Software Update.",
                    [running.title || ""]) : "")
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.textMid
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
        }

        AssistantChoices {
            PanelButton {
                objectName: "assistantClearHistory"
                height: Theme.scaled(31)
                danger: true
                label: I18n.tr("Clear all")
                onTriggered: Assistant.clearHistory()
            }

            PanelButton {
                height: Theme.scaled(31)
                label: I18n.tr("Cancel")
                onTriggered: Assistant.confirmingClear = false
            }
        }
    }

    // Only the conversations in view (and some around them) are built,
    // however long the list is.
    ListView {
        id: list
        objectName: "assistantHistoryList"
        y: confirm.visible ? confirm.height + Theme.controlGap : 0
        width: root.width
        height: Math.max(0, root.viewport - root.extra)
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height + 1
        reuseItems: true
        cacheBuffer: 400
        model: ScriptModel {
            values: root.visible ? root.entries : []
            objectProp: "key"
        }

        delegate: Item {
            id: entry
            required property var modelData
            required property int index
            readonly property bool heading: modelData.heading
            width: list.width
            height: loader.height

            // A day's rows lie on one tile, drawn a row at a time.
            Rectangle {
                visible: !entry.heading
                width: parent.width
                height: parent.height
                color: Theme.controlTile
                topLeftRadius: entry.modelData.first ? Theme.controlTileRadius : 0
                topRightRadius: topLeftRadius
                bottomLeftRadius: entry.modelData.last ? Theme.controlTileRadius : 0
                bottomRightRadius: bottomLeftRadius
            }

            Loader {
                id: loader
                width: parent.width
                sourceComponent: entry.heading ? headingText : conversationRow
            }

            Component {
                id: headingText

                Text {
                    width: entry.width
                    leftPadding: Theme.scaled(6)
                    topPadding: Theme.scaled(entry.modelData.first ? 2 : 11)
                    bottomPadding: Theme.scaled(5)
                    text: root.groupLabel(entry.modelData.group || "")
                    color: Theme.textDim
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    font.weight: Theme.weightSemibold
                }
            }

            Component {
                id: conversationRow

                Item {
                    readonly property real above: entry.modelData.first ? Theme.scaled(4) : 0
                    readonly property real below: entry.modelData.last ? Theme.scaled(4) : 0
                    width: entry.width
                    height: conversation.height + above + below

                    AssistantConversationRow {
                        id: conversation
                        x: Theme.scaled(4)
                        y: parent.above
                        width: parent.width - Theme.scaled(8)
                        row: entry.modelData.row || ({})
                        deletable: true
                        onOpened: Assistant.openConversation(entry.modelData.row.id)
                        onDeleteRequested: Assistant.deleteConversation(entry.modelData.row.id)
                        // Tab through the rows keeps the focused one in view.
                        onActiveFocusChanged: {
                            if (activeFocus)
                                list.positionViewAtIndex(entry.index, ListView.Contain);
                        }
                    }
                }
            }
        }

        footer: Column {
            width: list.width
            visible: Assistant.historyRows.length === 0
            height: visible ? implicitHeight : 0
            topPadding: Theme.scaled(22)
            bottomPadding: Theme.scaled(22)
            spacing: Theme.scaled(3)

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: root.searching ? I18n.format("Nothing matches “%1”.", [Assistant.historyQuery.trim()])
                    : I18n.tr("No conversations yet.")
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Theme.textMid
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.control
            }

            Text {
                width: parent.width
                visible: !root.searching
                horizontalAlignment: Text.AlignHCenter
                text: I18n.tr("Your conversations appear here.")
                wrapMode: Text.Wrap
                color: Theme.textDim
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
            }
        }
    }

    // ---- Undo for the one just deleted ---------------------------------------------------
    AssistantTile {
        id: toast
        objectName: "assistantDeleted"
        anchors.bottom: parent.bottom
        visible: Assistant.deletedConversation !== null
        height: visible ? implicitHeight : 0
        topInset: Theme.scaled(5)

        Item {
            width: parent.width
            height: Theme.scaled(27)

            Text {
                anchors.left: parent.left
                anchors.right: undoButton.left
                anchors.rightMargin: Theme.scaled(8)
                anchors.verticalCenter: parent.verticalCenter
                text: Assistant.deletedConversation
                    ? I18n.format("Deleted “%1”", [Assistant.deletedConversation.title || ""]) : ""
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: Theme.textMid
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
            }

            PanelButton {
                id: undoButton
                objectName: "assistantUndoDelete"
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                label: I18n.tr("Undo")
                onTriggered: Assistant.undoDelete()
            }
        }
    }
}
