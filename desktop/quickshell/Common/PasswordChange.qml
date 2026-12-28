pragma Singleton
import QtQuick
import Quickshell

// Whether the dialog that changes your password is open, and where
// (PasswordWindow.qml). Settings and the `cybexos-password` command open it.
// Nothing that is typed there ever comes here.
Singleton {
    id: root

    property bool open: false
    property var screen: null
    // The worker is at it: the dialog stays until that has ended.
    property bool working: false

    function show(targetScreen) {
        if (root.open)
            return;
        Popouts.close();
        Launcher.close();
        Session.closeKeys();
        NetworkOverlayState.close();
        root.screen = targetScreen ?? Screens.focused;
        root.open = true;
    }

    function close() {
        if (!root.working)
            root.open = false;
    }
}
