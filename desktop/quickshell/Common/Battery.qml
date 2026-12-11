pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "StatusHelpers.js" as StatusHelpers

// The one reading of the battery. UPower's display device is the aggregate
// the desktop is meant to show; the charge semantics come from
// StatusHelpers so bar and popover cannot drift apart again (WP1.3 fixed
// that drift in the pure logic — this is where the reactive half lands).
//
// UPower is attached lazily after the bar's first frame (and after an
// off-thread StartServiceByName check) so startup never blocks on the system
// bus. Until then, the fallback reads as mains power with no laptop battery.
Singleton {
    id: root

    readonly property var bridge: bridgeLoader.status === Loader.Ready ? bridgeLoader.item : null
    readonly property var device: bridge ? bridge.displayDevice : null

    // A desktop with no battery still has a display device, so presence is
    // not enough to decide whether to draw the module.
    readonly property bool isLaptop: device !== null && device.isLaptopBattery

    readonly property real percent: StatusHelpers.batteryPercent(device)

    // Power source and charge state are independent at a firmware charge limit.
    readonly property string state: StatusHelpers.chargeState(device)
    readonly property bool pluggedIn: StatusHelpers.isPluggedIn(device, bridge ? bridge.onBattery : false)
    readonly property bool charging: state === "charging"
    // In the session's language: every view shows it as it is.
    readonly property string statusText: I18n.tr(StatusHelpers.batteryStatus(
        state, pluggedIn, BatteryHealth.known && BatteryHealth.enabled))

    property bool probeStarted: false
    property bool daemonReady: false

    function ensure(): void {
        if (daemonReady || probeStarted)
            return;
        probeStarted = true;
        probeProc.running = true;
    }

    Process {
        id: probeProc

        property bool exitSeen: false
        property int lastExit: -1

        command: [
            "busctl", "--system", "--timeout=30", "call",
            "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
            "StartServiceByName", "su", "org.freedesktop.UPower", "0"
        ]

        onExited: exitCode => {
            exitSeen = true;
            lastExit = exitCode;
        }
        onRunningChanged: {
            if (running) {
                exitSeen = false;
                lastExit = -1;
                return;
            }
            if (exitSeen && lastExit === 0)
                root.daemonReady = true;
            else
                root.probeStarted = false;
        }
    }

    Loader {
        id: bridgeLoader
        active: root.daemonReady
        asynchronous: false
        source: active ? "UPowerBridge.qml" : ""
    }
}
