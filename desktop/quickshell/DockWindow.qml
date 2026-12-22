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

    required property var modelData

    // Move only the images. Hit areas and running indicators stay put, even
    // when an icon is pressed or its neighbours follow the pointer.
    readonly property bool lift: !Theme.reducedMotion && !Settings.highContrast && !Activity.idle
    readonly property int iconSize: Theme.scaled(36)
    readonly property int itemSize: Theme.scaled(48)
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
    visible: keys.length > 0
    anchors.bottom: true
    exclusionMode: ExclusionMode.Normal
    exclusiveZone: place.exclusiveZone
    // Room either side of the pill for a name or menu over an end item.
    implicitWidth: card.width + Theme.scaled(240)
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
                    && GraphicsInfo.api !== GraphicsInfo.Unknown
                property Item hoveredIcon: null
                property real causticX: 0.5
                readonly property bool causticShown: Theme.opticalEffects && dockHover.hovered
                    && root.menuKey === "" && hoveredIcon !== null
                property real causticIntensity: causticShown ? 1.0 : 0.0

                Behavior on causticX {
                    enabled: Theme.opticalEffects
                    NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
                }

                Behavior on causticIntensity {
                    enabled: Theme.opticalEffects
                    NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                }

                width: items.width + root.padding * 2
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

                    x: root.padding
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Theme.scaled(2)

                    Repeater {
                        model: root.keys

                        delegate: Item {
                            id: item

                            required property string modelData
                            readonly property bool separator: modelData === "|"
                            readonly property var app: separator ? null : Dock.appByKey[modelData] ?? null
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

                            width: separator ? Theme.scaled(9) : root.itemSize
                            height: root.itemSize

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
                            Component.onCompleted: drawn = true

                            ParallelAnimation {
                                id: breath
                                onFinished: {
                                    if (item.starting)
                                        breath.start();
                                }

                                SequentialAnimation {
                                    ScaleAnimator { target: iconBody; from: 1; to: 1.06; duration: 450; easing.type: Easing.InOutSine }
                                    ScaleAnimator { target: iconBody; from: 1.06; to: 1; duration: 450; easing.type: Easing.InOutSine }
                                }
                                SequentialAnimation {
                                    OpacityAnimator { target: brighter; from: 0; to: 1; duration: 450; easing.type: Easing.InOutSine }
                                    OpacityAnimator { target: brighter; from: 1; to: 0; duration: 450; easing.type: Easing.InOutSine }
                                }
                            }

                            Item {
                                id: iconBody
                                anchors.fill: parent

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

                                // A brighter copy over the icon. It exists only
                                // while the app starts, and its picture is drawn
                                // once: only its opacity moves.
                                Item {
                                    id: brighter
                                    anchors.fill: appIcon
                                    scale: appIcon.scale
                                    opacity: 0

                                    Loader {
                                        anchors.fill: parent
                                        active: card.gpuReady && (item.starting || breath.running)
                                        sourceComponent: MultiEffect {
                                            source: appIcon
                                            // Together 1.28 times as bright,
                                            // with black still black.
                                            contrast: 0.28
                                            brightness: 0.14
                                        }
                                    }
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

                                ScaleAnimator {
                                    id: markGrow
                                    target: runningMark
                                    from: 0
                                    to: 1
                                    duration: 260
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
