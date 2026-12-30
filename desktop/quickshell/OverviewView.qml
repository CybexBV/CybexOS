pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import Quickshell.Widgets
import "Common"
import "Common/LauncherProviders.js" as LauncherHelpers
import "Common/OverviewHelpers.js" as OverviewHelpers
import "Common/WindowCommands.js" as WindowCommands
import "Common/WorkspaceHelpers.js" as WorkspaceHelpers
import "Settings"

// The overview's content, constructed only while OverviewWindow is mapped.
// A search field, a horizontal strip of every workspace (small tiles with
// the workspace's apps, no captures), and larger live previews of one
// workspace's windows in their screen order (OverviewHelpers.previewLayout).
// Typing searches every workspace at once.
//
//   click a preview / Enter   focus the window, switching workspace
//   click a workspace         preview it; click it again to go there
//   arrows, Tab               move between previews; Up reaches the strip
//   Page Up/Down              walk the workspaces
//   Ctrl+S                    manage saved desktops
//   typing                    find a window on any workspace
//   drag a preview            move the window to a workspace in the strip
//   Esc                       clear the search, then close
//
// Motion (Theme.overviewDuration, none with reduced motion): the current
// workspace's windows glide from their real place into the previews as the
// overview opens, and a chosen window glides back onto its real place as it
// closes. The overview closes at once, so neither the keyboard nor the
// pointer ever waits for the glide. Three fingers on the touchpad hold the
// windows anywhere on that way (Common/Overview.qml).
//
// Tiles and previews are keyed by workspace id and window address, so a
// title change or a focus event updates bindings instead of recreating a
// capture, and a window that closes while the overview is up just leaves.
FocusScope {
    id: root

    required property ShellScreen output
    // The chrome's opacity, from OverviewWindow. A gliding preview is not
    // faded with it.
    property real presence: 1

    focus: true

    // ---- live state ------------------------------------------------------
    readonly property var toplevels: Hyprland.toplevels.values
    readonly property var toplevelByAddress: {
        const map = {};
        for (const toplevel of toplevels)
            map[toplevel.address] = toplevel;
        return map;
    }
    // Plain records for the helpers. A window on a special workspace (the
    // scratchpad) or one hidden behind its group's active tab is left out.
    readonly property var windows: toplevels.map(toplevel => root.record(toplevel))
        .filter(entry => entry !== null)
    readonly property var windowByAddress: {
        const map = {};
        for (const entry of windows)
            map[entry.address] = entry;
        return map;
    }
    readonly property var workspaceRecords: {
        const records = Hyprland.workspaces.values.map(workspace => ({
            id: workspace.id, name: workspace.name,
            workspaceName: workspace.name, kind: WindowCommands.workspaceKind(workspace),
            monitor: workspace.monitor ? workspace.monitor.name : "",
            active: workspace.active
        }));
        if (DesktopWorkspaces.ready) {
            for (const row of DesktopWorkspaces.snapshot.workspaces) {
                const monitor = DesktopWorkspaces.monitor(row.monitor);
                const entry = records.find(record => record.id === row.id);
                if (entry) {
                    if (entry.kind === "numbered") {
                        entry.monitor = row.monitor;
                        entry.active = monitor !== null && monitor.activeWorkspace === row.id;
                    }
                } else {
                    records.push({ id: row.id, name: row.label, monitor: row.monitor,
                        kind: "numbered", workspaceName: String(row.id),
                        active: monitor !== null && monitor.activeWorkspace === row.id });
                }
            }
        }
        return records;
    }
    readonly property var entries: WorkspaceHelpers.decorateOverview(
        OverviewHelpers.workspaceEntries(workspaceRecords, windows, { authoritative: DesktopWorkspaces.ready }),
        DesktopWorkspaces.snapshot, output.name)
    // Tiles are recreated only when the set of workspaces changes.
    readonly property string tilesKey: JSON.stringify(entries.map(entry => ({
        id: entry.id, name: entry.name, monitor: entry.monitor, isNew: entry.isNew,
        kind: entry.kind, workspaceName: entry.workspaceName,
        layout: entry.layout || "", nativeLayout: entry.nativeLayout || "", guest: entry.guest === true
    })))
    readonly property var tiles: JSON.parse(tilesKey)
    readonly property int focusedWorkspaceId: Hyprland.focusedWorkspace
        ? Hyprland.focusedWorkspace.id : -1

    // No window anywhere: the view says so and offers one way on, the
    // launcher, instead of a row of window actions with nothing to act on.
    readonly property bool empty: windows.length === 0

    readonly property real outputAspect: output.width / Math.max(1, output.height)
    readonly property var windowCounts: {
        const counts = {};
        for (const entry of windows)
            counts[entry.workspaceId] = (counts[entry.workspaceId] || 0) + 1;
        return counts;
    }

    // ---- the strip ---------------------------------------------------------
    readonly property var strip: OverviewHelpers.stripLayout(tiles.length, stripArea.width, outputAspect, {
        spacing: Theme.scaled(18),
        labelHeight: Theme.scaled(32),
        maxTileWidth: Theme.scaled(empty ? 176 : 216),
        minTileWidth: Theme.scaled(64)
    })

    property string query: ""
    readonly property bool searching: query.trim() !== ""
    readonly property var scores: OverviewHelpers.filterScores(windows, query,
        LauncherHelpers.windowScore)
    property string selected: ""
    // A workspace chosen in the strip with the keyboard, or -1 while the
    // selection is on a window.
    property int selectedTileIndex: -1
    onTilesChanged: {
        if (selectedTileIndex >= tiles.length)
            selectedTileIndex = tiles.length - 1;
    }
    // The workspace the previews show: the one on this output as the
    // overview opens, then whichever is picked in the strip.
    property int previewId: -1
    // The workspace on this output as the overview opened: its windows are
    // the ones on screen, so only they glide in from their real place.
    property int openedWorkspaceId: -1
    readonly property var previewTile: selectedTileIndex >= 0 && tiles[selectedTileIndex]
        ? tiles[selectedTileIndex]
        : tiles.find(tile => !tile.isNew && tile.id === previewId) ?? null
    readonly property int previewWorkspaceId: previewTile && !previewTile.isNew ? previewTile.id : -1

    // ---- the previews ------------------------------------------------------
    readonly property var shown: OverviewHelpers.previewWindows(windows, previewWorkspaceId,
        scores, query, tiles.map(tile => tile.id))
    // Previews are recreated only when the set or order of windows changes.
    readonly property string shownKey: JSON.stringify(shown.map(entry => entry.address))
    readonly property var shownAddresses: JSON.parse(shownKey)
    readonly property var preview: OverviewHelpers.previewLayout(shown.map(entry => entry.size),
        previewArea.width, previewArea.height, {
            spacing: Theme.scaled(28),
            labelHeight: Theme.scaled(40),
            maxScale: 0.62,
            minSize: Theme.scaled(48),
            fallback: [output.width * 0.6, output.height * 0.6]
        })
    readonly property var items: OverviewHelpers.previewItems(shownAddresses, preview.cards)
    readonly property bool anyMatch: !searching || shown.length > 0
    readonly property var selectedWindow: selectedTileIndex < 0 ? windowFor(selected) : null
    readonly property var selectedWorkspaceTarget: selectedTileIndex >= 0 ? tiles[selectedTileIndex]
        : selectedWindow ? { id: selectedWindow.workspaceId, kind: selectedWindow.workspaceKind,
            workspaceName: selectedWindow.workspaceName }
        : previewTile && !previewTile.isNew ? previewTile : Hyprland.focusedWorkspace

    // ---- motion ------------------------------------------------------------
    // 1 while the previews sit on their real windows as the overview opens,
    // easing to 0; 0 to 1 for the chosen window as it closes.
    property real enterProgress: 0
    // The same while three fingers have it (Overview.swiping).
    readonly property real awayProgress: Overview.swiping ? 1 - Overview.reach : enterProgress
    property string launchAddress: ""
    property real launchProgress: 0

    NumberAnimation {
        id: enterAnimation
        target: root
        property: "enterProgress"
        from: 1
        to: 0
        duration: Theme.overviewDuration
        easing.type: Easing.BezierSpline
        easing.bezierCurve: Theme.easeOutCurve
    }

    NumberAnimation {
        id: launchAnimation
        target: root
        property: "launchProgress"
        from: 0
        to: 1
        duration: Theme.overviewDuration
        easing.type: Easing.BezierSpline
        easing.bezierCurve: Theme.easeOutCurve
        onFinished: Overview.endGlide()
    }

    // Read once as the overview opens: an exclusive overlay can take the
    // compositor's notion of the focused window with it.
    property string initialActive: ""

    // ---- drag to a workspace in the strip --------------------------------
    property string dragAddress: ""
    property point dragPoint: Qt.point(0, 0)
    readonly property bool overStrip: dragAddress !== "" && dragPoint.x >= stripArea.x
        && dragPoint.x < stripArea.x + stripArea.width && dragPoint.y >= stripArea.y
        && dragPoint.y < stripArea.y + stripArea.height
    readonly property int dropIndex: !overStrip ? -1
        : OverviewHelpers.cellAt(strip.cells, dragPoint.x - stripArea.x + stripArea.contentX, dragPoint.y - stripArea.y)
    readonly property string dropZone: {
        if (dragAddress === "" || dropIndex < 0 || dropIndex >= tiles.length)
            return "move";
        const tile = tiles[dropIndex];
        const cell = strip.cells[dropIndex];
        if (!tile || tile.isNew || !cell || (windowCounts[tile.id] || 0) === 0)
            return "move";
        return OverviewHelpers.dropZoneFor(cell, dragPoint.x - stripArea.x + stripArea.contentX, dragPoint.y - stripArea.y);
    }

    function record(toplevel) {
        const workspace = toplevel.workspace;
        const minimized = DesktopWorkspaces.minimizedWindow(toplevel.address);
        if (!minimized && (!workspace || OverviewHelpers.isSpecialWorkspace({ id: workspace.id, name: workspace.name })))
            return null;
        const ipc = toplevel.lastIpcObject || {};
        if (!minimized && (ipc.mapped === false || ipc.hidden === true))
            return null;
        const wayland = toplevel.wayland;
        return {
            address: toplevel.address,
            workspaceId: minimized ? minimized.workspace : workspace.id,
            workspaceKind: minimized ? "numbered" : WindowCommands.workspaceKind(workspace),
            workspaceName: minimized ? String(minimized.workspace) : workspace.name,
            minimized: minimized !== null,
            title: toplevel.title || "",
            appClass: (wayland && wayland.appId) || ipc.class || ipc.initialClass || "",
            at: minimized ? undefined : ipc.at,
            size: minimized ? undefined : ipc.size,
            floating: !minimized && ipc.floating === true,
            // 1 is maximized, which keeps its tiled geometry; 2 and 3 cover
            // the monitor.
            fullscreen: !minimized && (ipc.fullscreen === true || Number(ipc.fullscreen) >= 2),
            focusHistoryID: ipc.focusHistoryID,
            activated: toplevel.activated
        };
    }

    function iconFor(appClass) {
        if (appClass === "")
            return "";
        const entry = DesktopEntries.heuristicLookup(appClass);
        const name = entry && entry.icon ? entry.icon : appClass;
        const resolved = Icons.path(name);
        if (resolved !== "")
            return resolved;
        if (Icons.indexed)
            return Icons.path("application-x-executable");
        return Quickshell.iconPath(name, "application-x-executable");
    }

    // The app's own name for a preview's label, from its desktop entry.
    function appNameFor(appClass) {
        if (appClass === "")
            return "";
        const entry = DesktopEntries.heuristicLookup(appClass);
        return entry && entry.name ? entry.name : appClass;
    }

    function windowFor(address) {
        return windowByAddress[address] ?? null;
    }

    function settleSelection() {
        if (selectedTileIndex >= 0) {
            selected = "";
            return;
        }
        selected = OverviewHelpers.reselect(items, selected, scores, initialActive, query);
    }

    function move(direction) {
        // With no windows the workspaces are all there is to choose, so the
        // arrows and Tab walk those; the first press lands on the current one.
        if (empty) {
            selectWorkspace(selectedTileIndex < 0 ? 0
                : ["next", "right", "down"].indexOf(direction) !== -1 ? 1 : -1);
            return;
        }
        // In the strip, sideways walks the workspaces (the previews follow)
        // and Down returns to the previewed workspace's windows.
        if (selectedTileIndex >= 0) {
            if (direction === "down")
                leaveStrip();
            else if (direction !== "up")
                selectWorkspace(direction === "right" || direction === "next" ? 1 : -1);
            return;
        }
        // Nothing to select in the previews: the keys go to the strip.
        if (items.length === 0) {
            enterStrip();
            if (direction !== "up" && direction !== "down")
                selectWorkspace(direction === "right" || direction === "next" ? 1 : -1);
            return;
        }
        const index = OverviewHelpers.indexOfAddress(items, selected);
        const next = direction === "next" || direction === "previous"
            ? OverviewHelpers.step(items, index, direction === "next" ? 1 : -1)
            : OverviewHelpers.navigate(items, index, direction);
        // Up from the top row of previews reaches the strip.
        if (direction === "up" && next === index) {
            enterStrip();
            return;
        }
        if (next >= 0)
            selected = items[next].address;
    }

    function enterStrip() {
        selectedTileIndex = Math.max(0, tiles.findIndex(tile => !tile.isNew && tile.id === previewWorkspaceId));
        selected = "";
    }

    // Back to the windows of the workspace chosen in the strip, if it has
    // any; an empty one or New workspace keeps the selection in the strip.
    function leaveStrip() {
        const tile = tiles[selectedTileIndex];
        if (!tile || tile.isNew || (!searching && (windowCounts[tile.id] || 0) === 0))
            return;
        previewId = tile.id;
        selectedTileIndex = -1;
        settleSelection();
    }

    // A click on a workspace previews it; a click on the one already
    // previewed goes there, and New workspace makes one at once.
    function pickWorkspace(tile) {
        if (tile.isNew || (!searching && selectedTileIndex < 0 && tile.id === previewWorkspaceId)) {
            activateWorkspace(tile);
            return;
        }
        filterInput.text = "";
        selectedTileIndex = -1;
        previewId = tile.id;
        settleSelection();
        takeKeys();
    }

    // Hyprland falls back to the active window when a selector does not
    // resolve, so every dispatch first checks the window is still here.
    function activateWindow(address) {
        const command = root.toplevelByAddress[address] ? DesktopWorkspaces.activateCommand(address) : "";
        if (command === "")
            return;
        startLaunch(address);
        Overview.close();
        DesktopWorkspaces.dispatch(command, address);
    }

    // The chosen preview glides onto the window's real place while the rest
    // fades. Only a window shown here with a known place on this output
    // moves; anything else (another output, a minimized window, reduced
    // motion) just fades with the overview.
    function startLaunch(address) {
        if (Theme.overviewDuration <= 0 || shownAddresses.indexOf(address) === -1
                || OverviewHelpers.screenRect(windowFor(address), output) === null)
            return;
        enterAnimation.stop();
        enterProgress = 0;
        launchAddress = address;
        launchProgress = 0;
        Overview.beginGlide(Theme.overviewDuration);
        launchAnimation.restart();
    }

    function activateWorkspace(tile) {
        const command = tile.isNew && DesktopWorkspaces.ready
            ? WindowCommands.desktopNew(root.output.name) : DesktopWorkspaces.focusCommand(tile);
        if (command === "")
            return;
        Overview.close();
        DesktopWorkspaces.dispatch(command);
    }

    function selectWorkspace(direction) {
        const current = selectedTileIndex >= 0 ? selectedTileIndex
            : Math.max(0, tiles.findIndex(tile => !tile.isNew && tile.id === previewWorkspaceId));
        selectedTileIndex = Math.max(0, Math.min(tiles.length - 1, current + direction));
        selected = "";
        const tile = tiles[selectedTileIndex];
        if (tile && !tile.isNew)
            previewId = tile.id;
    }

    // The empty state's one action. The launcher opening closes the
    // overview (OverviewWindow), so this never stacks two keyboard grabs.
    function openLauncher() {
        Launcher.openProvider("apps", root.output);
    }

    function savedDesktops() {
        const screenName = output.name;
        Overview.close();
        Settings.showSetting("workspaces", "saved-desktops", screenName);
    }

    // The filter takes the keys while there are windows to filter. With
    // none it is hidden, and the empty state takes them instead, so Enter,
    // Esc, the arrows and the shortcuts still work.
    function takeKeys() {
        if (empty) {
            filterInput.text = "";
            emptyState.forceActiveFocus();
        } else {
            filterInput.forceActiveFocus();
        }
    }

    // One key map for the filter field and the empty state.
    function handleKey(event) {
        if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_S) {
            root.savedDesktops(); event.accepted = true; return;
        }
        if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_M) {
            root.minimizeSelected(); event.accepted = true; return;
        }
        if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_L) {
            DesktopWorkspaces.cycleLayout(root.selectedWorkspaceTarget);
            event.accepted = true; return;
        }
        if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_N) {
            root.activateWorkspace(root.tiles[root.tiles.length - 1]);
            event.accepted = true; return;
        }
        if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_W) {
            root.closeSelected(); event.accepted = true; return;
        }
        if ((event.modifiers & Qt.ControlModifier)
                && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
            root.maximizeSelected(); event.accepted = true; return;
        }
        switch (event.key) {
        case Qt.Key_Escape:
            if (filterInput.text !== "")
                filterInput.text = "";
            else
                Overview.close();
            break;
        case Qt.Key_Return:
        case Qt.Key_Enter:
            if (root.selectedTileIndex >= 0)
                root.activateWorkspace(root.tiles[root.selectedTileIndex]);
            else if (root.empty)
                root.openLauncher();
            else if (root.selected !== "")
                root.activateWindow(root.selected);
            else if (root.previewTile && !root.searching)
                root.activateWorkspace(root.previewTile);
            break;
        case Qt.Key_PageUp:
            root.selectWorkspace(-1);
            break;
        case Qt.Key_PageDown:
            root.selectWorkspace(1);
            break;
        case Qt.Key_Left:
            root.move("left");
            break;
        case Qt.Key_Right:
            root.move("right");
            break;
        case Qt.Key_Up:
            root.move("up");
            break;
        case Qt.Key_Down:
            root.move("down");
            break;
        case Qt.Key_Tab:
            root.move("next");
            break;
        case Qt.Key_Backtab:
            root.move("previous");
            break;
        default:
            return;
        }
        event.accepted = true;
    }

    function minimizeSelected() {
        if (selectedWindow && !selectedWindow.minimized && DesktopWorkspaces.minimize(selected))
            selected = "";
    }

    function maximizeSelected() {
        if (!selectedWindow || selectedWindow.minimized || !DesktopWorkspaces.isLive(selected))
            return;
        const command = WindowCommands.maximizeWindow(selected);
        if (command !== "")
            Hyprland.dispatch(command);
    }

    function closeSelected() {
        if (!DesktopWorkspaces.isLive(selected))
            return;
        const command = WindowCommands.closeWindow(selected);
        if (command !== "")
            Hyprland.dispatch(command);
    }

    function beginDrag(address, point) {
        dragAddress = address;
        dragPoint = point;
    }

    function finishDrag() {
        const address = dragAddress;
        const tile = dropIndex >= 0 ? tiles[dropIndex] : null;
        const source = windowFor(address);
        const zone = typeof dropZone === "string" ? dropZone : "move";
        dragAddress = "";
        if (!tile || !source || !root.toplevelByAddress[address])
            return;
        const sameWorkspace = !tile.isNew && tile.id === source.workspaceId;
        const splitDrop = zone !== "move" && !tile.isNew && tile.kind === "numbered"
            && DesktopWorkspaces.ready && (!sameWorkspace || (root.windowCounts[tile.id] || 0) > 1);
        if (sameWorkspace && !splitDrop)
            return;
        // Allocation and moving the dropped window execute together inside
        // the module, never by guessing a free global workspace ID in QML.
        const command = splitDrop
            ? WindowCommands.desktopTileDrop(address, tile.id, zone)
            : tile.isNew && DesktopWorkspaces.ready
                ? WindowCommands.desktopNewAndMove(address, root.output.name)
                : DesktopWorkspaces.moveCommand(address, tile);
        if (command !== "")
            DesktopWorkspaces.dispatch(command, address);
    }

    onItemsChanged: settleSelection()
    onQueryChanged: { selectedTileIndex = -1; settleSelection(); }
    // The last window closing, or the first opening, while the overview is
    // up moves the keys between the filter and the empty state.
    onEmptyChanged: takeKeys()
    Component.onCompleted: {
        initialActive = Hyprland.activeToplevel ? Hyprland.activeToplevel.address : "";
        previewId = currentWorkspaceId();
        openedWorkspaceId = previewId;
        settleSelection();
        takeKeys();
        // The current workspace's windows start on their real place and
        // glide into the previews. Reduced motion skips it (duration 0), and
        // three fingers take them there themselves.
        if (Theme.overviewDuration > 0 && !Overview.swiping) {
            enterProgress = 1;
            Qt.callLater(() => enterAnimation.restart());
        }
    }

    // The workspace on this output right now; the focused one as a fallback.
    function currentWorkspaceId() {
        const here = workspaceRecords.find(record => record.monitor === output.name && record.active
            && !OverviewHelpers.isSpecialWorkspace(record));
        return here ? here.id : focusedWorkspaceId;
    }

    // Opening again while the last choice is still gliding starts afresh.
    Connections {
        target: Overview

        function onOpenChanged() {
            if (!Overview.open)
                return;
            launchAnimation.stop();
            root.launchAddress = "";
            root.launchProgress = 0;
            filterInput.text = "";
            root.selectedTileIndex = -1;
            root.previewId = root.currentWorkspaceId();
            root.openedWorkspaceId = root.previewId;
            root.settleSelection();
            root.takeKeys();
        }
    }

    Component.onDestruction: {
        if (root.launchAddress !== "")
            Overview.endGlide();
    }

    // A dragged window that closes mid-drag cancels the drag.
    onToplevelByAddressChanged: {
        if (dragAddress !== "" && !toplevelByAddress[dragAddress])
            dragAddress = "";
    }

    // Window geometry arrives only with a toplevel refresh (see Overview.qml).
    // While the overview is up, re-read it after anything that re-tiles.
    readonly property var refreshEvents: ["openwindow", "closewindow", "movewindowv2",
        "changefloatingmode", "fullscreen", "moveworkspacev2"]

    Connections {
        target: Hyprland

        function onRawEvent(event) {
            if (root.refreshEvents.indexOf(event.name) !== -1)
                refreshTimer.restart();
        }
    }

    Timer {
        id: refreshTimer
        interval: 80
        onTriggered: Hyprland.refreshToplevels()
    }

    // ---- backdrop: the wallpaper, dimmed --------------------------------
    // Everything but the previews fades with the overview as one layer of
    // plain items (no offscreen pass).
    Item {
        id: chrome
        anchors.fill: parent
        opacity: root.presence

        Rectangle {
            anchors.fill: parent
            color: Theme.panelSurface
        }

        Image {
            id: backdrop
            anchors.fill: parent
            source: Wallpaper.current !== "" ? Wallpaper.url(Wallpaper.current) : ""
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: true
            // The wallpaper layer decodes the same file at this size, so all
            // three share one cached image.
            sourceSize.width: Math.ceil(root.output.width * root.output.devicePixelRatio)
            sourceSize.height: Math.ceil(root.output.height * root.output.devicePixelRatio)
        }

        Rectangle {
            anchors.fill: parent
            color: Theme.scrim
        }

        // Quiet optical depth vignette behind the overview when enabled (0 fps).
        Rectangle {
            anchors.fill: parent
            visible: Theme.opticalEffects
            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, Theme.dark ? 0.24 : 0.08) }
                GradientStop { position: 0.45; color: "transparent" }
                GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, Theme.dark ? 0.30 : 0.10) }
            }
        }

        // A click on the backdrop, outside every tile and preview, closes.
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.ArrowCursor
            onClicked: Overview.close()
        }

        SettingsAction {
            id: savedButton
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(24)
            anchors.verticalCenter: filterField.verticalCenter
            text: I18n.tr("Saved desktops")
            tooltip: I18n.tr("Saved desktops (Ctrl+S)")
            glyph: "save"
            compact: root.width < Theme.scaled(900, Theme.typeScale)
            secondary: true
            onTriggered: root.savedDesktops()
        }

        // ---- search ------------------------------------------------------
        // Hidden with no windows open: there is nothing to find, and a live
        // field would compete with the empty state's one action.
        Rectangle {
            id: filterField

            visible: !root.empty
            anchors.horizontalCenter: parent.horizontalCenter
            y: Theme.scaled(36)
            width: Math.max(1, Math.min(Theme.scaled(440), root.width - 2 * (savedButton.width + Theme.scaled(36))))
            height: Theme.scaled(42)
            radius: Theme.scaled(12)
            color: Theme.chip
            border.width: 1
            border.color: filterInput.activeFocus && Theme.focusVisible ? Theme.accent : Theme.stroke

            // A click on the field keeps the overview open and the caret in it.
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.IBeamCursor
                onClicked: filterInput.forceActiveFocus()
            }

            Sym {
                id: searchGlyph
                anchors.left: parent.left
                anchors.leftMargin: Theme.scaled(14)
                anchors.verticalCenter: parent.verticalCenter
                name: "search"
                size: Theme.iconMedium
                color: Theme.textMid
            }

            TextInput {
                id: filterInput

                anchors.left: searchGlyph.right
                anchors.leftMargin: Theme.controlSpacing
                anchors.right: escapeKey.left
                anchors.rightMargin: Theme.controlSpacing
                anchors.verticalCenter: parent.verticalCenter
                focus: true
                clip: true
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.control
                color: Theme.textHi
                selectionColor: Theme.accentAlpha(0.35)
                Accessible.role: Accessible.EditableText
                Accessible.name: I18n.tr("Find a window")
                onTextChanged: root.query = text

                Keys.onPressed: event => root.handleKey(event)

                Text {
                    anchors.fill: parent
                    verticalAlignment: Text.AlignVCenter
                    visible: filterInput.text === ""
                    text: I18n.tr("Find a window")
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.control
                    color: Theme.textFaint
                }
            }

            // The key that closes, as a key cap; a click on it closes too.
            Rectangle {
                id: escapeKey
                anchors.right: parent.right
                anchors.rightMargin: Theme.scaled(8)
                anchors.verticalCenter: parent.verticalCenter
                width: escapeLabel.implicitWidth + Theme.scaled(12)
                height: Theme.scaled(24)
                radius: Theme.scaled(6)
                color: escapeMouse.containsMouse ? Theme.chipHover : "transparent"
                border.width: 1
                border.color: Theme.stroke
                Accessible.role: Accessible.Button
                Accessible.name: I18n.tr("Close overview")
                Accessible.onPressAction: Overview.close()

                Text {
                    id: escapeLabel
                    anchors.centerIn: parent
                    text: I18n.tr("Esc")
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.typography.metadata
                    color: Theme.textMid
                }

                MouseArea {
                    id: escapeMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Overview.close()
                }
            }
        }

        // ---- nothing open ------------------------------------------------
        // A heading, one line and one action, centred near the top. The
        // search, the previews and the window actions are gone with the
        // windows; the strip stays, small. The column holds the keys while it
        // shows (takeKeys), so Enter opens an app, the arrows walk the
        // workspaces and Esc closes.
        Column {
            id: emptyState

            visible: root.empty
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: filterField.bottom
            anchors.topMargin: Theme.scaled(28)
            width: Math.min(Theme.scaled(480), root.width - Theme.scaled(48))
            spacing: Theme.controlSpacing
            Keys.onPressed: event => root.handleKey(event)

            Accessible.role: Accessible.StaticText
            Accessible.name: I18n.tr("No windows open")

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: I18n.tr("No windows open")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.heading
                font.weight: Theme.weightSemibold
                color: Theme.textHi
            }

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: I18n.tr("Apps you open show up here, on their workspace.")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textMid
            }

            Item {
                width: parent.width
                height: Theme.controlSpacing
            }

            SettingsAction {
                anchors.horizontalCenter: parent.horizontalCenter
                primary: true
                text: I18n.tr("Open an app")
                glyph: "apps"
                onTriggered: root.openLauncher()
            }
        }

        // ---- workspace strip ---------------------------------------------
        // One row of every workspace. A tile shows the workspace's wallpaper
        // and its apps' icons in screen order; it captures nothing.
        Flickable {
            id: stripArea

            // A small output can have more workspaces than fit even at the
            // minimum tile size. Keep the current one and New reachable.
            readonly property var lastCell: root.strip.cells[root.strip.cells.length - 1]
            readonly property int highlighted: root.selectedTileIndex >= 0 ? root.selectedTileIndex
                : root.tiles.findIndex(tile => tile.id === root.previewWorkspaceId)
            contentWidth: Math.max(width, lastCell ? lastCell.x + lastCell.width : 0)
            contentHeight: height
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.HorizontalFlick
            interactive: contentWidth > width
            clip: interactive

            function revealTile() {
                const cell = root.strip.cells[highlighted];
                if (!cell || !interactive)
                    return;
                if (cell.x < contentX)
                    contentX = cell.x;
                else if (cell.x + cell.width > contentX + width)
                    contentX = cell.x + cell.width - width;
            }

            onHighlightedChanged: Qt.callLater(revealTile)
            onContentWidthChanged: Qt.callLater(revealTile)
            onWidthChanged: Qt.callLater(revealTile)

            // Pan at the edge while carrying a window. The drop calculation
            // above uses content coordinates, including this scroll offset.
            Timer {
                readonly property real edge: Theme.scaled(26)
                readonly property real localX: root.dragPoint.x - stripArea.x
                readonly property int direction: localX < edge ? -1 : localX > stripArea.width - edge ? 1 : 0
                running: root.overStrip && stripArea.interactive && direction !== 0
                    && (direction < 0 ? !stripArea.atXBeginning : !stripArea.atXEnd)
                interval: 160
                repeat: true
                onTriggered: stripArea.contentX = Math.max(0, Math.min(stripArea.contentWidth - stripArea.width,
                    stripArea.contentX + direction * root.strip.tileWidth))
            }

            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: root.empty ? emptyState.bottom : filterField.bottom
            anchors.leftMargin: Theme.scaled(48)
            anchors.rightMargin: Theme.scaled(48)
            anchors.topMargin: Theme.scaled(28)
            height: root.strip.height

            Repeater {
                model: root.tiles

                delegate: Item {
                    id: tile

                    required property var modelData
                    required property int index
                    readonly property var cell: root.strip.cells[index] ?? null
                    readonly property var monitorState: DesktopWorkspaces.monitor(modelData.monitor)
                    readonly property bool current: !modelData.isNew && (monitorState && modelData.kind === "numbered"
                        ? monitorState.activeWorkspace === modelData.id
                        : root.workspaceRecords.some(entry => entry.id === modelData.id && entry.active))
                    readonly property bool dropTarget: root.dropIndex === index
                    readonly property bool keyed: root.selectedTileIndex === index
                    readonly property bool previewed: !modelData.isNew && !root.searching
                        && root.previewWorkspaceId === modelData.id
                    readonly property bool hasMatch: !root.searching || modelData.isNew
                        || root.shown.some(entry => entry.workspaceId === modelData.id)
                    readonly property bool opticalActive: tile.current || tile.dropTarget || tile.keyed
                        || tile.previewed || tileHover.hovered
                    // The marks' model goes through a string, which notifies
                    // only when the apps or their order really change.
                    readonly property int markLimit: Math.max(1, Math.min(4, Math.floor(
                        (width - Theme.scaled(12)) / Theme.scaled(18)) - 1))
                    readonly property string marksKey: modelData.isNew ? "{\"shown\":[],\"more\":0}"
                        : JSON.stringify(OverviewHelpers.stripMarks(root.windows, modelData.id, markLimit))
                    readonly property var marks: JSON.parse(marksKey)

                    visible: cell !== null
                    x: cell ? cell.x : 0
                    y: cell ? cell.y : 0
                    width: cell ? cell.width : 0
                    height: cell ? cell.height : 0
                    opacity: hasMatch ? 1 : 0.45

                    Behavior on opacity {
                        NumberAnimation { duration: Theme.chipFadeDuration; easing.type: Easing.OutCubic }
                    }

                    Item {
                        id: surface

                        readonly property real radius: Theme.scaled(10)

                        width: parent.width
                        height: tile.cell ? tile.cell.tileHeight : 0
                        scale: Theme.opticalEffects && !Theme.reducedMotion
                            ? (tile.opticalActive ? 1.0 : 0.97) : 1.0

                        Behavior on scale {
                            enabled: Theme.opticalEffects
                            NumberAnimation { duration: Theme.expandDuration; easing.type: Easing.OutCubic }
                        }

                        HoverHandler {
                            id: tileHover
                            blocking: false
                        }

                        // The workspace's own wallpaper, clipped to the
                        // rounded corner. Nothing live sits inside a clip.
                        ClippingRectangle {
                            id: tileClip
                            anchors.fill: parent
                            visible: !tile.modelData.isNew && GraphicsInfo.api !== GraphicsInfo.Software
                                && !Theme.softwareRenderer
                            radius: surface.radius
                            color: Theme.chip
                        }

                        Image {
                            // Native round clipping needs the GPU. Keep a
                            // rectangular crop on the software renderer.
                            parent: tileClip.visible ? tileClip : surface
                            anchors.fill: parent
                            visible: !tile.modelData.isNew
                            clip: !tileClip.visible
                            source: visible ? backdrop.source : ""
                            sourceSize: backdrop.sourceSize
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            cache: true
                        }

                        Rectangle {
                            anchors.fill: parent
                            visible: tile.modelData.isNew
                            radius: surface.radius
                            color: tileHover.hovered ? Theme.chipHover : Theme.chip
                        }

                        Sym {
                            anchors.centerIn: parent
                            visible: tile.modelData.isNew
                            name: "add"
                            size: Theme.iconLarge
                            color: Theme.textMid
                        }

                        // The apps on the workspace, in screen order.
                        Row {
                            id: marksRow

                            readonly property real markSize: Math.max(Theme.scaled(14), Math.min(
                                surface.height * 0.46,
                                (surface.width - Theme.scaled(16)) / Math.max(1, tile.marks.shown.length
                                    + (tile.marks.more > 0 ? 1 : 0)) - spacing))

                            anchors.centerIn: parent
                            spacing: Theme.scaled(4)
                            visible: !tile.modelData.isNew

                            Repeater {
                                model: tile.marks.shown

                                delegate: Rectangle {
                                    id: mark
                                    required property var modelData
                                    width: marksRow.markSize
                                    height: marksRow.markSize
                                    radius: Math.round(width * 0.24)
                                    color: Theme.surfaceMenu
                                    border.width: 1
                                    border.color: Theme.stroke

                                    IconImage {
                                        anchors.centerIn: parent
                                        implicitSize: Math.round(parent.width * 0.7)
                                        source: root.iconFor(mark.modelData.appClass)
                                    }
                                }
                            }

                            Rectangle {
                                visible: tile.marks.more > 0
                                width: marksRow.markSize
                                height: marksRow.markSize
                                radius: Math.round(width * 0.24)
                                color: Theme.surfaceMenu

                                Text {
                                    anchors.centerIn: parent
                                    text: "+" + tile.marks.more
                                    font.family: Theme.fontMenu
                                    font.pixelSize: Theme.typography.metadata
                                    font.features: Theme.tabularNumberFeatures
                                    color: Theme.textMid
                                }
                            }
                        }

                        // A click previews the workspace; on the previewed
                        // one it goes there (pickWorkspace).
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.pickWorkspace(tile.modelData)
                            onDoubleClicked: root.activateWorkspace(tile.modelData)
                        }

                        // Split-tile drop zone preview while a window is
                        // dragged onto an edge of a workspace.
                        Rectangle {
                            readonly property bool showZone: tile.dropTarget && root.dropZone !== "move"
                            visible: showZone
                            z: 19
                            x: root.dropZone === "right" ? surface.width / 2 + Theme.scaled(2) : Theme.scaled(4)
                            y: root.dropZone === "bottom" ? surface.height / 2 + Theme.scaled(2) : Theme.scaled(4)
                            width: (root.dropZone === "left" || root.dropZone === "right")
                                ? Math.max(0, surface.width / 2 - Theme.scaled(6))
                                : Math.max(0, surface.width - Theme.scaled(8))
                            height: (root.dropZone === "top" || root.dropZone === "bottom")
                                ? Math.max(0, surface.height / 2 - Theme.scaled(6))
                                : Math.max(0, surface.height - Theme.scaled(8))
                            radius: Theme.rowRadius
                            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                            border.width: 2
                            border.color: Theme.accent
                        }

                        OpticalRim {
                            anchors.fill: parent
                            z: 20
                            visible: !tile.modelData.isNew && tile.opticalActive
                            radius: surface.radius
                            trackPointer: false
                            rimStrength: 0.75
                            grainStrength: 0.0
                        }
                    }

                    // The previewed workspace, the keyboard's workspace and
                    // a drop target wear the selected mark, set off the tile.
                    Rectangle {
                        readonly property int outset: stripArea.interactive ? 0 : 4
                        x: surface.x - outset
                        y: surface.y - outset
                        width: surface.width + 2 * outset
                        height: surface.height + 2 * outset
                        scale: surface.scale
                        radius: surface.radius + outset
                        color: "transparent"
                        border.width: tile.dropTarget || tile.keyed || tile.previewed ? Theme.selectedBorderWidth
                            : tile.modelData.isNew || tileHover.hovered ? 1 : 0
                        border.color: tile.dropTarget || tile.keyed || tile.previewed ? Theme.selectedMark
                            : Theme.stroke
                    }

                    Row {
                        id: label
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: surface.height + Theme.scaled(6)
                        height: Math.max(0, tile.height - y)
                        spacing: Theme.iconTextSpacing

                        Rectangle {
                            id: workspaceBadge
                            anchors.verticalCenter: parent.verticalCenter
                            visible: !tile.modelData.isNew
                            width: Math.min(tile.width * 0.5, Math.max(height, number.implicitWidth + Theme.scaled(12)))
                            height: Theme.chipInnerHeight
                            radius: Theme.chipRadius
                            // The current workspace wears the accent pill, as on the bar.
                            color: tile.current ? Theme.accent : Theme.chip

                            Text {
                                id: number
                                anchors.centerIn: parent
                                width: Math.max(0, parent.width - Theme.scaled(12))
                                horizontalAlignment: Text.AlignHCenter
                                elide: Text.ElideRight
                                text: tile.modelData.name
                                textFormat: Text.PlainText
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.secondary
                                font.weight: Theme.weightSemibold
                                font.features: Theme.tabularNumberFeatures
                                color: tile.current ? Theme.accentFg : Theme.textHi
                            }
                        }

                        Text {
                            readonly property string detail: tile.modelData.isNew ? I18n.tr("New workspace")
                                : [Quickshell.screens.length > 1 ? tile.modelData.monitor : "",
                                    tile.modelData.guest ? I18n.tr("Visiting workspace") : "",
                                    tile.modelData.layout ? DesktopWorkspaces.layoutLabel(tile.modelData.layout, tile.modelData.nativeLayout) : ""]
                                    .filter(part => part !== "").join(" · ")
                            anchors.verticalCenter: parent.verticalCenter
                            visible: detail !== ""
                            width: Math.min(implicitWidth, Math.max(0, tile.width
                                - (workspaceBadge.visible ? workspaceBadge.width + label.spacing : 0)))
                            elide: Text.ElideRight
                            text: detail
                            font.family: Theme.fontMenu
                            textFormat: Text.PlainText
                            font.pixelSize: Theme.typography.secondary
                            color: Theme.textMid
                        }
                    }

                    Accessible.role: Accessible.Button
                    Accessible.name: tile.modelData.isNew ? I18n.tr("New workspace")
                        : tile.current ? I18n.format("Workspace %1, current", [tile.modelData.name])
                        : I18n.format("Workspace %1", [tile.modelData.name])
                    Accessible.onPressAction: root.activateWorkspace(tile.modelData)
                }
            }
        }

        // ---- hint and window actions --------------------------------------
        Text {
            id: status
            visible: !root.empty
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: windowActions.top
            anchors.bottomMargin: Theme.controlSpacing
            width: Math.min(implicitWidth, root.width - Theme.scaled(48))
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: !root.anyMatch ? I18n.format("No windows match “%1”", [root.query.trim()])
                : I18n.tr("Enter to restore or switch · drag to move · Page Up/Down for workspaces")
            textFormat: Text.PlainText
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textMid
        }

        // One row centred along the bottom. A Flow is as wide as it is allowed
        // to be and lays out from its left edge, which left the row hanging
        // off centre; it takes the width of its visible actions instead, and
        // still wraps when they do not fit.
        Flow {
            id: windowActions

            readonly property real maxWidth: Math.min(Theme.scaled(900), root.width - Theme.scaled(48))
            readonly property real rowWidth: {
                let total = 0;
                let count = 0;
                for (let index = 0; index < children.length; index++) {
                    const child = children[index];
                    if (!child.visible)
                        continue;
                    total += child.width;
                    count++;
                }
                return total + Math.max(0, count - 1) * spacing;
            }

            visible: !root.empty
            width: Math.max(1, Math.min(maxWidth, rowWidth))
            height: childrenRect.height
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Theme.scaled(32)
            spacing: Theme.controlSpacing
            // Chips, not bare copy: they sit on the wallpaper, not on a panel.
            SettingsAction {
                secondary: true
                text: I18n.tr("New workspace")
                glyph: "add"
                onTriggered: root.activateWorkspace(root.tiles[root.tiles.length - 1])
            }
            SettingsAction {
                secondary: true
                text: I18n.tr("Cycle workspace layout")
                glyph: "view_quilt"
                enabled: DesktopWorkspaces.canSetLayout(root.selectedWorkspaceTarget)
                onTriggered: DesktopWorkspaces.cycleLayout(root.selectedWorkspaceTarget)
            }
            SettingsAction {
                secondary: true
                text: I18n.tr("Minimize")
                glyph: "remove"
                enabled: root.selectedWindow !== null && !root.selectedWindow.minimized && DesktopWorkspaces.canMinimize(root.selected)
                onTriggered: root.minimizeSelected()
            }
            SettingsAction {
                secondary: true
                text: I18n.tr("Maximize / restore")
                glyph: "open_in_full"
                enabled: root.selectedWindow !== null && !root.selectedWindow.minimized
                onTriggered: {
                    root.maximizeSelected();
                }
            }
            SettingsAction {
                secondary: true
                text: I18n.tr("Close window")
                glyph: "close"
                enabled: root.selectedWindow !== null
                onTriggered: {
                    root.closeSelected();
                }
            }
        }
    }

    // ---- previews --------------------------------------------------------
    // Outside the chrome layer: a preview fades with the overview on its own,
    // except one gliding onto or off its real window, which stays solid.
    Item {
        id: previewArea

        visible: !root.empty
        // The chrome fills the view, so its items' coordinates are ours.
        x: Theme.scaled(48)
        y: stripArea.y + stripArea.height + Theme.scaled(36)
        width: Math.max(0, root.width - Theme.scaled(96))
        height: Math.max(0, status.y - Theme.scaled(28) - y)

        // ---- an empty workspace ------------------------------------------
        Column {
            id: emptyWorkspace

            visible: !root.empty && !root.searching && root.shown.length === 0 && root.previewTile !== null
            anchors.centerIn: parent
            width: Math.min(Theme.scaled(420), parent.width)
            opacity: root.presence
            spacing: Theme.controlSpacing

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: root.previewTile && root.previewTile.isNew ? I18n.tr("New workspace")
                    : I18n.tr("No windows on this workspace")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                color: Theme.textMid
            }

            SettingsAction {
                anchors.horizontalCenter: parent.horizontalCenter
                secondary: true
                text: root.previewTile && root.previewTile.isNew ? I18n.tr("New workspace")
                    : I18n.tr("Go to workspace")
                glyph: root.previewTile && root.previewTile.isNew ? "add" : "arrow_forward"
                onTriggered: root.activateWorkspace(root.previewTile)
            }
        }

        Repeater {
            model: root.shownAddresses

            delegate: Item {
                id: thumb

                required property string modelData
                required property int index
                readonly property string address: modelData
                readonly property var toplevel: root.toplevelByAddress[address] ?? null
                readonly property var info: root.windowFor(address)
                readonly property var card: root.preview.cards[index] ?? null
                readonly property bool chosen: root.selected === address
                readonly property bool dragged: root.dragAddress === address
                readonly property bool launching: root.launchAddress === address
                // Where the window really is, in this view's coordinates.
                readonly property var target: OverviewHelpers.screenRect(info, root.output)
                readonly property bool entering: target !== null && !root.searching
                    && root.awayProgress > 0 && info !== null && info.workspaceId === root.openedWorkspaceId
                readonly property real progress: launching ? root.launchProgress
                    : entering ? root.awayProgress : 0
                readonly property var motion: OverviewHelpers.glide(card ? {
                    x: previewArea.x + card.x, y: previewArea.y + card.y,
                    width: card.width, height: card.height } : null, target, progress)

                visible: card !== null
                x: card ? card.x : 0
                y: card ? card.y : 0
                z: launching ? 10 : chosen ? 2 : 1
                width: card ? card.width : 0
                height: card ? card.height + Theme.scaled(40) : 0
                // A preview sitting on its own window stays solid; the rest
                // arrive and leave with the chrome.
                opacity: (launching || (entering && capture.hasContent) ? 1 : root.presence)
                    * (dragged ? 0.35 : 1)

                Accessible.role: Accessible.Button
                Accessible.name: I18n.format("%1, workspace %2", [
                    info ? info.title || info.appClass : I18n.tr("Window"),
                    info ? info.workspaceName : ""])
                Accessible.onPressAction: root.activateWindow(thumb.address)

                Item {
                    id: frame

                    width: thumb.width
                    height: thumb.card ? thumb.card.height : 0
                    // Scale about the top-left, then move: the frame lands
                    // exactly on `target` at progress 1 (OverviewHelpers.glide).
                    transform: [
                        Scale {
                            origin.x: 0
                            origin.y: 0
                            xScale: thumb.motion.xScale
                            yScale: thumb.motion.yScale
                        },
                        Translate {
                            x: thumb.motion.x
                            y: thumb.motion.y
                        }
                    ]

                    // A soft shadow under the window, drawn without effects.
                    Rectangle {
                        x: -Theme.scaled(2)
                        y: Theme.scaled(4)
                        width: parent.width + Theme.scaled(4)
                        height: parent.height + Theme.scaled(4)
                        radius: Theme.scaled(8)
                        color: Qt.rgba(0, 0, 0, 0.28 * (1 - thumb.progress))
                    }

                    Rectangle {
                        anchors.fill: parent
                        color: Theme.chip
                        visible: !capture.hasContent

                        IconImage {
                            anchors.centerIn: parent
                            implicitSize: Math.min(Theme.scaled(56), parent.width * 0.4,
                                parent.height * 0.4)
                            source: root.iconFor(thumb.info ? thumb.info.appClass : "")
                        }
                    }

                    // Live only while the overview is open; the closing fade
                    // and the glide show the last frame.
                    ScreencopyView {
                        id: capture
                        anchors.fill: parent
                        captureSource: thumb.info && thumb.info.minimized ? null
                            : thumb.toplevel ? thumb.toplevel.wayland : null
                        live: (Overview.open || Overview.swiping) && !(thumb.info && thumb.info.minimized)
                        visible: !(thumb.info && thumb.info.minimized)
                        paintCursor: false
                    }

                    Rectangle {
                        anchors.fill: parent
                        color: "transparent"
                        opacity: 1 - thumb.progress
                        border.width: 1
                        border.color: Theme.stroke
                    }

                    // The selection, set off the window (docs/shell-states.md).
                    Rectangle {
                        x: -Theme.scaled(4)
                        y: -Theme.scaled(4)
                        width: parent.width + Theme.scaled(8)
                        height: parent.height + Theme.scaled(8)
                        radius: Theme.scaled(6)
                        color: "transparent"
                        visible: thumb.chosen && thumb.progress === 0
                        border.width: Theme.selectedBorderWidth
                        border.color: Theme.selectedMark
                    }
                }

                // The app and the window's title under the preview.
                Row {
                    id: caption

                    readonly property string appName: thumb.info ? root.appNameFor(thumb.info.appClass) : ""
                    readonly property string title: thumb.info ? thumb.info.title : ""

                    anchors.horizontalCenter: parent.horizontalCenter
                    y: frame.height + Theme.scaled(10)
                    width: Math.min(implicitWidth, thumb.width)
                    spacing: Theme.iconTextSpacing
                    opacity: 1 - thumb.progress

                    IconImage {
                        id: captionIcon
                        anchors.verticalCenter: parent.verticalCenter
                        implicitSize: Theme.scaled(20)
                        source: root.iconFor(thumb.info ? thumb.info.appClass : "")
                    }

                    Text {
                        id: captionText
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(implicitWidth, Math.max(0, thumb.width - captionIcon.width
                            - (workspaceChip.visible ? workspaceChip.width + caption.spacing : 0) - caption.spacing))
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        text: (thumb.info && thumb.info.minimized ? I18n.tr("Minimized") + " · " : "")
                            + (caption.appName !== "" && caption.title !== "" && caption.title !== caption.appName
                                ? caption.appName + " — " + caption.title
                                : caption.title || caption.appName)
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        font.weight: Theme.weightMedium
                        color: Theme.textHi
                    }

                    // While searching, which workspace a match is on.
                    Rectangle {
                        id: workspaceChip
                        anchors.verticalCenter: parent.verticalCenter
                        visible: root.searching && thumb.info !== null
                        width: Math.max(height, chipText.implicitWidth + Theme.scaled(10))
                        height: Theme.chipInnerHeight
                        radius: Theme.chipRadius
                        color: Theme.chip

                        Text {
                            id: chipText
                            anchors.centerIn: parent
                            text: thumb.info ? thumb.info.workspaceName : ""
                            textFormat: Text.PlainText
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.metadata
                            font.features: Theme.tabularNumberFeatures
                            color: Theme.textMid
                        }
                    }
                }

                MouseArea {
                    id: thumbMouse

                    property point pressAt: Qt.point(0, 0)
                    // Set once a press turns into a drag, so the click that
                    // ends it does not also focus.
                    property bool dragging: false

                    anchors.fill: parent
                    enabled: Overview.open
                    acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                    hoverEnabled: true
                    preventStealing: true
                    cursorShape: thumb.dragged ? Qt.ClosedHandCursor : Qt.PointingHandCursor
                    onEntered: {
                        if (root.dragAddress === "") {
                            root.selectedTileIndex = -1;
                            root.selected = thumb.address;
                        }
                    }
                    onPressed: mouse => {
                        if (mouse.button === Qt.MiddleButton) {
                            const cmd = WindowCommands.closeWindow(thumb.address);
                            if (cmd !== "")
                                Hyprland.dispatch(cmd);
                            return;
                        }
                        pressAt = Qt.point(mouse.x, mouse.y);
                        dragging = false;
                    }
                    onPositionChanged: mouse => {
                        if (!pressed)
                            return;
                        const point = mapToItem(root, mouse.x, mouse.y);
                        if (!dragging && Math.hypot(mouse.x - pressAt.x,
                                mouse.y - pressAt.y) > Theme.scaled(8)) {
                            dragging = true;
                            root.beginDrag(thumb.address, point);
                        } else if (dragging) {
                            root.dragPoint = point;
                        }
                    }
                    onReleased: {
                        if (dragging)
                            root.finishDrag();
                    }
                    onCanceled: {
                        if (dragging)
                            root.dragAddress = "";
                        dragging = false;
                    }
                    onClicked: {
                        if (!dragging)
                            root.activateWindow(thumb.address);
                    }
                }
            }
        }
    }

    // The window being dragged, at the pointer: its icon and name.
    Rectangle {
        id: ghost

        readonly property var info: root.windowFor(root.dragAddress)

        visible: root.dragAddress !== "" && info !== null
        x: root.dragPoint.x - width / 2
        y: root.dragPoint.y - height / 2
        z: 30
        width: Math.min(Theme.scaled(260), ghostRow.implicitWidth + Theme.scaled(20))
        height: Theme.scaled(40)
        radius: Theme.chipRadius
        color: Theme.surfaceMenu
        border.width: 1
        border.color: Theme.stroke

        Row {
            id: ghostRow
            anchors.verticalCenter: parent.verticalCenter
            x: Theme.scaled(10)
            spacing: Theme.iconTextSpacing

            IconImage {
                anchors.verticalCenter: parent.verticalCenter
                implicitSize: Theme.scaled(22)
                source: ghost.info ? root.iconFor(ghost.info.appClass) : ""
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, Theme.scaled(200))
                elide: Text.ElideRight
                text: ghost.info ? (ghost.info.title || ghost.info.appClass) : ""
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textHi
            }
        }
    }
}
