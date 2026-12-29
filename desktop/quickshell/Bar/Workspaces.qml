pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Hyprland
import "../Common"
import "../Common/WorkspaceMotion.js" as WorkspaceMotion
import "../Common/WorkspaceHelpers.js" as WorkspaceHelpers
import "../Common/MotionHelpers.js" as MotionHelpers

// The screenshot's hybrid workspace strip: occupied workspaces are numbers,
// empty slots are dots, and the current workspace is a wider accent chip. Dot
// mode remains available, and the current chip keeps its directional motion.
//
// Since the 2026-11 review every pip is at least 8 px and every cell 32 px
// wide (WorkspaceMotion.CELL_WIDTH). Occupied and empty differ in shape as
// well as tone: an occupied dot is filled, an empty one a dimmer ring. The
// current workspace in the dots style is a wider 20 × 8 accent pill.
Rectangle {
    id: root

    property Bar host: null

    readonly property bool numbered: Settings.modOpts.ws.style === "numbers"
    readonly property string monitorName: host ? host.outputName : Screens.focused ? Screens.focused.name : ""
    readonly property var monitorState: DesktopWorkspaces.monitor(monitorName)
    readonly property var liveMonitor: host && host.screen ? Hyprland.monitorFor(host.screen) : Hyprland.focusedMonitor
    // Every display marks the workspace it shows, including an unfocused
    // display. The runtime snapshot also corrects stale monitor IPC events.
    readonly property int focusedId: monitorState ? monitorState.activeWorkspace
        : liveMonitor && liveMonitor.activeWorkspace ? liveMonitor.activeWorkspace.id : -1
    // Only numbered workspaces get a slot: the scratchpad and other special
    // workspaces show over the current one and never shift the strip.
    readonly property var existingIds: WorkspaceMotion.regularIds(Hyprland.workspaces.values)
    readonly property int slots: Math.max(Settings.modOpts.ws.minSlots, ...existingIds)
    // Hyprland republishes its workspace list on every focus change and window
    // event, so the id list is recomputed often and almost always comes out
    // the same. Round-tripping through a string gives the Repeater a new
    // model only when the ids really change; a fresh array every time would
    // recreate every pip (and its hover/tooltip state) on each event.
    readonly property var entries: WorkspaceHelpers.barEntries(DesktopWorkspaces.snapshot,
        monitorName, Hyprland.workspaces.values, Settings.modOpts.ws.minSlots,
        Settings.modOpts.ws.hideEmpty, focusedId)
    readonly property string visibleIdsKey: JSON.stringify(entries.map(entry => entry.id))
    readonly property var visibleIds: JSON.parse(visibleIdsKey)
    readonly property string structureKey: JSON.stringify([
        visibleIdsKey, monitorName, Settings.modOpts.ws.hideEmpty
    ])
    readonly property var activeWorkspace: DesktopWorkspaces.workspace(focusedId)
    readonly property string activeLayout: activeWorkspace ? activeWorkspace.layout : "dwindle"
    property real wheelAccumulator: 0
    property int previousFocusedId: -1
    property bool indicatorReady: false
    property bool snapRequested: true

    implicitWidth: pips.width + 6 + (root.showLayoutChip ? layoutChip.width + 7 : 0)
    implicitHeight: Theme.chipHeight
    radius: height / 2
    color: Theme.barChip
    border.width: Theme.glassActive ? 1 : 0
    border.color: Theme.barStroke
    anchors.verticalCenter: parent ? parent.verticalCenter : undefined

    Behavior on color {
        ColorAnimation { duration: Theme.surfaceDuration }
    }

    Behavior on implicitWidth {
        enabled: root.host !== null && root.host.animationsReady
        NumberAnimation {
            duration: Theme.expandDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.springCurve
        }
    }

    // The dots style marks the current workspace with a 20 × 8 accent pill
    // centred in its cell; numbers keep the wider chip around the label.
    readonly property int dotSize: 8
    readonly property int dotPillWidth: 20
    readonly property real dotPillInset: (WorkspaceMotion.CELL_WIDTH - 4 - dotPillWidth) / 2

    function settleIndicator(animate) {
        const cell = WorkspaceMotion.indicatorBounds(visibleIds, focusedId);
        const inset = numbered ? 0 : dotPillInset;
        const bounds = cell ? { left: cell.left + inset, right: cell.right - inset } : null;
        if (!bounds) {
            indicatorReady = false;
            previousFocusedId = focusedId;
            return;
        }
        const way = WorkspaceMotion.direction(previousFocusedId, focusedId,
            animate && indicatorReady && !snapRequested && !Theme.reducedMotion);
        // The edge in front leads and the one behind follows, so the mark
        // stretches on its way.
        leftEdge.length = way > 0 ? Theme.calm : Theme.brief;
        rightEdge.length = way < 0 ? Theme.calm : Theme.brief;
        leftEdge.to = bounds.left;
        rightEdge.to = bounds.right;
        if (way === 0) {
            leftEdge.jump();
            rightEdge.jump();
        }
        indicatorReady = true;
        previousFocusedId = focusedId;
        snapRequested = false;
    }

    function focusWorkspace(id) {
        DesktopWorkspaces.focus(id);
    }

    // On a screen without a dock, a minimized window goes into the number of
    // its workspace. Hyprland flies it there, and is told in time where the
    // numbers are: nothing announces that something beside them moved, so it
    // is also looked at whenever another window comes into use.
    property string placedOn: ""

    function tellPlaces() {
        if (host && host.islandMode)
            return;
        if (placedOn !== "" && placedOn !== monitorName)
            WindowFlights.setBar(placedOn, null);
        placedOn = host ? monitorName : "";
        if (placedOn === "")
            return;
        const places = visibleIds.map((id, index) => {
            const at = pips.mapToItem(null, (index + 0.5) * WorkspaceMotion.CELL_WIDTH, pips.height / 2);
            // A bar out of view: over the edge where it is.
            return { id: id, x: at.x, y: Math.max(1, Math.min(host.height - 1, at.y)) };
        });
        WindowFlights.setBar(placedOn, { size: Theme.chipInnerHeight, places: places });
    }

    readonly property string standsOn: [monitorName, visibleIdsKey, x, width, host ? host.width : 0,
        host ? host.hidden === true : false, Settings.position].join(" ")
    onStandsOnChanged: placing.restart()
    Component.onDestruction: if (placedOn !== "") WindowFlights.setBar(placedOn, null)

    Timer {
        id: placing
        interval: Theme.calm
        running: true
        onTriggered: root.tellPlaces()
    }

    Connections {
        target: Hyprland
        function onActiveToplevelChanged() {
            if (!placing.running)
                root.tellPlaces();
        }
    }

    function scrollWorkspaces(wheel) {
        wheelAccumulator += wheel.angleDelta.y !== 0 ? wheel.angleDelta.y / 120 : wheel.pixelDelta.y / 40;
        const steps = Math.trunc(wheelAccumulator);
        wheelAccumulator -= steps;
        if (steps === 0)
            return;
        if (DesktopWorkspaces.ready) {
            for (let step = 0; step < Math.min(10, Math.abs(steps)); step++)
                DesktopWorkspaces.next(steps > 0 ? -1 : 1, monitorName);
        } else {
            const at = visibleIds.indexOf(focusedId);
            const next = Math.max(0, Math.min(visibleIds.length - 1, at - steps));
            if (at >= 0 && next !== at)
                focusWorkspace(visibleIds[next]);
        }
        wheel.accepted = true;
    }

    // A window was sent to a workspace: its mark answers once, so the eye
    // finds where the window went. The event comes a moment before the
    // workspace it may have created. On the workspace already on screen it
    // only means something when that has just come on, along with the window;
    // a restored window is where the person is looking anyway.
    signal windowArrived(int id)
    property int expectedId: 0
    property double focusedAt: 0

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event.name !== "movewindowv2" || Theme.reducedMotion || GameMode.active)
                return;
            const id = MotionHelpers.windowMovedTo(event.data);
            if (id === 0 || (id === root.focusedId && Date.now() - root.focusedAt > 400))
                return;
            root.expectedId = id;
            expected.restart();
            root.windowArrived(id);
        }
    }

    Timer {
        id: expected
        interval: 400
        onTriggered: root.expectedId = 0
    }

    onFocusedIdChanged: {
        focusedAt = Date.now();
        focusSettle.restart();
    }
    onStructureKeyChanged: {
        snapRequested = true;
        focusSettle.restart();
    }

    Connections {
        target: Settings

        // Any settings reload or hide-empty/style structural change seats the
        // indicator instantly. Ordinary Hyprland focus changes never touch
        // modOpts and retain their directional motion.
        function onModOptsChanged() {
            root.snapRequested = true;
            focusSettle.restart();
        }
    }

    Timer {
        id: focusSettle
        interval: 0
        onTriggered: root.settleIndicator(true)
    }

    Item {
        id: pips
        x: 3
        anchors.verticalCenter: parent.verticalCenter
        width: root.visibleIds.length * WorkspaceMotion.CELL_WIDTH
        height: Theme.barHeight

        // Soft two-tier luminous cyan aura under the active workspace capsule
        // when optical effects are enabled (fits cleanly inside barHeight).
        Rectangle {
            visible: root.indicatorReady && Theme.opticalEffects
            x: activeLozenge.x - 3
            y: activeLozenge.y - 2
            width: activeLozenge.width + 6
            height: activeLozenge.height + 4
            radius: height / 2
            color: Theme.barWsCurrentGlow
            opacity: 0.16
            z: 0
        }
        Rectangle {
            visible: root.indicatorReady && Theme.opticalEffects
            x: activeLozenge.x - 1.5
            y: activeLozenge.y - 1
            width: activeLozenge.width + 3
            height: activeLozenge.height + 2
            radius: height / 2
            color: Theme.barWsCurrentGlow
            opacity: 0.24
            z: 0
        }

        Rectangle {
            id: activeLozenge

            Spring { id: leftEdge; to: -2 }
            Spring { id: rightEdge; to: 24 }

            visible: root.indicatorReady
            x: leftEdge.value
            y: (parent.height - height) / 2
            width: Math.max(1, rightEdge.value - leftEdge.value)
            height: root.numbered ? Theme.chipInnerHeight : root.dotSize
            radius: height / 2
            color: Theme.barWsCurrent
            z: 1

            // Crisp top specular gloss inside the active capsule.
            Rectangle {
                visible: root.numbered && Theme.opticalEffects
                anchors.fill: parent
                radius: parent.radius
                gradient: Gradient {
                    GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0.26) }
                    GradientStop { position: 0.55; color: Qt.rgba(1, 1, 1, 0.0) }
                }
            }

            Behavior on height {
                NumberAnimation { duration: Theme.chipFadeDuration }
            }

            Behavior on color {
                ColorAnimation { duration: Theme.chipFadeDuration }
            }
        }

        Repeater {
            model: root.visibleIds

            delegate: Item {
                id: slot

                required property int index
                required property int modelData
                readonly property int wsId: modelData
                readonly property var entry: root.entries.find(entry => entry.id === wsId) ?? null
                readonly property string label: entry ? entry.label : String(wsId)
                readonly property var ws: Hyprland.workspaces.values.find(
                    workspace => workspace.id === wsId) ?? null
                // The windows put away here, where the bar keeps them.
                readonly property int away: WindowFlights.barKeeps(root.monitorName)
                    ? DesktopWorkspaces.minimizedOn(wsId) : 0
                readonly property bool exists: ws !== null || away > 0
                readonly property bool focused: root.focusedId === wsId
                readonly property bool urgent: ws !== null && ws.urgent
                readonly property bool showNumber: root.numbered && exists
                // In the dots style the accent pill is the current workspace's
                // mark, so its own dot steps aside rather than sit on it.
                readonly property color restingTone: urgent
                    ? (showNumber ? Theme.barRedBg : Theme.barRed)
                    : focused && !root.numbered ? "transparent"
                    : showNumber
                        ? (workspaceState.over ? Theme.barChip : "transparent")
                        : exists ? Theme.barWsOccupied : Theme.barWsEmpty
                // An empty place is a ring, an occupied one a filled dot. On
                // the current chip (numbers style) the dot takes its ink.
                readonly property bool hollow: !exists && !urgent && !showNumber
                    && !(focused && !root.numbered)

                x: index * WorkspaceMotion.CELL_WIDTH
                width: WorkspaceMotion.CELL_WIDTH
                height: Theme.chipHeight
                // The travelling accent is a sibling of these delegates. Keep
                // each label/dot above it so the focused number is never
                // painted under the chip it identifies.
                z: 2
                anchors.verticalCenter: parent.verticalCenter

                Accessible.role: Accessible.Button
                Accessible.name: (focused ? I18n.format("Workspace %1, current", [label])
                    : urgent ? I18n.format("Workspace %1, urgent", [label])
                    : exists ? I18n.format("Workspace %1, occupied", [label])
                    : I18n.format("Workspace %1, empty", [label]))
                    + (away > 0 ? ", " + awayText : "")
                Accessible.onPressAction: {
                    workspaceState.pulseCenter();
                    press();
                }
                readonly property string awayText: away === 1 ? I18n.tr("1 minimized window")
                    : I18n.format("%1 minimized windows", [away])

                // The number you are on brings back what was put away last.
                function press() {
                    if (!focused || away === 0 || !DesktopWorkspaces.restoreLast(wsId))
                        root.focusWorkspace(wsId);
                }

                // It gives a little as a window flies in, and then stands a bit
                // higher, over a dot for each.
                property int lastAway: 0
                property real caught: 1
                property real rise: away > 0 ? 2.5 : 0
                Behavior on rise {
                    enabled: !Theme.reducedMotion
                    SequentialAnimation {
                        PauseAnimation { duration: slot.away > 0 ? slot.flight : 0 }
                        NumberAnimation { duration: Theme.calm; easing.type: Easing.OutCubic }
                    }
                }
                readonly property int flight: WindowFlights.drawn ? Theme.calm - Theme.quick : 0
                onAwayChanged: {
                    if (away > lastAway && !Theme.reducedMotion && root.indicatorReady)
                        catching.restart();
                    lastAway = away;
                }

                SequentialAnimation {
                    id: catching
                    PauseAnimation { duration: slot.flight }
                    NumberAnimation { target: slot; property: "caught"; to: 1.16; duration: Theme.brief; easing.type: Easing.OutCubic }
                    NumberAnimation { target: slot; property: "caught"; to: 0.98; duration: Theme.brief; easing.type: Easing.InOutQuad }
                    NumberAnimation { target: slot; property: "caught"; to: 1; duration: Theme.quick; easing.type: Easing.InOutQuad }
                }

                // A window over there needs you: the mark breathes twice as it
                // turns red, then stays red.
                onUrgentChanged: {
                    if (urgent && !focused && !Theme.reducedMotion) {
                        attention.restart();
                    } else if (attention.running) {
                        attention.stop();
                        pip.opacity = 1;
                    }
                }

                function answer() {
                    if (!arrival.running) {
                        arrival.from = exists || focused ? 1 : 0.4;
                        arrival.start();
                    }
                }

                Connections {
                    target: root
                    function onWindowArrived(id) {
                        if (id === slot.wsId)
                            slot.answer();
                    }
                }
                // This mark was made for the workspace the window opened.
                Component.onCompleted: if (root.expectedId === wsId) answer()
                property real markScale: 1

                ParallelAnimation {
                    id: arrival
                    property real from: 1

                    SequentialAnimation {
                        NumberAnimation { target: slot; property: "markScale"; from: arrival.from; to: 1.42; duration: Theme.brief; easing.type: Easing.OutCubic }
                        NumberAnimation { target: slot; property: "markScale"; to: 1; duration: Theme.steady; easing.type: Easing.InOutQuad }
                    }
                    SequentialAnimation {
                        OpacityAnimator { target: arrivalLight; from: 0; to: 1; duration: Theme.steady; easing.type: Easing.OutQuad }
                        OpacityAnimator { target: arrivalLight; from: 1; to: 0; duration: Theme.slow; easing.type: Easing.OutQuad }
                    }
                }

                Rectangle {
                    id: arrivalLight
                    // The accent chip is light enough.
                    visible: !slot.focused
                    anchors.centerIn: parent
                    width: parent.width - 6
                    height: Theme.chipInnerHeight
                    radius: height / 2
                    color: Qt.rgba(Theme.barAccent.r, Theme.barAccent.g, Theme.barAccent.b, 0.5)
                    opacity: 0
                }

                SequentialAnimation {
                    id: attention
                    loops: 2
                    OpacityAnimator { target: pip; from: 1; to: 0.3; duration: Theme.slow; easing.type: Easing.InOutSine }
                    OpacityAnimator { target: pip; from: 0.3; to: 1; duration: Theme.slow; easing.type: Easing.InOutSine }
                }

                Rectangle {
                    id: pip
                    anchors.centerIn: parent
                    width: slot.showNumber ? Theme.chipInnerHeight : root.dotSize
                    height: slot.showNumber ? Theme.chipInnerHeight : width
                    radius: slot.showNumber ? height / 2 : width / 2
                    color: slot.hollow ? "transparent" : slot.restingTone
                    border.width: slot.hollow ? 1.5 : 0
                    border.color: slot.focused ? Theme.barWsCurrentFg : Theme.barWsEmpty
                    scale: slot.markScale

                    Behavior on color {
                        ColorAnimation { duration: Theme.chipFadeDuration }
                    }
                }

                BarHover {
                    id: workspaceState
                    anchors.fill: parent
                    anchors.margins: 2
                    host: root.host
                    target: slot
                    hitArea: wsMouse
                    radius: height / 2
                    pressed: wsMouse.pressed
                    tint: Theme.barTextHi
                    pressPoint: Qt.point(wsMouse.mouseX - 2, wsMouse.mouseY + wsMouse.y - 2)
                    z: 2
                }

                Text {
                    visible: slot.showNumber
                    scale: slot.markScale * slot.caught
                    anchors.centerIn: parent
                    anchors.verticalCenterOffset: -slot.rise
                    text: slot.label
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.bar
                    font.weight: slot.focused || slot.urgent
                        ? Theme.weightSemibold : Theme.weightMedium
                    font.features: Theme.tabularNumberFeatures
                    color: slot.focused ? Theme.barWsCurrentFg
                        : slot.urgent ? Theme.barRedFg
                        : Theme.barTextLow
                    z: 3

                    Behavior on color {
                        ColorAnimation { duration: Theme.chipFadeDuration }
                    }
                }

                Row {
                    id: awayDots
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: (parent.height - Theme.chipInnerHeight) / 2 + 1
                    spacing: 2.5
                    z: 3

                    Repeater {
                        model: 3

                        delegate: Rectangle {
                            id: dot
                            required property int index
                            readonly property bool on: index < slot.away
                            property real presence: on ? 1 : 0

                            visible: presence > 0
                            width: 3 * Math.min(1, presence)
                            height: 3
                            radius: 1.5
                            scale: presence
                            color: slot.focused && root.numbered ? Theme.barWsCurrentFg : Theme.barTextLow

                            Behavior on presence {
                                enabled: !Theme.reducedMotion && root.indicatorReady
                                SequentialAnimation {
                                    PauseAnimation { duration: dot.on ? slot.flight : 0 }
                                    NumberAnimation {
                                        duration: dot.on ? Theme.calm : Theme.brief
                                        easing.type: dot.on ? Easing.OutBack : Easing.OutCubic
                                        easing.overshoot: 3
                                    }
                                }
                            }
                        }
                    }
                }

                // The bar's full height, like every bar target; the cells
                // already meet side by side.
                MouseArea {
                    id: wsMouse
                    anchors.centerIn: parent
                    width: parent.width
                    height: Math.max(parent.height, Theme.barHeight)
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: slot.press()
                    onWheel: wheel => root.scrollWorkspaces(wheel)
                }

                BarTooltip {
                    check: workspaceState.check
                    text: I18n.tr("Workspace") + " " + slot.label
                        + (slot.entry && slot.entry.guest ? " · " + I18n.tr("Visiting workspace") : "")
                        + (slot.away > 0 ? " · " + slot.awayText : "")
                        + (slot.focused && root.activeWorkspace ? " · " + DesktopWorkspaces.layoutLabel(root.activeLayout, root.activeWorkspace.nativeLayout) : "")
                    y: root.height + 8
                    x: (slot.width - width) / 2
                }
            }
        }
    }

    readonly property bool showLayoutChip: root.activeWorkspace !== null
        && DesktopWorkspaces.canSetLayout(root.activeWorkspace)

    Divider {
        id: layoutRule
        kind: "rule"
        visible: root.showLayoutChip
        x: pips.x + pips.width + 2
        anchors.verticalCenter: parent.verticalCenter
    }

    Item {
        id: layoutChip
        visible: root.showLayoutChip
        x: pips.x + pips.width + 7
        // A full pointer cell, like the workspaces beside it.
        width: WorkspaceMotion.CELL_WIDTH
        height: parent.height
        Accessible.role: Accessible.Button
        Accessible.name: I18n.tr("Cycle workspace layout") + ": " + DesktopWorkspaces.layoutLabel(root.activeLayout, root.activeWorkspace ? root.activeWorkspace.nativeLayout : "")
        Accessible.onPressAction: DesktopWorkspaces.cycleLayout(root.focusedId)
        BarHover {
            id: layoutState
            anchors.fill: parent
            anchors.margins: 2
            host: root.host
            target: layoutChip
            hitArea: layoutMouse
            radius: height / 2
            pressed: layoutMouse.pressed
            tint: Theme.barTextHi
            pressPoint: Qt.point(layoutMouse.mouseX - 2, layoutMouse.mouseY + layoutMouse.y - 2)
        }
        Sym {
            anchors.centerIn: parent
            name: DesktopWorkspaces.layoutGlyph(root.activeLayout)
            size: Theme.iconSmall
            color: Theme.barTextLow
        }
        MouseArea {
            id: layoutMouse
            anchors.centerIn: parent
            width: parent.width
            height: Math.max(parent.height, Theme.barHeight)
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: DesktopWorkspaces.cycleLayout(root.focusedId)
            onWheel: wheel => root.scrollWorkspaces(wheel)
        }
        BarTooltip {
            check: layoutState.check
            text: I18n.tr("Cycle workspace layout") + ": " + DesktopWorkspaces.layoutLabel(root.activeLayout, root.activeWorkspace ? root.activeWorkspace.nativeLayout : "")
            y: root.height + 8
            x: (parent.width - width) / 2
        }
    }

    Component.onCompleted: Qt.callLater(() => {
        root.snapRequested = true;
        root.settleIndicator(false);
    })
}
