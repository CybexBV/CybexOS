import QtQuick
import "../../Common"

// The stage with nothing on it. Only reachable when a player quits while the
// panel is open: the menubar's chip hides itself when there is nothing to
// show.
Rectangle {
    id: root

    radius: Theme.controlTileRadius
    color: Theme.controlTile
    border.width: Theme.cardEdgeWidth
    border.color: Theme.cardEdge
    Accessible.role: Accessible.StaticText
    Accessible.name: heading.text
    Accessible.description: hint.text

    Column {
        anchors.centerIn: parent
        width: parent.width - Theme.scaled(48)
        spacing: Theme.scaled(4)

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            width: Theme.scaled(54)
            height: width
            radius: width / 2
            color: Theme.chipHover

            Sym {
                anchors.centerIn: parent
                name: "music_note"
                size: Theme.iconHero
                color: Theme.textMid
            }
        }

        Item { width: 1; height: Theme.scaled(6) }

        Text {
            id: heading
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: I18n.tr("Nothing playing")
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.title
            font.weight: Theme.weightSemibold
            color: Theme.textHi
            Accessible.ignored: true
        }

        Text {
            id: hint
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: I18n.tr("Start music or a video, and it shows up here.")
            wrapMode: Text.Wrap
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textMid
            Accessible.ignored: true
        }
    }
}
