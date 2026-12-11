pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Power profile state from org.freedesktop.UPower.PowerProfiles.
//
// Quickshell's PowerProfiles singleton constructs a QDBusInterface on the main
// thread, which synchronously D-Bus-activates power-profiles-daemon before it
// returns. Touching it during shell startup froze the first frame whenever the
// daemon had not started yet.
//
// Start with a sane fallback (Balanced, not power saver), wait until the bar
// has drawn its first frame (or a view opens), activate the daemon off-thread
// via StartServiceByName, and load PowerProfilesBridge only once the bus name
// is live.
Singleton {
    id: root

    // Matches Quickshell.Services.UPower.PowerProfile enum values so consumers
    // never need to touch PowerProfiles during startup.
    readonly property int powerSaverValue: 0
    readonly property int balancedValue: 1
    readonly property int performanceValue: 2

    readonly property var bridge: bridgeLoader.status === Loader.Ready ? bridgeLoader.item : null
    readonly property bool ready: bridge !== null
    readonly property bool hasPerformanceProfile: bridge ? bridge.hasPerformanceProfile : false
    readonly property int profile: bridge ? bridge.profile : balancedValue
    readonly property bool powerSaver: profile === powerSaverValue

    property int pendingProfile: -1
    property bool probeStarted: false
    property bool daemonReady: false

    function ensure(): void {
        if (daemonReady || probeStarted)
            return;
        probeStarted = true;
        probeProc.running = true;
    }

    function setProfile(value: int): void {
        if (bridge) {
            pendingProfile = -1;
            bridge.setProfile(value);
            return;
        }
        pendingProfile = value;
        ensure();
    }

    onBridgeChanged: {
        if (bridge && pendingProfile >= 0) {
            const target = pendingProfile;
            pendingProfile = -1;
            bridge.setProfile(target);
        }
    }

    // Off-thread D-Bus activation / readiness check: returns immediately when
    // power-profiles-daemon already owns its name, or waits off the UI thread
    // while systemd starts it.
    Process {
        id: probeProc

        property bool exitSeen: false
        property int lastExit: -1

        command: [
            "busctl", "--system", "--timeout=30", "call",
            "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
            "StartServiceByName", "su", "org.freedesktop.UPower.PowerProfiles", "0"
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
            } else {
                // Allow a later consumer (for example opening the Power tab
                // after the daemon starts) to try again.
                root.probeStarted = false;
            }
        }
    }

    Loader {
        id: bridgeLoader
        active: root.daemonReady
        asynchronous: false
        source: active ? "PowerProfilesBridge.qml" : ""
    }
}
