pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/KeybindHelpers.js" as KeybindHelpers
import "../Popovers"
import "../Popovers/Drawer"

// Everything a key does, one tile for each group, with a line to find it by
// what you want to do or by the keys. The rows are Hyprland's live bindings
// (Session.qml), so what is here is what the keys do.
DialogPage {
    id: root

    property real room: 0
    // Two, or three on a wide screen when two would scroll for long.
    property int columns: 2
    property var marks: ({})
    readonly property var all: Session.shortcutGroups
    readonly property var found: KeybindHelpers.filterGroups(all, field.text, I18n.actionLabel)
    readonly property string standing: all.length > 0 ? "" : Session.shortcutsLoading ? "loading"
        : Session.shortcutsError !== "" ? "error" : "empty"
    // How high it is with everything on it: while you search it shrinks from
    // below, and the line you type in stays put.
    readonly property real steadyHeight: implicitHeight - list.height + list.resting
    signal edit()

    function takeFocus() {
        if (field.visible)
            field.input.forceActiveFocus();
        else
            retry.forceActiveFocus();
    }

    function takeBack(): bool {
        if (field.text === "")
            return false;
        field.text = "";
        return true;
    }

    glyph: "keyboard"
    tint: "#625dc1"
    title: I18n.tr("Shortcuts")
    detail: standing !== "" ? ""
        : field.text === "" ? I18n.format("%1, and most of them are yours to change", [KeybindHelpers.countRows(all)])
        : I18n.format("%1 of %2", [KeybindHelpers.countRows(found), KeybindHelpers.countRows(all)])
    tools: HeadButton {
        objectName: "shortcutsEdit"
        glyph: "pencil"
        accessibleName: I18n.tr("Change them")
        onClicked: root.edit()
    }

    WellField {
        id: field
        objectName: "shortcutsSearch"
        visible: root.standing === ""
        width: parent.width
        height: Theme.scaled(38)
        glyph: "search"
        placeholder: I18n.tr("What do you want to do?")
        accessibleName: I18n.tr("Search shortcuts")
        input.objectName: "shortcutsSearchLine"
        onEdited: scroll.contentY = 0

        // The list moves under the line: the keyboard stays in it. Home and
        // End belong to what is typed, once there is something.
        input.Keys.onPressed: event => {
            const line = Theme.scaled(27) * 2;
            const steps = { [Qt.Key_Down]: line, [Qt.Key_Up]: -line, [Qt.Key_PageDown]: scroll.height * 0.9, [Qt.Key_PageUp]: -scroll.height * 0.9 };
            let to = steps[event.key] === undefined ? undefined : scroll.contentY + steps[event.key];
            if (field.text === "" && event.key === Qt.Key_Home)
                to = 0;
            else if (field.text === "" && event.key === Qt.Key_End)
                to = scroll.contentHeight;
            if (to === undefined)
                return;
            scroll.contentY = Math.max(0, Math.min(to, scroll.contentHeight - scroll.height));
            event.accepted = true;
        }
    }

    // ---- nothing to show ------------------------------------------------------------
    DialogText {
        objectName: "shortcutsState"
        visible: root.standing !== ""
        text: root.standing === "error" ? I18n.tr("Couldn't read your shortcuts right now.")
            : root.standing === "loading" ? I18n.tr("Reading your shortcuts…")
            : I18n.tr("There are no shortcuts to show yet.")
        // The technical reason, smaller: "hyprctl exited with status 1".
        reason: root.standing === "error" ? Session.shortcutsError : ""
    }

    DialogFoot {
        visible: root.standing === "error"

        DialogButton {
            id: retry
            objectName: "shortcutsRetry"
            label: I18n.tr("Try again")
            onTriggered: Session.refreshShortcuts()
        }
    }

    // ---- the groups --------------------------------------------------------------------
    Item {
        id: list
        visible: root.standing === ""
        width: parent.width
        height: Math.max(Theme.scaled(120), Math.min(root.room, full))
        readonly property real full: columnsRow.implicitHeight + (note.visible ? note.height : 0)
        property real resting: height
        onHeightChanged: if (field.text === "") resting = height

        Text {
            objectName: "shortcutsNone"
            visible: root.found.length === 0
            width: parent.width
            topPadding: Theme.scaled(22)
            horizontalAlignment: Text.AlignHCenter
            text: I18n.tr("Nothing does that yet.")
            wrapMode: Text.Wrap
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            color: Theme.textMid
            Accessible.role: Accessible.StaticText
            Accessible.name: text
        }

        Flickable {
            id: scroll
            objectName: "shortcutsScroll"
            anchors.fill: parent
            contentWidth: width
            contentHeight: parent.full
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Row {
                id: columnsRow
                spacing: Theme.controlGap

                Repeater {
                    model: KeybindHelpers.columnsFor(root.found, root.columns)

                    delegate: Column {
                        id: column

                        required property var modelData

                        width: (scroll.width - columnsRow.spacing * (root.columns - 1)) / root.columns
                        spacing: Theme.controlGap

                        Repeater {
                            model: column.modelData

                            delegate: ShortcutGroup {
                                required property var modelData
                                width: column.width
                                group: modelData
                                marks: root.marks
                            }
                        }
                    }
                }
            }

            Text {
                id: note
                y: columnsRow.implicitHeight
                visible: field.text === ""
                width: scroll.width
                leftPadding: Theme.scaled(4)
                topPadding: Theme.scaled(10)
                bottomPadding: Theme.scaled(4)
                wrapMode: Text.Wrap
                text: (Object.keys(root.marks).length > 0
                    ? I18n.tr("A dot marks a shortcut changed in Settings, a ring one you wrote by hand.") + " " : "")
                    + I18n.tr("Shortcuts you write yourself in ~/.config/cybexos/hypr/user.lua show here when they have a description.")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textFaint
            }
        }
        // The thumb beside the tiles, not on them.
        ScrollChrome {
            anchors.fill: scroll
            anchors.rightMargin: -Theme.scaled(8)
            target: scroll
        }
    }
}
