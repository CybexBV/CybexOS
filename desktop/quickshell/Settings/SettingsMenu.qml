import QtQuick
import QtQuick.Controls as Controls
import "../Common"

// What a ⋯ button or a right click offers, drawn as the list of a dropdown.
// Its entries are SettingsMenuItems.
Controls.Menu {
    popupType: Controls.Popup.Item
    focus: true
    padding: Theme.scaled(4)
    margins: Theme.scaled(8)

    background: Rectangle {
        implicitWidth: Theme.scaled(190, Theme.typeScale)
        radius: Theme.controlMarkRadius
        // Not glass: nothing blurs the page under it.
        color: Theme.menuBg
        border.width: 1
        border.color: Settings.highContrast ? Theme.textMid : Theme.cardEdge
    }
}
