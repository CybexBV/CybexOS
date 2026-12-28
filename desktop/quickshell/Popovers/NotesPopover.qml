pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/NotesHelpers.js" as NotesHelpers
import "../Common/PanelRegistryData.js" as PanelRegistry
import "Drawer"
import "Notes"

// Notes (owner's design, 2026-12-28, docs/shell-states.md): a box to write in,
// ready for the keyboard, and everything kept under it as cards. A card opens
// in the place of the write box and the others stay where they are. Notes
// themselves, what is being written, saving and Undo live in Common/Notes.qml:
// this panel stays warm between openings, but it may also be gone.
//
// The head and what is being written stay put; the cards scroll when the
// screen is too short for them.
Surface {
    id: root

    property string editingId: ""
    property bool searching: false
    // Where a note keeps its place while the panel is open, by id
    // (NotesHelpers.cardOrder).
    property var ranks: ({})
    property double now: Date.now()
    // On screen since it was last made ready.
    property bool shown: false
    property bool settled: false

    // Read from outside the scrolling part
    // (tests/quickshell/scroll-held-objects.test.cjs).
    readonly property var held: [columns]

    readonly property var matches: NotesHelpers.cardOrder(Notes.records, ranks, searching ? search.text : "")
    readonly property var order: matches.filter(id => id !== editingId)
    readonly property string quietText: !Notes.ready ? ""
        : Notes.count === 0 ? I18n.tr("Jot down a thought, a list or a link.")
        : matches.length === 0 ? I18n.format("No note has “%1” in it", [search.text.trim()]) : ""
    readonly property string statusText: Notes.error !== "" ? Notes.error
        : !Notes.ready ? I18n.tr("Loading…")
        : Notes.deletedRecord === null ? ""
        : NotesHelpers.isUntitled(Notes.deletedRecord.title) ? I18n.tr("Note deleted")
        : I18n.format("%1 deleted", [Notes.deletedRecord.title])

    focus: visible
    padding: Theme.scaled(11)
    spacing: 0
    cornerRadius: Theme.controlPanelRadius
    implicitWidth: availableWidth > 0 ? Math.min(Theme.drawerWidth, availableWidth) : Theme.drawerWidth

    // ---- how tall ---------------------------------------------------------------
    // Where it ends rather than where it is: the host's card goes there on the
    // same spring as the box on top.
    readonly property real topRoom: Theme.controlGap + (editingId !== "" ? editor.implicitHeight : composer.implicitHeight)
    readonly property real footRoom: statusText !== "" ? Theme.scaled(33) : 0
    readonly property real cardsLeast: Theme.scaled(60)
    readonly property real roomLeft: availableHeight > 0
        ? availableHeight - padding * 2 - head.height - topRoom - footRoom - Theme.controlGap : 4000
    readonly property real cardsRoom: quietText !== "" ? quiet.implicitHeight + Theme.scaled(26)
        : columns.full > 0 ? Math.min(columns.full, Math.max(cardsLeast, roomLeft)) + Theme.controlGap : 0
    implicitHeight: padding * 2 + head.height + topRoom + cardsRoom + footRoom

    // ---- opening and closing --------------------------------------------------------
    // As it should be before it shows: the write box ready, with what was left
    // in it, and the newest cards on top.
    function reset() {
        settled = false;
        editor.leave();
        editingId = "";
        searching = false;
        search.text = "";
        ranks = {};
        now = Date.now();
        composer.restore();
        composer.prepareFocus();
        flick.contentY = 0;
        columns.start();
        Qt.callLater(() => {
            root.settled = true;
            columns.glides = true;
        });
    }

    function syncTarget(name: string): void {
        if (shown || !Popouts.open || Popouts.currentName !== PanelRegistry.NOTES)
            return;
        reset();
        shown = true;
    }

    // It keeps what it shows: it is fading out.
    function leave() {
        shown = false;
        editor.leave();
    }

    // Hidden, it also lets go of the cards somebody scrolled to: undoing that
    // when it opens would be in the way.
    onVisibleChanged: {
        if (visible)
            return;
        leave();
        columns.made = columns.firstMade;
    }
    Component.onCompleted: reset()
    Component.onDestruction: editor.leave()

    Connections {
        target: Popouts

        function onChanged() {
            if (!Popouts.open || Popouts.currentName !== PanelRegistry.NOTES)
                root.leave();
        }
    }

    // "Today" becomes "Yesterday" while it is open.
    Timer {
        interval: 60000
        repeat: true
        running: root.visible
        onTriggered: root.now = Date.now()
    }

    // The keyboard to whatever is being written.
    function takeFocus() {
        if (editingId !== "")
            editor.takeFocus();
        else
            composer.takeFocus();
    }

    // ---- what the cards ask for --------------------------------------------------------
    function openNote(id) {
        if (editingId === id) {
            editor.takeFocus();
            return;
        }
        closeNote();
        if (!editor.begin(id))
            return;
        editingId = id;
        takeFocus();
    }

    // An edited note goes where its new time puts it.
    function closeNote() {
        if (editingId === "")
            return;
        editor.leave();
        const next = Object.assign({}, ranks);
        if (editor.touched)
            delete next[editingId];
        editingId = "";
        ranks = next;
    }

    // The keyboard goes back to the card it came from.
    function finishNote() {
        const id = editingId;
        closeNote();
        takeFocus();
        if (FocusModality.keyboard)
            Qt.callLater(() => columns.focusCard(root.order.indexOf(id)));
    }

    function removeNote(id) {
        const at = order.indexOf(id);
        takeFocus();
        Notes.remove(id);
        Notes.flush();
        if (FocusModality.keyboard && order.length > 0)
            Qt.callLater(() => columns.focusCard(Math.min(at, root.order.length - 1)));
    }

    function tick(id, line) {
        const note = Notes.record(id);
        if (note === null)
            return;
        if (!(id in ranks))
            ranks = Object.assign({}, ranks, { [id]: note.updatedAt });
        Notes.toggleCheck(id, line);
    }

    // ---- search ---------------------------------------------------------------------------
    function openSearch() {
        searching = true;
        search.takeFocus();
    }

    function closeSearch() {
        searching = false;
        search.text = "";
        takeFocus();
    }

    // What has the keyboard first, then the note, then the search, then the panel.
    function handleEscape(): bool {
        if (searching && (search.active || editingId === ""))
            closeSearch();
        else if (editingId !== "")
            finishNote();
        else
            return false;
        return true;
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_F && (event.modifiers & Qt.ControlModifier)) {
            root.openSearch();
            event.accepted = true;
        }
    }

    // ---- keeping the keyboard's place in view ------------------------------------------------
    function reveal(top, bottom) {
        if (!FocusModality.keyboard)
            return;
        const margin = Theme.controlGap + chrome.fadeSize;
        const most = Math.max(0, flick.contentHeight - flick.height);
        let next = flick.contentY;
        if (bottom + margin > next + flick.height)
            next = bottom + margin - flick.height;
        if (top - margin < next)
            next = top - margin;
        flick.contentY = Math.max(0, Math.min(next, most));
    }

    NoteTones {
        id: tones
    }

    // ---- the head ------------------------------------------------------------------------------
    Item {
        id: head
        width: parent.width
        height: Math.max(Theme.scaled(44), titles.implicitHeight + Theme.scaled(5))

        Column {
            id: titles
            visible: !root.searching
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(6)
            anchors.right: searchButton.left
            anchors.rightMargin: Theme.controlGap
            anchors.verticalCenter: searchButton.verticalCenter
            anchors.verticalCenterOffset: 1
            spacing: Theme.scaled(1)

            Text {
                width: parent.width
                text: I18n.tr("Notes")
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.heading
                font.weight: Theme.weightSemibold
                font.letterSpacing: -0.2
                color: Theme.textHi
                Accessible.role: Accessible.Heading
                Accessible.name: text
            }

            Text {
                objectName: "notesCount"
                width: parent.width
                text: Notes.count > 0 ? I18n.format("%1 kept on this computer", [Notes.count]) : I18n.tr("Kept on this computer")
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textMid
            }
        }

        NoteSearch {
            id: search
            visible: root.searching
            anchors.left: parent.left
            anchors.right: searchButton.left
            anchors.rightMargin: Theme.controlGap
            anchors.verticalCenter: searchButton.verticalCenter
            height: searchButton.height
            onLeftDown: columns.focusCard(0)
            onAccepted: if (root.order.length > 0) root.openNote(root.order[0])
        }

        DrawerIconButton {
            id: searchButton
            objectName: "notesSearch"
            anchors.right: parent.right
            y: Theme.scaled(2)
            width: Theme.scaled(34)
            height: width
            radius: Theme.controlMarkRadius
            color: Theme.controlTile
            glyph: root.searching ? "close" : "search"
            glyphSize: Theme.scaled(16, Theme.typeScale)
            accessibleName: root.searching ? I18n.tr("Close search") : I18n.tr("Search notes")
            onClicked: if (root.searching) root.closeSearch(); else root.openSearch()
        }
    }

    // ---- what is being written --------------------------------------------------------------------
    Spring {
        id: top
        to: root.topRoom
        live: root.settled && root.visible
        length: Theme.popoutMorphDuration
    }

    Item {
        width: parent.width
        height: Math.max(0, top.value)
        clip: top.moving

        NoteComposer {
            id: composer
            y: Theme.controlGap
            width: parent.width
            height: implicitHeight
            visible: root.editingId === ""
            onKept: flick.contentY = 0
            onLeftDown: columns.focusCard(0)
        }

        NoteEditor {
            id: editor
            y: Theme.controlGap
            width: parent.width
            height: implicitHeight
            visible: root.editingId !== ""
            tones: tones
            // Over half the screen, as long as the cards keep a strip of it.
            most: root.availableHeight > 0
                ? Math.min(root.availableHeight * 0.6, root.availableHeight - root.padding * 2 - head.height - root.footRoom
                    - Theme.controlGap * 2 - root.cardsLeast) : Theme.scaled(480)
            onDone: root.finishNote()
            onDeleted: {
                root.editingId = "";
                root.takeFocus();
            }
        }
    }

    // ---- the cards -----------------------------------------------------------------------------------
    Item {
        id: viewport
        width: parent.width
        height: root.cardsRoom

        Text {
            id: quiet
            objectName: "notesQuiet"
            visible: root.quietText !== ""
            anchors.centerIn: parent
            width: parent.width - Theme.scaled(24)
            text: root.quietText
            textFormat: Text.PlainText
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            maximumLineCount: 3
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textMid
            Accessible.role: Accessible.StaticText
            Accessible.name: text
        }

        Flickable {
            id: flick
            objectName: "notesScroll"
            visible: root.quietText === ""
            anchors.fill: parent
            anchors.topMargin: Theme.controlGap
            contentWidth: width
            contentHeight: columns.full
            interactive: contentHeight > height + 1
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.VerticalFlick
            flickDeceleration: 3000
            clip: true

            NoteColumns {
                id: columns
                width: flick.width
                height: full
                ids: root.order
                records: Notes.records
                tones: tones
                now: root.now
                reach: flick.contentY + Math.min(root.roomLeft, 4000) * 2
                onOpened: id => root.openNote(id)
                onRemoved: id => root.removeNote(id)
                onPinToggled: id => Notes.setStyle(id, { pinned: Notes.record(id).pinned !== true })
                onTicked: (id, line) => root.tick(id, line)
                onLeftUp: root.takeFocus()
                onReached: (top, bottom) => root.reveal(top, bottom)
            }
        }

        ScrollChrome {
            id: chrome
            visible: flick.visible && overflow
            anchors.fill: flick
            target: flick
            edgeColor: root.surfaceColor
        }
    }

    // ---- what just happened -----------------------------------------------------------------------------
    Item {
        id: foot
        objectName: "notesStatus"
        visible: root.statusText !== ""
        width: parent.width
        height: root.footRoom

        Text {
            objectName: "notesStatusText"
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(6)
            anchors.right: actions.left
            anchors.rightMargin: Theme.controlGap
            anchors.verticalCenter: actions.verticalCenter
            text: root.statusText
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightMedium
            color: Notes.error !== "" ? Theme.redText : Theme.textMid
            Accessible.role: Notes.error !== "" ? Accessible.AlertMessage : Accessible.StaticText
            Accessible.name: text
        }

        Row {
            id: actions
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            spacing: Theme.scaled(5)

            NoteButton {
                objectName: "notesRetry"
                visible: Notes.error !== ""
                label: I18n.tr("Retry")
                Accessible.name: I18n.tr("Retry saving notes")
                onTriggered: {
                    root.takeFocus();
                    Notes.retrySave();
                }
            }

            NoteButton {
                objectName: "notesUndo"
                visible: Notes.undoAvailable
                label: I18n.tr("Undo")
                Accessible.name: I18n.tr("Undo note deletion")
                onTriggered: {
                    root.takeFocus();
                    Notes.undoDelete();
                }
            }
        }
    }
}
