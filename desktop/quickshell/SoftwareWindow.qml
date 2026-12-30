import QtQuick
import "Common"

// Software owns the catalogue, install queue and Updates tab. Opened
// from the launcher, Settings and `cybexos-software`. Every install is
// one checked, prebuilt system change; closing the window never interrupts it.
// AppWindow maps it, and maps it again when its window is gone.
AppWindow {
    id: window

    title: "Cybex OS Software" // i18n: untranslated (compositor identity)
    open: Software.open
    color: sheet.ink
    // It is seen through while it falls, whatever it opens with.
    surfaceFormat.opaque: false
    fromIsland: true
    centred: true
    // The window opens on the focused output; size it for that one.
    readonly property var output: Screens.focused
    implicitWidth: Math.min(Theme.scaled(1100, Theme.contentScale),
        output ? output.width - Theme.panelPadding * 2 : 1100)
    implicitHeight: Math.min(Theme.scaled(740),
        output ? output.height - Theme.barHeight - Theme.panelPadding * 2 : 740)
    minimumSize: Qt.size(760, 520)
    onClosed: Software.close()
    onVisibleChanged: Software.windowVisible = visible

    Binding {
        target: Updates
        property: "appOpen"
        value: Software.inSight && Software.view === "updates"
    }

    property bool viewLoaded: false
    property bool prewarm: false
    onOpenChanged: if (open) viewLoaded = true
    Component.onCompleted: {
        if (open)
            viewLoaded = true;
        else if (FirstFrame.passed)
            prewarmTimer.start();
    }

    Connections {
        target: Software
        function onPresent() { window.present(); }
    }

    Connections {
        target: FirstFrame

        function onPassedChanged() {
            if (FirstFrame.passed && !window.viewLoaded && !window.prewarm)
                prewarmTimer.start();
        }
    }

    // After Settings' own prewarm (350 ms), so the two don't build at once.
    Timer {
        id: prewarmTimer
        interval: 400
        onTriggered: {
            if (!window.viewLoaded)
                window.prewarm = true;
        }
    }

    IslandSheet {
        id: sheet
        host: window
        surface: Island.styled ? Island.appSurface : Theme.appSurface

        // Built in the background after the shell's first frame, so the first
        // open shows the window at once instead of compiling Software then. The
        // hidden view holds the empty catalogue until Software.show() asks for
        // one: prewarming starts no command, download or Claim. Opened before
        // the background build finishes, the Loader finishes it right away.
        Loader {
            anchors.fill: parent
            focus: true
            active: window.open || window.viewLoaded || window.prewarm
            asynchronous: !window.open
            source: active ? Qt.resolvedUrl("Software/SoftwareView.qml") : ""
            onLoaded: {
                const loaded = item as Item;
                if (loaded) loaded.focus = true;
            }
        }

        OpticalRim {
            anchors.fill: parent
            z: 50
            radius: Theme.surfaceRadius
            trackPointer: false
            rimStrength: 0.75
            grainStrength: 0.5
        }
    }

    // Pointer vs keyboard modality for focus rings (Common/FocusModality).
    FocusModalityObserver {}
}
