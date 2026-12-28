import QtQuick
import "../../Common"

// What a player plays, filling a tile: its cover, grey while it is paused, as
// the menubar's is, or its own mark in the dusk where there is none. The foot
// is always dark enough for what is written on it.
Item {
    id: root

    property var player: null
    property real markSize: Theme.scaled(48)
    // How far down the tile the dark begins, and where it is nearly full.
    property real shadeFrom: 0.28
    property real shadeTo: 0.74
    // How dark it is at the very top, for a tile with words there too.
    property real shadeTop: 0.10
    readonly property bool hasCover: art.hasArt
    // The colour the cover is remembered by.
    readonly property color colour: hasCover ? cover.colour : Theme.accent

    CoverColour {
        id: cover
        source: root.player ? root.player.trackArtUrl || "" : ""
        fallback: Theme.accent
    }

    Rectangle {
        anchors.fill: parent
        radius: Theme.controlTileRadius
        visible: !root.hasCover
        gradient: Gradient {
            GradientStop { position: 0; color: Qt.tint("#2c2a45", Theme.accentAlpha(0.34)) }
            GradientStop { position: 1; color: "#14121f" }
        }
    }

    MediaArt {
        id: art
        anchors.fill: parent
        radius: Theme.controlTileRadius
        player: root.player
        tile: false
        visible: hasArt
        dimmed: root.player !== null && !root.player.isPlaying
    }

    MediaArt {
        visible: !root.hasCover
        anchors.horizontalCenter: parent.horizontalCenter
        y: Math.round(parent.height * 0.17)
        width: root.markSize
        height: root.markSize
        player: root.player
        markOnly: true
        tile: false
        markColor: "#ffffff"
    }

    Rectangle {
        anchors.fill: parent
        radius: Theme.controlTileRadius
        gradient: Gradient {
            GradientStop { position: 0; color: Qt.rgba(0.04, 0.02, 0.09, root.shadeTop) }
            GradientStop { position: 0.2; color: Qt.rgba(0.04, 0.02, 0.09, 0.10) }
            GradientStop { position: root.shadeFrom; color: Qt.rgba(0.04, 0.02, 0.09, 0.10) }
            GradientStop { position: root.shadeTo; color: Qt.rgba(0.04, 0.02, 0.09, 0.76) }
            GradientStop { position: 1; color: Qt.rgba(0.04, 0.02, 0.09, 0.84) }
        }
    }
}
