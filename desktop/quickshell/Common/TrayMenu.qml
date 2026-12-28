pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Services.SystemTray

// Whose menu is open on the menubar (Popovers/TrayMenuPopover.qml).
Singleton {
    id: root

    property SystemTrayItem item: null
    readonly property bool open: Popouts.open && Popouts.currentName === "traymenu"

    // The tooltip's own title is what the app calls itself; its id is a last
    // resort.
    function nameOf(entry) {
        return !entry ? "" : entry.tooltipTitle !== "" ? entry.tooltipTitle : entry.title !== "" ? entry.title : entry.id;
    }

    // `host` is the menubar it is on, `anchor` the icon.
    function toggle(entry, host, isle, anchor) {
        if (open && item === entry) {
            Popouts.close();
            return;
        }
        item = entry;
        host.openPopout("traymenu", isle, anchor);
    }

    // The app went away under its open menu.
    onItemChanged: if (item === null && open) Popouts.close()
}
