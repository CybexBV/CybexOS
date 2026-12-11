pragma Singleton
import QtQuick
import Quickshell

// Shortly after the wallpaper's first frame, or a few seconds after the shell
// starts if no wallpaper ever draws, `passed`: work that can wait, such as
// asking again for icons that were missing (Icons.qml), waits for it. The
// closed launcher's rows don't: made after the first frame, they kept a VM's
// shell from answering for seconds just as it began to be used.
Singleton {
    id: root

    readonly property bool drawn: Welcome.wallpaperDrawn
    property bool passed: false
    // Set once any menubar has swapped its first frame. System D-Bus bridges
    // (PowerProfiles, UPower, NetworkManager, BlueZ) wait for `barReady` so no
    // system bus call can ever block startup before the bar appears.
    property bool barShown: false
    readonly property bool barReady: barShown || passed

    function barDrawn(): void {
        if (!barShown)
            barShown = true;
    }

    onDrawnChanged: if (drawn && !passed) settle.start()
    Component.onCompleted: if (drawn) settle.start()

    Timer {
        id: settle
        interval: 1000
        onTriggered: root.passed = true
    }

    Timer {
        running: !root.passed
        interval: 5000
        onTriggered: root.passed = true
    }
}
