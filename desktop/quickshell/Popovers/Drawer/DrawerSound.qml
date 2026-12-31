pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Services.Pipewire
import ".."
import "../../Common"
import "../../Common/AudioHelpers.js" as AudioHelpers
import "../../Common/Format.js" as Format

// The Sound page, on the Control Center and in the menubar icon's own panel:
// how loud it is, what plays it, each app's own volume and the microphone.
// Without an output it says why in the shared empty-state pattern
// (DrawerEmptyState): the sound service is not running, or it has no speakers
// or headphones to play on.
Column {
    id: root

    // "" while there is an output to show; otherwise why there is none.
    readonly property string emptyKind: !Pipewire.ready ? "service"
        : !Audio.ready ? "device" : ""
    readonly property bool serviceDown: !Pipewire.ready

    readonly property var nodeValues: Pipewire.nodes ? Pipewire.nodes.values : []
    readonly property var sourceCandidates: AudioHelpers.sourceDevices(nodeValues, Audio.source)
    readonly property var playbackCandidates: AudioHelpers.playbackStreams(nodeValues)
    readonly property var readyStreams: AudioHelpers.sortPlaybackStreams(
        playbackCandidates.filter(node => node && node.audio), Media.players)
    // What they are called takes the same room in every row.
    readonly property real nameWidth: Math.round(streams.width * 0.36)

    width: parent ? parent.width : 0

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
    // straight to it redrew the popout at display rate for as long as the page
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

    IslandPanes {
        id: panes
        split: Island.active && root.width >= Theme.px(620) && root.emptyKind === "" && (root.readyStreams.length > 0 || Audio.sourceReady)
        fraction: 0.47
        spacing: 0
    }

    Column {
        parent: panes.firstColumn
        width: parent.width
        spacing: 0
        // ---- how loud -----------------------------------------------------------
        LevelRow {
            objectName: "soundLevel"
            caption: I18n.tr("Volume")
            visible: root.emptyKind === ""
            block: Theme.px(9)
            glyph: Audio.muted || Audio.volume === 0 ? "volume_off" : Audio.volume < 50 ? "volume_down" : "volume_up"
            glyphAction: Audio.muted ? I18n.tr("Unmute output") : I18n.tr("Mute output")
            value: Audio.level
            off: Audio.muted
            offText: I18n.tr("Off")
            accessibleName: I18n.tr("Output volume")
            onMoved: value => {
                if (Audio.muted)
                    Audio.setMuted(false);
                Audio.setVolume(value);
            }
            onGlyphPressed: Audio.toggleMuted()
        }

        // ---- what plays it --------------------------------------------------------
        PanelCaption {
            visible: outputs.visible
            topPadding: Theme.px(8)
            text: I18n.tr("Play on")
        }

        OutputList {
            id: outputs
            visible: root.emptyKind === ""
        }
    }

    Column {
        parent: panes.secondColumn
        width: parent.width
        spacing: 0
        // ---- each app --------------------------------------------------------------
        PanelCaption {
            visible: streams.visible
            text: I18n.tr("Apps")
        }

        Column {
            id: streams
            visible: root.emptyKind === "" && root.readyStreams.length > 0
            width: parent.width

            // Diffed by node, as OutputList: a stream that comes or goes leaves
            // the other rows alone, a slider mid-drag included.
            Repeater {
                model: ScriptModel {
                    values: root.readyStreams
                }

                delegate: Item {
                    id: streamRow

                    required property var modelData
                    readonly property var streamAudio: modelData && modelData.audio ? modelData.audio : null
                    readonly property string label: AudioHelpers.streamLabel(modelData, Media.players, root.readyStreams)
                    readonly property string picture: Media.streamIcon(modelData)

                    width: streams.width
                    height: Theme.px(40)

                    Item {
                        id: streamMark
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.px(20)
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
                            size: Theme.type(18)
                            color: Theme.textHi
                        }
                    }

                    Text {
                        anchors.left: streamMark.right
                        anchors.leftMargin: Theme.px(10)
                        anchors.verticalCenter: parent.verticalCenter
                        width: root.nameWidth
                        text: streamRow.label
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.primary
                        color: Theme.textHi
                        Accessible.ignored: true
                    }

                    LineSlider {
                        x: Theme.px(30 + 14) + root.nameWidth
                        width: parent.width - x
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
        }

        // ---- the microphone ----------------------------------------------------------
        PanelCaption {
            visible: microphone.visible
            text: I18n.tr("Microphone")
        }

        Item {
            id: microphone
            visible: root.emptyKind === "" && Audio.sourceReady
            width: parent.width
            height: Theme.px(40)

            RoundButton {
                id: micMute
                objectName: "micMute"
                x: -Theme.px(9)
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.px(36)
                bare: true
                glyph: Audio.sourceMuted ? "mic_off" : "mic"
                accessibleName: Audio.sourceMuted ? I18n.tr("Unmute microphone") : I18n.tr("Mute microphone")
                onClicked: Audio.toggleSourceMuted()
            }

            Text {
                x: Theme.px(30)
                anchors.verticalCenter: parent.verticalCenter
                width: root.nameWidth
                text: Audio.sourceMuted ? I18n.tr("Muted") : AudioHelpers.sourceLabel(Audio.source)
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                color: Audio.sourceMuted ? Theme.textMid : Theme.textHi
                Accessible.ignored: true
            }

            LineSlider {
                x: Theme.px(30 + 14) + root.nameWidth
                width: parent.width - x
                anchors.verticalCenter: parent.verticalCenter
                ink: panes.split ? Theme.ok : Theme.accent
                value: Audio.sourceLevel
                peak: root.micPeak
                enabled: !Audio.sourceMuted
                accessibleName: I18n.format("Microphone level, %1", [AudioHelpers.sourceLabel(Audio.source)])
                onMoved: v => Audio.setSourceVolume(v)
            }
        }
    }

    PanelRule { visible: root.emptyKind === "" }

    PanelLink {
        objectName: "soundSettings"
        visible: root.emptyKind === ""
        text: I18n.tr("Sound settings")
        onClicked: Settings.showPanel("sound", Popouts.hostScreenName)
    }
}
