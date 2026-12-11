pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "StatusHelpers.js" as StatusHelpers

// The Wi-Fi device and its active network. `Networking.devices` lists wired
// and wireless alike. Networks belong to the base NetworkDevice in Quickshell
// 0.3, so select the explicit device type before accessing Wi-Fi-only state.
//
// Named WifiState, not Network: Quickshell.Networking already exports a
// `Network` type, and a consumer importing both would resolve the name by
// import order. Same reason as BluetoothState.
//
// Quickshell.Networking is attached lazily via NetworkingBridge after the
// bar's first frame and once org.freedesktop.NetworkManager owns its bus name,
// keeping system D-Bus lookups off startup and avoiding a permanent None
// backend when logins start ahead of NetworkManager.
Singleton {
    id: root

    readonly property var bridge: bridgeLoader.status === Loader.Ready ? bridgeLoader.item : null
    readonly property var device: bridge ? bridge.device : null
    readonly property var active: device ? (device.networks.values.find(n => n.connected) ?? null) : null
    readonly property bool connected: active !== null
    readonly property string name: active ? active.name : ""

    // Whole percent, -1 when there is no reading — an unknown strength is
    // not the same as a genuine 0%.
    readonly property int signal: StatusHelpers.signalPercent(active ? active.signalStrength : null)

    // Whether the radio itself is on, which is independent of whether it
    // has associated with anything.
    readonly property bool enabled: bridge ? bridge.wifiEnabled : false
    readonly property bool hardwareEnabled: bridge ? bridge.wifiHardwareEnabled : true
    readonly property bool serviceDown: bridge ? !bridge.backendAvailable : (probed && !daemonReady)

    property bool started: false
    property bool probed: false
    property bool daemonReady: false
    property int probeAttempts: 0
    property int pendingEnabled: -1

    function ensure(): void {
        started = true;
        if (daemonReady || probeProc.running)
            return;
        retryTimer.stop();
        probeProc.running = true;
    }

    function setEnabled(value) {
        if (bridge) {
            pendingEnabled = -1;
            bridge.setWifiEnabled(Boolean(value));
            return;
        }
        pendingEnabled = value ? 1 : 0;
        ensure();
    }

    onBridgeChanged: {
        if (bridge && pendingEnabled >= 0) {
            const target = pendingEnabled === 1;
            pendingEnabled = -1;
            bridge.setWifiEnabled(target);
        }
    }

    // If NetworkManager finishes starting after the initial probe, attach as
    // soon as NetworkStatus observes it.
    Connections {
        target: NetworkStatus
        function onKnownChanged() {
            if (root.started && NetworkStatus.known && !root.daemonReady)
                root.ensure();
        }
        function onMonitorRunningChanged() {
            if (root.started && NetworkStatus.monitorRunning && !root.daemonReady)
                root.ensure();
        }
    }

    Timer {
        id: retryTimer
        onTriggered: root.ensure()
    }

    Process {
        id: probeProc

        property bool exitSeen: false
        property int lastExit: -1

        command: [
            "busctl", "--system", "--timeout=5", "call",
            "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
            "GetNameOwner", "s", "org.freedesktop.NetworkManager"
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
            root.probed = true;
            if (exitSeen && lastExit === 0) {
                root.daemonReady = true;
                retryTimer.stop();
                return;
            }
            // Bounded retries while NetworkManager may still be starting up
            // right after login; NetworkStatus events and DrawerNetwork open
            // also retry later if it arrives after these.
            if (root.probeAttempts < 4) {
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
        source: active ? "NetworkingBridge.qml" : ""
    }
}
