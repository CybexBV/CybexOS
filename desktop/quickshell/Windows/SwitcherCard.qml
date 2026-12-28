import QtQuick
import Quickshell
import Quickshell.Widgets
import "../Common"

// One window in the switcher: its picture, and under it its app, its title and
// the workspace it is on. The tile and the edge of the chosen one glide from
// card to card, so they are the switcher's (WindowSwitcherWindow.qml).
Item {
    id: root

    // One of WindowSwitcher.items.
    required property var modelData
    required property int index
    // Asks for the window's picture, and keeps it up to date.
    property bool pictured: false
    property bool live: false
    property alias pictureHeight: picture.height
    property real padding: Theme.scaled(6)

    readonly property var entry: DesktopEntries.heuristicLookup(modelData.appClass)
    readonly property string icon: entry && entry.icon ? Icons.path(entry.icon) : ""

    objectName: "card-" + modelData.address
    Accessible.role: Accessible.ListItem
    Accessible.name: I18n.format("%1, workspace %2", [modelData.title, modelData.workspaceLabel])
    Accessible.selected: WindowSwitcher.selectedIndex === index

    WindowPicture {
        id: picture
        x: root.padding
        y: root.padding
        width: root.width - root.padding * 2
        radius: Theme.concentricRadius(Theme.controlTileRadius, root.padding)
        fills: true
        toplevel: root.pictured && !root.modelData.minimized ? root.modelData.toplevel : null
        live: root.live
        icon: root.icon
    }

    Item {
        x: root.padding + Theme.scaled(4)
        width: root.width - x * 2
        anchors.top: picture.bottom
        anchors.bottom: parent.bottom
        anchors.bottomMargin: root.padding - Theme.scaled(1)

        IconImage {
            id: mark
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: Theme.scaled(1)
            implicitSize: Theme.scaled(20)
            source: root.icon
            asynchronous: true
            visible: root.icon !== ""
        }

        Text {
            anchors.left: parent.left
            anchors.leftMargin: mark.visible ? mark.width + Theme.scaled(7) : 0
            anchors.right: place.left
            anchors.rightMargin: Theme.scaled(7)
            anchors.verticalCenter: mark.verticalCenter
            text: root.modelData.title
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightSemibold
            color: Theme.textHi
        }

        Text {
            id: place
            anchors.right: parent.right
            anchors.verticalCenter: mark.verticalCenter
            text: root.modelData.workspaceLabel
            textFormat: Text.PlainText
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
            font.weight: Theme.weightMedium
            font.features: Theme.tabularNumberFeatures
            color: Theme.textDim
        }
    }
}
