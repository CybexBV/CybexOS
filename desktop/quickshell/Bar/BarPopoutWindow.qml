pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import "../Common"

// Panels use their own layer surface. Their content and native height may
// change while switching modules, but the menubar's surface remains stable.
PanelWindow {
    id: root

    required property Bar bar

    // Every output has a popout window, but only the bar that originated the
    // shell-wide popout may show it or take the focus grab.
    readonly property bool live: bar.visible && bar.popoutHost

    readonly property ClockIsland island: islandLoader.item as ClockIsland

    // Map immediately on open intent so the first Loader can incubate. Once
    // Popouts.open drops, `presented` keeps the surface alive through the
    // closing animation.
    readonly property bool covered: Island.authenticating(bar.outputName)
    visible: bar.visible && !covered && (bar.islandMode || (live && (Popouts.open || popout.presented)))
    anchors {
        top: Settings.position === "top"
        bottom: Settings.position === "bottom"
        left: !root.bar.islandMode
        right: !root.bar.islandMode
    }
    // Keep a bounded, centred layer mapped. Only the input region and the
    // drawing inside it change when the clock opens or a page changes.
    implicitWidth: !bar.islandMode ? bar.width : Math.min(screen ? screen.width : 1,
        Math.max(Theme.daySheetWidth, Theme.drawerWidth, Theme.px(580)) + Theme.px(64))
    implicitHeight: bar.islandMode ? Math.min(screen ? screen.height : 1, Theme.px(940))
        : Math.max(1, popout.requiredHeight)
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    mask: Region {
        Region { item: popout.cardMaskItem }
        Region { item: root.island ? root.island.privateRegion : null }
        Region { item: popout.overflowMaskItem }
    }
    // Do not set HyprlandWindow.visibleMask here. In Quickshell 0.2.1 the
    // region is applied in the wrong coordinate space on scaled outputs,
    // clipping the detached card along its sides and bottom at 2x scale.
    // The input mask above is unaffected and must remain tight.

    WlrLayershell.layer: WlrLayer.Top
    // A folded island stays mapped. Release the keyboard back to the app
    // when it folds, just as an unmapped detached panel would.
    // An answer or the first weather search takes it at once, and shares it from there on
    // so a click beside it still reaches the grab (LauncherWindow.qml).
    WlrLayershell.keyboardFocus: !root.visible || NetworkOverlayState.authenticationActive ? WlrKeyboardFocus.None
        : root.typing && !root.typingReady ? WlrKeyboardFocus.Exclusive
        : !root.island || root.bar.popoutActive || root.bar.islandTyping || root.bar.islandKeyboard ? WlrKeyboardFocus.OnDemand
        : WlrKeyboardFocus.None
    WlrLayershell.namespace: "qs-bar-popout"

    readonly property bool keyboardActive: root.contentItem.Window.active
    readonly property bool typing: bar.islandTyping || bar.islandKeyboard
        || (live && bar.popoutOpen("weather") && !Weather.locationSet && !island?.weatherPreview)
    property bool typingReady: false
    onKeyboardActiveChanged: if (keyboardActive && typing) typingReady = true
    onTypingChanged: typingReady = typing && keyboardActive

    HyprlandFocusGrab {
        // Let layer-shell focus the keyboard surface before installing
        // the outside-click grab, just as the launcher does.
        active: !NetworkOverlayState.authenticationActive && !root.covered
            && (root.typing ? root.typingReady
                : root.live && Popouts.open && (!root.island || root.island.pinned && !Shelf.dragging))
        windows: [root.bar, root]
        onCleared: {
            if (NetworkOverlayState.authenticationActive || root.covered)
                return;
            // Deactivating the old output during an intentional handoff is
            // not an outside click. The newly live host takes over the grab.
            root.bar.islandTyping = false;
            root.bar.islandKeyboard = false;
            if (root.live)
                Popouts.close();
        }
    }

    Loader {
        id: islandLoader
        anchors.fill: parent
        active: root.bar.islandMode
        sourceComponent: ClockIsland {
            host: root.bar
            pageWidth: popout.targetW
            pageHeight: popout.targetH
            ready: popout.presented
            blockHoverSwitch: popout.activePanel?.blockHoverSwitch ?? false
        }
    }

    PopoutHost {
        id: popout
        bar: root.bar
        island: root.island
        width: root.bar.islandMode ? root.width : root.bar.width
        height: root.implicitHeight
        live: root.live
        primaryHost: root.bar.screen === Screens.focused
            || (Screens.focused === null && Quickshell.screens.length > 0 && root.bar.screen === Quickshell.screens[0])
        outputAvailableHeight: root.bar.islandMode ? root.implicitHeight : root.screen ? root.screen.height : 560
        leftIslandRect: root.bar.leftIslandRect
        centerIslandRect: root.bar.centerIslandRect
        rightIslandRect: root.bar.rightIslandRect
    }

    // Pointer vs keyboard modality for focus rings (Common/FocusModality).
    FocusModalityObserver {}
}
