pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// The speed test itself (Dialogs/SpeedTest.qml shows it). It lives outside the
// dialog because the helper needs a moment to end its transfers: a Process
// that is destroyed kills it on the spot, and its transfers would go on.
Singleton {
    id: root

    // "", starting, download, upload, switching, canceled, complete, error
    property string phase: ""
    property string interfaceName: ""
    // What is tested as soon as the test that is running has ended.
    property string next: ""
    readonly property bool testing: speedProc.running
    // Megabits a second; below zero, nothing yet.
    property real downloadMbps: -1
    property real uploadMbps: -1
    property var downloadSamples: []
    property var uploadSamples: []
    property int expected: 1
    property real answerMs: -1
    // The helper's own words for what went wrong.
    property string error: ""

    function clear() {
        downloadMbps = -1;
        uploadMbps = -1;
        downloadSamples = [];
        uploadSamples = [];
        answerMs = -1;
        error = "";
    }

    function start(name) {
        clear();
        if (speedProc.running) {
            next = name;
            phase = "switching";
            speedProc.signal(15);
            return;
        }
        next = "";
        interfaceName = name;
        phase = "starting";
        speedProc.running = true;
    }

    function stop() {
        next = "";
        if (!speedProc.running)
            return;
        phase = "canceled";
        speedProc.signal(15);
    }

    function fail(why) {
        phase = "error";
        error = why || "";
    }

    function applyLine(line) {
        // Stopped or on its way to another device: what still comes is old.
        if (phase === "canceled" || phase === "switching")
            return;
        let record = null;
        try {
            record = JSON.parse(line);
        } catch (exception) {
            fail("");
            return;
        }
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

    Process {
        id: speedProc
        command: ["python3", Quickshell.shellDir + "/scripts/network-speedtest.py", "--interface", root.interfaceName]
        stdout: SplitParser { onRead: line => root.applyLine(line) }
        stderr: StdioCollector {}
        onRunningChanged: {
            if (running)
                return;
            if (root.next !== "")
                // Unless it was stopped meanwhile.
                Qt.callLater(() => { if (root.next !== "") root.start(root.next); });
            else if (!["complete", "canceled", "error"].includes(root.phase))
                root.fail("");
        }
    }
}
