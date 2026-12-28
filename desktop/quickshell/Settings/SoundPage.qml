pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Services.Pipewire
import "../Common"
import "../Common/AudioHelpers.js" as AudioHelpers
import "../Common/Format.js" as Format
import "../Indicators"
import "../Panes"

// Sound: the volume and the microphone as the indicators on the screen draw
// them, what there is to play on under it, and each app's own level. The data
// is the Audio singleton's for levels, mute and the default devices,
// PipeWire's node list for the devices to choose from, and
// SystemSettings.sound (pactl) for what Quickshell cannot reach — ports,
// balance, profiles and routing.
//
// Everything here applies at once; PipeWire owns these values, so there is
// nothing to reset and no Apply bar.
SettingsPage {
    id: page

    readonly property SystemSettingsBackend service: SystemSettings.sound
    readonly property var nodeValues: Pipewire.nodes ? Pipewire.nodes.values : []
    readonly property var sinkCandidates: AudioHelpers.outputDevices(
        nodeValues, Audio.outputSink, Audio.tuningPresent, Audio.speakerSink)
    readonly property var sourceCandidates: AudioHelpers.sourceDevices(nodeValues, Audio.source)
    // Application streams, tracked so their levels can be read and set. The
    // pactl snapshot names them by serial; PipeWire carries the same serial.
    readonly property var streamNodes: nodeValues.filter(node => node && node.isStream
        && !AudioHelpers.isQuickshellCapture(node) && !AudioHelpers.isTuningNode(node))

    // What the device lists show. Every node coming or going (a notification
    // sound, a browser tab, this page's own level meter) rebuilds the
    // candidate arrays, and PipeWire can signal a removal while its model is
    // still changing. So, as in the audio popover, the lists are published a
    // moment later and only when their members changed; the Repeaters diff by
    // node, and a row being hovered or focused survives. They are sorted by
    // name rather than current-first, so a row does not jump when chosen.
    property var localOutputs: []
    property var networkOutputs: []
    property var inputs: []
    property real micPeak: 0
    readonly property color speakerTint: "#ef9a7d"
    readonly property color microphoneTint: "#63d68c"
    readonly property string outputName: Audio.outputSink ? AudioHelpers.sinkLabel(Audio.outputSink) : ""
    readonly property string inputName: Audio.source ? AudioHelpers.sourceLabel(Audio.source) : ""
    summary: !Audio.ready ? I18n.tr("No speakers or headphones")
        : Audio.muted ? I18n.format("%1, muted", [outputName])
        : I18n.format("%1, %2", [outputName, Math.round(Audio.level * 100)])

    readonly property var snapshotSinks: service.snapshot.sinks || []
    readonly property var snapshotSources: service.snapshot.sources || []
    readonly property var cards: service.snapshot.cards || []
    // This page's own level meter records from the microphone too; it is
    // not an application the user runs.
    readonly property var streams: (service.snapshot.streams || []).filter(stream =>
        !/^(quickshell|qs)$/i.test(String(stream.label).trim()))
    // The default devices as pactl reports them, for ports and balance.
    readonly property var outputInfo: Audio.sink
        ? snapshotSinks.find(device => device.name === Audio.sink.name) || null : null
    readonly property var inputInfo: Audio.source
        ? snapshotSources.find(device => device.name === Audio.source.name) || null : null

    // A balance drag shows its own value until pactl has caught up, instead
    // of snapping back to the last snapshot between steps.
    property var pendingBalance: null
    property real heldBalance: NaN

    function publish() {
        const current = Audio.outputSink;
        const network = AudioHelpers.networkSinks(sinkCandidates, null);
        // A network output in use joins the local ones, where its check shows.
        const inUse = network.filter(node => AudioHelpers.sameNode(node, current));
        const local = AudioHelpers.sortSinks(
            AudioHelpers.localSinks(sinkCandidates, null).concat(inUse), null);
        const rest = network.filter(node => !AudioHelpers.sameNode(node, current));
        const sources = AudioHelpers.sortSources(sourceCandidates, null);
        if (!AudioHelpers.sameNodeList(localOutputs, local))
            localOutputs = local;
        if (!AudioHelpers.sameNodeList(networkOutputs, rest))
            networkOutputs = rest;
        if (!AudioHelpers.sameNodeList(inputs, sources))
            inputs = sources;
    }

    // With the XPS speaker filter, the physical speakers stand for the
    // filter's virtual sink, the way the drawer shows them.
    function isOutput(node) {
        return AudioHelpers.sameNode(node, Audio.outputSink)
            || (Audio.tuningPresent && AudioHelpers.sameNode(node, Audio.speakerSink)
                && AudioHelpers.sameNode(Audio.outputSink, Audio.tuningSink));
    }

    // AudioHelpers names Bluetooth devices with an icon the bundled Tabler
    // set does not carry; show the plain Bluetooth mark instead.
    function deviceGlyph(name) {
        return String(name).indexOf("bluetooth") === 0 ? "bluetooth" : name;
    }

    function streamNode(serial) {
        return streamNodes.find(node =>
            String(AudioHelpers.nodeProps(node)["object.serial"] || "") === serial) || null;
    }

    function streamDestinations(info) {
        return (info.kind === "sink-inputs" ? snapshotSinks : snapshotSources).map(device => ({
            value: device.name,
            label: AudioHelpers.friendlyDeviceLabel(device.label) || device.label
        }));
    }

    onSinkCandidatesChanged: publishDelay.restart()
    onSourceCandidatesChanged: publishDelay.restart()
    Component.onCompleted: publish()

    Timer {
        id: publishDelay
        interval: 75
        onTriggered: page.publish()
    }

    PwObjectTracker { objects: page.sinkCandidates }
    PwObjectTracker { objects: page.sourceCandidates }
    PwObjectTracker { objects: page.streamNodes }

    PwNodePeakMonitor {
        id: inputPeak
        node: Audio.source
        // The monitor holds a capture stream open on the source while it is
        // enabled; a muted microphone has nothing to meter.
        enabled: page.visible && Settings.panelOpen && !!Audio.source && !Audio.sourceMuted
    }

    // Sampled at ~15 Hz rather than bound to the peak, which moves at the
    // PipeWire buffer rate and would redraw the page at display rate.
    Timer {
        interval: 66
        repeat: true
        running: inputPeak.enabled
        onTriggered: page.micPeak = Format.clamp01(inputPeak.peak)
        onRunningChanged: {
            if (!running)
                page.micPeak = 0;
        }
    }

    Claim {
        active: page.visible && Settings.panelOpen
        onClaimed: page.service.acquire()
        onReleased: {
            page.pendingBalance = null;
            page.heldBalance = NaN;
            page.service.release();
        }
    }
    Timer {
        id: balanceDelay
        interval: 180
        onTriggered: {
            if (!page.pendingBalance)
                return;
            if (page.service.busy) {
                restart();
                return;
            }
            page.service.run(page.pendingBalance);
            page.pendingBalance = null;
        }
    }
    Timer {
        id: balanceRelease
        interval: 1500
        onTriggered: {
            if (page.pendingBalance || page.service.busy)
                restart();
            else
                page.heldBalance = NaN;
        }
    }

    // How full a Bluetooth output is, beside that it is one.
    function outputDetail(node) {
        const parts = String(node.name || "").split(".");
        if (parts[0] !== "bluez_output")
            return "";
        const address = parts[1] || "";
        const device = BluetoothState.devices.find(item => item.address
            && item.address.replace(/:/g, "_").toLowerCase() === address.toLowerCase());
        return device && device.batteryAvailable
            ? I18n.format("Bluetooth, %1% charged", [Math.round(device.battery * 100)]) : I18n.tr("Bluetooth");
    }

    Column {
        width: parent.width

        SystemServiceStatus {
            width: parent.width
            bottomPadding: Theme.controlGap
            service: page.service
            // Sound changes take a moment; a status line appearing above
            // would push the page down under the pointer mid-drag.
            showBusy: false
        }

        IndicatorFader {
            objectName: "soundOutput"
            width: parent.width
            keyed: true
            enabled: Audio.ready
            value: Audio.level
            off: Audio.muted
            step: 0.05
            name: Audio.ready ? page.outputName : I18n.tr("No speakers or headphones")
            glyph: Audio.muted ? "volume_off" : Audio.level === 0 ? "volume_mute" : Audio.level < 0.5 ? "volume_down" : "volume_up"
            blend: true
            number: !Audio.ready ? "" : Audio.muted ? I18n.tr("Muted") : String(Math.round(Audio.level * 100))
            tint: page.speakerTint
            switchName: Audio.muted ? I18n.tr("Unmute") : I18n.tr("Mute")
            onSwitched: Audio.toggleMuted()
            onMoved: value => Audio.setVolume(value)
            onWheeled: steps => Audio.setVolume(Format.clamp01(Audio.level + steps * 0.05))
        }
        Item { width: 1; height: Theme.controlGap; visible: outputList.visible }
        PaneGroup {
            id: outputList
            visible: page.localOutputs.length > 1 || page.networkOutputs.length > 0

            Repeater {
                model: ScriptModel {
                    values: page.localOutputs
                }
                delegate: ChoiceRow {
                    id: output
                    required property var modelData
                    glyph: page.deviceGlyph(AudioHelpers.sinkGlyph(output.modelData))
                    label: AudioHelpers.sinkLabel(output.modelData)
                    detail: page.outputDetail(output.modelData)
                    checked: page.isOutput(output.modelData)
                    onActivated: Audio.setDefaultSink(output.modelData)
                }
            }
            // AirPlay and other network targets can be a dozen rows; they
            // stay folded so the local devices keep the top of the list.
            SettingsDisclosure {
                width: parent.width
                visible: page.networkOutputs.length > 0
                text: page.networkOutputs.length === 1 ? I18n.tr("1 network output")
                    : I18n.format("%1 network outputs", [page.networkOutputs.length])

                Repeater {
                    model: ScriptModel {
                        values: page.networkOutputs
                    }
                    delegate: ChoiceRow {
                        id: networkOutput
                        required property var modelData
                        glyph: "cast"
                        label: AudioHelpers.sinkLabel(networkOutput.modelData)
                        checked: page.isOutput(networkOutput.modelData)
                        onActivated: Audio.setDefaultSink(networkOutput.modelData)
                    }
                }
            }
        }

        PaneCaption {
            text: I18n.tr("Microphone")
        }
        IndicatorFader {
            objectName: "soundInput"
            width: parent.width
            keyed: true
            enabled: Audio.sourceReady
            value: Audio.sourceLevel
            peak: Audio.sourceMuted ? 0 : page.micPeak
            off: Audio.sourceMuted
            name: Audio.sourceReady ? page.inputName : I18n.tr("No microphone")
            glyph: Audio.sourceMuted || !Audio.sourceReady ? "mic_off" : "mic"
            number: !Audio.sourceReady ? "" : Audio.sourceMuted ? I18n.tr("Muted") : String(Math.round(Audio.sourceLevel * 100))
            tint: page.microphoneTint
            switchName: Audio.sourceMuted ? I18n.tr("Unmute microphone") : I18n.tr("Mute microphone")
            onSwitched: Audio.toggleSourceMuted()
            onMoved: value => Audio.setSourceVolume(value)
            onWheeled: steps => Audio.setSourceVolume(Format.clamp01(Audio.sourceLevel + steps * 0.05))
        }
        Item { width: 1; height: Theme.controlGap; visible: inputList.visible }
        PaneGroup {
            id: inputList
            visible: page.inputs.length > 1

            Repeater {
                model: ScriptModel {
                    values: page.inputs
                }
                delegate: ChoiceRow {
                    id: input
                    required property var modelData
                    glyph: page.deviceGlyph(AudioHelpers.sourceGlyph(input.modelData))
                    label: AudioHelpers.sourceLabel(input.modelData)
                    checked: AudioHelpers.sameNode(input.modelData, Audio.source)
                    onActivated: Audio.setDefaultSource(input.modelData)
                }
            }
        }

        PaneCaption {
            text: I18n.tr("Playing now")
        }
        PaneGroup {
            Repeater {
                model: ScriptModel {
                    values: page.streams.map(stream => stream.serial)
                }
                delegate: StreamRow {
                    id: stream
                    required property string modelData
                    readonly property var info: page.streams.find(item => item.serial === stream.modelData)
                        || {kind: "sink-inputs", label: "", muted: false, serial: "", index: -1, target: -1}
                    readonly property var destinations: (stream.info.kind === "sink-inputs"
                        ? page.snapshotSinks : page.snapshotSources)
                    readonly property var node: page.streamNode(stream.modelData)
                    label: info.label
                    icon: node ? Media.streamIcon(node) : ""
                    recording: info.kind !== "sink-inputs"
                    tint: recording ? page.microphoneTint : page.speakerTint
                    audio: node && node.audio ? node.audio : null
                    // PipeWire's own flag answers at once; pactl's arrives
                    // with the next snapshot.
                    muted: audio ? audio.muted : info.muted
                    model: page.streamDestinations(info)
                    current: (destinations.find(device => device.index === info.target) || {}).name || ""
                    onPicked: value => page.service.run({action: "route", kind: stream.info.kind,
                        index: stream.info.index, serial: stream.info.serial, value: value})
                    onMoved: value => {
                        if (stream.audio)
                            stream.audio.volume = value;
                    }
                    onMuteToggled: {
                        if (stream.audio)
                            stream.audio.muted = !stream.audio.muted;
                        else
                            page.service.run({action: "mute", kind: stream.info.kind,
                                index: stream.info.index, serial: stream.info.serial, value: !stream.info.muted});
                    }
                }
            }
            PaneRow {
                visible: page.streams.length === 0
                glyph: "music_note"
                title: I18n.tr("Nothing right now")
                detail: I18n.tr("Apps that play or record show up here, each with its own volume")
            }
        }

        PaneCaption {
            text: I18n.tr("More")
        }
        PaneGroup {
            SettingsDisclosure {
                width: parent.width
                visible: page.outputInfo !== null || page.inputInfo !== null || page.cards.length > 0
                glyph: "adjustments-horizontal"
                text: I18n.tr("Balance, ports and profiles")

                SliderRow {
                    width: parent.width
                    visible: page.outputInfo !== null
                    label: I18n.tr("Balance")
                    disabledReason: page.outputInfo && !page.outputInfo.stereo
                        ? I18n.tr("Only stereo outputs have a balance") : ""
                    value: !isNaN(page.heldBalance) ? page.heldBalance
                        : page.outputInfo ? page.outputInfo.balance : 0
                    min: -1
                    max: 1
                    step: 0.05
                    marks: [0]
                    valueLabel: Math.abs(value) < 0.001 ? I18n.tr("Center")
                        : value < 0 ? I18n.format("L %1", [Math.round(Math.abs(value) * 100)])
                        : I18n.format("R %1", [Math.round(Math.abs(value) * 100)])
                    onMoved: value => {
                        page.heldBalance = value;
                        page.pendingBalance = {action: "balance", kind: "sinks",
                            name: page.outputInfo.name, value: value};
                        balanceDelay.restart();
                        balanceRelease.restart();
                    }
                }
                SystemChoice {
                    width: parent.width
                    visible: page.outputInfo !== null && page.outputInfo.ports.length > 1
                    label: I18n.tr("Output port")
                    choices: page.outputInfo ? page.outputInfo.ports : []
                    current: page.outputInfo ? page.outputInfo.port : ""
                    onPicked: value => page.service.run({action: "port", kind: "sinks",
                        name: page.outputInfo.name, value: value})
                }
                SystemChoice {
                    width: parent.width
                    visible: page.inputInfo !== null && page.inputInfo.ports.length > 1
                    label: I18n.tr("Input port")
                    choices: page.inputInfo ? page.inputInfo.ports : []
                    current: page.inputInfo ? page.inputInfo.port : ""
                    onPicked: value => page.service.run({action: "port", kind: "sources",
                        name: page.inputInfo.name, value: value})
                }
                Repeater {
                    model: ScriptModel {
                        values: page.cards.map(card => card.name)
                    }
                    delegate: SystemChoice {
                        id: profile
                        required property string modelData
                        readonly property var card: page.cards.find(item => item.name === profile.modelData)
                            || {label: "", profiles: [], profile: "", name: ""}
                        width: parent ? parent.width : 0
                        label: card.label
                        hint: I18n.tr("Profile")
                        choices: card.profiles
                        current: card.profile
                        onPicked: value => page.service.run({action: "profile", name: profile.card.name, value: value})
                    }
                }
            }
            PaneRow {
                glyph: "volume_up"
                title: I18n.tr("Volume Control")
                detail: I18n.tr("Every port, profile and stream there is")
                endGlyph: "external-link"
                pressable: true
                enabled: !SystemSettings.externalBusy
                onPressed: SystemSettings.openExternal("sound")
            }
        }
    }
}
