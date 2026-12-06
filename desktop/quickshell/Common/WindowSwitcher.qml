pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland

// Live MRU window switcher state for Alt+Tab / Alt+Shift+Tab. Captures are
// instantiated only inside WindowSwitcherWindow's lazy Loader while `open` is
// true, keeping zero ScreencopyView cost when dismissed.
Singleton {
    id: root

    property bool open: false
    property ShellScreen screen: null
    property int selectedIndex: 0
    property var items: []

    function snapshotWindows() {
        const list = [];
        for (const toplevel of Hyprland.toplevels.values) {
            if (!toplevel || !toplevel.address)
                continue;
            const ws = toplevel.workspace;
            const minimized = DesktopWorkspaces.minimizedWindow(toplevel.address);
            if (!minimized && (!ws || ws.id < 0 || String(ws.name || "").indexOf("special:") === 0))
                continue;
            const ipc = toplevel.lastIpcObject || {};
            if (!minimized && (ipc.mapped === false || ipc.hidden === true))
                continue;
            const wayland = toplevel.wayland;
            const appClass = String((wayland && wayland.appId) || ipc.class || ipc.initialClass || "");
            const focusId = typeof ipc.focusHistoryID === "number" ? ipc.focusHistoryID : 999999;
            const wsLabel = minimized ? I18n.tr("Minimized")
                : (ws && ws.id > 0 ? String(ws.id) : (ws ? String(ws.name || "") : ""));
            list.push({
                address: toplevel.address,
                title: String(toplevel.title || appClass || I18n.tr("Window")),
                appClass: appClass,
                workspaceLabel: wsLabel,
                minimized: minimized !== null,
                focusHistoryID: focusId,
                toplevel: toplevel
            });
        }
        list.sort((a, b) => a.focusHistoryID - b.focusHistoryID);
        return list;
    }

    function step(delta) {
        if (!open) {
            Popouts.close();
            Launcher.close();
            Overview.close();
            CaptureStudio.close();
            Hyprland.refreshToplevels();
            const list = snapshotWindows();
            if (list.length === 0)
                return;
            items = list;
            selectedIndex = list.length > 1
                ? (delta >= 0 ? 1 : list.length - 1) : 0;
            screen = Screens.focused ?? (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null);
            if (screen !== null)
                open = true;
            return;
        }
        if (items.length === 0) {
            cancel();
            return;
        }
        selectedIndex = (selectedIndex + delta + items.length) % items.length;
    }

    function selectIndex(index) {
        if (index >= 0 && index < items.length)
            selectedIndex = index;
    }

    function commit() {
        if (!open)
            return;
        const target = items[selectedIndex];
        open = false;
        items = [];
        if (target && target.address)
            DesktopWorkspaces.activate(target.address);
    }

    function cancel() {
        open = false;
        items = [];
        selectedIndex = 0;
    }
}
