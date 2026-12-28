import QtQuick
import "../../Common"

// A button on a panel's first line: a tile of its own with a glyph.
DrawerIconButton {
    // What it opened is out.
    property bool held: false

    anchors.verticalCenter: parent ? parent.verticalCenter : undefined
    width: Theme.scaled(34)
    height: width
    radius: Theme.controlMarkRadius
    glyphSize: Theme.scaled(16, Theme.typeScale)
    color: held ? Theme.controlTileHover : Theme.controlTile
    tint: held ? Theme.textHi : Theme.textMid
}
