pragma ComponentBehavior: Bound
import QtQuick
import "Common"
import "Common/KeybindHelpers.js" as KeybindHelpers
import "Common/ShortcutEditor.js" as ShortcutEditor
import "Dialogs"

// The shortcuts, from the Control Center or Super+K (Dialogs/ShortcutSheet.qml).
//
// Its rows are Hyprland's live bindings: Common/Session.qml runs
// `hyprctl binds -j` each time the sheet opens, and Common/KeybindHelpers.js
// groups every binding that carries a "Group: Label" description. A sheet
// that drifts from what the keys do is worse than none, so there is no
// hand-written list to drift.
//
// While the sheet is open it also holds Keybindings, only to mark rows that
// were changed in Settings (a filled dot) or come from user.lua (a ring).
DialogWindow {
    id: root

    readonly property var marks: Keybindings.loaded
        ? ShortcutEditor.sheetMarks(Keybindings.actions, Keybindings.userBinds) : ({})
    // How many columns it opened with: searching moves nothing aside.
    property int columns: 2
    readonly property real listRoom: Math.max(Theme.scaled(120),
        Math.min(root.room, root.outputHeight * 0.78) - Theme.scaled(43) - Theme.scaled(38) - Theme.scaled(14))

    layerName: "qs-shortcuts"
    name: I18n.tr("Shortcuts")
    screen: Session.screen ?? Screens.focused
    open: Session.keysOpen
    cardWidth: Theme.scaled(root.columns > 2 ? 948 : 634)
    contentHeight: sheet ? sheet.implicitHeight : root.listRoom
    steadyHeight: sheet ? sheet.steadyHeight : root.listRoom
    takeBack: () => sheet !== null && sheet.takeBack()
    onDismissed: Session.closeKeys()

    // The rows are in the picture first; marks may come a moment later.
    property bool marking: false
    onOpenChanged: {
        root.marking = false;
        if (!root.open)
            return;
        root.fit();
        Qt.callLater(() => {
            root.marking = root.open;
            if (root.sheet)
                root.sheet.takeFocus();
        });
    }
    Component.onCompleted: if (root.open) { root.fit(); Qt.callLater(() => root.marking = root.open); }

    // A third column where the screen has room for it and two would be more
    // than half as long again as what shows at once.
    function fit() {
        const longest = KeybindHelpers.columnsFor(Session.shortcutGroups, 2).reduce((most, groups) => Math.max(most,
            groups.reduce((sum, group) => sum + group.rows.length * Theme.scaled(27) + Theme.scaled(48), 0)), 0);
        root.columns = longest > root.listRoom * 1.5 && root.outputWidth >= Theme.scaled(948) * 1.5 ? 3 : 2;
    }

    Connections {
        target: Session
        // The first time, the rows arrive after the sheet.
        function onShortcutGroupsChanged() {
            if (!root.open)
                return;
            root.fit();
            Qt.callLater(() => { if (root.sheet) root.sheet.takeFocus(); });
        }
        function onShortcutsErrorChanged() { Qt.callLater(() => { if (root.sheet) root.sheet.takeFocus(); }); }
    }

    Claim {
        active: Session.keysOpen && root.marking
        onClaimed: Keybindings.acquire()
        onReleased: Keybindings.release()
    }

    // A few hundred rows and key caps: they are there while the sheet is to be
    // seen, its way out included, and not for the rest of the session.
    readonly property ShortcutSheet sheet: loader.item as ShortcutSheet

    Loader {
        id: loader
        width: parent.width
        focus: true
        active: root.present
        sourceComponent: ShortcutSheet {
            room: root.listRoom
            columns: root.columns
            marks: root.marks
            Component.onCompleted: Qt.callLater(takeFocus)
            onEdit: {
                Session.closeKeys();
                Settings.showPanel("shortcuts");
            }
            onClosed: Session.closeKeys()
        }
    }
}
