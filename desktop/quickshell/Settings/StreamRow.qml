import QtQuick
import "../Common"
import "../Panes"

// One application's playback or recording: its icon and name, how loud it is
// and, where there is more than one place for it, where it goes. The level
// appears once the page has found the stream's PipeWire node (`audio`);
// routing and mute work without it. On a narrow page the controls go under
// the name.
Item {
    id: root

    property string label: ""
    property string icon: ""
    property alias model: select.model
    property var current
    property bool muted: false
    property bool recording: false
    // The stream's PwNodeAudio, or null.
    property var audio: null
    property color tint: Theme.accent
    signal picked(var value)
    signal muteToggled()
    signal moved(real value)

    readonly property bool hasLevel: audio !== null
    readonly property bool narrow: width < Theme.settingsNarrowWidth

    width: parent ? parent.width : 0
    implicitHeight: words.height + (narrow ? controls.height + Theme.scaled(8) : 0)
    height: implicitHeight

    PaneRow {
        id: words
        width: root.narrow ? root.width : controls.x - Theme.controlSpacing
        icon: root.icon
        glyph: root.icon === "" ? (root.recording ? "mic" : "music_note") : ""
        title: root.label
        detail: root.recording ? I18n.tr("Uses the microphone") : ""
    }

    Row {
        id: controls
        x: root.narrow ? words.textX : root.width - width - Theme.settingsEndInset
        y: root.narrow ? words.height : Math.round((root.height - height) / 2)
        height: Theme.settingsControlHeight
        spacing: Theme.scaled(5)

        MuteButton {
            id: mute
            muted: root.muted
            glyph: root.recording ? "mic" : "volume_up"
            mutedGlyph: root.recording ? "mic_off" : "volume_off"
            channelName: root.label
            onToggled: root.muteToggled()
        }

        HSlider {
            id: level
            visible: root.hasLevel
            readonly property real room: root.narrow ? root.width - controls.x - Theme.settingsEndInset
                - mute.width - controls.spacing - (select.visible ? select.width + controls.spacing : 0)
                : root.width * 0.42 - (select.visible ? select.width : 0)
            width: Math.max(Theme.scaled(90), Math.min(Theme.scaled(230, Theme.typeScale), room))
            height: parent.height
            min: 0
            max: 1
            step: 0.01
            value: root.audio ? Math.min(1, root.audio.volume) : 0
            fill: root.muted ? Theme.chipHover : root.tint
            readout: String(Math.round(value * 100))
            accessibleName: I18n.format("%1 volume", [root.label])
            onMoved: value => root.moved(value)
        }

        SettingsSelect {
            id: select
            visible: count > 1
            anchors.verticalCenter: parent.verticalCenter
            maximumWidth: Theme.scaled(root.hasLevel ? 150 : 230, Theme.typeScale)
            width: naturalWidth
            current: root.current
            accessibleName: root.recording ? I18n.format("%1 listens to", [root.label])
                : I18n.format("%1 plays on", [root.label])
            onPicked: value => root.picked(value)
        }
    }
}
