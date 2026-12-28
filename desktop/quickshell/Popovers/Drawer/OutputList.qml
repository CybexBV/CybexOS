pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Services.Pipewire
import "../../Common"
import "../../Common/AudioHelpers.js" as AudioHelpers

// The outputs to choose from, one a row: under the volume on the Control
// Center and under the output on the Music panel.
Column {
    id: root

    readonly property var nodeValues: Pipewire.nodes ? Pipewire.nodes.values : []
    readonly property var sinkCandidates: AudioHelpers.outputDevices(
        nodeValues, Audio.outputSink, Audio.tuningPresent, Audio.speakerSink)
    // Local outputs are the short list that always shows; the AirPlay and
    // network targets can be a dozen rows, so they sit behind one disclosure.
    // A connected network sink stays visible while current.
    readonly property var localSinks: AudioHelpers.localSinks(
        sinkCandidates, Audio.outputSink)
    readonly property var networkSinks: AudioHelpers.networkSinks(
        sinkCandidates, Audio.outputSink)
    readonly property var visibleSinks: {
        const current = networkSinks.filter(node =>
            AudioHelpers.sameNode(node, Audio.outputSink));
        return networkOpen ? localSinks.concat(networkSinks)
            : localSinks.concat(current);
    }
    property bool networkOpen: false

    width: parent ? parent.width : 0
    spacing: Theme.scaled(2)

    PwObjectTracker { objects: root.sinkCandidates }

    // The list derives from every PipeWire node, so any stream coming or
    // going — a notification sound, a browser tab — produced a fresh array.
    // The ScriptModel diffs it by node identity: rows that survive keep their
    // delegates.
    Repeater {
        model: ScriptModel {
            values: root.visibleSinks
        }

        delegate: TrayRow {
            required property var modelData
            readonly property bool current: AudioHelpers.sameNode(
                modelData, Audio.outputSink)
                || (Audio.tuningPresent && AudioHelpers.sameNode(
                    modelData, Audio.speakerSink)
                    && AudioHelpers.sameNode(Audio.outputSink, Audio.tuningSink))

            objectName: "output-" + label
            glyph: AudioHelpers.sinkGlyph(modelData)
            label: AudioHelpers.sinkLabel(modelData)
            selected: current
            accessibleName: I18n.format("Switch output to %1", [label])
            onPressed: Audio.setDefaultSink(modelData)
        }
    }

    TrayRow {
        objectName: "outputsNetwork"
        visible: root.networkSinks.length > 0
        glyph: "cast"
        label: root.networkOpen ? I18n.tr("Hide network outputs")
            : I18n.format("%1 network outputs", [root.networkSinks.length])
        endGlyph: root.networkOpen ? "expand_less" : "expand_more"
        onPressed: root.networkOpen = !root.networkOpen
    }
}
