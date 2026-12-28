import QtQuick
import Quickshell.Services.Pipewire
import "../../Common/Format.js" as Format

// How much of a sound is heard right now, for the lighter band in a
// ControlFader. The monitor holds a capture stream open on its node while it
// listens, so only while something plays and somebody looks. Its peak moves
// at the PipeWire buffer rate; twenty times a second is plenty.
Item {
    id: root

    property var node: null
    property bool listening: false
    property real shown: 0

    visible: false

    PwNodePeakMonitor {
        id: monitor
        node: root.node
        enabled: root.listening
    }

    Timer {
        interval: 50
        repeat: true
        running: root.listening
        onTriggered: {
            const heard = Format.clamp01(monitor.peak);
            root.shown += (heard - root.shown) * (heard > root.shown ? 0.6 : 0.22);
        }
        onRunningChanged: if (!running) root.shown = 0
    }
}
