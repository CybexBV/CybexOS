pragma Singleton
import QtQuick
import Quickshell

// Unified Optical Capture Studio state. Delegates cleanly to the installed
// capture tools (screenshot/omasnap, screen-record, screen-ocr, color-picker)
// after closing its own HUD so the overlay never appears in a capture.
Singleton {
    id: root

    property bool open: false
    property ShellScreen screen: null
    property var pendingCommand: []

    function show() {
        Popouts.close();
        Launcher.close();
        Overview.close();
        WindowSwitcher.cancel();
        screen = Screens.focused ?? (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null);
        if (screen !== null)
            open = true;
    }

    function close() {
        open = false;
    }

    function toggle() {
        if (open)
            close();
        else
            show();
    }

    function runCapture(argv) {
        if (!argv || argv.length === 0)
            return;
        pendingCommand = argv;
        open = false;
        launchTimer.interval = Theme.reducedMotion ? 16 : 160;
        launchTimer.restart();
    }

    Timer {
        id: launchTimer
        interval: 160
        onTriggered: {
            if (root.pendingCommand && root.pendingCommand.length > 0) {
                Quickshell.execDetached(root.pendingCommand);
                root.pendingCommand = [];
            }
        }
    }
}
