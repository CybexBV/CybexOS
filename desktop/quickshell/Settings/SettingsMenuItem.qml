import QtQuick
import QtQuick.Controls as Controls
import "../Common"

// One entry of a SettingsMenu. `danger` is for one that takes something away.
// A hidden one takes no room.
Controls.MenuItem {
    id: root

    property bool danger: false

    height: visible ? implicitHeight : 0
    leftPadding: Theme.scaled(10)
    rightPadding: Theme.scaled(10)
    topPadding: Theme.scaled(6)
    bottomPadding: Theme.scaled(6)
    Accessible.name: text

    contentItem: Text {
        text: root.text
        textFormat: Text.PlainText
        elide: Text.ElideRight
        verticalAlignment: Text.AlignVCenter
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.control
        color: !root.enabled ? Theme.textDisabled : root.danger ? Theme.redText : Theme.textHi
    }
    background: Rectangle {
        implicitHeight: Theme.scaled(30)
        radius: Theme.concentricRadius(Theme.controlMarkRadius, Theme.scaled(4))
        color: root.highlighted ? Theme.controlTileHover : "transparent"
        border.width: Theme.focusWidth(root.activeFocus)
        border.color: Theme.focusRing
    }
}
