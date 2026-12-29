pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// Keep both names readable on a long track. The title may use any room a
// short artist leaves it, and vice versa. A new song slides into the same row.
Item {
    id: root

    signal visit()
    readonly property var song: IslandEvents.track
    readonly property real gap: Theme.px(8)
    readonly property real fixed: art.width + bars.width + Theme.px(48)
        + (artist.text !== "" ? separator.width + 2 * gap : 0)
    readonly property real room: Math.max(0, width - fixed)
    implicitWidth: Math.min(Theme.px(480), fixed + Math.ceil(title.implicitWidth + artist.implicitWidth))
    Accessible.role: Accessible.Button
    Accessible.name: [title.text, artist.text].filter(Boolean).join(" · ")
    Accessible.onPressAction: visit()

    Spring { id: slide; value: 1; to: 1; length: Theme.calm; near: 0.002 }
    onSongChanged: if (visible) slide.release(0, 0)
    Row {
        anchors.centerIn: parent
        opacity: slide.value
        transform: Translate { x: (1 - slide.value) * Theme.px(24) }
        spacing: root.gap

        MediaArt {
            id: art
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(root.height - Theme.px(6), Theme.px(26))
            height: width
            radius: Theme.px(6)
            player: root.visible ? Media.player : null
            markColor: Theme.barIcon
        }
        Text {
            id: title
            objectName: "islandTitle"
            anchors.verticalCenter: parent.verticalCenter
            text: root.song?.title ?? ""
            textFormat: Text.PlainText
            elide: Text.ElideRight
            width: Math.min(implicitWidth, Math.max(root.room * 0.58, root.room - artist.implicitWidth))
            color: Theme.barTextHi
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.bar
            font.weight: Theme.weightSemibold
        }
        Rectangle {
            id: separator
            visible: artist.text !== ""
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.px(3)
            height: width
            radius: height / 2
            color: Theme.barTextDim
        }
        Text {
            id: artist
            objectName: "islandArtist"
            anchors.verticalCenter: parent.verticalCenter
            text: root.song?.artist ?? ""
            visible: text !== ""
            textFormat: Text.PlainText
            elide: Text.ElideRight
            width: Math.min(implicitWidth, Math.max(0, root.room - title.width))
            color: Theme.barTextMid
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightMedium
        }
        Row {
            id: bars
            anchors.verticalCenter: parent.verticalCenter
            height: Theme.px(18)
            spacing: Theme.px(2)
            FrameAnimation {
                id: beat
                running: root.visible && !Theme.reducedMotion
            }
            Repeater {
                model: 4
                delegate: Rectangle {
                    required property int index
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.px(2.5)
                    height: Theme.px(10) + Theme.px(6) * Math.sin(beat.elapsedTime * (7 + index) + index * 2)
                    radius: width / 2
                    color: Theme.barLightForeground ? "#55df88" : "#09743c"
                }
            }
        }
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
        onClicked: event => {
            if (event.button === Qt.LeftButton)
                root.visit();
            else if (Media.player && Media.player.canTogglePlaying)
                Media.player.togglePlaying();
        }
    }
}
