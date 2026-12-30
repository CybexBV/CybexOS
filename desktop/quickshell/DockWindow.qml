pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import Quickshell.Widgets
import "Common"
import "Common/BarGeometry.js" as BarGeometry
import "Common/DockHelpers.js" as DockHelpers
import "Common/MotionHelpers.js" as MotionHelpers

// The dock (automatic on Floating; Settings → Workspaces & dock → Dock for all layouts): pinned and
// running apps in a bottom-centred pill, one per output like the bar, so it
// is under the pointer whichever screen that is on and hotplug creates or
// removes just that output's copy. The items and every action live in the
// Dock singleton; this window only draws them.
//
//   click        launch, focus the app's last window, or cycle its windows
//   middle-click a new window
//   right-click  New window · Pin/Unpin · Close
//
// The surface is a little larger than the pill: the headroom above it and the
// margin either side hold an item's name and its menu. That margin is transparent and outside the
// input mask, so it never blocks a click, and nothing is painted there that
// the compositor's blur would smear (see looknfeel.lua.j2).
PanelWindow {
    id: root

    // An icon 1.28 times as bright, with black still black. It exists only
    // while it is active.
    component BrighterCopy: Loader {
        id: copy
        required property Item original

        sourceComponent: MultiEffect {
            source: copy.original
            contrast: 0.28
            brightness: 0.14
        }
    }

    required property var modelData

    // Move only the images. Hit areas and running indicators stay put, even
    // when an icon is pressed or its neighbours follow the pointer.
    readonly property bool lift: !Theme.reducedMotion && !Settings.highContrast && !Activity.idle
    readonly property int iconSize: Theme.scaled(36)
    readonly property int itemSize: Theme.scaled(48)
    readonly property int separatorSize: Theme.scaled(9)
    readonly property int itemGap: Theme.scaled(2)
    readonly property int padding: Theme.scaled(6)
    readonly property int dockHeight: itemSize + padding * 2
    readonly property int gap: Theme.scaled(8)
    readonly property int headroom: Theme.scaled(160)
    readonly property bool barShown: !OmarchyPlugins.replacementActive
    readonly property var place: DockHelpers.placement({
        barPosition: barShown ? Settings.position : "top",
        barDepth: Theme.barTopMargin + Theme.barHeight,
        barZone: BarGeometry.exclusiveZone({
            style: Settings.barStyle,
            gap: Settings.gap,
            height: Theme.barHeight,
            autoHide: Settings.autoHide,
            exclusive: Settings.exclusive
        }),
        dockHeight: dockHeight,
        gap: gap,
        autoHide: Settings.dockAutoHide
    })
    readonly property var keys: JSON.parse(Dock.appsKey)

    // The items drawn: an app that has gone keeps its place until its icon
    // has left and the others have closed up.
    property var drawnKeys: []
    // Icons that are there when the dock appears are simply there.
    property bool settled: false

    function dropKey(key) {
        if (keys.indexOf(key) === -1)
            drawnKeys = drawnKeys.filter(other => other !== key);
    }

    Timer {
        interval: 600
        running: true
        onTriggered: root.settled = true
    }

    // The pill with every item at its full width. The window follows this
    // and not the moving pill, so it is resized once per change.
    readonly property real fullWidth: drawnKeys.reduce((width, key) => width + itemGap
        + (key === "|" ? separatorSize : itemSize), padding * 2 - itemGap)

    // Where the icons are once everything has settled, for the windows that
    // come out of them and go into them.
    readonly property string output: modelData.screen ? modelData.screen.name : ""
    property string placedOn: ""
    readonly property var places: ({
        size: iconSize,
        icons: DockHelpers.iconPlaces(keys, {
            padding: padding, itemGap: itemGap, itemSize: itemSize, separatorSize: separatorSize,
            iconSize: iconSize, dockHeight: dockHeight, offset: place.offset, lift: Theme.scaled(2), hidden: hidden
        })
    })
    onPlacesChanged: tellPlaces()
    onOutputChanged: tellPlaces()

    function tellPlaces() {
        if (placedOn !== "" && placedOn !== output)
            WindowFlights.setDock(placedOn, null);
        placedOn = output;
        if (output !== "")
            WindowFlights.setDock(output, places);
    }

    Component.onDestruction: if (placedOn !== "") WindowFlights.setDock(placedOn, null)

    // The hover layer owns pointer events; delegates use its position for
    // their highlights and labels too.
    readonly property point pointerAt: dockHover.hovered ? dockHover.point.position : Qt.point(-1, -1)

    // The item whose menu is open ("" for none) and its centre in window x.
    property string menuKey: ""
    property real menuX: 0
    readonly property var menuActions: menuKey !== "" ? Dock.menuActions(menuKey) : []

    function openMenu(key, centreX) {
        menuX = centreX;
        menuKey = key;
        Qt.callLater(() => {
            if (root.menuKey !== "")
                menuColumn.forceActiveFocus();
        });
    }

    function closeMenu() {
        menuKey = "";
    }

    screen: modelData.screen
    visible: drawnKeys.length > 0
    anchors.bottom: true
    exclusionMode: ExclusionMode.Normal
    exclusiveZone: place.exclusiveZone
    // Room either side of the pill for a name or menu over an end item.
    implicitWidth: fullWidth + Theme.scaled(240)
    implicitHeight: headroom + dockHeight + place.offset
    color: "transparent"

    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "qs-dock"
    // The menu is modal while open, as a menu is: arrows, Enter and Esc
    // reach it, and the focus grab closes it on any click elsewhere.
    WlrLayershell.keyboardFocus: menuKey !== "" ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    // A click anywhere outside the dock closes its menu.
    HyprlandFocusGrab {
        active: root.menuKey !== ""
        windows: [root]
        onCleared: root.closeMenu()
    }

    // An app that goes away under its open menu closes the menu.
    onKeysChanged: {
        drawnKeys = lift ? MotionHelpers.withLeaving(drawnKeys, keys) : keys;
        if (menuKey !== "" && keys.indexOf(menuKey) === -1)
            closeMenu();
    }

    // ---- auto-hide ----------------------------------------------------
    // As the bar does it: the window stays mapped, the pill slides below the
    // edge and the input mask shrinks to a thin strip where it was.
    property bool revealed: true
    readonly property bool hidden: Settings.dockAutoHide && !revealed && menuKey === ""
    property real hideShift: hidden ? dockHeight + place.offset - place.stepOver + 4 : 0

    Behavior on hideShift {
        NumberAnimation {
            duration: Theme.expandDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.springCurve
        }
    }

    Timer {
        id: hideTimer
        interval: 1200
        onTriggered: {
            if (Settings.dockAutoHide && !dockHover.hovered && root.menuKey === "")
                root.revealed = false;
        }
    }

    Connections {
        target: Settings

        function onDockAutoHideChanged() {
            if (Settings.dockAutoHide) {
                hideTimer.restart();
            } else {
                hideTimer.stop();
                root.revealed = true;
            }
        }
    }

    onMenuKeyChanged: {
        if (menuKey === "" && Settings.dockAutoHide && !dockHover.hovered)
            hideTimer.restart();
    }

    // A saved auto-hide emits no change while the window is constructed.
    Component.onCompleted: {
        if (Settings.dockAutoHide)
            hideTimer.restart();
        drawnKeys = keys;
    }

    // The pill, plus the open menu. Hidden, only the reveal strip.
    mask: Region {
        item: root.hidden ? revealStrip : dockArea

        Region {
            item: menu
        }
    }

    Item {
        id: revealStrip
        anchors.horizontalCenter: parent.horizontalCenter
        y: root.height - root.place.stepOver - height
        width: parent.width
        height: Math.max(Theme.scaled(6), root.place.offset - root.place.stepOver + 2)
    }

    // Tracks the pointer over whatever the input mask admits.
    Item {
        anchors.fill: parent
        z: 100

        HoverHandler {
            id: dockHover
            blocking: false

            onHoveredChanged: {
                if (hovered) {
                    hideTimer.stop();
                    root.revealed = true;
                } else {
                    card.hoveredIcon = null;
                    if (Settings.dockAutoHide)
                        hideTimer.restart();
                }
            }
        }
    }

    // Everything above a bar the dock steps over. A hiding pill slides down
    // out of this, never across the bar.
    Item {
        id: dockClip
        width: parent.width
        height: Math.max(0, root.height - root.place.stepOver)
        clip: true

        Item {
            id: dockArea

            anchors.horizontalCenter: parent.horizontalCenter
            y: dockClip.height - (root.place.offset - root.place.stepOver) - root.dockHeight
                + root.hideShift
            width: card.width
            height: root.dockHeight

            RectangularShadow {
                visible: !Theme.glassActive
                anchors.fill: card
                radius: card.radius
                blur: Theme.scaled(14)
                spread: 0
                offset.y: Theme.scaled(3)
                color: Theme.shadowColor
            }

            Rectangle {
                id: card

                readonly property bool gpuReady: GraphicsInfo.api !== GraphicsInfo.Software
                    && GraphicsInfo.api !== GraphicsInfo.Unknown && !Theme.softwareRenderer
                property Item hoveredIcon: null
                property real causticX: 0.5
                readonly property bool causticShown: Theme.opticalEffects && dockHover.hovered
                    && root.menuKey === "" && hoveredIcon !== null
                property real causticIntensity: causticShown ? 1.0 : 0.0

                Behavior on causticX {
                    enabled: Theme.opticalEffects
                    NumberAnimation { duration: Theme.brief; easing.type: Easing.OutCubic }
                }

                Behavior on causticIntensity {
                    enabled: Theme.opticalEffects
                    NumberAnimation { duration: Theme.steady; easing.type: Easing.OutCubic }
                }

                width: items.width + root.padding * 2 - root.itemGap
                height: parent.height
                radius: Theme.panelRadius
                color: Theme.panelSurface
                border.width: Math.max(1, Theme.surfaceBorderWidth)
                border.color: Theme.surfaceBorderWidth > 0 ? Theme.surfaceBorderColor : Theme.stroke

                // Overhead frosted glass volume catch along the dock shelf.
                Rectangle {
                    visible: Theme.glassActive
                    anchors.fill: parent
                    radius: parent.radius
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: Theme.cardSheenTop }
                        GradientStop { position: 0.55; color: "transparent" }
                    }
                }

                // GPU-sampled caustic pool and refracted bottom rim beneath the
                // hovered app icon, clipped inside the dock pill's rounded SDF.
                Loader {
                    anchors.fill: parent
                    active: Theme.opticalEffects && card.gpuReady
                        && (card.causticShown || card.causticIntensity > 0.005)
                    sourceComponent: Item {
                        anchors.fill: parent

                        ShaderEffectSource {
                            id: iconSampler
                            visible: false
                            sourceItem: card.hoveredIcon
                            live: false
                            hideSource: false
                            onSourceItemChanged: {
                                if (sourceItem)
                                    scheduleUpdate();
                            }
                            Component.onCompleted: {
                                if (sourceItem)
                                    scheduleUpdate();
                            }
                        }

                        ShaderEffect {
                            anchors.fill: parent
                            readonly property var u_icon: iconSampler
                            readonly property color u_accent: Theme.accent
                            readonly property vector2d u_size: Qt.vector2d(width, height)
                            readonly property real u_radius: card.radius
                            readonly property real u_focusX: card.causticX
                            readonly property real u_intensity: card.causticIntensity
                            readonly property real u_dark: Theme.dark ? 1.0 : 0.0
                            readonly property real u_hasIcon: card.hoveredIcon !== null ? 1.0 : 0.0

                            fragmentShader: Qt.resolvedUrl("Shaders/dock_caustic.frag.qsb")
                        }
                    }
                }

                Row {
                    id: items
                    z: 1

                    // Each item brings half the gap on either side, so the
                    // gap grows and closes with it.
                    x: root.padding - root.itemGap / 2
                    anchors.verticalCenter: parent.verticalCenter

                    Repeater {
                        // Keeps every icon that stays when one comes or goes.
                        model: ScriptModel { values: root.drawnKeys }

                        delegate: Item {
                            id: item

                            required property string modelData
                            readonly property bool separator: modelData === "|"
                            readonly property bool leaving: root.keys.indexOf(modelData) === -1
                            readonly property var liveApp: separator ? null : Dock.appByKey[modelData] ?? null
                            // What it was, for as long as its icon still leaves.
                            property var lastApp: null
                            onLiveAppChanged: if (liveApp) lastApp = liveApp
                            readonly property var app: liveApp ?? lastApp
                            readonly property bool focusedApp: app !== null
                                && app.windows.indexOf(Dock.activeAddress) !== -1
                            readonly property bool minimizedApp: app !== null && app.windows.length > 0
                                && app.windows.every(address => DesktopWorkspaces.isMinimized(address))
                            readonly property string title: app ? Dock.titleFor(app) : ""

                            readonly property bool pointed: {
                                const at = root.pointerAt;
                                if (separator || at.x < 0)
                                    return false;
                                void x;
                                void items.x;
                                const local = item.mapFromItem(null, at.x, at.y);
                                return local.x >= 0 && local.y >= 0
                                    && local.x <= width && local.y <= height;
                            }
                            readonly property real opticalProximity: {
                                if (!root.lift || separator || !dockHover.hovered
                                        || root.menuKey !== "")
                                    return 0;
                                const at = root.pointerAt;
                                if (at.x < 0)
                                    return 0;
                                void x;
                                void items.x;
                                const local = item.mapFromItem(null, at.x, at.y);
                                const dx = local.x - width * 0.5;
                                const sigma = root.itemSize * 1.15;
                                return Math.exp(-(dx * dx) / (2 * sigma * sigma));
                            }

                            onPointedChanged: {
                                if (pointed && !separator) {
                                    card.hoveredIcon = appIcon;
                                    card.causticX = (items.x + item.x + item.width * 0.5)
                                        / Math.max(1, card.width);
                                } else if (!pointed && card.hoveredIcon === appIcon) {
                                    card.hoveredIcon = null;
                                }
                            }
                            Component.onDestruction: {
                                if (card.hoveredIcon === appIcon)
                                    card.hoveredIcon = null;
                            }

                            width: ((separator ? root.separatorSize : root.itemSize) + root.itemGap) * presence
                            height: root.itemSize
                            enabled: !leaving

                            // How much of its place it takes, and the size of
                            // its icon in it.
                            property real presence: 1
                            property real grown: 1

                            onLeavingChanged: {
                                if (leaving) {
                                    arrive.stop();
                                    if (root.lift)
                                        depart.start();
                                    else
                                        root.dropKey(modelData);
                                } else {
                                    depart.stop();
                                    arrive.restart();
                                }
                            }

                            ParallelAnimation {
                                id: arrive

                                NumberAnimation {
                                    target: item
                                    property: "presence"
                                    to: 1
                                    duration: Theme.steady
                                    easing.type: Easing.BezierSpline
                                    easing.bezierCurve: Theme.springCurve
                                }
                                SequentialAnimation {
                                    PauseAnimation { duration: Theme.quick / 2 }
                                    ParallelAnimation {
                                        NumberAnimation { target: item; property: "grown"; to: 1; duration: Theme.calm; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOutCurve }
                                        NumberAnimation { target: item; property: "opacity"; to: 1; duration: Theme.calm; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOutCurve }
                                    }
                                }
                            }

                            ParallelAnimation {
                                id: depart
                                onFinished: if (item.leaving) root.dropKey(item.modelData)

                                NumberAnimation { target: item; property: "grown"; to: 0.6; duration: Theme.leaveDuration; easing.type: Easing.InQuad }
                                NumberAnimation { target: item; property: "opacity"; to: 0; duration: Theme.leaveDuration; easing.type: Easing.InQuad }
                                SequentialAnimation {
                                    PauseAnimation { duration: Theme.quick }
                                    NumberAnimation {
                                        target: item
                                        property: "presence"
                                        to: 0
                                        duration: Theme.closeUpDuration
                                        easing.type: Easing.BezierSpline
                                        easing.bezierCurve: Theme.easeOutCurve
                                    }
                                }
                            }

                            // A window of this app was minimized: the icon
                            // gives a little, as if it caught it.
                            readonly property int minimizedCount: liveApp
                                ? liveApp.windows.filter(address => DesktopWorkspaces.isMinimized(address)).length : 0
                            property int lastMinimized: 0
                            property real catchDepth: 0
                            property real catchScale: 1
                            onMinimizedCountChanged: {
                                if (drawn && root.lift && !leaving && minimizedCount > lastMinimized)
                                    catching.restart();
                                lastMinimized = minimizedCount;
                            }

                            SequentialAnimation {
                                id: catching

                                // The window is on its way.
                                PauseAnimation { duration: WindowFlights.drawn ? Theme.calm - Theme.quick : 0 }
                                ParallelAnimation {
                                    NumberAnimation { target: item; property: "catchDepth"; to: Theme.scaled(6); duration: Theme.brief; easing.type: Easing.OutCubic }
                                    NumberAnimation { target: item; property: "catchScale"; to: 0.9; duration: Theme.brief; easing.type: Easing.OutCubic }
                                }
                                ParallelAnimation {
                                    NumberAnimation { target: item; property: "catchDepth"; to: -1.5; duration: Theme.brief; easing.type: Easing.InOutQuad }
                                    NumberAnimation { target: item; property: "catchScale"; to: 1.02; duration: Theme.brief; easing.type: Easing.InOutQuad }
                                }
                                ParallelAnimation {
                                    NumberAnimation { target: item; property: "catchDepth"; to: 0; duration: Theme.quick; easing.type: Easing.InOutQuad }
                                    NumberAnimation { target: item; property: "catchScale"; to: 1; duration: Theme.quick; easing.type: Easing.InOutQuad }
                                }
                            }

                            Accessible.role: separator ? Accessible.Separator : Accessible.Button
                            Accessible.name: separator ? "" : [item.title]
                                .concat(item.minimizedApp ? [I18n.tr("Minimized")] : [])
                                .concat(item.focusedApp ? [I18n.tr("focused")]
                                    : app && app.running ? [I18n.tr("running")] : [])
                                .join(", ")
                            Accessible.onPressAction: {
                                if (!item.separator)
                                    Dock.activate(item.modelData);
                            }

                            Rectangle {
                                visible: item.separator
                                anchors.centerIn: parent
                                width: 1
                                height: root.itemSize * 0.6
                                color: Theme.stroke
                            }

                            StateLayer {
                                visible: !item.separator
                                anchors.fill: parent
                                anchors.leftMargin: root.itemGap / 2
                                anchors.rightMargin: root.itemGap / 2
                                radius: Theme.chipRadius
                                hovered: item.pointed
                                pressed: itemMouse.pressed
                                pressPoint: Qt.point(itemMouse.mouseX, itemMouse.mouseY)
                            }

                            // Launched, but no window yet: the icon breathes, a
                            // little larger and brighter, one whole breath at a
                            // time so it never stops halfway.
                            readonly property bool starting: root.lift && !separator
                                && Dock.starting.indexOf(modelData) !== -1
                            onStartingChanged: {
                                if (starting && !breath.running)
                                    breath.start();
                            }
                            // False while the item is being made, whose first
                            // values are no change to animate.
                            property bool drawn: false
                            Component.onCompleted: {
                                drawn = true;
                                if (!root.settled || !root.lift)
                                    return;
                                presence = 0;
                                grown = 0.4;
                                opacity = 0;
                                arrive.start();
                                if (runningMark.shown)
                                    markArrive.start();
                            }

                            ParallelAnimation {
                                id: breath
                                onFinished: {
                                    if (item.starting)
                                        breath.start();
                                }

                                SequentialAnimation {
                                    ScaleAnimator { target: iconBody; from: 1; to: 1.06; duration: Theme.slow; easing.type: Easing.InOutSine }
                                    ScaleAnimator { target: iconBody; from: 1.06; to: 1; duration: Theme.slow; easing.type: Easing.InOutSine }
                                }
                                SequentialAnimation {
                                    OpacityAnimator { target: brighter; from: 0; to: 1; duration: Theme.slow; easing.type: Easing.InOutSine }
                                    OpacityAnimator { target: brighter; from: 1; to: 0; duration: Theme.slow; easing.type: Easing.InOutSine }
                                }
                            }

                            Item {
                                id: iconBody
                                anchors.fill: parent
                                transform: [
                                    Scale {
                                        origin.x: iconBody.width / 2
                                        origin.y: iconBody.height / 2
                                        xScale: item.grown * item.catchScale
                                        yScale: item.grown * item.catchScale
                                    },
                                    Translate { y: item.catchDepth }
                                ]
                                readonly property bool brightens: card.gpuReady && (item.starting || breath.running)

                                IconImage {
                                    id: appIcon
                                    visible: !item.separator
                                    anchors.centerIn: parent
                                    anchors.verticalCenterOffset: -Theme.scaled(2)
                                        - Theme.scaled(5) * item.opticalProximity
                                    implicitSize: root.iconSize
                                    scale: root.lift && itemMouse.pressed ? 0.96 : 1 + 0.16 * item.opticalProximity
                                    asynchronous: true
                                    source: item.app ? Dock.iconFor(item.app) : ""

                                    Behavior on scale {
                                        enabled: root.lift
                                        NumberAnimation { duration: Theme.pressDuration; easing.type: Easing.OutCubic }
                                    }

                                    Behavior on anchors.verticalCenterOffset {
                                        enabled: root.lift
                                        NumberAnimation { duration: Theme.pressDuration; easing.type: Easing.OutCubic }
                                    }
                                }

                                // Drawn once: only its opacity moves.
                                BrighterCopy {
                                    id: brighter
                                    anchors.fill: appIcon
                                    scale: appIcon.scale
                                    opacity: 0
                                    original: appIcon
                                    active: iconBody.brightens
                                }
                            }

                            // Running apps carry a dot; the focused one a wider,
                            // accent mark — the dock's live status mark.
                            Rectangle {
                                id: runningMark
                                readonly property bool shown: item.app !== null && item.app.running
                                visible: shown
                                // It grows in when the app's first window opens.
                                onShownChanged: {
                                    if (shown && item.drawn && root.lift)
                                        markGrow.restart();
                                }

                                SequentialAnimation {
                                    id: markArrive
                                    PropertyAction { target: runningMark; property: "scale"; value: 0 }
                                    PauseAnimation { duration: Theme.brief }
                                    ScaleAnimator { target: runningMark; from: 0; to: 1; duration: Theme.steady; easing.type: Easing.OutCubic }
                                }

                                ScaleAnimator {
                                    id: markGrow
                                    target: runningMark
                                    from: 0
                                    to: 1
                                    duration: Theme.steady
                                    easing.type: Easing.OutCubic
                                }

                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: Theme.scaled(1)
                                width: item.focusedApp ? Theme.scaled(14) : Theme.scaled(5)
                                height: Theme.scaled(4)
                                radius: height / 2
                                color: item.focusedApp ? Theme.accent : Theme.textMid
                                opacity: item.minimizedApp ? 0.5 : 1

                                Behavior on width {
                                    NumberAnimation {
                                        duration: Theme.chipFadeDuration
                                        easing.type: Easing.OutCubic
                                    }
                                }
                            }

                            MouseArea {
                                id: itemMouse
                                anchors.fill: parent
                                enabled: !item.separator
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                                onClicked: mouse => {
                                    if (mouse.button === Qt.RightButton) {
                                        root.openMenu(item.modelData,
                                            item.mapToItem(null, item.width / 2, 0).x);
                                        return;
                                    }
                                    root.closeMenu();
                                    if (mouse.button === Qt.MiddleButton)
                                        Dock.launch(item.modelData);
                                    else
                                        Dock.activate(item.modelData);
                                }
                            }

                            // The app's name above it while pointed at.
                            Rectangle {
                                visible: opacity > 0
                                opacity: item.pointed && root.menuKey === "" && item.title !== "" ? 1 : 0
                                Behavior on opacity {
                                    NumberAnimation { duration: Theme.chipFadeDuration }
                                }
                                anchors.horizontalCenter: parent.horizontalCenter
                                y: -height - Theme.scaled(10) - root.padding
                                width: Math.min(nameText.implicitWidth + Theme.scaled(16), Theme.scaled(220))
                                height: nameText.implicitHeight + Theme.scaled(8)
                                radius: Theme.chipRadius
                                color: Theme.surfaceMenu
                                border.width: 1
                                border.color: Theme.stroke

                                Text {
                                    id: nameText
                                    anchors.centerIn: parent
                                    width: Math.min(implicitWidth, Theme.scaled(204))
                                    elide: Text.ElideRight
                                    text: item.title
                                    font.family: Theme.fontMenu
                                    font.pixelSize: Theme.typography.secondary
                                    color: Theme.textHi
                                }
                            }
                        }
                    }
                }

                OpticalRim {
                    anchors.fill: parent
                    z: 50
                    radius: card.radius
                    trackPointer: false
                    hoveredOverride: dockHover.hovered && root.menuKey === ""
                    pointerOverride: dockHover.hovered
                        ? card.mapFromItem(null, root.pointerAt.x, root.pointerAt.y)
                        : Qt.point(card.width * 0.5, 0)
                    rimStrength: 0.85
                }
            }
        }
    }

    // ---- the item menu ------------------------------------------------
    Item {
        id: menu

        readonly property bool shown: root.menuKey !== "" && root.menuActions.length > 0

        visible: shown
        // Zero-sized while closed, so the mask region it feeds adds nothing.
        width: shown ? menuCard.width : 0
        height: shown ? menuCard.height : 0
        x: Math.max(0, Math.min(root.width - width, root.menuX - width / 2))
        y: dockArea.y - height - Theme.scaled(6)

        Rectangle {
            id: menuCard

            width: Theme.scaled(200)
            height: menuColumn.implicitHeight + Theme.scaled(8)
            radius: Theme.panelRadius
            color: Theme.surfaceMenu
            border.width: 1
            border.color: Theme.stroke

            FocusScope {
                id: menuColumn

                x: Theme.scaled(4)
                y: Theme.scaled(4)
                width: parent.width - Theme.scaled(8)
                implicitHeight: menuRows.implicitHeight
                height: implicitHeight

                Keys.onEscapePressed: root.closeMenu()

                Column {
                    id: menuRows
                    width: parent.width

                    Repeater {
                        model: root.menuActions

                        delegate: Rectangle {
                            id: action

                            required property var modelData
                            required property int index

                            width: menuRows.width
                            height: Theme.listRowHeight
                            radius: Theme.chipRadius
                            color: "transparent"
                            focus: index === 0
                            activeFocusOnTab: true
                            border.width: Theme.focusWidth(activeFocus)
                            border.color: Theme.focusRing
                            Accessible.role: Accessible.MenuItem
                            Accessible.name: modelData.label
                            Accessible.onPressAction: action.trigger()

                            function trigger() {
                                const key = root.menuKey;
                                root.closeMenu();
                                Dock.runAction(key, action.modelData.id);
                            }

                            Keys.onPressed: event => {
                                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                                        || event.key === Qt.Key_Space) {
                                    action.trigger();
                                    event.accepted = true;
                                } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
                                    const next = action.nextItemInFocusChain(event.key === Qt.Key_Down);
                                    if (next)
                                        next.forceActiveFocus();
                                    event.accepted = true;
                                }
                            }

                            readonly property bool pointed: {
                                const at = root.pointerAt;
                                if (at.x < 0)
                                    return false;
                                void menu.y;
                                const local = action.mapFromItem(null, at.x, at.y);
                                return local.x >= 0 && local.y >= 0
                                    && local.x <= action.width && local.y <= action.height;
                            }

                            StateLayer {
                                anchors.fill: parent
                                radius: parent.radius
                                hovered: action.pointed
                                pressed: actionMouse.pressed
                                pressPoint: Qt.point(actionMouse.mouseX, actionMouse.mouseY)
                            }

                            Sym {
                                id: actionGlyph
                                anchors.left: parent.left
                                anchors.leftMargin: Theme.scaled(10)
                                anchors.verticalCenter: parent.verticalCenter
                                name: action.modelData.glyph
                                size: Theme.iconMedium
                                color: Theme.textMid
                            }

                            Text {
                                anchors.left: actionGlyph.right
                                anchors.leftMargin: Theme.scaled(10)
                                anchors.right: parent.right
                                anchors.rightMargin: Theme.scaled(10)
                                anchors.verticalCenter: parent.verticalCenter
                                elide: Text.ElideRight
                                text: action.modelData.label
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.control
                                color: Theme.textHi
                            }

                            MouseArea {
                                id: actionMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: action.trigger()
                            }
                        }
                    }
                }
            }

            OpticalRim {
                anchors.fill: parent
                z: 50
                radius: menuCard.radius
            }
        }
    }

    // Pointer vs keyboard modality for the menu's focus rings
    // (Common/FocusModality): a right click opens it without rings, the
    // first arrow key shows where focus is.
    FocusModalityObserver {}
}
