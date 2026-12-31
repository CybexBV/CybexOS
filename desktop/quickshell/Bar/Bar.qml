pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Hyprland
import Quickshell.Services.SystemTray
import Quickshell.Wayland
import "../Common"
import "../Common/BarGeometry.js" as BarGeometry
import "../Common/LayoutHelpers.js" as LayoutHelpers
import "../Common/PanelRegistryData.js" as PanelRegistry
import "../Common/WidgetCatalog.js" as WidgetCatalog

PanelWindow {
    id: barWindow

    anchors {
        top: Settings.position === "top"
        bottom: Settings.position === "bottom"
        left: true
        right: true
    }
    property var compactIds: []
    property var overflowIds: []
    property real centerShift: 0
    // How much of the media title the fit pass withholds so the chip ends a
    // gap short of the centre group (BarGeometry.fitMenubar).
    property real mediaTitleCut: 0
    // Background work the bar reports (assistant turns, Software Update,
    // recording and the rest). It shows inside the clock pill whenever the
    // clock is on this bar, and on a chip of its own otherwise.
    readonly property LiveActivity liveActivity: liveActivityModel
    readonly property bool activityInClock: {
        void slotRegistryRevision;
        const slot = slotRegistry.clock;
        return !!slot && slot.active && !moduleOverflowed("clock");
    }
    // Follow the centre anchor synchronously. Updating this from the deferred
    // fit pass left it one rendered frame behind an animated child, which
    // showed up as a right/left rebound during indicator disclosure.
    readonly property real centerPinBias: {
        void slotRegistryRevision;
        const actual = currentCenterExtents();
        return centerCluster.width / 2 - actual.left;
    }
    // What the centre cluster is actually drawn at. The fit pass moves
    // `centerShift` in one step when a module appears or the bar is resized;
    // routing it through a second property lets the pill glide there, and a
    // Behavior cannot be attached to a grouped anchor property directly.
    property real animatedCenterShift: centerShift

    Behavior on animatedCenterShift {
        enabled: barWindow.animationsReady
        NumberAnimation {
            duration: Theme.expandDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.springCurve
        }
    }
    // Shared pointer truth for tooltips. Individual MouseAreas can miss an
    // exit when the pointer leaves this layer surface, while the full-window
    // handler below still reports that the bar itself is no longer hovered.
    readonly property bool islandMode: Settings.barStyle === "island"
    property bool islandHovered: false
    // A bar that hides stays while a temporary action occupies the island.
    property bool islandBusy: false
    // Someone writes an answer in it: it has the keyboard until they are done.
    property bool islandTyping: false
    property bool islandKeyboard: false
    readonly property bool tooltipPointerInside: islandMode ? islandHovered : barHover.hovered
    onIslandModeChanged: {
        islandKeyboard = false;
        if (popoutActive)
            Popouts.close();
        islandHovered = false;
        scheduleFit();
    }

    function revealWorkspace() {
        if (!Settings.autoHide)
            return;
        revealed = true;
        hideTimer.restart();
    }

    onIslandHoveredChanged: {
        if (islandHovered) {
            hideTimer.stop();
            revealed = true;
        } else if (Settings.autoHide) {
            hideTimer.restart();
        }
    }
    // Hovering the clock discloses its neighbouring quick actions. This is
    // resolved by the bar-wide pointer path so mapping a detached popout cannot
    // strand disclosure on a missed child enter/exit event.
    property bool indicatorTriggerHovered: false
    // The Indicators revealer owns its width spring while opening or closing;
    // its Cluster wrapper yields so the two animations do not compound.
    property bool indicatorDisclosureAnimating: false
    // Focus has one mark on the menubar (2026-11-24 review: the clock-side
    // action and the bell both lit up blue). The clock-side Focus action
    // carries it while it is on show, since it says when Focus ends and turns
    // it off in one click; the notifications bell carries it otherwise.
    readonly property bool focusOnClockSide: {
        if (Settings.modOpts.indicators.enabled.indexOf("dnd") === -1)
            return false;
        for (const col of ["left", "center", "right"]) {
            const entry = Settings.mods[col].find(candidate => candidate.id === "indicators");
            if (entry)
                return moduleShown(entry);
        }
        return false;
    }
    property point tooltipPointerPosition: Qt.point(-1, -1)
    readonly property int safetyGutter: 8
    // Room for a tooltip under the bar, and for the few pixels it rises by.
    readonly property int closedHeight: Theme.barTopMargin + Theme.barHeight + Theme.tooltipHeight + Theme.scaled(8)
    readonly property string outputName: screen ? screen.name : ""
    readonly property bool popoutHost: outputName !== ""
        && Popouts.hostScreenName === outputName
    readonly property bool popoutActive: popoutHost && Popouts.open
    implicitHeight: closedHeight
    // The bar edge's y inside this window: hugging the anchored screen edge
    // with the configured gap on either position.
    readonly property real barY: BarGeometry.barY({
        style: Settings.barStyle,
        gap: Settings.gap,
        height: Theme.barHeight,
        position: Settings.position,
        windowHeight: height
    })
    // Balanced spacing: with Hyprland's gaps_out on top of the exclusive
    // zone, windows end up exactly barTopMargin below the bar's inner edge —
    // the same gap as outside it. Auto-hide and "reserve space" off both drop
    // the zone entirely.
    exclusiveZone: BarGeometry.exclusiveZone({
        style: Settings.barStyle,
        gap: Settings.gap,
        height: Theme.barHeight,
        autoHide: Settings.autoHide,
        exclusive: Settings.exclusive
    })
    color: "transparent"

    // Geometry animations stay off until the bar has laid itself out once, so
    // the first frame is the finished bar rather than a pill growing out of
    // nothing on every shell start.
    property bool animationsReady: false

    Timer {
        id: settleTimer
        interval: 240
        running: true
        onTriggered: barWindow.animationsReady = true
    }

    // ---- arriving -----------------------------------------------------
    // At the first start of a session the menubar comes in with the desktop:
    // drawn invisible from its first frame, it fades in once the wallpaper is
    // already on screen (either the early wallpaper underneath or the shell's
    // own, FirstFrame) instead of waiting for a second decode. A shell restart
    // shows it at once.
    property real entrance: Startup.firstStart ? 0 : 1
    property bool drawnOnce: false
    readonly property bool entranceDue: drawnOnce && (EarlyWallpaper.underneath || FirstFrame.drawn || FirstFrame.passed)
    // The last few pixels from the screen edge, under the fade.
    readonly property real entranceShift: (1 - entrance) * Theme.barEntranceTravel
        * (Settings.position === "bottom" ? 1 : -1)

    onEntranceDueChanged: if (entranceDue && entrance < 1) entranceAnimation.start()

    Connections {
        target: barSlab.Window.window
        enabled: !barWindow.drawnOnce
        function onFrameSwapped() {
            barWindow.drawnOnce = true;
            FirstFrame.barDrawn();
        }
    }

    NumberAnimation {
        id: entranceAnimation
        target: barWindow
        property: "entrance"
        to: 1
        duration: Theme.barEntranceDuration
        easing.type: Easing.BezierSpline
        easing.bezierCurve: Theme.easeOutCurve
    }

    // ---- auto-hide ----------------------------------------------------
    // The window stays mapped; only the content slides away and the input
    // mask shrinks to a thin reveal strip at the screen edge, so clicks
    // pass through the vacated area.
    property bool revealed: true
    readonly property bool hidden: Settings.autoHide && !revealed && !popoutActive && !islandBusy
    property real hideShift: hidden ? BarGeometry.hideShift({
        style: Settings.barStyle,
        gap: Settings.gap,
        height: Theme.barHeight,
        position: Settings.position
    }) : 0

    Behavior on hideShift {
        NumberAnimation {
            duration: Theme.expandDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.springCurve
        }
    }

    Timer {
        id: hideTimer
        interval: 1600
        onTriggered: {
            if (Settings.autoHide && !barWindow.tooltipPointerInside)
                barWindow.revealed = false;
        }
    }

    Connections {
        target: Settings

        function onAutoHideChanged() {
            if (Settings.autoHide) {
                hideTimer.restart();
            } else {
                hideTimer.stop();
                barWindow.revealed = true;
            }
        }

        function onPanelOpenChanged() {
            if (!Settings.panelOpen && Settings.autoHide)
                hideTimer.restart();
        }
    }

    Connections {
        target: Popouts

        function onOpenChanged() {
            if (!Popouts.open && Settings.autoHide)
                hideTimer.restart();
        }
    }

    // A persisted auto-hide setting does not emit onAutoHideChanged during
    // construction, so explicitly arm the initial idle countdown.
    Component.onCompleted: {
        if (Settings.autoHide)
            hideTimer.restart();
    }

    // Island uses the same popout window for both the clock and its pages.
    // This strip keeps the reservation and idle inhibitor, and takes no input.
    mask: Region { item: barWindow.islandMode ? null : barWindow.hidden ? revealStrip : barStrip }

    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    WlrLayershell.namespace: "qs-bar"

    // ---- shared service state ----------------------------------------

    // One bar exists per output, but only the focused bar carries the Wayland
    // inhibitor. SysInfo's systemd-inhibit is what actually holds the session
    // awake, so duplicating this per output would add no protection.
    IdleInhibitor {
        window: barWindow
        enabled: SysInfo.idleInhibited && barWindow.visible
            && barWindow.screen === Screens.focused
    }

    function popoutOpen(name) {
        return popoutActive && Popouts.currentName === name;
    }

    // Published in window coordinates for the independent popout layer.
    // Keeping the panels in another Wayland surface prevents their Loader and
    // height changes from resizing/remapping the menubar itself.
    // The y here is deliberately position-independent: it encodes the
    // section's distance from the bar's anchored screen edge, which is what
    // the popout geometry consumes — PopoutHost mirrors itself for bottom bars.
    readonly property rect leftIslandRect: Qt.rect(
        Theme.barSideMargin, Theme.barTopMargin,
        leftSection.width + Theme.barPadding, Theme.barHeight)
    readonly property rect centerIslandRect: Qt.rect(
        Math.round((barWindow.width - centerCluster.width) / 2
            + barWindow.centerPinBias + barWindow.animatedCenterShift), Theme.barTopMargin,
        Math.max(1, centerCluster.width), Theme.barHeight)
    readonly property rect rightIslandRect: Qt.rect(
        barWindow.width - Theme.barSideMargin - rightSection.width - Theme.barPadding,
        Theme.barTopMargin,
        rightSection.width + Theme.barPadding, Theme.barHeight)

    // Where a module sits, in the window coordinates the popout layer uses:
    // its panel hangs under the module itself rather than under the section
    // the module happens to live in.
    function anchorOf(item) {
        const p = item.mapToItem(null, 0, 0);
        return Qt.rect(p.x, p.y, item.width, item.height);
    }

    // Panel-name → module item, maintained by the settings-driven module
    // components as their Loaders create and destroy them. Read only from
    // imperative code paths, so plain mutation without notify is fine.
    property var panelAnchors: ({})

    function registerPanel(name, item) {
        panelAnchors[name] = item;
    }

    function unregisterPanel(name, item) {
        if (panelAnchors[name] === item)
            delete panelAnchors[name];
    }

    // Asked for from the start, whatever the bar shows: an app looks for the
    // tray when it opens, and the island's is drawn only in its Control Center.
    readonly property bool trayInUse: SystemTray.items.values.length > 0

    // Whether a module is on screen at all, beyond the user having enabled it:
    // media only while something is playing, Bluetooth only when connected,
    // battery only on laptops, weather once there is a forecast, a reason
    // there is not, or a location to ask for, and the two modules that are
    // their own reason to exist — the updates chip and the tray — only while
    // they have something to show.
    //
    // Every such rule belongs here and nowhere else. The bar's dividers and its
    // group pills read the same function, so a module that hid itself by some
    // other means would leave a separator with nothing on one side of it and a
    // pill with nothing inside it.
    function autoRule(id) {
        switch (id) {
        case "media": return Media.hasTrack;
        case "weather": return Weather.ready || Weather.offline || !Weather.locationSet;
        case "bt": return BluetoothState.connected;
        case "batt": return Battery.isLaptop;
        case "updates": return Updates.showIndicator;
        case "tray": return trayInUse;
        case "assistant": return Settings.assistantConfigured;
        default: return true;
        }
    }

    function moduleShown(entry) {
        return !!entry && entry.on === true && autoRule(entry.id)
            && !moduleOverflowed(entry.id);
    }

    function moduleCompact(id) {
        return compactIds.indexOf(id) !== -1;
    }

    function moduleOverflowed(id) {
        return overflowIds.indexOf(id) !== -1;
    }

    function currentOverflowItems() {
        return overflowIds.map(id => ({
            id: id,
            label: I18n.tr(WidgetCatalog.widgetName(id)),
            panel: PanelRegistry.panelForModule(id)
        }));
    }

    // The More chip calls this on every pointer motion (its recovery path for
    // a lost enter). Reassigning the singleton rebuilds the open popover's
    // Repeater, so only publish a list that actually differs — which still
    // lets this output's list replace another output's.
    function prepareOverflow() {
        const next = currentOverflowItems();
        if (JSON.stringify(next) !== JSON.stringify(BarOverflow.items))
            BarOverflow.items = next;
    }

    // ---- fit pass ------------------------------------------------------
    // Live ModuleSlots, keyed by module id. The clusters nest their slots
    // inside group pills, so the fit pass registers them here on the way in
    // rather than trying to walk two levels of Repeater back out.
    property var slotRegistry: ({})
    // Object key mutation has no QML notify signal of its own. This revision
    // makes bindings that resolve a registered slot rerun on lifecycle changes.
    property int slotRegistryRevision: 0

    function registerSlot(id, slot) {
        slotRegistry[id] = slot;
        slotRegistryRevision++;
        scheduleFit();
    }

    function unregisterSlot(id, slot) {
        if (slotRegistry[id] === slot) {
            delete slotRegistry[id];
            slotRegistryRevision++;
            scheduleFit();
        }
    }

    function scheduleFit() {
        fitTimer.restart();
    }

    // ---- rearranging widgets in place -----------------------------------
    // Dragging a widget along the bar is the same edit as dragging its row in
    // Cybex OS Settings, and both commit through LayoutHelpers.moveWidget. Only
    // the measurement differs: the settings list has one fixed row pitch to
    // divide by, while the bar has to ask its live slots where they actually
    // came to rest — every widget is a different width, and a group pill puts
    // padding around whatever it holds.
    //
    // Nothing moves during the drag. The widget under the pointer only dims,
    // a caret marks the gap it would land in, and the layout is left alone
    // until the drop — the same contract the settings list keeps, and the
    // only one where the bar does not slide out from under the pointer.
    property var dragWidget: null      // { id, fromCol }
    property var dragDrop: null        // { col, idx }, idx measured pre-removal
    property point dragPos: Qt.point(0, 0)
    readonly property bool rearranging: dragWidget !== null

    // The bar owns each widget for the lifetime of this output. The island's
    // Control Center borrows the row while loaded. Keep its original place in
    // the full bar so a style change also restores the same sibling order.
    component PluginSection: Item {
        id: area
        required property string section
        readonly property alias widgets: row
        anchors.verticalCenter: parent.verticalCenter
        implicitWidth: row.implicitWidth
        implicitHeight: row.implicitHeight
        visible: row.populated

        UserWidgets {
            id: row
            parent: toolsLane ?? area
            barHost: barWindow
            section: area.section
            screenName: barWindow.outputName
            availableWidth: toolsLane ? toolsLane.width
                : Math.max(0, barWindow.width * (section === "right" ? 0.25 : 0.15))
        }
    }

    function pluginsFor(col) {
        return (col === "left" ? leftPlugins
            : col === "center" ? centerPlugins : rightPlugins).widgets;
    }

    function pluginDropIndex(col, x) {
        const area = pluginsFor(col);
        for (let i = 0; i < area.entries.length; i++) {
            const slot = area.slotFor(area.entries[i].key);
            if (slot && x < slot.mapToItem(contentFrame, slot.width / 2, 0).x)
                return i;
        }
        return area.entries.length;
    }

    function clusterFor(col) {
        return col === "left" ? leftCluster
            : col === "center" ? centerCluster : rightCluster;
    }

    // A drawn widget's center, in contentFrame coordinates, or undefined when
    // it is not on screen to have one.
    function widgetCenterX(id) {
        void slotRegistryRevision;
        const slot = slotRegistry[id];
        if (!slot || !slot.active || slot.width <= 0)
            return undefined;
        return slot.mapToItem(contentFrame, slot.width / 2, 0).x;
    }

    function widgetCenters(col) {
        const centers = {};
        for (const entry of Settings.mods[col]) {
            const x = widgetCenterX(entry.id);
            if (x !== undefined)
                centers[entry.id] = x;
        }
        return centers;
    }

    // The widget a press at `pos` means. Inside a widget wins outright; past
    // its edge the nearest one within half a chip still counts, so the padding
    // a group pill puts around its contents — and the fine rule between two
    // widgets sharing one — picks up the widget the pointer is plainly on
    // rather than nothing at all.
    function widgetAtPoint(pos) {
        void slotRegistryRevision;
        // Plugin keys include the instance name and live outside Settings.mods.
        for (const col of ["left", "center", "right"]) {
            const area = pluginsFor(col);
            for (const entry of area.entries) {
                const slot = area.slotFor(entry.key);
                if (!slot)
                    continue;
                const local = slot.mapFromItem(contentFrame, pos.x, pos.y);
                if (local.x >= 0 && local.x <= slot.width
                        && local.y >= 0 && local.y <= slot.height)
                    return { pluginKey: entry.key, name: entry.name, fromCol: col };
            }
        }
        let best = null;
        const tolerance = Theme.chipHeight / 2;
        let bestDistance = Infinity;
        for (const col of ["left", "center", "right"]) {
            // Stay within the cluster so dragging off fixed controls such as
            // the launcher cannot pick up a neighbouring widget.
            const cluster = clusterFor(col);
            if (!cluster || cluster.width <= 0)
                continue;
            const origin = cluster.mapToItem(contentFrame, 0, 0).x;
            if (pos.x < origin - tolerance
                    || pos.x > origin + cluster.width + tolerance)
                continue;
            for (const entry of Settings.mods[col]) {
                const slot = slotRegistry[entry.id];
                if (!slot || !slot.active || slot.width <= 0)
                    continue;
                const left = slot.mapToItem(contentFrame, 0, 0).x;
                const distance = pos.x < left ? left - pos.x
                    : pos.x > left + slot.width ? pos.x - left - slot.width : 0;
                if (distance < bestDistance) {
                    bestDistance = distance;
                    best = { id: entry.id, fromCol: col };
                }
            }
        }
        return bestDistance <= tolerance ? best : null;
    }

    function beginWidgetDrag(pos) {
        const found = widgetAtPoint(pos);
        if (!found)
            return;
        // A popout left open would hang off an anchor that is about to move,
        // and it covers the very gap the drop is aiming for.
        if (Popouts.open)
            Popouts.close();
        if (UserPlugins.activePopout) {
            const owner = UserPlugins.activePopout;
            if (typeof owner.close === "function")
                owner.close();
            UserPlugins.releasePopout(owner);
        }
        dragWidget = found;
        dragPos = Qt.point(pos.x, pos.y);
        updateWidgetDrop(dragPos);
    }

    function updateWidgetDrop(pos) {
        // Leaving the bar band cancels rather than drops. The gesture has left
        // the strip it edits, and a widget thrown at the desktop has no second
        // meaning worth inventing — releasing there puts it back.
        const slack = Theme.barHeight;
        if (pos.y < -slack || pos.y > contentFrame.height + slack) {
            dragDrop = null;
            return;
        }
        const col = LayoutHelpers.barDropColumn(pos.x, {
            leftEnd: leftSection.x + leftSection.width,
            centerStart: centerCluster.x,
            centerEnd: centerCluster.x + centerCluster.width,
            rightStart: rightSection.x
        });
        const idx = dragWidget && dragWidget.pluginKey
            ? pluginDropIndex(col, pos.x)
            : LayoutHelpers.barDropIndex(Settings.mods[col], widgetCenters(col), pos.x);
        if (!dragDrop || dragDrop.col !== col || dragDrop.idx !== idx)
            dragDrop = { col: col, idx: idx };
    }

    // Where to draw the caret for the current drop: the gap before the first
    // drawn widget at or after the index, else after the last drawn one before
    // it, else the empty cluster's own origin.
    function dropCaretX() {
        void slotRegistryRevision;
        if (!dragDrop)
            return 0;
        if (dragWidget && dragWidget.pluginKey) {
            const area = pluginsFor(dragDrop.col);
            for (let i = dragDrop.idx; i < area.entries.length; i++) {
                const slot = area.slotFor(area.entries[i].key);
                if (slot)
                    return slot.mapToItem(contentFrame, 0, 0).x - Theme.barSpacing / 2;
            }
            for (let i = dragDrop.idx - 1; i >= 0; i--) {
                const slot = area.slotFor(area.entries[i].key);
                if (slot)
                    return slot.mapToItem(contentFrame, slot.width, 0).x + Theme.barSpacing / 2;
            }
            return area.mapToItem(contentFrame, 0, 0).x;
        }
        const list = Settings.mods[dragDrop.col];
        const gap = Theme.barSpacing / 2;
        for (let i = dragDrop.idx; i < list.length; i++) {
            const slot = slotRegistry[list[i].id];
            if (slot && slot.active && slot.width > 0)
                return slot.mapToItem(contentFrame, 0, 0).x - gap;
        }
        for (let i = dragDrop.idx - 1; i >= 0; i--) {
            const slot = slotRegistry[list[i].id];
            if (slot && slot.active && slot.width > 0)
                return slot.mapToItem(contentFrame, slot.width, 0).x + gap;
        }
        const cluster = clusterFor(dragDrop.col);
        return cluster ? cluster.mapToItem(contentFrame, 0, 0).x : 0;
    }

    function commitWidgetDrag() {
        if (dragWidget && dragDrop && dragWidget.pluginKey) {
            UserPlugins.moveWidget(dragWidget.pluginKey, dragDrop.col, dragDrop.idx);
        } else if (dragWidget && dragDrop) {
            const result = LayoutHelpers.moveWidget(Settings.mods,
                dragWidget.fromCol, dragWidget.id, dragDrop.col, dragDrop.idx);
            if (result)
                Settings.setModuleOrder(result.mods.left, result.mods.center,
                    result.mods.right);
        }
        cancelWidgetDrag();
    }

    function cancelWidgetDrag() {
        dragWidget = null;
        dragDrop = null;
    }

    // Every module that has detail text to give up, with what giving it up
    // would save and which column it would save it in.
    function measuredSlots() {
        const entries = [];
        const excluded = indicatorsCenterExtent();
        const indicatorsOneSided = excluded > 0
            || (moduleOverflowed("indicators") && centerCluster.width > 0);
        for (const id of Object.keys(slotRegistry)) {
            const slot = slotRegistry[id];
            if (!slot || !slot.active)
                continue;
            // A title cut short to fit is measured at its full width, as a
            // compacted one is, so the fit can give it back.
            const cut = id === "media" && !moduleCompact(id) ? mediaTitleCut : 0;
            entries.push({
                id: id,
                col: slot.col,
                saving: slot.detailSaving,
                shrinkable: slot.detailShrinkable,
                width: slot.width + (moduleCompact(id) ? slot.detailSaving : 0) + cut,
                currentWidth: slot.width + cut,
                policy: slot.modelData.detail ?? "auto",
                centerSide: slot.col === "center"
                    ? (id === "indicators" && indicatorsOneSided
                        ? (indicatorsBeforeClock() ? "left" : "right")
                        : "both")
                    : ""
            });
        }
        return entries;
    }

    function indicatorsBeforeClock() {
        const centerMods = Settings.mods.center;
        const indIndex = centerMods.findIndex(entry => entry.id === "indicators");
        if (indIndex === -1)
            return true;
        const clockIndex = centerMods.findIndex(entry => entry.id === "clock");
        if (clockIndex !== -1)
            return indIndex < clockIndex;
        return indIndex < centerMods.length / 2;
    }

    // Width of the quick-actions strip (plus its Row spacing gap) excluded
    // from centring the middle section. Every visible quick icon — active,
    // always-shown, or hover-revealed — stays attached beside the centred
    // widgets without shifting them, unless quick actions are the only
    // visible widget in the middle.
    function indicatorsCenterExtent() {
        void slotRegistryRevision;
        const slot = slotRegistry.indicators;
        if (!slot || !slot.active || slot.col !== "center"
                || moduleOverflowed("indicators"))
            return 0;
        const shown = slot.renderedWidth;
        if (shown <= 0 || centerCluster.width <= shown + Theme.barSpacing)
            return 0;
        return shown + Theme.barSpacing;
    }

    function currentCenterPin() {
        return LayoutHelpers.centerPin({
            totalWidth: centerCluster.width,
            excludedWidth: indicatorsCenterExtent(),
            excludedSide: indicatorsBeforeClock() ? "left" : "right"
        });
    }

    function currentCenterExtents() {
        const pin = currentCenterPin();
        return {
            left: Math.max(0, pin),
            right: Math.max(0, centerCluster.width - pin)
        };
    }

    function reconstructedCenterExtents(entries) {
        const actual = currentCenterExtents();
        const result = { left: actual.left, right: actual.right };
        function addExtent(side, amount) {
            if (side === "left") {
                result.left += amount;
            } else if (side === "right") {
                result.right += amount;
            } else {
                result.left += amount / 2;
                result.right += amount / 2;
            }
        }
        for (const entry of entries) {
            if (entry.col !== "center" || !moduleCompact(entry.id))
                continue;
            addExtent(entry.centerSide, entry.saving);
        }
        for (const entry of entries) {
            if (entry.col !== "center" || !moduleOverflowed(entry.id))
                continue;
            addExtent(entry.centerSide, entry.currentWidth);
        }
        return result;
    }

    // The width a section would occupy with nothing compacted, which is what
    // the fit pass has to reason about — otherwise a module that has already
    // given up its label reads as small enough and never gets it back.
    function reconstructedWidth(width, col, entries) {
        let result = width;
        for (const entry of entries) {
            if (entry.col === col && moduleCompact(entry.id))
                result += entry.saving;
            if (entry.col === col && moduleOverflowed(entry.id))
                result += entry.currentWidth;
            else if (entry.col === col && entry.id === "media" && !moduleCompact(entry.id))
                result += mediaTitleCut;
        }
        return result;
    }

    // Room for the name of the app in use, once everything else has its own.
    property bool appNameFits: false

    function recomputeFit() {
        const entries = measuredSlots();
        const centerExtents = reconstructedCenterExtents(entries);
        // fitBar's compaction and overflow order, plus the media chip's own
        // rules: its title shrinks to the room before the centre group, and
        // the chip goes to More before the clock or the right cluster give
        // anything up (docs/shell-states.md).
        const named = activeAppRow.visible ? activeAppRow.width + leftSection.spacing : 0;
        const result = BarGeometry.fitWithLabel(LayoutHelpers.fitBar, {
            width: width,
            sideMargin: Theme.barSideMargin + Theme.barPadding,
            gutter: safetyGutter,
            widths: {
                left: reconstructedWidth(leftSection.width - named, "left", entries),
                center: reconstructedWidth(centerCluster.width, "center", entries),
                right: reconstructedWidth(rightSection.width
                    - (overflowIds.length > 0
                        ? overflowButton.width + Theme.barSpacing : 0), "right", entries)
            },
            centerExtents: centerExtents,
            entries: entries,
            overflowWidth: Theme.chipHeight + Theme.barSpacing
        }, Theme.scaled(12), activeAppRow.wanted ? activeAppRow.natural + leftSection.spacing : 0);
        appNameFits = result.label;
        if (JSON.stringify(compactIds) !== JSON.stringify(result.compact))
            compactIds = result.compact;
        if (JSON.stringify(overflowIds) !== JSON.stringify(result.overflow))
            overflowIds = result.overflow;
        if (mediaTitleCut !== result.mediaCut)
            mediaTitleCut = result.mediaCut;
        centerShift = result.centerOffset;
    }

    onWidthChanged: fitTimer.restart()

    Timer {
        id: fitTimer
        // Width changes are animated. Re-fitting an intermediate spring frame
        // feeds a partial width back into compaction and can make the selected
        // detail set oscillate indefinitely. Debounce through the full spring,
        // then measure the stable compact or expanded geometry once.
        interval: Math.max(1, Theme.expandDuration + 20)
        onTriggered: barWindow.recomputeFit()
    }

    function moduleForPanel(name) {
        const item = panelAnchors[name];
        return item && item.visible ? item : null;
    }

    // A module disabled from the settings window takes its open popout with
    // it; callLater lets the Repeater rebuild settle first.
    Connections {
        target: Settings

        function onModsChanged() {
            fitTimer.restart();
            // Every output runs this handler, but only the popout's host owns
            // the module whose detached panel is open.
            // A panel no module owns (settings, tailscale) can never
            // fail this sweep honestly: moduleForPanel() is always null for it.
            if (!barWindow.popoutActive || barWindow.islandMode
                || PanelRegistry.ownerless(Popouts.currentName))
                return;
            Qt.callLater(() => {
                if (Popouts.open && !barWindow.moduleForPanel(Popouts.currentName))
                    Popouts.close();
            });
        }
    }

    // Module id -> its file. The modules live in Bar/Modules/ and share a
    // BarModule base, which is what lets ModuleSlot hold them as a type
    // rather than duck-typing its way through Loader.item.
    readonly property var moduleSources: ({
        ws: "Modules/Workspaces.qml", media: "Modules/Media.qml",
        clock: "Modules/Clock.qml", weather: "Modules/Weather.qml",
        notes: "Modules/Notes.qml",
        indicators: "Modules/Indicators.qml",
        updates: "Modules/Updates.qml",
        tray: "Modules/Tray.qml", assistant: "Modules/Assistant.qml",
        notifications: "Modules/Notifications.qml",
        vol: "Modules/Volume.qml", wifi: "Modules/Wifi.qml",
        batt: "Modules/Battery.qml", bt: "Modules/Bluetooth.qml",
        control: "Modules/Control.qml"
    })

    function sameAnchor(a, b) {
        return Math.abs(a.x - b.x) < 0.5
            && Math.abs(a.y - b.y) < 0.5
            && Math.abs(a.width - b.width) < 0.5
            && Math.abs(a.height - b.height) < 0.5;
    }

    function togglePopout(name, isle, item) {
        Popouts.toggle(name, isle, anchorOf(item), outputName);
    }

    function openPopout(name, isle, item) {
        Popouts.openPanel(name, isle, anchorOf(item), outputName);
    }

    // Desktop-menu semantics, tunable from the Drawer settings page. The
    // default ("open") latches the menu session with a click, then crossing
    // another menu-bearing item switches the existing surface in place.
    // "always" lets a hover open the session by itself; "off" keeps hover
    // inert entirely, so only clicks navigate.
    function hoverPopout(name, isle, item) {
        if (rearranging || Settings.drawerHover === "off")
            return false;
        if (!Popouts.open && Settings.drawerHover !== "always")
            return false;
        if (!popoutOpen(name))
            openPopout(name, isle, item);
        return true;
    }

    function itemContainsPoint(item, position) {
        if (!item || !item.visible || item.width <= 0 || item.height <= 0)
            return false;
        const local = item.mapFromItem(null, position.x, position.y);
        return local.x >= 0 && local.x <= item.width
            && local.y >= 0 && local.y <= item.height;
    }

    // Mapping the detached layer surface can prevent a child MouseArea from
    // receiving its next enter or motion event. The bar-wide HoverHandler
    // keeps receiving pointer motion, so resolve its scene point against the
    // same registered anchors as a reliable second path.
    function hoverPanelAt(position) {
        // Crossing a widget mid-drag is the drag, not a menu transition.
        if (rearranging || Settings.drawerHover === "off")
            return;
        if (!Popouts.open && Settings.drawerHover !== "always")
            return;

        for (const name of Object.keys(panelAnchors)) {
            const item = panelAnchors[name];
            if (!itemContainsPoint(item, position))
                continue;
            hoverPopout(name, item.isle || Popouts.defaultIsland[name], item);
            return;
        }
    }

    // IPC opens and transitions initiated inside a popout do not carry a new
    // module rectangle. Only the popout's owning bar may resolve that module:
    // every output is visible now, and letting all of them publish their local
    // rectangle makes different-sized outputs bounce the shared anchor forever.
    Connections {
        target: Popouts

        function onChanged() {
            if (barWindow.islandMode)
                return;
            if (!barWindow.popoutActive)
                return;
            Qt.callLater(() => {
                if (!barWindow.popoutActive)
                    return;
                if (PanelRegistry.centerAnchored(Popouts.currentName)) {
                    if (Popouts.island !== "center" || Popouts.anchorRect.width !== 0) {
                        Popouts.island = "center";
                        Popouts.anchorRect = Qt.rect(0, 0, 0, 0);
                        Popouts.changed();
                    }
                    return;
                }
                const item = barWindow.moduleForPanel(Popouts.currentName);
                if (!item || item.width <= 0)
                    return;
                const anchor = barWindow.anchorOf(item);
                if (barWindow.sameAnchor(Popouts.anchorRect, anchor))
                    return;
                Popouts.anchorRect = anchor;
                Popouts.changed();
            });
        }
    }

    // Input region for the bar strip itself.
    Item {
        id: barStrip
        x: 0
        y: Settings.position === "top" ? 0 : barWindow.height - height
        width: parent.width
        height: Theme.barTopMargin + Theme.barHeight
    }

    // Hover target while hidden: a thin strip hugging the bar's screen edge.
    Item {
        id: revealStrip
        x: 0
        y: Settings.position === "top" ? 0 : barWindow.height - height
        width: parent.width
        height: 8
    }

    // Tracks the pointer over whatever the window's input mask admits.
    Item {
        id: hoverLayer
        anchors.fill: parent
        z: 100

        HoverHandler {
            id: barHover
            blocking: false

            onPointChanged: {
                const scenePoint = hoverLayer.mapToItem(null,
                    point.position.x, point.position.y);
                barWindow.tooltipPointerPosition = scenePoint;
                barWindow.hoverPanelAt(scenePoint);
                barWindow.indicatorTriggerHovered = barWindow.itemContainsPoint(
                    barWindow.panelAnchors.calendar, scenePoint);
            }

            onHoveredChanged: {
                if (hovered) {
                    hideTimer.stop();
                    barWindow.revealed = true;
                } else if (Settings.autoHide) {
                    hideTimer.restart();
                }
                if (!hovered)
                    barWindow.indicatorTriggerHovered = false;
            }
        }
    }

    // ---- the slab ------------------------------------------------------
    // One continuous surface. In glass mode the compositor supplies the blur
    // behind its tint (see desktop/hypr/looknfeel.lua); solid mode uses
    // the same selected menubar color at full opacity.
    Item {
        id: slabLayer
        visible: !barWindow.islandMode
        x: Theme.barSideMargin
        y: barWindow.barY
        width: parent.width - 2 * Theme.barSideMargin
        height: Theme.barHeight
        opacity: barWindow.entrance

        transform: Translate {
            y: barWindow.hideShift + barWindow.entranceShift
        }

        RectangularShadow {
            visible: Theme.barFloating && !Theme.glassActive
            anchors.fill: barSlab
            radius: Theme.clusterRadius
            blur: 16
            spread: 0
            offset.y: 4
            color: Theme.dark ? Qt.rgba(0, 0, 0, 0.35) : Qt.rgba(0, 0, 0, 0.16)
        }

        Rectangle {
            id: barSlab
            anchors.fill: parent
            radius: Theme.clusterRadius
            color: Theme.barSurface

            Behavior on color {
                ColorAnimation { duration: Theme.surfaceDuration }
            }

            Behavior on radius {
                enabled: barWindow.animationsReady
                NumberAnimation {
                    duration: Theme.surfaceDuration
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Theme.springCurve
                }
            }

            // Crisp fallback horizon line when optical effects are off on an
            // edge-attached bar so the bar stays cleanly separated from windows.
            Rectangle {
                visible: !Theme.opticalEffects && !Theme.barFloating && !Theme.barHug
                anchors.left: parent.left
                anchors.right: parent.right
                y: Settings.position === "bottom" ? 0 : parent.height - 1
                height: 1
                color: Theme.barStroke
            }
        }

        BarSheen {
            anchors.fill: barSlab
            radius: barSlab.radius
            hovered: barWindow.tooltipPointerInside
            pointerX: barWindow.tooltipPointerPosition.x - Theme.barSideMargin
            bottomBar: Settings.position === "bottom"
            edgeInset: Theme.barHug ? Theme.hugCornerSize : 0
        }

        HugCorner {
            visible: Theme.barHug
            x: 0
            y: Settings.position === "top" ? parent.height : -height
            bottomCorner: Settings.position === "bottom"
            fillColor: Theme.barSurface
        }

        HugCorner {
            visible: Theme.barHug
            x: parent.width - width
            y: Settings.position === "top" ? parent.height : -height
            rightCorner: true
            bottomCorner: Settings.position === "bottom"
            fillColor: Theme.barSurface
        }

        // Right-click anywhere on the slab opens Cybex OS Settings. Module mouse
        // areas only accept the left button, so right-clicks fall through the
        // layout layer to this area.
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.RightButton
            onClicked: Settings.togglePanel(undefined, barWindow.outputName)
        }
    }

    // ---- layout ------------------------------------------------------

    Item {
        id: contentFrame
        visible: !barWindow.islandMode
        x: Theme.barSideMargin
        y: barWindow.barY
        width: parent.width - 2 * Theme.barSideMargin
        height: Theme.barHeight
        opacity: barWindow.entrance

        transform: Translate {
            y: barWindow.hideShift + barWindow.entranceShift
        }

        // Dragging a widget along the bar.
        //
        // This has to live on the widgets' own ancestor, not on an overlay
        // stacked above them. An Item carrying a pointer handler is hit-tested
        // like any other: put one on top and it swallows the press, and every
        // widget stops opening its panel. From here the chip's own MouseArea
        // is still hit first and still gets its click, while this handler
        // watches the same press and only takes the grab once the pointer has
        // travelled far enough to mean a drag. That is what lets one gesture
        // mean "open" and the other "move" with no mode to enter first — and
        // it works because no bar widget sets `preventStealing`.
        DragHandler {
            id: widgetDrag
            target: null
            acceptedButtons: Qt.LeftButton
            // Wider than the platform default. The bar is short and dense, and
            // a hand that shifts a few pixels while clicking a widget means to
            // click it.
            dragThreshold: 10
            grabPermissions: PointerHandler.CanTakeOverFromItems
                | PointerHandler.CanTakeOverFromHandlersOfDifferentType
                | PointerHandler.ApprovesTakeOverByAnything

            onActiveChanged: {
                if (active)
                    barWindow.beginWidgetDrag(centroid.pressPosition);
                else
                    barWindow.commitWidgetDrag();
            }

            onCentroidChanged: {
                if (!active || !barWindow.rearranging)
                    return;
                barWindow.dragPos = Qt.point(centroid.position.x,
                    centroid.position.y);
                barWindow.updateWidgetDrop(barWindow.dragPos);
            }
        }

        // LEFT — the launcher, then workspaces and media.
        Row {
            id: leftSection
            anchors.left: parent.left
            anchors.leftMargin: Theme.barPadding
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.barSpacing

            BarIcon {
                host: barWindow
                shape: "round"
                glyph: "search"
                glyphSize: Theme.barIconSize
                glyphWeight: 500
                idleColor: Theme.barIcon
                held: Launcher.open && Launcher.screen === barWindow.screen
                tooltip: I18n.tr("Search  ·  Super Space")
                tooltipAlign: -1
                onClicked: Launcher.toggle(barWindow.screen)
            }

            PluginSection {
                id: leftPlugins
                section: "left"
                onImplicitWidthChanged: barWindow.scheduleFit()
            }

            Cluster {
                id: leftCluster
                host: barWindow
                col: "left"
                model: Settings.mods.left
                onImplicitWidthChanged: barWindow.scheduleFit()
            }

            // Quiet macOS-style active application label on the focused wide
            // display: tracks Hyprland's activewindow stream immediately and
            // opens Window Overview on click.
            Row {
                id: activeAppRow
                property string liveClass: ""

                Component.onCompleted: Hyprland.refreshToplevels()

                Connections {
                    target: Hyprland
                    function onRawEvent(event) {
                        if (!event)
                            return;
                        if (event.name === "activewindow") {
                            const raw = String(event.data || "");
                            const comma = raw.indexOf(",");
                            activeAppRow.liveClass = (comma >= 0 ? raw.slice(0, comma) : raw).trim();
                        } else if (event.name === "activewindowv2") {
                            const addr = String(event.data || "").trim();
                            if (addr === "" || addr === "0" || addr === "0x0")
                                activeAppRow.liveClass = "";
                        }
                    }
                }

                readonly property string rawAppId: {
                    if (liveClass !== "")
                        return liveClass;
                    const wl = ToplevelManager.activeToplevel;
                    if (wl && wl.appId)
                        return String(wl.appId).trim();
                    const wlList = ToplevelManager.toplevels.values;
                    const activeWl = wlList.find(entry => entry && entry.activated && entry.appId);
                    if (activeWl)
                        return String(activeWl.appId).trim();
                    const top = Hyprland.activeToplevel;
                    if (!top)
                        return "";
                    const ipc = top.lastIpcObject || {};
                    const wayland = top.wayland;
                    return String((wayland && wayland.appId) || ipc.class || ipc.initialClass || "").trim();
                }
                readonly property string appName: {
                    void DesktopEntries.applications.values;
                    const rawId = rawAppId;
                    if (rawId === "")
                        return "";
                    const direct = DesktopEntries.byId(rawId)
                        || DesktopEntries.byId(rawId.toLowerCase())
                        || DesktopEntries.heuristicLookup(rawId);
                    if (direct && direct.name) {
                        const label = String(direct.name).trim();
                        return label === label.toLowerCase() && /^[a-z]/.test(label)
                            ? label.charAt(0).toUpperCase() + label.slice(1) : label;
                    }
                    const clean = rawId.replace(/\.desktop$/i, "").split(".").pop() || rawId;
                    return clean.split(/[-_]+/).filter(Boolean)
                        .map(part => part.charAt(0).toUpperCase() + part.slice(1)).join(" ");
                }
                readonly property bool onFocusedScreen: barWindow.outputName !== ""
                    && Screens.focused !== null && barWindow.outputName === Screens.focused.name
                readonly property bool wanted: onFocusedScreen && appName !== "" && barWindow.width >= 1100
                // As wide as it is with its name whole, shown or not.
                readonly property real natural: nameRule.width + spacing + Math.max(nameChip.hitMinWidth,
                    nameChip.hPadding * 2 + Math.min(Math.ceil(nameSize.advanceWidth), Theme.scaled(168)))
                visible: wanted && barWindow.appNameFits
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.barSpacing
                onWantedChanged: barWindow.scheduleFit()
                onNaturalChanged: barWindow.scheduleFit()

                TextMetrics {
                    id: nameSize
                    font: nameText.font
                    text: activeAppRow.appName
                }

                Divider {
                    id: nameRule
                    kind: "rule"
                }

                BarChip {
                    id: nameChip
                    host: barWindow
                    isle: "left"
                    radius: height / 2
                    hPadding: 8
                    tooltip: I18n.tr("Window overview  ·  Super Tab")
                    tooltipAlign: -1
                    onClicked: Overview.toggle(barWindow.screen)

                    AnimatedText {
                        id: nameText
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(implicitWidth, Theme.scaled(168))
                        text: activeAppRow.appName
                        elide: Text.ElideRight
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.bar
                        font.weight: Theme.weightSemibold
                        color: Theme.barTextHi
                    }
                }
            }
        }

        // CENTER — the middle widgets other than quick actions centred
        // together, with quick-action icons (active, always-shown, or
        // hover-revealed) hanging off their own side without shifting the
        // centred widgets.
        Row {
            id: centerCluster
            spacing: Theme.barSpacing
            // Algebraically this is the centred anchor plus pin bias, kept in
            // one binding so hover disclosure cannot render between the two
            // halves of that cancellation.
            x: parent.width / 2 - barWindow.currentCenterPin()
                + barWindow.animatedCenterShift
            anchors.verticalCenter: parent.verticalCenter
            onImplicitWidthChanged: barWindow.scheduleFit()

            Cluster {
                host: barWindow
                col: "center"
                model: Settings.mods.center
            }
            PluginSection {
                id: centerPlugins
                section: "center"
            }
            LiveActivity {
                id: liveActivityModel
                host: barWindow
            }
            LiveActivityPill {
                id: liveActivityPill
                host: barWindow
                activity: barWindow.liveActivity
            }
        }

        // RIGHT — configured widgets and the overflow trigger.
        // Recording lives beside the clock with the other active quick actions.
        Row {
            id: rightSection
            anchors.right: parent.right
            anchors.rightMargin: Theme.barPadding
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.barSpacing

            PluginSection {
                id: rightPlugins
                section: "right"
                onImplicitWidthChanged: barWindow.scheduleFit()
            }

            Cluster {
                id: rightCluster
                host: barWindow
                col: "right"
                model: Settings.mods.right
                onImplicitWidthChanged: barWindow.scheduleFit()
            }

            BarChip {
                id: overflowButton

                visible: barWindow.overflowIds.length > 0
                host: barWindow
                panelName: "overflow"
                isle: "right"
                hPadding: 6
                preparePanel: () => barWindow.prepareOverflow()
                tooltip: barWindow.overflowIds.length === 1 ? I18n.tr("1 hidden widget")
                    : I18n.format("%1 hidden widgets", [barWindow.overflowIds.length])
                tooltipAlign: 1
                Accessible.role: Accessible.Button
                Accessible.name: I18n.tr("More widgets")
                Accessible.description: tooltip
                Sym {
                    anchors.verticalCenter: parent.verticalCenter
                    name: "more_horiz"
                    size: Theme.barIconSize
                    color: overflowButton.fg
                }
            }

        }
    }

    // ---- rearrange overlay ---------------------------------------------
    // The drop indicator and the widget in flight, drawn above the bar's
    // content. Visual only: it carries no MouseArea and no pointer handler,
    // which is the whole reason it can sit on top without stopping a click
    // from reaching the widget underneath. The drag itself is handled from
    // contentFrame, where the press is still shared with the widgets.
    //
    // Mirrors contentFrame's geometry and transform so both use one set of
    // coordinates — the same ones the drop measurements are taken in.
    Item {
        id: rearrangeLayer
        x: contentFrame.x
        y: contentFrame.y
        width: contentFrame.width
        height: contentFrame.height
        z: 60

        // Named rather than read back off the caret: `visible` returns an
        // item's *effective* visibility, so a sibling binding to it depends on
        // the parent chain too and latches the moment the tree is rearranged.
        readonly property bool caretShown: barWindow.rearranging
            && barWindow.dragDrop !== null

        transform: Translate {
            y: barWindow.hideShift + barWindow.entranceShift
        }

        // The gap the widget will land in.
        Rectangle {
            id: dropCaret
            visible: rearrangeLayer.caretShown
            x: barWindow.dropCaretX() - width / 2
            y: (parent.height - height) / 2
            width: 2
            height: Theme.chipHeight
            radius: 1
            color: Theme.barAccent
            z: 1
            // Deliberately not animated, like the settings list's caret: it
            // would otherwise slide in from the bar's left edge on pickup,
            // since there is no previous gap for it to have come from.
        }

        RectangularShadow {
            visible: rearrangeLayer.caretShown
            x: dropCaret.x
            y: dropCaret.y
            width: dropCaret.width
            height: dropCaret.height
            radius: 1
            blur: 8
            color: Theme.barAccentGlow
            z: 1
        }

        RectangularShadow {
            visible: barWindow.rearranging
            x: dragProxy.x
            y: dragProxy.y
            width: dragProxy.width
            height: dragProxy.height
            radius: dragProxy.radius
            blur: 12
            offset.y: 2
            color: Qt.rgba(0, 0, 0, 0.35)
            z: 2
        }

        // The widget in flight. A name rather than a copy of the widget: the
        // real one is still drawn in place under the pointer, and two of the
        // same thing on one bar reads as a duplicate rather than a move.
        Rectangle {
            id: dragProxy
            visible: barWindow.rearranging
            x: LayoutHelpers.clamp(barWindow.dragPos.x - width / 2,
                0, Math.max(0, parent.width - width))
            y: (parent.height - height) / 2
            width: proxyRow.implicitWidth + 18
            height: Theme.chipHeight
            radius: Theme.chipRadius
            color: Theme.barSurface
            border.width: 1
            // The border carries whether releasing now would commit: away from
            // the bar the drop clears, and the proxy says so before the user
            // lets go rather than after.
            border.color: barWindow.dragDrop ? Theme.barAccent : Theme.barStroke
            z: 3

            // No drag handle here, unlike the settings row's proxy: the chip
            // is already attached to the pointer, and the bar draws its copy
            // in the menu face like everything else on it.
            Text {
                id: proxyRow
                anchors.centerIn: parent
                text: barWindow.dragWidget
                    ? (barWindow.dragWidget.name || I18n.tr(WidgetCatalog.widgetName(barWindow.dragWidget.id))) : ""
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.bar
                font.weight: Theme.weightMedium
                color: Theme.barTextHi
            }
        }
    }
}
