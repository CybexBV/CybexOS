pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import "WindowCommands.js" as WindowCommands

// Live MRU window switcher state for Alt+Tab / Alt+Shift+Tab. Captures are
// instantiated only inside WindowSwitcherWindow's lazy Loader while `open` is
// true, keeping zero ScreencopyView cost when dismissed.
//
// Hyprland.refreshToplevels() is asynchronous, so reading `focusHistoryID`
// immediately on Alt+Tab returns stale focus order from the previous refresh.
// Tracking `activewindowv2` events in-process keeps MRU order synchronous.
Singleton {
    id: root

    property bool open: false
    property ShellScreen screen: null
    property int selectedIndex: 0
    property var items: []
    property var mruOrder: []
    property var pendingActivation: null
    property bool surfaceKeyboardActive: false

    function recordFocus(rawAddress) {
        const key = WindowCommands.bareAddress(rawAddress);
        if (!key)
            return;
        if (mruOrder.length > 0 && mruOrder[0] === key)
            return;
        const next = [key];
        for (let i = 0; i < mruOrder.length; i++) {
            if (mruOrder[i] !== key)
                next.push(mruOrder[i]);
        }
        if (next.length > 64)
            next.length = 64;
        mruOrder = next;
    }

    function forgetWindow(rawAddress) {
        const key = WindowCommands.bareAddress(rawAddress);
        if (!key || mruOrder.indexOf(key) < 0)
            return;
        mruOrder = mruOrder.filter(item => item !== key);
    }

    Connections {
        target: Hyprland

        function onRawEvent(event) {
            if (!event)
                return;
            if (event.name === "activewindowv2") {
                const addr = String(event.data || "").trim();
                if (addr && addr !== "0" && addr !== "0x0")
                    root.recordFocus(addr);
            } else if (event.name === "closewindow") {
                root.forgetWindow(String(event.data || "").trim());
            }
        }
    }

    Component.onCompleted: {
        const active = Hyprland.activeToplevel;
        if (mruOrder.length === 0 && active && active.address)
            recordFocus(active.address);
    }

    function snapshotWindows() {
        const list = [];
        // Only seed from Hyprland.activeToplevel if no activewindowv2 event
        // has arrived yet: activeToplevel lags until async refreshToplevels()
        // finishes and would overwrite fresh MRU order with a stale window.
        if (mruOrder.length === 0) {
            const active = Hyprland.activeToplevel;
            if (active && active.address)
                recordFocus(active.address);
        }
        const rankMap = {};
        for (let i = 0; i < mruOrder.length; i++)
            rankMap[mruOrder[i]] = i;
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
            const key = WindowCommands.bareAddress(toplevel.address);
            const mruRank = key in rankMap ? rankMap[key] : 1000000 + focusId;
            const wsLabel = minimized ? I18n.tr("Minimized")
                : (ws && ws.id > 0 ? String(ws.id) : (ws ? String(ws.name || "") : ""));
            list.push({
                address: toplevel.address,
                title: String(toplevel.title || appClass || I18n.tr("Window")),
                appClass: appClass,
                workspaceLabel: wsLabel,
                minimized: minimized !== null,
                focusHistoryID: focusId,
                mruRank: mruRank,
                toplevel: toplevel
            });
        }
        list.sort((a, b) => a.mruRank - b.mruRank || a.focusHistoryID - b.focusHistoryID);
        return list;
    }

    function step(delta) {
        if (!open) {
            pendingActivation = null;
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

    function activateTarget(target) {
        if (!target || !target.address)
            return;
        if (target.minimized) {
            DesktopWorkspaces.activate(target.address);
            return;
        }
        const cmd = WindowCommands.focusWindow(target.address);
        if (cmd !== "" && DesktopWorkspaces.isLive(target.address))
            Hyprland.dispatch(cmd);
    }

    function flushPendingActivation() {
        const pending = pendingActivation;
        if (!pending)
            return;
        pendingActivation = null;
        activateTarget(pending);
    }

    function commit() {
        if (!open)
            return;
        const target = items[selectedIndex];
        // Set pendingActivation before closing `open` so a synchronous focus
        // loss or visibility change immediately sees the target to activate.
        pendingActivation = target && target.address
            ? { address: target.address, minimized: !!target.minimized }
            : null;
        open = false;
        items = [];
        if (!pendingActivation)
            return;
        // Wait for the overlay surface's wl_keyboard.leave before focusing the
        // target window so Hyprland's grab/exclusive-focus release cannot
        // refocus the window under the pointer right after our dispatch.
        if (!surfaceKeyboardActive)
            Qt.callLater(root.flushPendingActivation);
    }

    function cancel() {
        if (!open)
            return;
        pendingActivation = null;
        open = false;
        items = [];
        selectedIndex = 0;
    }
}
