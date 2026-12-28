pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Services.Pipewire
import "../../Common"
import "../../Common/AudioHelpers.js" as AudioHelpers
import "../../Common/Format.js" as Format

// The tray under the volume: what plays the sound on one side, each app's own
// volume and the microphone on the other. The fader above it is the level.
// Without an output it says why in the Control Center's one empty-state
// pattern (DrawerEmptyState): the sound service is not running, or it has no
// speakers or headphones to play on.
Column {
    id: root

    // "" while there is an output to show; otherwise why there is none.
    readonly property string emptyKind: !Pipewire.ready ? "service"
        : !Audio.ready ? "device" : ""
    readonly property bool serviceDown: !Pipewire.ready

    readonly property var nodeValues: Pipewire.nodes ? Pipewire.nodes.values : []
    readonly property var sourceCandidates: AudioHelpers.sourceDevices(
        nodeValues, Audio.source)
    readonly property var playbackCandidates: AudioHelpers.playbackStreams(nodeValues)
    readonly property var readyStreams: AudioHelpers.sortPlaybackStreams(
        playbackCandidates.filter(node => node && node.audio), Media.players)

    // Two columns where there is room for a name in each.
    readonly property bool wide: width >= Theme.scaled(330)

    width: parent ? parent.width : 0
    spacing: 0

    // The app's own icon, by the names its stream carries.
    function streamIcon(node) {
        const player = Media.players.find(item => AudioHelpers.streamsForPlayer(item, [node], Media.players).length > 0);
        if (player)
            return Media.resolvePlayerIcon(player);
        const properties = node && node.properties ? node.properties : ({});
        return Media.resolvedIcon(properties["application.icon-name"]
            || properties["application.process.binary"] || "");
    }

    PwObjectTracker { objects: root.sourceCandidates }
    PwObjectTracker { objects: root.playbackCandidates }

    PwNodePeakMonitor {
        id: inputPeak
        node: Audio.source
        // The monitor holds a capture stream open on the source while it is
        // enabled; a muted microphone has nothing to meter.
        enabled: root.visible && !!Audio.source && !Audio.sourceMuted
    }

    // The monitor's peak moves at the PipeWire buffer rate, and a meter bound
    // straight to it redrew the popout at display rate for as long as the tab
    // was open. Sample it at ~15 Hz instead; the meter rounds to whole pixels,
    // so a quiet microphone draws nothing at all.
    property real micPeak: 0

    Timer {
        interval: 66
        repeat: true
        running: inputPeak.enabled
        onTriggered: root.micPeak = Format.clamp01(inputPeak.peak)
        onRunningChanged: {
            if (!running)
                root.micPeak = 0;
        }
    }

    DrawerEmptyState {
        visible: root.emptyKind !== ""
        glyph: root.serviceDown ? "volume_off" : "headphones"
        title: root.emptyKind === "service" ? I18n.tr("Sound service isn't running")
            : I18n.tr("No speakers or headphones")
        detail: root.emptyKind === "service"
            ? I18n.tr("Apps can't play sound until it starts.")
            : I18n.tr("Connect speakers or headphones to hear sound.")
        actionText: I18n.tr("Sound settings")
        onAction: Settings.showPanel("sound", Popouts.hostScreenName)
    }

    component Caption: Text {
        leftPadding: Theme.scaled(9)
        topPadding: Theme.scaled(4)
        bottomPadding: Theme.scaled(4)
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.metadata
        font.weight: Theme.weightSemibold
        color: Theme.textDim
    }

    Grid {
        id: halves
        visible: root.emptyKind === ""
        width: parent.width
        columns: root.wide ? 2 : 1
        columnSpacing: Theme.scaled(8)
        rowSpacing: Theme.scaled(4)

        readonly property real half: root.wide ? (width - columnSpacing) / 2 : width

        // ---- what plays it ---------------------------------------------------
        Column {
            width: halves.half
            spacing: Theme.scaled(2)

            Caption { text: I18n.tr("Play on") }

            OutputList {}
        }

        // ---- apps and the microphone -------------------------------------------
        Column {
            width: halves.half
            visible: root.readyStreams.length > 0 || Audio.sourceReady

            Caption {
                text: root.readyStreams.length === 0 ? I18n.tr("Microphone")
                    : Audio.sourceReady ? I18n.tr("Apps and microphone") : I18n.tr("Apps")
            }

            // Diffed by node, as OutputList: a stream that comes or goes
            // leaves the other rows alone, a slider mid-drag included.
            Repeater {
                model: ScriptModel {
                    values: root.readyStreams
                }

                delegate: Item {
                    id: streamRow

                    required property var modelData
                    readonly property var streamAudio: modelData && modelData.audio
                        ? modelData.audio : null
                    readonly property string label: AudioHelpers.streamLabel(modelData,
                        Media.players, root.readyStreams)
                    readonly property string picture: root.streamIcon(modelData)

                    width: halves.half
                    height: Theme.scaled(36)

                    Item {
                        id: streamMark
                        anchors.left: parent.left
                        anchors.leftMargin: Theme.scaled(9)
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.scaled(18)
                        height: width
                        opacity: streamRow.streamAudio && streamRow.streamAudio.muted ? 0.4 : 1

                        Image {
                            id: streamPicture
                            anchors.fill: parent
                            visible: status === Image.Ready
                            source: streamRow.picture
                            sourceSize: Qt.size(width * 2, height * 2)
                            asynchronous: true
                        }

                        Sym {
                            anchors.centerIn: parent
                            visible: !streamPicture.visible
                            name: "music_note"
                            size: Theme.iconMedium
                            color: Theme.textMid
                        }

                        HoverHandler { id: streamHover }

                        ControlTip {
                            text: streamRow.label
                            wanted: streamHover.hovered
                        }
                    }

                    ThinSlider {
                        anchors.left: streamMark.right
                        anchors.leftMargin: Theme.scaled(9)
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.scaled(8)
                        anchors.verticalCenter: parent.verticalCenter
                        value: streamRow.streamAudio ? Format.clamp01(streamRow.streamAudio.volume) : 0
                        accessibleName: I18n.format("%1 volume", [streamRow.label])
                        onMoved: v => {
                            if (streamRow.streamAudio)
                                streamRow.streamAudio.volume = v;
                        }
                    }
                }
            }

            Item {
                visible: Audio.sourceReady
                width: parent.width
                height: Theme.scaled(36)

                DrawerIconButton {
                    id: micMute
                    objectName: "micMute"
                    anchors.left: parent.left
                    anchors.leftMargin: Theme.scaled(3)
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.scaled(30)
                    height: width
                    glyph: Audio.sourceMuted ? "mic_off" : "mic"
                    tint: Audio.sourceMuted ? Theme.redText : Theme.textMid
                    accessibleName: Audio.sourceMuted
                        ? I18n.tr("Unmute microphone") : I18n.tr("Mute microphone")
                    onClicked: Audio.toggleSourceMuted()
                }

                ThinSlider {
                    anchors.left: micMute.right
                    anchors.leftMargin: Theme.scaled(3)
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.scaled(8)
                    anchors.verticalCenter: parent.verticalCenter
                    value: Audio.sourceLevel
                    peak: root.micPeak
                    enabled: !Audio.sourceMuted
                    accessibleName: I18n.format("Microphone level, %1", [AudioHelpers.sourceLabel(Audio.source)])
                    onMoved: v => Audio.setSourceVolume(v)
                }
            }
        }
    }

    TrayFoot {
        visible: root.emptyKind === ""
        linkText: I18n.tr("Sound settings")
        onLinkClicked: Settings.showPanel("sound", Popouts.hostScreenName)
    }
}
