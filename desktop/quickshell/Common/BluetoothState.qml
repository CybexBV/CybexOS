pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Default adapter and the devices worth showing. Named BluetoothState
// rather than Bluetooth so it cannot shadow the Quickshell.Bluetooth
// import inside a consumer that needs both.
//
// Quickshell.Bluetooth is attached lazily via BluetoothBridge after the bar's
// first frame and once org.bluez owns its bus name, keeping BlueZ off startup
// and avoiding a permanent disconnect when logins outrun bluetooth.service.
Singleton {
    id: root

    readonly property var bridge: bridgeLoader.status === Loader.Ready ? bridgeLoader.item : null
    readonly property var adapter: bridge ? bridge.defaultAdapter : null
    readonly property bool enabled: adapter !== null && adapter.enabled

    // Paired or connected, connected first, then by name — the ordering the
    // popover list has always used.
    readonly property var devices: {
        if (!enabled || !bridge)
            return [];
        return bridge.devicesModel.values
            .filter(d => d.paired || d.connected)
            .sort((a, b) => (b.connected - a.connected) || a.deviceName.localeCompare(b.deviceName));
    }

    // Drives the bar module's auto-rule, so it must not depend on `devices`
    // above: a device can be connected while the adapter list is still
    // settling, and the chip should appear as soon as that is true.
    readonly property bool connected: adapter !== null && adapter.devices.values.some(d => d.connected)

    property bool daemonReady: false
    property int probeAttempts: 0

    function ensure(): void {
        if (daemonReady || probeProc.running)
            return;
        retryTimer.stop();
        probeProc.running = true;
    }

    function setEnabled(value) {
        if (adapter)
            adapter.enabled = value;
    }

    function toggle() {
        if (adapter)
            adapter.enabled = !adapter.enabled;
    }

    Timer {
        id: retryTimer
        onTriggered: root.ensure()
    }

    Process {
        id: probeProc

        property bool exitSeen: false
        property int lastExit: -1

        // Exit 0 once org.bluez owns its bus name, 2 if a controller exists
        // and BlueZ is still starting, or 1 when there is no controller.
        command: [
            "sh", "-c",
            "busctl --system --timeout=5 call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus GetNameOwner s org.bluez >/dev/null 2>&1 && exit 0; for f in /sys/class/bluetooth/hci*; do [ -e \"$f\" ] && exit 2; done; exit 1"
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
            if (exitSeen && lastExit === 0) {
                root.daemonReady = true;
                retryTimer.stop();
                return;
            }
            if (exitSeen && lastExit === 2 && root.probeAttempts < 4) {
                const delays = [1000, 2000, 4000, 8000];
                retryTimer.interval = delays[root.probeAttempts];
                root.probeAttempts++;
                retryTimer.restart();
            }
        }
    }

    Loader {
        id: bridgeLoader
        active: root.daemonReady
        asynchronous: false
        source: active ? "BluetoothBridge.qml" : ""
    }
}
