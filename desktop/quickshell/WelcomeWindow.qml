pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import "Common"
import "Common/WindowCommands.js" as WindowCommands
import "Welcome" as Guide

// The welcome guide fills the focused screen like the installer did: an
// overlay layer with the installer's palette, its 1280×800 canvas centred
// and zoomed by the installer's rule. While the person uses something the
// guide opened, or any window or shell surface appears, the guide steps
// aside and leaves a resume pill at the bottom of the screen. Closing the
// 1Password or Chrome window the Connect step opened brings it back; Resume
// closes it.
//
// Leaving for the desktop closes the windows the Connect step's sign-ins
// opened, as their close buttons would. The guide stays up until they are
// gone, or two seconds: one that asks first, over unsaved work, still asks.
//
// While the guide covers the screen, the assistant's own surfaces stay
// hidden (Welcome.coversAssistant). Finishing simply closes the guide.
Scope {
    id: root
    readonly property Item contentItem: guide.contentItem
    property var closing: []
    readonly property bool closingWindows: closing.some(address => DesktopWorkspaces.isLive(address))
    readonly property bool shown: Welcome.open && !Welcome.aside || closingWindows
    readonly property var view: viewLoader.item
    readonly property Item resumeItem: resumeLoader.item as Item
    // A peek shows the desktop as it is, the assistant's surfaces included.
    readonly property bool covering: root.shown && !(view && view.peeking)
    Binding { target: Welcome; property: "coversAssistant"; value: root.covering }
    // Shell surfaces a shortcut can open over the guide. They are transient:
    // the guide comes back when they close, unless a window opened meanwhile.
    // Super+I counts: the assistant's box, or a question being recorded, and
    // the guide waits while the assistant works on what was asked.
    readonly property bool shellSurface: Launcher.open || Overview.open || Session.keysOpen
        || Assistant.composing && Assistant.focusRequested || Assistant.listening || Assistant.transcribing
    onShellSurfaceChanged: {
        if (shellSurface && root.shown) Welcome.stepAside(true);
        else if (!shellSurface && Welcome.aside && Welcome.asideTransient) resumeLater.restart();
    }
    Timer {
        id: resumeLater
        interval: 700
        onTriggered: {
            if (Welcome.aside && Welcome.asideTransient && !root.shellSurface && !Assistant.busy) Welcome.resume();
        }
    }
    Connections {
        target: Hyprland
        enabled: Welcome.hasHyprland && Welcome.open
        function onRawEvent(event) {
            if (event.name === "openwindow") {
                resumeLater.stop();
                Welcome.stepAside(false);
                Welcome.windowOpened(event.data);
            } else if (event.name === "closewindow") {
                Welcome.windowClosed(event.data);
            }
        }
    }
    Timer { id: closingDeadline; interval: 2000; onTriggered: root.closing = [] }
    Connections {
        target: Welcome
        // Each address is checked right before its dispatch: Hyprland closes
        // the active window for one it cannot find.
        function onCloseWindows(addresses) {
            if (!Welcome.hasHyprland) return;
            const live = addresses.filter(address => DesktopWorkspaces.isLive(address));
            for (const address of live) {
                const command = WindowCommands.closeWindow(address);
                if (command !== "") Hyprland.dispatch(command);
            }
            root.closing = live;
            if (live.length > 0) closingDeadline.restart();
        }
        function onOpenChanged() {
            if (Welcome.open)
                guide.screen = Screens.byName(Welcome.screenName) ?? Screens.focused;
            Qt.callLater(() => { if (root.view) root.view.focusInitial(); });
        }
        function onPresent() { Qt.callLater(() => { if (root.view) root.view.focusInitial(); }); }
    }

    PanelWindow {
        id: guide
        visible: root.shown
        screen: Screens.focused
        anchors { top: true; left: true; right: true; bottom: true }
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "qs-welcome"
        WlrLayershell.keyboardFocus: root.shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
        onVisibleChanged: if (visible) Qt.callLater(() => { if (root.view) root.view.focusInitial(); })
        Binding {
            target: Guide.Kiosk
            property: "zoom"
            value: Guide.Kiosk.zoomFor(guide.width, guide.height, guide.screen ? guide.screen.devicePixelRatio : 1)
        }
        Binding { target: Guide.Kiosk; property: "margin"; value: viewLoader.x }
        // The installer's page colour beyond the canvas, gone while peeking.
        Rectangle {
            anchors.fill: parent
            color: Guide.Kiosk.bg
            opacity: root.view && root.view.peeking ? 0 : 1
            // With the page (WelcomeView), so the peek fades as one.
            Behavior on opacity { NumberAnimation { duration: Theme.popoutFadeInDuration } }
        }
        Loader {
            id: viewLoader
            active: Welcome.open || root.shown
            asynchronous: false
            source: active ? Qt.resolvedUrl("Welcome/WelcomeView.qml") : ""
            x: Math.round((parent.width - width) / 2)
            y: Math.max(0, Math.round((parent.height - height) / 2))
            onLoaded: if (guide.visible && root.view) Qt.callLater(() => root.view.focusInitial())
        }
        // Pointer vs keyboard modality for the guide's focus rings
        // (Common/FocusModality, Welcome/KioskFocusRing.qml).
        FocusModalityObserver {}
    }

    PanelWindow {
        id: pill
        visible: Welcome.open && Welcome.aside
        screen: guide.screen
        anchors.bottom: true
        // PanelWindow.margins is a Quickshell group qmllint cannot resolve.
        // qmllint disable unqualified
        margins { bottom: Guide.Kiosk.px(28) }
        // qmllint enable unqualified
        implicitWidth: root.resumeItem ? root.resumeItem.width : 1
        implicitHeight: root.resumeItem ? root.resumeItem.height : 1
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "qs-welcome-resume"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        Loader {
            id: resumeLoader
            active: Welcome.open && Welcome.aside
            asynchronous: false
            source: active ? Qt.resolvedUrl("Welcome/ResumePill.qml") : ""
        }
    }
}
