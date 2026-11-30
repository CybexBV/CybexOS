pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import "BatteryHistoryModel.js" as Model

// The Power tab's last 24 hours (BatteryHistoryModel.chart).
//
// The levels and the time on external power come from UPower's own charge
// record, read only while the tab is open (scripts/battery-history.py). What
// UPower does not know is when the screen was on: on a laptop the shell
// tallies that, and the time it saw the laptop awake, per hour from session
// start, in a small file it rewrites a few times an hour at most.
Singleton {
    id: root

    // shell.qml reads this to start the tally at login.
    readonly property bool tracking: tally.running

    readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME")
        || Quickshell.env("HOME") + "/.local/state") + "/cybexos"
    readonly property string filePath: stateDir + "/battery-history.json"
    readonly property string helperPath:
        Quickshell.shellDir + "/scripts/battery-history.py"
    readonly property bool hyprland: (Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") || "") !== ""

    // The chart the Power tab draws.
    property var chart: Model.chart([], {}, Math.floor(Date.now() / 1000), null)
    // Whether UPower answered at all; the tab hides the section until it has.
    property bool available: false

    property var series: []
    property var tallies: ({})
    property var held: null
    property bool screenOn: true
    property bool directoryReady: false
    property int lastSaved: 0
    property int watchers: 0

    function acquire() {
        watchers++;
        if (watchers !== 1)
            return;
        refresh();
    }

    function release() {
        watchers = Math.max(0, watchers - 1);
    }

    function refresh() {
        rebuild();
        if (!historyRequest.running)
            historyRequest.running = true;
    }

    function rebuild() {
        chart = Model.chart(series, tallies, Math.floor(Date.now() / 1000), Battery.isLaptop
            ? { level: Battery.percent, plugged: Battery.pluggedIn } : null);
    }

    // Whether any output is lit. While someone is at the machine it is; once
    // the session is idle, Hyprland's DPMS state answers, read on the tick
    // after the refresh that asked for it. A compositor that gives no answer
    // counts as lit.
    function readScreen() {
        if (!Activity.idle || !hyprland)
            return true;
        const monitors = Hyprland.monitors.values;
        let known = false;
        for (let i = 0; i < monitors.length; i++) {
            const ipc = monitors[i].lastIpcObject || {};
            if (ipc.dpmsStatus === undefined || ipc.disabled === true)
                continue;
            known = true;
            if (ipc.dpmsStatus)
                return true;
        }
        return !known;
    }

    function record() {
        const now = { at: Math.floor(Date.now() / 1000), screenOn: readScreen() };
        if (Activity.idle && hyprland)
            Hyprland.refreshMonitors();
        const before = held;
        // Three missed ticks mean the laptop was asleep.
        tallies = Model.recordTally(tallies, before, now, 180);
        held = now;
        const changed = before !== null && before.screenOn !== now.screenOn;
        const newHour = before === null || Math.floor(now.at / 3600) !== Math.floor(before.at / 3600);
        if (changed || newHour || now.at - lastSaved >= 600)
            save();
        if (watchers > 0)
            rebuild();
    }

    function save() {
        if (!directoryReady) {
            if (!makeDirectory.running)
                makeDirectory.running = true;
            return;
        }
        lastSaved = Math.floor(Date.now() / 1000);
        store.setText(JSON.stringify(tallies) + "\n");
    }

    // Once a minute on a laptop; the first tick only marks the start.
    Timer {
        id: tally
        interval: 60000
        repeat: true
        triggeredOnStart: true
        running: Battery.isLaptop
        onTriggered: root.record()
    }

    // While the tab is open the levels move on their own.
    Timer {
        interval: 120000
        repeat: true
        running: root.watchers > 0
        onTriggered: root.refresh()
    }

    Connections {
        target: Activity
        // The screen comes back on with the user: count up to here as it was.
        function onIdleChanged() {
            if (root.held !== null)
                root.record();
        }
    }

    FileView {
        id: store
        path: root.filePath
        printErrors: false
        atomicWrites: true
        blockLoading: true
        onSaveFailed: error => console.warn("battery history could not be saved:", error)
    }

    Component.onCompleted: tallies = Model.parseTallies(store.text())

    CommandRequest {
        id: makeDirectory
        command: ["mkdir", "-p", "--", root.stateDir]
        timeoutMs: 10000
        onCompleted: (code, body, detail) => {
            root.directoryReady = code === 0;
            if (code === 0)
                root.save();
            else
                console.warn("battery history folder could not be made:", detail);
        }
    }

    CommandRequest {
        id: historyRequest
        command: ["python3", root.helperPath]
        timeoutMs: 15000
        onCompleted: (code, body, detail) => {
            const batteries = code === 0 ? Model.parseHistory(body) : null;
            if (batteries === null) {
                if (code !== 0)
                    console.warn("battery history unavailable:", detail);
                root.available = false;
                return;
            }
            root.series = Model.mergeSeries(batteries);
            root.available = true;
            root.rebuild();
        }
    }
}
