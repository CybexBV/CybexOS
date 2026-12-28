import QtQuick
import Quickshell
import Quickshell.Io
import "../Common"
import "../Popovers"

// How fast the internet is here, down and then up, with the line of what is
// measured as it happens. Leaving the page ends the test and its transfers.
DialogPage {
    id: root

    glyph: "speed"
    tint: "#16864b"
    title: I18n.tr("Internet speed")
    detail: root.device ? root.device.place : ""

    readonly property string helper: Quickshell.shellDir + "/scripts/network-speedtest.py"
    // As it was opened (WifiShare.qml).
    property var devices: []
    property string selectedInterface: ""
    property string pendingInterface: ""
    readonly property var device: devices.find(entry => entry.interfaceName === selectedInterface) ?? null

    // starting, download, upload, switching, canceled, complete, error
    property string phase: "starting"
    readonly property bool testing: speedProc.running
    property real downloadMbps: -1
    property real uploadMbps: -1
    property var downloadSamples: []
    property var uploadSamples: []
    property int expected: 1
    property real answerMs: -1
    property string error: ""

    function start() {
        if (speedProc.running || selectedInterface === "")
            return;
        phase = "starting";
        downloadMbps = -1;
        uploadMbps = -1;
        downloadSamples = [];
        uploadSamples = [];
        answerMs = -1;
        error = "";
        speedProc.running = true;
    }

    function stop() {
        if (!speedProc.running)
            return;
        pendingInterface = "";
        phase = "canceled";
        speedProc.signal(15);
    }

    function chooseInterface(interfaceName) {
        if (interfaceName === selectedInterface && pendingInterface === "")
            return;
        pendingInterface = interfaceName;
        phase = "switching";
        if (speedProc.running)
            speedProc.signal(15);
        else
            applyPending();
    }

    function applyPending() {
        selectedInterface = pendingInterface;
        pendingInterface = "";
        NetworkOverlayState.selectSpeedInterface(selectedInterface);
        Qt.callLater(root.start);
    }

    function applyLine(line) {
        let record = null;
        try {
            record = JSON.parse(line);
        } catch (exception) {
            fail("");
            return;
        }
        // Stopped or on its way to another device: what still comes is old.
        if (phase === "canceled" || phase === "switching")
            return;
        if (record.type === "phase") {
            phase = record.phase;
        } else if (record.type === "answer") {
            answerMs = Number(record.ms);
        } else if (record.type === "sample") {
            phase = record.phase;
            expected = Number(record.samples) || 1;
            const mbps = Number(record.mbps) || 0;
            if (record.phase === "download") {
                downloadMbps = mbps;
                downloadSamples = downloadSamples.concat([mbps]);
            } else {
                uploadMbps = mbps;
                uploadSamples = uploadSamples.concat([mbps]);
            }
        } else if (record.type === "completion") {
            downloadMbps = Number(record.downloadMbps) || 0;
            uploadMbps = Number(record.uploadMbps) || 0;
            phase = "complete";
        } else if (record.type === "error") {
            fail(record.error);
        }
    }

    function fail(why) {
        phase = "error";
        error = why || "";
    }

    Component.onCompleted: {
        devices = NetworkOverlayState.speedDevices;
        selectedInterface = NetworkOverlayState.interfaceName;
        if (selectedInterface === "")
            phase = "error";
        else
            start();
    }
    Component.onDestruction: {
        pendingInterface = "";
        if (speedProc.running)
            speedProc.signal(15);
    }

    SpeedTile {
        objectName: "speedDownload"
        glyph: "download"
        label: I18n.tr("Download")
        value: root.downloadMbps
        samples: root.downloadSamples
        expected: root.expected
    }

    SpeedTile {
        objectName: "speedUpload"
        glyph: "upload"
        label: I18n.tr("Upload")
        tint: "#30a46c"
        value: root.uploadMbps
        samples: root.uploadSamples
        expected: root.expected
    }

    SegmentedChoice {
        visible: root.devices.length > 1
        color: Theme.controlWell
        segmentHeight: Theme.scaled(27)
        segmentName: "speed-"
        accessibleName: I18n.tr("What to test")
        model: root.devices.map(entry => ({ value: entry.interfaceName, label: entry.label }))
        current: root.pendingInterface || root.selectedInterface
        onChosen: value => root.chooseInterface(value)
    }

    DialogText {
        objectName: "speedError"
        visible: root.phase === "error"
        text: root.selectedInterface === "" ? I18n.tr("You are not online.") : I18n.tr("The speed couldn't be measured.")
        reason: root.error
    }

    DialogFoot {
        text: root.phase === "starting" ? I18n.tr("Looking for a server nearby…")
            : root.phase === "switching" ? I18n.tr("Switching…")
            : root.phase === "download" ? I18n.tr("First downwards…")
            : root.phase === "upload" ? I18n.tr("Now upwards…")
            : root.phase === "canceled" ? I18n.tr("Stopped")
            : root.phase === "complete" && root.answerMs >= 0 ? I18n.format("Answers in %1 ms", [Math.max(1, Math.round(root.answerMs))])
            : ""

        DialogButton {
            objectName: "speedAgain"
            primary: !root.testing
            enabled: root.selectedInterface !== ""
            label: root.testing ? I18n.tr("Stop") : I18n.tr("Test again")
            onTriggered: root.testing ? root.stop() : root.start()
        }
    }

    Process {
        id: speedProc
        command: ["python3", root.helper, "--interface", root.selectedInterface]
        stdout: SplitParser { onRead: line => root.applyLine(line) }
        stderr: StdioCollector {}
        onRunningChanged: {
            if (running)
                return;
            if (root.pendingInterface !== "")
                root.applyPending();
            else if (!["complete", "canceled", "error"].includes(root.phase))
                root.fail("");
        }
    }
}
