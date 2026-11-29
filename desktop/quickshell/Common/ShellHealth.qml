pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io

// Read-only operational state for Settings/System. Nothing here restarts the
// shell: refresh is safe to invoke from UI visibility and retry controls.
Singleton {
    id: root

    readonly property string stateHome: Quickshell.env("XDG_STATE_HOME")
        || (Quickshell.env("HOME") + "/.local/state")
    readonly property string helper: Quickshell.shellDir + "/scripts/shell-health.py"

    property string deploymentStatus: "unknown"
    property string deploymentDetail: "No deployment health record yet"
    property string deploymentId: ""
    property string deploymentCheckedAt: ""
    property bool serviceActive: false
    property int servicePid: 0
    property int serviceUptimeSecs: 0
    property var recentWarnings: []
    property bool busy: false
    property string refreshError: ""

    readonly property int issueCount: recentWarnings.length
    readonly property bool healthy: serviceActive
        && deploymentStatus !== "failed" && deploymentStatus !== "rolled-back"
    readonly property string statusLabel: !serviceActive ? I18n.tr("Service unavailable")
        : deploymentStatus === "failed" ? I18n.tr("Deployment failed")
        : deploymentStatus === "rolled-back" ? I18n.tr("Rolled back")
        : issueCount === 1 ? I18n.tr("1 issue")
        : issueCount > 0 ? I18n.format("%1 issues", [issueCount])
        : I18n.tr("Healthy")

    function refresh() {
        if (probe.running)
            return;
        busy = true;
        refreshError = "";
        deploymentFile.reload();
        probe.running = true;
    }

    function uptimeLabel() {
        let seconds = Math.max(0, serviceUptimeSecs);
        const days = Math.floor(seconds / 86400);
        const hours = Math.floor((seconds % 86400) / 3600);
        const minutes = Math.floor((seconds % 3600) / 60);
        if (days > 0)
            return I18n.format("%1d %2h", [days, hours]);
        if (hours > 0)
            return I18n.format("%1h %2m", [hours, minutes]);
        return I18n.format("%1m", [Math.max(1, minutes)]);
    }

    function finishProbe() {
        busy = false;
        if (!probe.exitSeen || probe.lastExit !== 0) {
            serviceActive = false;
            refreshError = "Could not inspect Quickshell";
            return;
        }
        try {
            const data = JSON.parse(probe.body);
            const service = data.service || ({});
            serviceActive = service.active === true;
            servicePid = Number(service.pid) || 0;
            serviceUptimeSecs = Number(service.uptimeSecs) || 0;
            recentWarnings = (Array.isArray(data.warnings) || data.warnings instanceof Array) ? data.warnings : [];
        } catch (e) {
            serviceActive = false;
            refreshError = "Unreadable shell health response";
        }
    }

    FileView {
        id: deploymentFile
        path: root.stateHome + "/cybexos/quickshell-health.json"
        printErrors: false
        watchChanges: true
        onFileChanged: reload()
        // JsonAdapter ids are absent from the FileView static type data, as in
        // the other persisted Common models. The runtime owns this child.
        // qmllint disable unqualified
        onLoaded: {
            root.deploymentStatus = deploymentData.status || "unknown";
            root.deploymentDetail = deploymentData.detail || "No deployment detail";
            root.deploymentId = deploymentData.deploymentId || "";
            root.deploymentCheckedAt = deploymentData.checkedAt || "";
        }
        // qmllint enable unqualified
        onLoadFailed: error => {
            if (error === FileViewError.FileNotFound) {
                root.deploymentStatus = "unknown";
                root.deploymentDetail = "No deployment health record yet";
            } else {
                root.deploymentStatus = "failed";
                root.deploymentDetail = "Could not read deployment health";
            }
        }

        JsonAdapter {
            id: deploymentData
            property string status: "unknown"
            property string detail: ""
            property string deploymentId: ""
            property string checkedAt: ""
        }
    }

    Process {
        id: probe
        property string body: ""
        property bool exitSeen: false
        property int lastExit: -1
        command: ["python3", root.helper]
        stdout: StdioCollector { onStreamFinished: probe.body = text }
        stderr: StdioCollector {}
        onStarted: {
            body = "";
            exitSeen = false;
            lastExit = -1;
        }
        onExited: code => {
            exitSeen = true;
            lastExit = code;
        }
        onRunningChanged: {
            if (!running)
                Qt.callLater(root.finishProbe);
        }
    }
}
