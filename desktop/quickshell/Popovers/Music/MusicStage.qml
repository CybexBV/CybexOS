pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import Quickshell.Services.Mpris
import "../../Common"
import "../../Common/Format.js" as Format
import "../Drawer"

// What plays, on its own cover: the app it plays in, the track, where it is
// in it, and one row of keys. Everything on it is white on the picture, as on
// the Control Center's tile.
Item {
    id: root

    property var player: null
    readonly property bool playing: player !== null && player.isPlaying
    readonly property color colour: face.colour
    readonly property real length: Media.length
    readonly property bool seekable: player !== null && player.canSeek && length > 0
    // No length and no seeking is what a live stream looks like over MPRIS.
    readonly property bool live: player !== null && length <= 0 && !player.canSeek
    readonly property bool showable: Media.canShow(player)
    signal showRequested()

    // Whether play could take the focus.
    function focusPlay(): bool {
        if (!visible || !play.enabled)
            return false;
        play.forceActiveFocus();
        return true;
    }

    // A new track slides into place.
    function arrive() {
        if (visible && !Theme.reducedMotion)
            arrival.restart();
    }

    Accessible.role: Accessible.Grouping
    Accessible.name: [title.text, by.text].filter(Boolean).join(", ")

    CoverFace {
        id: face
        anchors.fill: parent
        player: root.player
        markSize: Theme.scaled(64)
        // A second line of the title reaches higher up the cover.
        shadeFrom: title.lineCount > 1 ? 0.22 : 0.34
        shadeTo: 0.78
        shadeTop: 0.45
    }

    // ---- the app, and the way to its window -------------------------------
    Rectangle {
        id: app
        objectName: "musicApp"
        x: Theme.scaled(7)
        y: Theme.scaled(7)
        width: Math.min(appName.implicitWidth, parent.width - Theme.scaled(14) - appName.x - Theme.scaled(9))
            + appName.x + Theme.scaled(9)
        height: Theme.scaled(30)
        radius: Theme.controlRowRadius
        color: appMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.16) : "transparent"
        activeFocusOnTab: root.showable
        border.width: Theme.focusWidth(activeFocus)
        border.color: "#ffffff"
        Accessible.role: root.showable ? Accessible.Button : Accessible.StaticText
        Accessible.name: root.showable ? I18n.format("Show %1", [Media.nameFor(root.player)]) : appName.text
        Accessible.onPressAction: if (root.showable) root.showRequested()

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                root.showRequested();
                event.accepted = true;
            }
        }

        // Light covers reach up here too: its own shadow carries the name.
        Item {
            anchors.fill: parent
            layer.enabled: GraphicsInfo.api !== GraphicsInfo.Software
            layer.effect: MultiEffect {
                shadowEnabled: true
                shadowColor: Qt.rgba(0.04, 0.02, 0.09, 1)
                shadowOpacity: 0.7
                shadowBlur: 0.4
                shadowVerticalOffset: 1
                blurMax: 16
            }

            MediaArt {
                id: appMark
                x: Theme.scaled(4)
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.scaled(22)
                height: width
                markSize: width
                player: root.player
                markOnly: true
                appIcon: true
                tile: false
                markColor: "#ffffff"
            }

            Text {
                id: appName
                anchors.left: appMark.right
                anchors.leftMargin: Theme.scaled(7)
                anchors.right: parent.right
                anchors.rightMargin: Theme.scaled(9)
                anchors.verticalCenter: parent.verticalCenter
                text: Media.nameFor(root.player) || I18n.tr("Media")
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.weight: Theme.weightSemibold
                color: "#ffffff"
                Accessible.ignored: true
            }
        }

        MouseArea {
            id: appMouse
            anchors.fill: parent
            enabled: root.showable
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.showRequested()
        }
    }

    // ---- the track ----------------------------------------------------------
    Column {
        id: words
        objectName: "musicWords"
        anchors.left: parent.left
        anchors.leftMargin: Theme.scaled(15)
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(15)
        anchors.bottom: seek.top
        anchors.bottomMargin: Theme.scaled(5)

        transform: Translate { id: offset }

        Text {
            id: title
            objectName: "musicTitle"
            width: parent.width
            text: root.player && root.player.trackTitle ? root.player.trackTitle : I18n.tr("Unknown track")
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.fontTrack
            font.weight: Theme.weightSemibold
            font.letterSpacing: -0.3
            color: "#ffffff"
            Accessible.ignored: true
        }

        Text {
            id: by
            width: parent.width
            visible: text !== ""
            text: root.player ? [root.player.trackArtist, root.player.trackAlbum].filter(Boolean).join(" · ") : ""
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Qt.rgba(1, 1, 1, 0.86)
            Accessible.ignored: true
        }

        ParallelAnimation {
            id: arrival

            NumberAnimation {
                target: offset
                property: "y"
                from: Theme.scaled(12)
                to: 0
                duration: Theme.expandDuration
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.springCurve
            }
            NumberAnimation {
                target: words
                property: "opacity"
                from: 0
                to: 1
                duration: Theme.chipFadeDuration
            }
        }
    }

    // ---- where it is ----------------------------------------------------------
    SeekBar {
        id: seek
        objectName: "musicSeek"
        anchors.left: words.left
        anchors.right: words.right
        anchors.bottom: keys.top
        anchors.bottomMargin: Theme.scaled(4)
        length: root.length
        position: Media.position
        seekable: root.seekable
        live: root.live
        onSought: seconds => Media.seek(seconds)
    }

    // ---- the keys ---------------------------------------------------------------
    Row {
        id: keys
        x: Theme.scaled(9)
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.scaled(12)
        height: Theme.scaled(40)
        spacing: Theme.scaled(3)

        component Key: CoverKey {
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.scaled(33)
            height: Theme.scaled(36)
            glyphSize: Theme.scaled(18, Theme.typeScale)
            // The cover's colour, light enough to read on its dark foot.
            tint: Qt.tint(root.colour, Qt.rgba(1, 1, 1, 0.4))
        }

        Key {
            objectName: "musicPrevious"
            glyph: "skip_previous"
            label: I18n.tr("Previous track")
            enabled: root.player !== null && root.player.canGoPrevious
            onPressed: root.player.previous()
        }

        Key {
            id: play
            objectName: "musicPlay"
            main: true
            width: Theme.scaled(40)
            height: Theme.scaled(40)
            glyphSize: Theme.scaled(20, Theme.typeScale)
            glyph: root.playing ? "pause" : "play_arrow"
            label: root.playing ? I18n.tr("Pause") : I18n.tr("Play")
            enabled: root.player !== null && root.player.canTogglePlaying
            onPressed: root.player.togglePlaying()
        }

        Key {
            objectName: "musicNext"
            glyph: "skip_next"
            label: I18n.tr("Next track")
            enabled: root.player !== null && root.player.canGoNext
            onPressed: root.player.next()
        }

        Key {
            objectName: "musicShuffle"
            visible: root.player !== null && root.player.shuffleSupported
            glyph: "shuffle"
            glyphSize: Theme.iconMedium
            toggle: true
            on: root.player !== null && root.player.shuffle
            label: I18n.tr("Shuffle")
            detail: on ? I18n.tr("On") : I18n.tr("Off")
            enabled: root.player !== null && root.player.canControl
            onPressed: root.player.shuffle = !root.player.shuffle
        }

        Key {
            objectName: "musicRepeat"
            readonly property int loop: root.player !== null ? root.player.loopState : MprisLoopState.None
            visible: root.player !== null && root.player.loopSupported
            // Repeat has two on-states, so one track takes its own mark.
            glyph: loop === MprisLoopState.Track ? "repeat_one" : "repeat"
            glyphSize: Theme.iconMedium
            toggle: true
            on: loop !== MprisLoopState.None
            label: I18n.tr("Repeat")
            detail: loop === MprisLoopState.None ? I18n.tr("Off")
                : loop === MprisLoopState.Track ? I18n.tr("One track") : I18n.tr("Playlist")
            enabled: root.player !== null && root.player.canControl
            onPressed: root.player.loopState = loop === MprisLoopState.None ? MprisLoopState.Playlist
                : loop === MprisLoopState.Playlist ? MprisLoopState.Track : MprisLoopState.None
        }
    }

    // ---- the time -----------------------------------------------------------------
    // A press swaps the length for the time that is left, for the session.
    Item {
        id: time
        objectName: "musicTime"

        readonly property string at: Format.mmss(seek.shown)
        readonly property string end: Media.showRemaining ? "-" + Format.mmss(root.length - seek.shown)
            : Format.mmss(root.length)
        readonly property real room: parent.width - keys.x - keys.width - Theme.scaled(8) - anchors.rightMargin
        readonly property bool pressable: root.length > 0
        // Both where there is room for both, else the one that was asked for.
        readonly property string text: root.live ? I18n.tr("Live") : root.length <= 0 ? at
            : whole.implicitWidth <= room ? whole.text : Media.showRemaining ? end : at

        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(8)
        anchors.verticalCenter: keys.verticalCenter
        width: shownTime.implicitWidth + Theme.scaled(8) + (root.live ? dot.width + Theme.scaled(6) : 0)
        height: Theme.scaled(28)
        activeFocusOnTab: pressable
        Accessible.role: pressable ? Accessible.Button : Accessible.StaticText
        Accessible.name: !pressable ? text
            : Media.showRemaining ? I18n.tr("Show track length") : I18n.tr("Show time remaining")
        Accessible.description: pressable ? text : ""
        Accessible.onPressAction: if (pressable) swap()

        function swap() {
            Media.showRemaining = !Media.showRemaining;
        }

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                time.swap();
                event.accepted = true;
            }
        }

        component TimeText: Text {
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
            font.weight: Theme.weightMedium
            font.features: Theme.tabularNumberFeatures
            color: Qt.rgba(1, 1, 1, timeMouse.containsMouse ? 1 : 0.9)
            Accessible.ignored: true
        }

        TimeText {
            id: whole
            visible: false
            text: time.at + " / " + time.end
        }

        Rectangle {
            id: dot
            visible: root.live
            anchors.right: shownTime.left
            anchors.rightMargin: Theme.scaled(6)
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.scaled(7)
            height: width
            radius: width / 2
            color: "#ff5f57"
        }

        TimeText {
            id: shownTime
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(4)
            anchors.verticalCenter: parent.verticalCenter
            text: time.text
        }

        Rectangle {
            anchors.fill: parent
            radius: Theme.chipRadius
            color: "transparent"
            border.width: Theme.focusWidth(time.activeFocus)
            border.color: "#ffffff"
        }

        MouseArea {
            id: timeMouse
            anchors.fill: parent
            enabled: time.pressable
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                time.forceActiveFocus();
                time.swap();
            }
        }
    }
}
