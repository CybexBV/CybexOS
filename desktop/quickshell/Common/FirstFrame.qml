pragma Singleton
import QtQuick
import Quickshell

// The wallpaper and the bar draw first. Work nobody sees until later, such as
// the launcher's hidden result rows, waits for `passed`: shortly after the
// wallpaper's first frame, or a few seconds after the shell starts if no
// wallpaper ever draws.
Singleton {
    id: root

    readonly property bool drawn: Welcome.wallpaperDrawn
    property bool passed: false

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
