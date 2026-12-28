pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "../Common"
import "../Common/AudioHelpers.js" as AudioHelpers
import "Drawer"
import "Music"

// The Music panel (owner's design, 2026-12-28, docs/media-player.md), made of
// the Control Center's pieces: what plays on its own cover with this player's
// volume beside it, where the sound goes, and every other player underneath.
//
// It shows Media.player, the same player as the bar chip. Picking one of the
// other players pins it for both until another player starts playing.
//
// The stage stays put; what is under it scrolls when the screen is too short.
Surface {
    id: root

    readonly property var player: Media.player
    readonly property bool playing: Media.playing
    property string announcement: ""
    // What the row under the stage has opened: "outputs", or "" for nothing.
    property string tray: ""

    // Objects in the scrolling part that are read from outside it (see
    // tests/quickshell/scroll-held-objects.test.cjs).
    readonly property var held: [place, outputs]

    padding: Theme.scaled(11)
    spacing: 0
    cornerRadius: Theme.controlPanelRadius
    focus: visible
    implicitWidth: availableWidth > 0 ? Math.min(Theme.drawerWidth, availableWidth) : Theme.drawerWidth
    // Where the tray ends rather than where it is: the host's card goes there
    // on the same spring.
    implicitHeight: padding * 2 + stage.height + rowsHeight

    readonly property real rowsFull: rows.implicitHeight + outputs.settling
    readonly property real rowsLimit: availableHeight > 0
        ? Math.max(1, availableHeight - padding * 2 - stage.height) : Infinity
    readonly property real rowsHeight: Math.min(rowsFull, rowsLimit)

    // ---- keyboard ---------------------------------------------------------
    // Arrows act on playback wherever focus is; Tab walks the controls and
    // Space or Enter presses the focused one.
    Keys.onPressed: event => {
        if (!root.player) {
            return;
        } else if (event.key === Qt.Key_Space) {
            root.player.togglePlaying();
        } else if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
            const forward = event.key === Qt.Key_Right;
            if (event.modifiers & Qt.ShiftModifier) {
                if (forward && root.player.canGoNext)
                    root.player.next();
                else if (!forward && root.player.canGoPrevious)
                    root.player.previous();
            } else {
                Media.seekBy(forward ? 10 : -10);
            }
        } else if (event.key === Qt.Key_Up || event.key === Qt.Key_Down) {
            Media.stepVolume(event.key === Qt.Key_Up ? 0.05 : -0.05);
        } else {
            return;
        }
        event.accepted = true;
    }

    // Escape closes the tray first, then the panel (PopoutPanel.handleEscape).
    function handleEscape(): bool {
        if (!outputs.open)
            return false;
        // A row in it that had the focus gives it back to the one it is under.
        if (focusedIn(outputs) !== null)
            place.forceActiveFocus();
        tray = "";
        return true;
    }

    function announceMedia() {
        if (!player) {
            announcement = I18n.tr("Nothing playing");
            return;
        }
        const title = player.trackTitle || I18n.tr("Unknown track");
        const source = Media.nameFor(player) || I18n.tr("Media");
        announcement = playing ? I18n.format("%1: %2, playing", [source, title])
            : I18n.format("%1: %2, paused", [source, title]);
    }

    function focusInitial() {
        if (!visible)
            return;
        Qt.callLater(() => {
            if (!cover.focusPlay())
                root.forceActiveFocus();
        });
    }

    onVisibleChanged: {
        focusInitial();
        if (visible) {
            BluetoothState.ensure();
            return;
        }
        // It opens as it should be, and moves nothing then.
        outputs.animated = false;
        tray = "";
        flick.contentY = 0;
        outputs.animated = true;
    }
    onPlayerChanged: {
        announceMedia();
        focusInitial();
    }
    onPlayingChanged: announceMedia()

    readonly property string trackKey: player
        ? player.trackTitle + "\n" + player.trackArtist + "\n" + player.identity : ""
    onTrackKeyChanged: {
        announceMedia();
        if (trackKey !== "")
            cover.arrive();
    }

    // What has the focus, if that is somewhere in `ancestor`.
    function focusedIn(ancestor) {
        const item = root.Window.window ? root.Window.window.activeFocusItem : null;
        for (let cursor = item; cursor; cursor = cursor.parent) {
            if (cursor === ancestor)
                return item;
        }
        return null;
    }

    // ---- keeping what matters in view ---------------------------------------
    // On a screen too short for everything: what was just opened, and what
    // the keyboard is on.
    function reveal(item, ends) {
        const top = item.mapToItem(rows, 0, 0).y;
        const next = Math.min(top - Theme.controlGap, Math.max(flick.contentY, top + ends - rowsHeight));
        flick.contentY = Math.max(0, Math.min(next, rowsFull - rowsHeight));
    }

    onTrayChanged: if (tray !== "") Qt.callLater(() => root.reveal(place, place.height + outputs.full))

    Connections {
        target: root.Window.window
        enabled: target !== null && flick.interactive
        function onActiveFocusItemChanged() {
            const item = root.focusedIn(rows);
            if (item !== null && FocusModality.keyboard)
                root.reveal(item, item.height + Theme.controlGap);
        }
    }

    // ---- the light the music throws -------------------------------------------
    backdrop: CoverLight {
        x: -Theme.scaled(82)
        y: -Theme.scaled(36)
        width: Theme.scaled(507)
        height: Theme.scaled(399)
        colour: cover.colour
        lit: root.playing
        strength: 0.26
    }

    // ---- the stage --------------------------------------------------------------
    Item {
        id: stage

        width: parent.width
        height: Theme.scaled(243)

        MusicStage {
            id: cover
            visible: root.player !== null
            width: volume.visible ? parent.width - volume.width - Theme.controlGap : parent.width
            height: parent.height
            player: root.player
            onShowRequested: {
                if (Media.show(root.player))
                    Popouts.close();
            }
        }

        MusicQuiet {
            objectName: "musicQuiet"
            anchors.fill: parent
            visible: root.player === null
        }

        // This player's own volume, in its cover's colour.
        ControlFader {
            id: volume
            objectName: "musicVolume"
            visible: root.player !== null && Media.volumeAvailable
            anchors.right: parent.right
            width: Math.min(Theme.scaled(94), parent.width * 0.24)
            height: parent.height
            value: Media.volume
            off: Media.muted
            offText: I18n.tr("Muted")
            fill: cover.colour
            peak: soundLevel.shown
            glyph: Media.muted || Media.volume <= 0 ? "volume_off"
                : Media.volume < 0.5 ? "volume_down" : "volume_up"
            glyphAction: Media.muted ? I18n.tr("Unmute") : I18n.tr("Mute")
            accessibleName: I18n.format("%1 volume", [root.player ? root.player.identity : ""])
            onMoved: value => Media.setVolume(value)
            onGlyphPressed: Media.toggleMuted()

            MediaArt {
                anchors.right: parent.right
                anchors.rightMargin: Theme.scaled(11)
                anchors.bottom: parent.bottom
                anchors.bottomMargin: Theme.scaled(12)
                width: Theme.scaled(18)
                height: width
                markSize: width
                player: root.player
                markOnly: true
                appIcon: true
                tile: false
                markColor: volume.footFilled ? volume.ink : Theme.textHi
            }
        }
    }

    SoundLevel {
        id: soundLevel
        node: Media.stream
        listening: root.visible && root.playing && Media.stream !== null && !Media.muted
            && !Theme.reducedMotion
    }

    // ---- everything under it ------------------------------------------------------
    Item {
        width: parent.width
        height: root.rowsHeight

        Flickable {
            id: flick
            anchors.fill: parent
            contentWidth: width
            contentHeight: rows.implicitHeight
            interactive: root.rowsFull > root.rowsLimit + 1
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.VerticalFlick
            flickDeceleration: 3000
            clip: true

            Column {
                id: rows

                // Clear of the scroll thumb while there is one.
                width: flick.width - (flick.interactive ? Theme.scaled(6) : 0)

                // Where it plays. Without a sound service, or anything it
                // could play on, there is nothing to say or to choose.
                MusicRow {
                    id: place
                    objectName: "musicOutput"

                    readonly property var device: AudioHelpers.bluetoothDevice(Audio.outputSink, BluetoothState.devices)
                    readonly property bool open: root.tray === "outputs"

                    visible: Audio.ready
                    title: Audio.outputName
                    detail: device && device.batteryAvailable
                        ? I18n.format("Plays here · %1% charged", [Math.round(device.battery * 100)]) : I18n.tr("Plays here")
                    Accessible.role: Accessible.ButtonMenu
                    accessibleName: [title, detail].join(", ")
                    accessibleDetail: open ? I18n.tr("Close the outputs") : I18n.tr("Choose another output")
                    onPressed: root.tray = open ? "" : "outputs"

                    Keys.onSpacePressed: place.pressed()

                    mark: Sym {
                        anchors.centerIn: parent
                        name: AudioHelpers.sinkGlyph(Audio.outputSink)
                        size: Theme.scaled(18, Theme.typeScale)
                        color: Theme.textMid
                    }

                    Sym {
                        name: place.open ? "expand_less" : "expand_more"
                        size: Theme.iconMedium
                        color: Theme.textMid
                    }
                }

                ControlTray {
                    id: outputs
                    objectName: "musicOutputs"
                    current: place.visible ? root.tray : ""
                    trays: [{ name: "outputs", content: outputList }]
                }

                Repeater {
                    // Diffed by player, so a row keeps the focus while what
                    // it plays changes.
                    model: ScriptModel {
                        values: root.player !== null ? Media.others : []
                    }

                    delegate: OtherPlayer {
                        objectName: "other-" + (modelData ? modelData.identity : "")
                    }
                }
            }
        }

        ScrollChrome {
            anchors.fill: parent
            target: flick
            edgeColor: root.surfaceColor
        }
    }

    Component { id: outputList; OutputList {} }

    Item {
        width: 1
        height: 1
        opacity: 0
        Accessible.role: Accessible.AlertMessage
        Accessible.name: root.announcement
    }

    Component.onCompleted: {
        announceMedia();
        focusInitial();
    }
}
