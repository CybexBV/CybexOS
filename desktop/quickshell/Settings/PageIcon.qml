import QtQuick
import "../Common"
import "../Common/PageColours.js" as PageColours

// Keep each destination recognisable in the sidebar and in search results.
// White outlines on the darker end of each colour, even in a light theme.
Rectangle {
    id: tile
    required property string pageId
    required property string glyph
    readonly property color ink: PageColours.of(pageId)

    implicitWidth: Theme.scaled(20, Theme.typeScale)
    implicitHeight: width
    radius: Math.round(width * 0.28)
    gradient: Gradient {
        GradientStop { position: 0; color: Settings.highContrast ? Theme.textHi : Qt.lighter(tile.ink, 1.16) }
        GradientStop { position: 1; color: Settings.highContrast ? Theme.textHi : tile.ink }
    }
    border.width: 1
    border.color: Theme.hairlineSoft
    Sym {
        anchors.centerIn: parent
        size: Math.round(tile.width * 0.72)
        name: tile.glyph
        color: Settings.highContrast ? Theme.background : "white"
    }
}
