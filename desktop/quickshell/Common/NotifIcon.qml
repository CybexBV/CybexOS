import QtQuick
import "../Popovers/Drawer"
import "Monogram.js" as Monogram
import "NotifHelpers.js" as Helpers
import "NotifOwn.js" as Own
import "NotifSmart.js" as Smart

// A notification's source icon: a bundled brand mark, one of Cybex OS's own
// marks (NotifOwn.js), or the icon Notifs.iconSource resolves (the desktop
// entry's, or a web sender's own local image), and finally the source's
// monogram — its first letter, so two icon-less senders still look different —
// or a warning for critical. The monogram always sits in a well of its own,
// the same tile the launcher and Software draw for an app without an icon
// (Common/Monogram.js): a colour derived from the sender's name, so two
// icon-less senders differ at a glance. `framed` puts an icon in a well too.
Item {
    id: root

    required property var entry
    property int iconSize: 28
    // A typography role, chosen by the caller for the size of its well.
    property int monogramSize: Theme.typography.primary
    // The well's fill. A card that is itself a chip lifts it a step.
    property color wellColor: Theme.chip
    property bool urgent: false
    property bool framed: false
    // An urgent message's icon carries a small red warning.
    property bool badged: false
    // A mark instead of the sender's icon: { glyph, tint }.
    property var mark: null
    property bool primaryFailed: false
    readonly property var own: entry.webOrigin ? null : Own.of(entry.appName || "")
    // A tool that sends a picture (the colour it picked) means that.
    readonly property bool sendsPicture: Smart.localImageUrl(entry.appIcon || entry.image || "") !== ""
    readonly property bool ownFirst: mark !== null || own !== null && !own.icon && !sendsPicture
    readonly property string primarySource: brand.available || ownFirst
        ? "" : Notifs.iconSource(entry)
    readonly property string monogram: Helpers.monogram(entry.displayAppName || entry.appName || "")
    // From what has loaded, not from what is visible: one hides the other.
    readonly property bool drawn: brand.available && brand.status === Image.Ready || image.status === Image.Ready
    readonly property bool showsMark: !drawn && !tile.visible
    readonly property bool showsMonogram: showsMark && !urgent && monogram !== ""
    readonly property var monogramTile: Monogram.tile(entry.displayAppName || entry.appName || "", Theme.dark)

    // Never turn untrusted sender metadata into a network fetch or subprocess:
    // every source here is resolved in process.
    onEntryChanged: primaryFailed = false
    onPrimarySourceChanged: primaryFailed = false

    ControlMark {
        id: tile
        readonly property var shown: root.mark || root.own
        visible: root.ownFirst || !root.drawn && image.status !== Image.Loading
            && (root.own !== null || root.urgent && !root.framed)
        width: root.mark ? Math.round(root.width * 0.9) : root.width
        glyph: shown ? shown.glyph : "warning"
        glyphSize: Math.round(width * (shown && shown.wide ? 0.66 : 0.56))
        tint: root.urgent || !shown ? Own.RED : shown.tint
        on: true
    }

    Rectangle {
        anchors.fill: parent
        visible: !tile.visible
        radius: Theme.chipRadius
        color: root.urgent && (root.framed || root.showsMark) ? Theme.redBgSoft
            : root.showsMonogram ? root.monogramTile.fill
            : root.framed ? root.wellColor
            : "transparent"
        border.width: root.urgent && (root.framed || root.showsMark) ? 1 : 0
        border.color: Theme.redBorder

        BrandIcon {
            id: brand
            anchors.centerIn: parent
            width: root.iconSize
            height: root.iconSize
            name: root.ownFirst ? "" : root.entry.brandIcon || ""
            visible: available && status === Image.Ready
        }

        Image {
            id: image
            anchors.centerIn: parent
            width: root.iconSize
            height: root.iconSize
            source: brand.available || root.primaryFailed ? "" : root.primarySource
            sourceSize: Qt.size(root.iconSize, root.iconSize)
            fillMode: Image.PreserveAspectFit
            asynchronous: true
            visible: !brand.visible && status === Image.Ready
            onStatusChanged: {
                if (status === Image.Error && root.primarySource !== ""
                        && source.toString() === root.primarySource)
                    root.primaryFailed = true;
            }
        }

        Text {
            anchors.centerIn: parent
            visible: root.showsMonogram
            text: root.monogram
            textFormat: Text.PlainText
            font.family: Theme.fontMenu
            font.pixelSize: root.monogramSize
            font.weight: Theme.weightBold
            color: root.monogramTile.ink
        }

        Sym {
            anchors.centerIn: parent
            visible: root.showsMark && !root.showsMonogram
            name: root.urgent ? "warning" : "notifications"
            size: Math.max(Theme.fontCaption, root.iconSize - (root.framed ? 3 : 8))
            color: root.urgent ? Theme.redText : Theme.accentText
        }
    }

    ControlMark {
        visible: root.badged && root.urgent && !tile.visible
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: -Theme.scaled(3)
        width: Theme.scaled(17)
        glyph: "warning"
        glyphSize: Theme.iconTiny
        tint: Own.RED
        on: true
    }
}
