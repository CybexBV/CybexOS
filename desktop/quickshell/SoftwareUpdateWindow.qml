import QtQuick
import QtQuick.Window
import "Common"

// Software Update: opened from the menubar indicator, Control Center and the
// launcher. Closing it never interrupts an update; the worker owns that.
// AppWindow maps it, and maps it again when its window is gone.
//
// It is only as large as what it has to say, up to what fits on the screen.
// For a moment that size is then its smallest and its largest at once:
// Hyprland makes a floating window exactly that size around its middle, in one
// movement of its own. The window takes the new size in the same frame, so
// what is on it never waits for the compositor's answer. The moment is over
// once that frame is there: Hyprland doesn't tile a window of a fixed size.
AppWindow {
    id: window

    title: "Software Update" // i18n: untranslated (compositor identity)
    // Once there is something to measure: it is mapped at its own size.
    open: Updates.appOpen && view.status === Loader.Ready
    readonly property int wantedWidth: Math.min(Theme.scaled(508, Theme.contentScale),
        screen ? screen.width - Theme.panelPadding * 2 : 508)
    readonly property int wantedHeight: {
        const item = view.item as Item;
        const most = screen ? screen.height - Theme.barHeight - Theme.panelPadding * 2 : 700;
        return Math.max(1, Math.min(item ? item.implicitHeight : 240, most));
    }
    implicitWidth: wantedWidth
    implicitHeight: wantedHeight
    property bool resizing: false
    minimumSize: resizing ? Qt.size(wantedWidth, wantedHeight) : Qt.size(240, 120)
    maximumSize: resizing ? Qt.size(wantedWidth, wantedHeight) : Qt.size(16777215, 16777215)
    onClosed: Updates.close()

    // A shown window does not follow `implicitHeight` (Quickshell). One the
    // person tiled has the compositor's size, and keeps it: only a window of
    // a size it asked for itself is given a new one.
    property var asked: []
    readonly property string at: width + "x" + height
    readonly property string wanted: wantedWidth + "x" + wantedHeight
    property int again: 0
    onWantedChanged: {
        const ours = window.asked.includes(window.at);
        window.asked = window.asked.concat(window.wanted).slice(-12);
        window.again = 0;
        if (ours)
            window.fit();
    }

    function fit() {
        const shown = window.contentItem.Window.window;
        if (!window.visible || !shown || window.at === window.wanted)
            return;
        window.resizing = true;
        shown.width = window.wantedWidth;
        shown.height = window.wantedHeight;
    }

    // Tiled or resized by hand lasts until it is closed: it opens at its own
    // size again.
    onVisibleChanged: {
        if (window.visible)
            return;
        window.resizing = false;
        const hidden = window.contentItem.Window.window;
        if (hidden && window.at !== window.wanted) {
            hidden.width = window.wantedWidth;
            hidden.height = window.wantedHeight;
        }
    }

    Connections {
        target: window.resizing ? window.contentItem.Window.window : null
        function onFrameSwapped() {
            if (window.at === window.wanted)
                settle.restart();
        }
    }
    Timer {
        id: settle
        interval: 100
        onTriggered: {
            window.resizing = false;
            // Sent along with a frame.
            if (window.contentItem.Window.window)
                window.contentItem.Window.window.update();
        }
    }

    // The compositor may still answer an earlier size after the last one was
    // asked for: then it is asked again, a few times at most.
    Timer {
        interval: 100
        running: window.visible && window.at !== window.wanted && window.again < 3 && window.asked.includes(window.at)
        onTriggered: {
            window.again++;
            window.fit();
        }
    }

    property bool viewLoaded: false
    onOpenChanged: if (open) viewLoaded = true

    Connections {
        target: Updates
        function onPresent() { window.present(); }
    }

    // Escape steps back from What's New first, then closes.
    Loader {
        id: view
        anchors.fill: parent
        focus: true
        active: Updates.appOpen || window.viewLoaded
        asynchronous: false
        source: active ? Qt.resolvedUrl("SoftwareUpdate/UpdateView.qml") : ""
        onLoaded: {
            const loaded = item as Item;
            if (!loaded) return;
            loaded.objectName = "updateView";
            loaded.focus = true;
        }
        Keys.onEscapePressed: {
            if (Updates.whatsNew !== null) Updates.closeWhatsNew();
            else Updates.close();
        }
    }

    // Pointer vs keyboard modality for focus rings (Common/FocusModality).
    FocusModalityObserver {}
}
