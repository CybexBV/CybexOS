pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import "Common"
import "Common/OverviewHelpers.js" as OverviewHelpers

// The window overview: a strip of every workspace and larger live previews
// of one workspace's windows on the focused output (Super+Tab, `overview`
// IPC). The surface is mapped only while the overview is open, fading out or
// gliding a chosen window into place, and the view —
// with every screen capture in it — exists only while the surface is mapped,
// so a closed overview costs nothing.
//
// The overview covers the whole output on the overlay layer, so it also sits
// above fullscreen windows. Its backdrop is a blurred picture of the wallpaper
// (Windows/BlurredWallpaper.qml) rather than a blurred view of the windows:
// the windows are shown as thumbnails, and a blur pass behind live content
// would have to be redrawn on every frame.
PanelWindow {
    id: root

    // Opacity of the view's chrome; the surface stays mapped until it
    // reaches 0 so the closing fade is visible. A chosen window's preview is
    // not faded with it: it glides onto the real window (OverviewView).
    // Reduced motion keeps a short fade and no movement. Three fingers on the
    // touchpad take it along with the windows (Overview.reach).
    property real presence: Overview.swiping ? OverviewHelpers.swipePresence(Overview.reach)
        : Overview.open ? 1 : 0

    Behavior on presence {
        enabled: !Overview.swiping
        NumberAnimation {
            duration: Theme.overviewFadeDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Overview.open ? Theme.easeOutCurve : Theme.easeInCurve
        }
    }

    visible: Overview.open || presence > 0.001 || Overview.gliding || Overview.swiping
    screen: Overview.screen
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "qs-overview"
    WlrLayershell.keyboardFocus: Overview.open
        ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    // Once closed, the fading or gliding surface takes no pointer input:
    // clicks reach the desktop under it at once.
    // An empty region: no input at all.
    readonly property Region passThrough: Region {}
    mask: Overview.open ? null : passThrough

    // The surface covers its output, so this clears only on a click on
    // another output or when another surface takes the keyboard. It waits
    // until the overview has the keyboard itself: Hyprland ends any grab when
    // a surface that is already on screen takes it, as this one does once
    // three fingers let go.
    readonly property bool keyboardActive: root.contentItem.Window.active
    property bool keyboardCame: false
    onKeyboardActiveChanged: if (keyboardActive && Overview.open) keyboardCame = true

    Connections {
        target: Overview

        function onOpenChanged() {
            root.keyboardCame = Overview.open && root.keyboardActive;
        }
    }

    HyprlandFocusGrab {
        active: Overview.open && root.keyboardCame
        windows: [root]
        onCleared: Overview.close()
    }

    // Shell-wide and registered once.
    IpcHandler {
        target: "overview"

        function toggle(): void {
            Overview.toggle();
        }

        function open(): void {
            Overview.show();
        }

        function close(): void {
            Overview.close();
        }
    }

    // Another modal surface opening — the launcher, a bar panel, the
    // shortcut sheet — takes over from the overview rather than stacking
    // two keyboard grabs.
    Connections {
        target: Launcher

        function onOpenChanged() {
            if (Launcher.open)
                Overview.close();
        }
    }

    Connections {
        target: Popouts

        function onOpenChanged() {
            if (Popouts.open)
                Overview.close();
        }
    }

    Connections {
        target: Session

        function onKeysOpenChanged() {
            if (Session.keysOpen)
                Overview.close();
        }
    }

    // An output that goes away under an open overview takes it with it.
    readonly property bool outputPresent: Overview.screen !== null
        && Screens.hasBar(Overview.screen)
    onOutputPresentChanged: {
        if (!outputPresent && Overview.open)
            Overview.close();
    }

    // The small picture of the wallpaper that the overview is drawn over. It is
    // read once the desktop is up, and again when the wallpaper changes, so
    // the overview never opens without it: under a megabyte.
    Image {
        visible: false
        source: FirstFrame.passed && Wallpaper.current !== "" ? Wallpaper.url(Wallpaper.current) : ""
        sourceSize.width: 640
        asynchronous: true
    }

    readonly property var loadedView: viewLoader.item

    Loader {
        id: viewLoader
        anchors.fill: parent
        // A Loader is a focus scope: the filter field inside must be able
        // to take the keyboard the overlay holds.
        focus: true
        active: root.visible && root.screen !== null
        asynchronous: false
        // OverviewView requires its output at creation: a plain source would
        // leave it unset and Qt would refuse to create the view.
        function load() {
            if (active) setSource(Qt.resolvedUrl("OverviewView.qml"), { output: root.screen });
            else source = "";
        }
        onActiveChanged: load()
        Component.onCompleted: load()
        onLoaded: {
            const loaded = root.loadedView;
            if (!loaded) return;
            loaded.output = Qt.binding(() => root.screen);
            loaded.presence = Qt.binding(() => root.presence);
        }
    }

    // Pointer vs keyboard modality for focus rings (Common/FocusModality).
    FocusModalityObserver {}
}
