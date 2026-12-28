pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Widgets
import "Common"
import "Common/LauncherProviders.js" as LauncherHelpers
import "Common/OverviewHelpers.js" as OverviewHelpers
import "Common/WindowCommands.js" as WindowCommands
import "Common/WorkspaceHelpers.js" as WorkspaceHelpers
import "Popovers"
import "Windows"

// The overview's content, constructed only while OverviewWindow is mapped.
// Over the blurred wallpaper: a search field, a strip of every workspace with
// its windows where they are (Windows/WorkspaceCard.qml; still pictures), and
// larger live previews of one workspace's windows in their screen order
// (Windows/WindowPreview.qml, OverviewHelpers.previewLayout). Typing searches
// every workspace at once.
//
//   click a preview / Enter   focus the window, switching workspace
//   click a workspace         preview it; click it again to go there
//   arrows, Tab               move between previews; Up reaches the strip
//   Page Up/Down              walk the workspaces
//   Ctrl+S                    manage saved desktops
//   Ctrl+M / Enter / W        minimize, maximize or close the chosen window
//   Ctrl+N / Ctrl+L           a new workspace; the next layout for this one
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

    readonly property bool stripScrolls: stripArea.interactive
    readonly property real outputAspect: output.width / Math.max(1, output.height)
    readonly property var windowCounts: {
        const counts = {};
        for (const entry of windows)
            counts[entry.workspaceId] = (counts[entry.workspaceId] || 0) + 1;
        return counts;
    }

    // ---- the strip ---------------------------------------------------------
    readonly property var strip: OverviewHelpers.stripLayout(tiles.length, stripArea.width, outputAspect, {
        spacing: Theme.scaled(14),
        labelHeight: Theme.scaled(26),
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
            spacing: Theme.scaled(26),
            labelHeight: captionHeight,
            maxScale: 0.62,
            minSize: Theme.scaled(48),
            fallback: [output.width * 0.6, output.height * 0.6]
        })
    readonly property int captionHeight: Theme.scaled(34)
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
    // The windows have arrived: now the strip asks for its pictures too.
    property bool settled: false
    onAwayProgressChanged: if (awayProgress === 0) settled = true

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
        settled = awayProgress === 0;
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

    // ---- the wallpaper ---------------------------------------------------
    readonly property string wallpaper: Wallpaper.current !== "" ? Wallpaper.url(Wallpaper.current) : ""
    // One small picture of it for the backdrop and every workspace, which
    // OverviewWindow has read before anything asks for it.
    property int wallpaperWidth: 640

    // Everything but the previews fades with the overview as one layer of
    // plain items (no offscreen pass).
    Item {
        id: chrome
        anchors.fill: parent
        opacity: root.presence

        BlurredWallpaper {
            anchors.fill: parent
            source: root.wallpaper
            sourceWidth: root.wallpaperWidth
        }

        // A click on the backdrop, outside every tile and preview, closes.
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.ArrowCursor
            onClicked: Overview.close()
        }

        PanelButton {
            id: savedButton
            objectName: "overviewSaved"
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(24)
            anchors.verticalCenter: filterField.verticalCenter
            label: root.width < Theme.scaled(620, Theme.typeScale) ? "" : I18n.tr("Saved")
            glyph: "widgets"
            accessibleName: I18n.tr("Saved desktops (Ctrl+S)")
            onTriggered: root.savedDesktops()
        }

        // ---- search ------------------------------------------------------
        // Hidden with no windows open: there is nothing to find, and a live
        // field would compete with the empty state's one action.
        Rectangle {
            id: filterField

            visible: !root.empty
            anchors.horizontalCenter: parent.horizontalCenter
            y: Theme.scaled(28)
            width: Math.max(1, Math.min(Theme.scaled(362), root.width - 2 * (savedButton.width + Theme.scaled(36))))
            height: Theme.scaled(38)
            radius: Theme.panelRadius
            color: Theme.panelSurface
            border.width: Theme.focusWidth(filterInput.activeFocus && root.searching) || 1
            border.color: border.width > 1 ? Theme.accentText : Theme.stroke

            // A click on the field keeps the overview open and the caret in it.
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.IBeamCursor
                onClicked: filterInput.forceActiveFocus()
            }

            Sym {
                id: searchGlyph
                anchors.left: parent.left
                anchors.leftMargin: Theme.scaled(13)
                anchors.verticalCenter: parent.verticalCenter
                name: "search"
                size: Theme.iconMedium
                color: Theme.textMid
            }

            TextInput {
                id: filterInput

                anchors.left: searchGlyph.right
                anchors.leftMargin: Theme.controlSpacing
                anchors.right: parent.right
                anchors.rightMargin: Theme.scaled(13)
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
                    color: Theme.textDim
                }
            }

            OpticalRim {
                anchors.fill: parent
                radius: filterField.radius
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

            PanelButton {
                objectName: "overviewOpenApp"
                anchors.horizontalCenter: parent.horizontalCenter
                height: Theme.scaled(30)
                primary: true
                label: I18n.tr("Open an app")
                glyph: "apps"
                onTriggered: root.openLauncher()
            }
        }

        // ---- workspace strip ---------------------------------------------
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
            anchors.leftMargin: Theme.scaled(24)
            anchors.rightMargin: Theme.scaled(24)
            anchors.topMargin: Theme.scaled(root.empty ? 28 : 18)
            height: root.strip.height

            Repeater {
                model: root.tiles

                delegate: WorkspaceCard { view: root }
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
        y: stripArea.y + stripArea.height + Theme.scaled(24)
        width: Math.max(0, root.width - Theme.scaled(96))
        height: Math.max(0, root.height - Theme.scaled(22) - y)

        Text {
            objectName: "overviewNoMatch"
            visible: !root.anyMatch
            anchors.centerIn: parent
            width: Math.min(implicitWidth, parent.width)
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            opacity: root.presence
            text: I18n.format("No windows match “%1”", [root.query.trim()])
            textFormat: Text.PlainText
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            color: Theme.textMid
        }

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

            PanelButton {
                anchors.horizontalCenter: parent.horizontalCenter
                label: root.previewTile && root.previewTile.isNew ? I18n.tr("New workspace")
                    : I18n.tr("Go to workspace")
                glyph: root.previewTile && root.previewTile.isNew ? "add" : "arrow_forward"
                onTriggered: root.activateWorkspace(root.previewTile)
            }
        }

        Repeater {
            model: root.shownAddresses

            delegate: WindowPreview {
                view: root
                area: previewArea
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
        width: Math.min(Theme.scaled(260), ghostRow.implicitWidth + Theme.scaled(24))
        height: Theme.scaled(38)
        radius: Theme.panelRadius
        color: Theme.surfaceMenu
        border.width: 1
        border.color: Theme.stroke

        Row {
            id: ghostRow
            anchors.verticalCenter: parent.verticalCenter
            x: Theme.scaled(11)
            spacing: Theme.scaled(7)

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
                font.weight: Theme.weightSemibold
                color: Theme.textHi
            }
        }
    }
}
