pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "LauncherProviders.js" as ProviderHelpers
import "ProcHelpers.js" as ProcHelpers

// The installed web apps, from one `cybexos-webapp list --json` for the
// dock, the launcher and the shortcut editor. Read on construction and when
// desktop entries change (installing or removing a web app writes one),
// coalesced across a burst; `refresh()` reads again on demand. A refresh
// asked while a read runs starts one more after it, so none is lost.
Singleton {
    id: root

    property var apps: []
    property bool loading: false
    property string error: ""
    property bool again: false
    readonly property var desktopApps: DesktopEntries.applications.values

    onDesktopAppsChanged: soon.restart()
    Component.onCompleted: soon.restart()

    function refresh(): void {
        loading = true;
        error = "";
        if (list.running)
            again = true;
        else
            list.running = true;
    }

    Timer {
        id: soon
        interval: 100
        onTriggered: root.refresh()
    }

    Process {
        id: list
        property bool exitSeen: false
        property int lastExit: 0
        command: ["cybexos-webapp", "list", "--json"]
        stdout: StdioCollector {
            onStreamFinished: root.apps = ProviderHelpers.parseWebApps(text)
        }
        onExited: (exitCode, exitStatus) => {
            list.exitSeen = true;
            list.lastExit = exitCode;
        }
        onRunningChanged: {
            if (running) {
                exitSeen = false;
                lastExit = 0;
                return;
            }
            const code = exitSeen ? lastExit : ProcHelpers.NOT_STARTED;
            if (code !== 0) {
                root.apps = [];
                root.error = ProcHelpers.commandError("Web apps", code, "");
            }
            if (root.again) {
                root.again = false;
                Qt.callLater(root.refresh);
                return;
            }
            root.loading = false;
        }
    }
}
