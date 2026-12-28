import QtQuick
import Quickshell.Io
import "../Common"
import "../Common/CaptureHelpers.js" as CaptureHelpers

// How much moves in what is recorded, four times a second: the recorder's own
// processor time (CaptureHelpers.pictureLevel). A film has no sound, so there
// is no sound to show.
Item {
    id: root

    property int recorder: 0
    property bool watching: false
    // The latest last.
    property var levels: []
    property int kept: 44

    property int ticks: -1
    property double at: 0
    property real most: 0

    visible: false
    onRecorderChanged: {
        ticks = -1;
        levels = [];
    }

    FileView {
        id: stat
        path: root.watching && root.recorder > 0 ? "/proc/" + root.recorder + "/stat" : ""
        printErrors: false
        onLoaded: {
            const ticks = CaptureHelpers.processorTicks(text());
            const now = Date.now();
            if (root.ticks >= 0 && ticks >= root.ticks) {
                const next = CaptureHelpers.pictureLevel(root.most, ticks - root.ticks, (now - root.at) / 1000);
                root.most = next.most;
                root.levels = root.levels.concat(next.level).slice(-root.kept);
            }
            root.ticks = ticks;
            root.at = now;
        }
    }

    Timer {
        interval: Theme.reducedMotion ? 1000 : 250
        repeat: true
        running: root.watching && root.recorder > 0
        onTriggered: stat.reload()
        onRunningChanged: if (!running) root.ticks = -1
    }
}
