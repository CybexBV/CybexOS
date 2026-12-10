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
// Workspaces are a grid of tiles, each holding its windows as live captures
// placed where they sit on the monitor (OverviewHelpers.windowRects).
//
//   click / Enter        focus the window, switching workspace
//   arrows, Tab          move the selection
//   typing               filter by title or class (the launcher's ranking)
//   drag a thumbnail     move the window to another workspace
//   Esc                  clear the filter, then close (Super+Tab closes too)
//
// Tiles and thumbnails are keyed by workspace id and window address, so a
// title change or a focus event updates bindings instead of recreating a
// capture, and a window that closes while the overview is up just leaves.
FocusScope {
    id: root

    required property ShellScreen output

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
    // Empty tiles are only places to go, so they stay small rather than
    // giving a bare wallpaper most of the screen.
    readonly property var layout: OverviewHelpers.gridLayout(tiles.length,
        grid.width, grid.height, outputAspect, {
            spacing: Theme.scaled(28),
            labelHeight: Theme.scaled(32),
            maxTileWidth: output.width * (empty ? 0.3 : 0.42)
        })
    // Each tile's letterboxed box and window rects, and every thumbnail's
    // placement in grid coordinates for keyboard navigation.
    readonly property var geometry: {
        const perTile = [];
        const placements = [];
        const cells = layout.cells;
        if (grid.width <= 0 || grid.height <= 0)
            return { perTile: perTile, placements: placements };
        const byWorkspace = {};
        for (const entry of windows) {
            const key = entry.workspaceId;
            if (!byWorkspace[key])
                byWorkspace[key] = [];
            byWorkspace[key].push(entry);
        }
        for (let index = 0; index < tiles.length; index++) {
            const tile = tiles[index];
            const cell = cells[index];
            if (!cell) {
                perTile.push(null);
                continue;
            }
            const monitor = monitorGeometry(tile.isNew ? "" : tile.monitor);
            const full = OverviewHelpers.fitAspect(cell.width, cell.tileHeight,
                monitor.width / Math.max(1, monitor.height));
            // With nothing open, New workspace is a secondary target beside
            // the workspaces, not a big empty preview (2026-11-24 review).
            const box = tile.isNew && empty
                ? OverviewHelpers.compactBox(full, Theme.scaled(176)) : full;
            const inTile = tile.isNew ? [] : (byWorkspace[tile.id] || []);
            const rects = OverviewHelpers.windowRects(inTile, monitor, box.width, box.height,
                { minSize: Theme.scaled(14) });
            perTile.push({
                box: box,
                rects: rects,
                key: JSON.stringify(inTile.map(entry => entry.address).sort())
            });
            for (const entry of inTile)
                placements.push({ address: entry.address, cellIndex: index, cell: cell,
                    offsetX: box.x, offsetY: box.y, rect: rects[entry.address] });
        }
        return { perTile: perTile, placements: placements };
    }

    property string query: ""
    readonly property var scores: OverviewHelpers.filterScores(windows, query,
        LauncherHelpers.windowScore)
    readonly property var items: OverviewHelpers.selectionItems(geometry.placements, scores)
    readonly property bool anyMatch: items.some(item => item.enabled)
    property string selected: ""
    property int selectedTileIndex: -1
    onTilesChanged: {
        if (selectedTileIndex >= tiles.length)
            selectedTileIndex = tiles.length - 1;
    }
    readonly property var selectedWindow: selectedTileIndex < 0 ? windowFor(selected) : null
    readonly property int selectedWorkspaceId: selectedTileIndex >= 0 && tiles[selectedTileIndex]
        ? tiles[selectedTileIndex].id : selectedWindow ? selectedWindow.workspaceId : focusedWorkspaceId
    readonly property var selectedWorkspaceTarget: selectedTileIndex >= 0 ? tiles[selectedTileIndex]
        : selectedWindow ? { id: selectedWindow.workspaceId, kind: selectedWindow.workspaceKind,
            workspaceName: selectedWindow.workspaceName } : Hyprland.focusedWorkspace
    // Read once as the overview opens: an exclusive overlay can take the
    // compositor's notion of the focused window with it.
    property string initialActive: ""

    // ---- drag to another workspace or split-tile edge -------------------
    property string dragAddress: ""
    property point dragPoint: Qt.point(0, 0)
    readonly property int dropIndex: dragAddress === "" ? -1
        : OverviewHelpers.cellAt(layout.cells, dragPoint.x - grid.x, dragPoint.y - grid.y)
    readonly property string dropZone: {
        if (dragAddress === "" || dropIndex < 0 || dropIndex >= tiles.length)
            return "move";
        const tile = tiles[dropIndex];
        const cell = layout.cells[dropIndex];
        if (!tile || tile.isNew || !cell || (tile.windows || []).length === 0)
            return "move";
        return OverviewHelpers.dropZoneFor(cell, dragPoint.x - grid.x, dragPoint.y - grid.y);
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

    function monitorGeometry(name) {
        const screen = (name !== "" ? Screens.byName(name) : null) ?? root.output;
        return { x: screen.x, y: screen.y, width: screen.width, height: screen.height };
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
        selectedTileIndex = -1;
        const index = OverviewHelpers.indexOfAddress(items, selected);
        const next = direction === "next" || direction === "previous"
            ? OverviewHelpers.step(items, index, direction === "next" ? 1 : -1)
            : OverviewHelpers.navigate(items, index, direction);
        if (next >= 0)
            selected = items[next].address;
    }

    // Hyprland falls back to the active window when a selector does not
    // resolve, so every dispatch first checks the window is still here.
    function activateWindow(address) {
        const command = root.toplevelByAddress[address] ? DesktopWorkspaces.activateCommand(address) : "";
        if (command === "")
            return;
        Overview.close();
        DesktopWorkspaces.dispatch(command, address);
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
            : Math.max(0, tiles.findIndex(tile => !tile.isNew && tile.id === selectedWorkspaceId));
        selectedTileIndex = Math.max(0, Math.min(tiles.length - 1, current + direction));
        selected = "";
    }

    // The empty state's one action. The launcher opening closes the
    // overview (OverviewWindow), so this never stacks two keyboard grabs.
    function openLauncher() {
        Launcher.openProvider("apps", root.output);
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
            else
                root.activateWindow(root.selected);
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
            && DesktopWorkspaces.ready && (!sameWorkspace || (tile.windows || []).length > 1);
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
        settleSelection();
        takeKeys();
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
        // The wallpaper layer decodes the same file at this size, so both
        // share one cached image.
        sourceSize.width: Math.ceil(root.output.width * root.output.devicePixelRatio)
        sourceSize.height: Math.ceil(root.output.height * root.output.devicePixelRatio)
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.scrim
    }

    // Quiet optical depth vignette behind the workspace grid when enabled (0 fps).
    Rectangle {
        anchors.fill: parent
        visible: Theme.opticalEffects
        gradient: Gradient {
            GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, Theme.dark ? 0.24 : 0.08) }
            GradientStop { position: 0.45; color: "transparent" }
            GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, Theme.dark ? 0.30 : 0.10) }
        }
    }

    // A click on the backdrop, outside every tile, closes the overview.
    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.ArrowCursor
        onClicked: Overview.close()
    }

    // ---- filter ----------------------------------------------------------
    // Hidden with no windows open: there is nothing to filter, and a live
    // field would compete with the empty state's one action.
    Rectangle {
        id: filterField

        visible: !root.empty
        anchors.horizontalCenter: parent.horizontalCenter
        y: Theme.scaled(36)
        width: Math.min(Theme.scaled(420), root.width - Theme.scaled(48))
        height: Theme.scaled(40)
        radius: height / 2
        color: Theme.chip
        border.width: 1
        border.color: Theme.stroke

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
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(14)
            anchors.verticalCenter: parent.verticalCenter
            focus: true
            clip: true
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.control
            color: Theme.textHi
            selectionColor: Theme.accentAlpha(0.35)
            Accessible.role: Accessible.EditableText
            Accessible.name: I18n.tr("Filter windows")
            onTextChanged: root.query = text

            Keys.onPressed: event => root.handleKey(event)

            Text {
                anchors.fill: parent
                verticalAlignment: Text.AlignVCenter
                visible: filterInput.text === ""
                text: I18n.tr("Type to filter windows")
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.control
                color: Theme.textFaint
            }
        }
    }

    Text {
        id: status
        visible: !root.empty
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: filterField.bottom
        anchors.topMargin: Theme.controlSpacing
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

    // One row centred under the hint. A Flow is as wide as it is allowed to
    // be and lays out from its left edge, which left the row hanging off
    // centre; it takes the width of its visible actions instead, and still
    // wraps when they do not fit.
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
        anchors.top: status.bottom
        anchors.topMargin: Theme.controlSpacing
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

    // ---- nothing open ----------------------------------------------------
    // A heading, one line and one action, centred near the top. The filter
    // and the window actions are gone with the windows; New workspace stays
    // a compact tile. The column holds the keys while it shows (takeKeys), so
    // Enter opens an app, the arrows walk the workspaces and Esc closes.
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

    // ---- workspace grid --------------------------------------------------
    Item {
        id: grid

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: root.empty ? emptyState.bottom : windowActions.bottom
        anchors.bottom: parent.bottom
        anchors.leftMargin: Theme.scaled(48)
        anchors.rightMargin: Theme.scaled(48)
        anchors.topMargin: Theme.scaled(24)
        anchors.bottomMargin: Theme.scaled(48)
        // Reduced motion fades the grid without scaling it.
        scale: Overview.open || Theme.reducedMotion ? 1 : 0.97

        Behavior on scale {
            NumberAnimation {
                duration: Theme.panelMotionDuration
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.springCurve
            }
        }

        Repeater {
            model: root.tiles

            delegate: Item {
                id: tile

                required property var modelData
                required property int index
                readonly property var cell: root.layout.cells[index] ?? null
                readonly property var placement: root.geometry.perTile[index] ?? null
                readonly property var monitorState: DesktopWorkspaces.monitor(modelData.monitor)
                readonly property bool current: !modelData.isNew && (monitorState && modelData.kind === "numbered"
                    ? monitorState.activeWorkspace === modelData.id
                    : root.workspaceRecords.some(entry => entry.id === modelData.id && entry.active))
                readonly property bool dropTarget: root.dropIndex === index
                readonly property bool opticalActive: tile.current || tile.dropTarget
                    || root.selectedTileIndex === tile.index
                    || (root.selectedWindow !== null && !tile.modelData.isNew
                        && root.selectedWindow.workspaceId === tile.modelData.id)
                    || tileHover.hovered
                // A tile's thumbnails are keyed by address alone. The string
                // notifies only when the set really changes; `placement` is a
                // fresh object on every geometry pass and would rebuild every
                // capture each time.
                readonly property string addressesKey: placement ? placement.key : "[]"
                readonly property var addresses: JSON.parse(addressesKey)

                visible: cell !== null && placement !== null
                x: cell ? cell.x : 0
                y: cell ? cell.y : 0
                width: cell ? cell.width : 0
                height: cell ? cell.height : 0

                Row {
                    id: label
                    x: tile.placement ? tile.placement.box.x : 0
                    height: tile.cell ? tile.cell.tileY : 0
                    spacing: Theme.iconTextSpacing

                    Rectangle {
                        id: workspaceBadge
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !tile.modelData.isNew
                        width: Math.min(tile.width * 0.45, Math.max(height, number.implicitWidth + Theme.scaled(12)))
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
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.max(0, tile.width - (workspaceBadge.visible ? workspaceBadge.width + label.spacing : 0))
                        elide: Text.ElideRight
                        text: tile.modelData.isNew ? I18n.tr("New workspace")
                            : [tile.modelData.monitor, tile.modelData.guest ? I18n.tr("Visiting workspace") : "",
                                tile.modelData.layout ? DesktopWorkspaces.layoutLabel(tile.modelData.layout, tile.modelData.nativeLayout) : ""]
                                .filter(part => part !== "").join(" · ")
                        font.family: Theme.fontMenu
                        textFormat: Text.PlainText
                        font.pixelSize: Theme.typography.secondary
                        color: Theme.textMid
                    }
                }

                Item {
                    id: surface

                    readonly property real radius: Theme.scaled(10)

                    x: tile.placement ? tile.placement.box.x : 0
                    y: (tile.cell ? tile.cell.tileY : 0) + (tile.placement ? tile.placement.box.y : 0)
                    width: tile.placement ? tile.placement.box.width : 0
                    height: tile.placement ? tile.placement.box.height : 0
                    scale: Theme.opticalEffects ? (tile.opticalActive ? 1.022 : 0.985) : 1.0
                    opacity: Theme.opticalEffects ? (tile.opticalActive ? 1.0 : 0.78) : 1.0

                    Behavior on scale {
                        enabled: Theme.opticalEffects
                        NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                    }

                    Behavior on opacity {
                        enabled: Theme.opticalEffects
                        NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                    }

                    HoverHandler {
                        id: tileHover
                        enabled: Theme.opticalEffects
                        blocking: false
                    }

                    // The workspace's own wallpaper. Only this static layer is
                    // clipped to the rounded corner: a clipping rectangle
                    // re-renders its content offscreen on every change, which
                    // around live captures would be every frame.
                    ClippingRectangle {
                        anchors.fill: parent
                        visible: !tile.modelData.isNew
                        radius: surface.radius
                        color: Theme.chip

                        Image {
                            anchors.fill: parent
                            source: backdrop.source
                            sourceSize: backdrop.sourceSize
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            cache: true
                        }
                    }

                    // An empty part of a tile switches to that workspace.
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.activateWorkspace(tile.modelData)
                    }

                    Sym {
                        anchors.centerIn: parent
                        visible: tile.modelData.isNew
                        name: "add"
                        size: root.empty ? Theme.iconMedium : Theme.iconLarge
                        color: Theme.textMid
                    }

                    Item {
                        anchors.fill: parent
                        clip: true

                        Repeater {
                            model: tile.addresses

                            delegate: Item {
                                id: thumb

                                required property string modelData
                                readonly property string address: modelData
                                readonly property var toplevel: root.toplevelByAddress[address] ?? null
                                readonly property var info: root.windowFor(address)
                                readonly property var rect: tile.placement
                                    ? tile.placement.rects[address] ?? null : null
                                readonly property bool matches: Object.prototype.hasOwnProperty.call(
                                    root.scores, address)
                                readonly property bool chosen: root.selected === address
                                readonly property bool dragged: root.dragAddress === address

                                visible: rect !== null
                                x: rect ? rect.x : 0
                                y: rect ? rect.y : 0
                                z: rect ? rect.z : 0
                                width: rect ? rect.width : 0
                                height: rect ? rect.height : 0
                                opacity: dragged ? 0.35 : matches ? 1 : 0.3

                                Accessible.role: Accessible.Button
                                Accessible.name: I18n.format("%1, workspace %2", [
                                    info ? info.title || info.appClass : I18n.tr("Window"),
                                    tile.modelData.name])
                                Accessible.onPressAction: root.activateWindow(thumb.address)

                                Rectangle {
                                    anchors.fill: parent
                                    color: Theme.chip
                                    visible: !capture.hasContent

                                    IconImage {
                                        anchors.centerIn: parent
                                        implicitSize: Math.min(Theme.scaled(40), parent.width * 0.5,
                                            parent.height * 0.5)
                                        source: root.iconFor(thumb.info ? thumb.info.appClass : "")
                                    }
                                }

                                // Live only while the overview is open; the
                                // closing fade shows the last frame.
                                ScreencopyView {
                                    id: capture
                                    anchors.fill: parent
                                    captureSource: thumb.info && thumb.info.minimized ? null
                                        : thumb.toplevel ? thumb.toplevel.wayland : null
                                    live: Overview.open && !(thumb.info && thumb.info.minimized)
                                    visible: !(thumb.info && thumb.info.minimized)
                                    paintCursor: false
                                }

                                Rectangle {
                                    anchors.fill: parent
                                    color: "transparent"
                                    // The selection cursor uses the shared selected-tile
                                    // mark (docs/shell-states.md).
                                    border.width: thumb.chosen ? Theme.selectedBorderWidth : 1
                                    border.color: thumb.chosen ? Theme.selectedMark : Theme.stroke
                                }

                                // The selected window names itself.
                                Rectangle {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    anchors.bottom: parent.bottom
                                    anchors.bottomMargin: Theme.scaled(6)
                                    visible: thumb.chosen && thumb.info !== null
                                        && thumb.height > Theme.scaled(48)
                                    width: Math.min(parent.width - Theme.scaled(12),
                                        titleText.implicitWidth + Theme.scaled(16))
                                    height: titleText.implicitHeight + Theme.scaled(8)
                                    radius: Theme.chipRadius
                                    color: Theme.surfaceMenu

                                    Text {
                                        id: titleText
                                        anchors.centerIn: parent
                                        width: parent.width - Theme.scaled(16)
                                        horizontalAlignment: Text.AlignHCenter
                                        elide: Text.ElideRight
                                        text: thumb.info ? (thumb.info.minimized ? I18n.tr("Minimized") + " · " : "")
                                            + (thumb.info.title || thumb.info.appClass) : ""
                                        font.family: Theme.fontMenu
                                        font.pixelSize: Theme.typography.secondary
                                        color: Theme.textHi
                                    }
                                }

                                MouseArea {
                                    id: thumbMouse

                                    property point pressAt: Qt.point(0, 0)
                                    // Set once a press turns into a drag, so the
                                    // click that ends it does not also focus.
                                    property bool dragging: false

                                    anchors.fill: parent
                                    acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                                    hoverEnabled: true
                                    preventStealing: true
                                    cursorShape: thumb.dragged ? Qt.ClosedHandCursor : Qt.PointingHandCursor
                                    onEntered: {
                                        if (thumb.matches && root.dragAddress === "") {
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

                    // Frosted split-tile drop zone preview when dragging a
                    // window onto the left/right/top/bottom edge of a workspace.
                    Rectangle {
                        readonly property bool showZone: tile.dropTarget && root.dropZone !== "move"
                        visible: showZone
                        z: 19
                        x: root.dropZone === "right" ? surface.width / 2 + Theme.scaled(4) : Theme.scaled(6)
                        y: root.dropZone === "bottom" ? surface.height / 2 + Theme.scaled(4) : Theme.scaled(6)
                        width: (root.dropZone === "left" || root.dropZone === "right")
                            ? Math.max(0, surface.width / 2 - Theme.scaled(10))
                            : Math.max(0, surface.width - Theme.scaled(12))
                        height: (root.dropZone === "top" || root.dropZone === "bottom")
                            ? Math.max(0, surface.height / 2 - Theme.scaled(10))
                            : Math.max(0, surface.height - Theme.scaled(12))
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

                // Hover and drop feedback around the whole tile.
                Rectangle {
                    x: surface.x - 3
                    y: surface.y - 3
                    width: surface.width + 6
                    height: surface.height + 6
                    scale: surface.scale
                    radius: surface.radius + 3
                    color: "transparent"
                    border.width: tile.dropTarget || root.selectedTileIndex === tile.index ? Theme.selectedBorderWidth : 1
                    border.color: tile.dropTarget || root.selectedTileIndex === tile.index ? Theme.selectedMark
                        : tile.modelData.isNew ? Theme.stroke : "transparent"
                }

                Accessible.role: Accessible.Button
                Accessible.name: tile.modelData.isNew ? I18n.tr("New workspace")
                    : tile.current ? I18n.format("Workspace %1, current", [tile.modelData.name])
                    : I18n.format("Workspace %1", [tile.modelData.name])
                Accessible.onPressAction: root.activateWorkspace(tile.modelData)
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
        z: 10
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
