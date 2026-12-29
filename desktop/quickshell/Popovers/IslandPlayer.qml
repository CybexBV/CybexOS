pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import "../Common"
import "../Common/Format.js" as Format
import "Drawer"

// A glance at the current player. The artwork and title open the complete
// player (volume, shuffle, repeat and the other media sources).
Surface {
    id: root

    readonly property var player: Media.player
    readonly property bool seekable: player !== null && player.canSeek && Media.length > 0
    readonly property bool narrow: width < Theme.px(405)
    padding: Theme.px(21)
    spacing: Theme.px(14)
    implicitWidth: Math.min(Theme.px(550), availableWidth || Theme.px(550))

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Space && root.player && root.player.canTogglePlaying)
            root.player.togglePlaying();
        else if (event.key === Qt.Key_Left || event.key === Qt.Key_Right)
            Media.seekBy(event.key === Qt.Key_Right ? 10 : -10);
        else
            return;
        event.accepted = true;
    }

    Item {
        width: parent.width
        height: cover.height + (root.narrow ? keys.height + root.spacing : 0)

        Item {
            id: track
            objectName: "islandTrack"
            width: root.narrow ? parent.width : keys.x - Theme.px(12)
            height: cover.height
            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.name: I18n.tr("Open the music panel")
            Accessible.description: title.text + " " + artist.text
            Accessible.onPressAction: Popouts.openPanel("media")
            Keys.onPressed: event => {
                if ([Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space].includes(event.key)) {
                    Popouts.openPanel("media");
                    event.accepted = true;
                }
            }

            Rectangle {
                anchors.fill: parent
                anchors.margins: -Theme.px(6)
                radius: Theme.px(18)
                color: trackMouse.containsMouse ? Theme.hairlineSoft : "transparent"
                border.width: Theme.focusWidth(track.activeFocus)
                border.color: Theme.focusRing
            }
            MediaArt {
                id: cover
                width: root.narrow ? Theme.px(62) : Theme.px(84)
                height: width
                radius: Theme.px(14)
                player: root.player
                dimmed: !Media.playing
            }
            Column {
                anchors.verticalCenter: parent.verticalCenter
                x: cover.width + Theme.px(17)
                width: Math.max(0, parent.width - x)
                spacing: Theme.px(3)
                Text {
                    id: title
                    width: parent.width
                    text: !root.player ? I18n.tr("Nothing playing")
                        : root.player.trackTitle || root.player.identity || I18n.tr("Unknown track")
                    textFormat: Text.PlainText
                    font.family: Theme.fontMenu
                    font.weight: Theme.weightSemibold
                    font.pixelSize: Theme.type(21)
                    elide: Text.ElideRight
                    color: Theme.textHi
                }
                Text {
                    id: artist
                    width: parent.width
                    visible: text !== ""
                    text: root.player ? root.player.trackArtist || root.player.identity || "" : ""
                    textFormat: Text.PlainText
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    color: Theme.textDim
                    elide: Text.ElideRight
                }
            }
            MouseArea {
                id: trackMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Popouts.openPanel("media")
            }
        }

        Row {
            id: keys
            spacing: Theme.px(7)
            x: root.narrow ? (parent.width - width) / 2 : parent.width - width
            y: root.narrow ? parent.height - height : (parent.height - height) / 2
            RoundButton {
                anchors.verticalCenter: parent.verticalCenter
                glyph: "skip_previous"
                bare: true
                enabled: root.player !== null && root.player.canGoPrevious
                accessibleName: I18n.tr("Previous track")
                onClicked: root.player.previous()
            }
            RoundButton {
                objectName: "islandPlay"
                width: Theme.px(48)
                glyph: Media.playing ? "pause" : "play_arrow"
                glyphSize: Theme.type(22)
                on: true
                rest: Theme.textHi
                lit: Theme.textDim
                ink: Theme.popoutBg
                enabled: root.player !== null && root.player.canTogglePlaying
                accessibleName: Media.playing ? I18n.tr("Pause") : I18n.tr("Play")
                onClicked: root.player.togglePlaying()
            }
            RoundButton {
                anchors.verticalCenter: parent.verticalCenter
                glyph: "skip_next"
                bare: true
                enabled: root.player !== null && root.player.canGoNext
                accessibleName: I18n.tr("Next track")
                onClicked: root.player.next()
            }
        }
    }

    Item {
        width: parent.width
        height: seek.height
        visible: root.player !== null
        Text {
            id: elapsed
            anchors.verticalCenter: parent.verticalCenter
            text: Media.length > 0 ? Format.mmss(Media.position) : I18n.tr("Live")
            color: Theme.textDim
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.features: Theme.tabularNumberFeatures
        }
        LineSlider {
            id: seek
            objectName: "islandSeek"
            visible: Media.length > 0
            enabled: root.seekable
            anchors.left: elapsed.right
            anchors.right: remaining.left
            anchors.margins: Theme.px(12)
            value: Media.progress
            drawFill: false
            // Lay out the wave only when the player resizes. Seeking moves
            // the clip, never the path or its control points.
            Item {
                height: parent.height
                width: seek.fillWidth
                clip: true
                Shape {
                    width: seek.width
                    height: parent.height
                    preferredRendererType: Shape.CurveRenderer
                    ShapePath {
                        strokeColor: seek.enabled ? Theme.textHi : Theme.textDisabled
                        strokeWidth: Theme.px(3)
                        fillColor: "transparent"
                        capStyle: ShapePath.RoundCap
                        PathSvg {
                            path: "M0 " + seek.height / 2 + " " + "c 4 6 7 6 11 0 s 7 -6 11 0 ".repeat(Math.max(0, Math.ceil(seek.width / 22)))
                        }
                    }
                }
            }
            step: Media.length > 0 ? 10 / Media.length : 0
            accessibleName: I18n.tr("Seek")
            onMoved: fraction => Media.seek(fraction * Media.length)
        }
        Text {
            id: remaining
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: Media.length > 0 ? "−" + Format.mmss(Math.max(0, Media.length - Media.position)) : ""
            color: Theme.textDim
            font: elapsed.font
        }
    }
}
