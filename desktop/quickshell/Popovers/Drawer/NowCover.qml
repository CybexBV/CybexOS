import QtQuick
import "../../Common"

// The picture behind what is playing, across the top of the Control Center
// (Surface's backdrop clips it to the panel's corners): the cover, or a plain
// dark band with the player's own mark. Its foot is always dark enough for the
// white words on it, in both modes.
Item {
    id: root

    readonly property var player: Media.player
    readonly property bool hasCover: art.status === Image.Ready

    Rectangle {
        anchors.fill: parent
        color: "#141416"
    }

    MediaArt {
        visible: !root.hasCover
        anchors.right: parent.right
        anchors.rightMargin: Theme.px(24)
        y: Theme.px(20)
        width: Theme.px(64)
        height: width
        player: root.player
        markOnly: true
        tile: false
        markColor: Qt.rgba(1, 1, 1, 0.4)
    }

    Image {
        id: art
        anchors.fill: parent
        source: root.player ? root.player.trackArtUrl || "" : ""
        fillMode: Image.PreserveAspectCrop
        sourceSize.width: Math.max(16, Math.round(root.width * 2))
        asynchronous: true
        smooth: true
        mipmap: true
        opacity: root.hasCover ? 1 : 0

        Behavior on opacity {
            NumberAnimation { duration: Theme.surfaceDuration }
        }
    }

    Rectangle {
        anchors.fill: parent
        visible: root.hasCover
        gradient: Gradient {
            GradientStop { position: 0; color: Qt.rgba(6 / 255, 6 / 255, 14 / 255, 0.34) }
            GradientStop { position: 0.38; color: Qt.rgba(6 / 255, 6 / 255, 14 / 255, 0.28) }
            GradientStop { position: 1; color: Qt.rgba(6 / 255, 6 / 255, 14 / 255, 0.88) }
        }
    }
}
