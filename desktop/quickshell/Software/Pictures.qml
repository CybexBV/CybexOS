pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// An app's first pictures from Flathub: one large, two beside it. Pressing
// one shows them all at the window's size (ScreenshotViewer).
Item {
    id: root

    property var urls: []
    readonly property var shown: urls.slice(0, 3)
    readonly property real gap: Theme.controlGap
    property int loaded: 0
    property int failed: 0

    visible: urls.length > 0
    width: parent ? parent.width : implicitWidth
    implicitHeight: visible ? Math.min(Theme.scaled(260), Math.max(Theme.scaled(185), width * 0.31)) : 0
    height: implicitHeight

    function recount() {
        let ready = 0, broken = 0;
        for (let i = 0; i < tiles.count; i++) {
            const tile = tiles.itemAt(i) as ScreenshotTile;
            if (tile && tile.loaded) ready++;
            if (tile && tile.failed) broken++;
        }
        loaded = ready;
        failed = broken;
    }

    Repeater {
        id: tiles
        model: root.shown
        delegate: ScreenshotTile {
            id: tile
            required property string modelData
            required property int index
            readonly property int count: root.shown.length
            readonly property real major: count >= 3 ? (root.width - root.gap) * 2 / 3
                : count === 2 ? (root.width - root.gap) / 2 : root.width
            objectName: "softwareScreenshot"
            url: modelData
            radius: index === 0 || count < 3 ? Theme.controlTileRadius : Theme.controlMarkRadius
            x: index === 0 ? 0 : major + root.gap
            y: count >= 3 && index === 2 ? (root.height + root.gap) / 2 : 0
            width: index === 0 || count === 2 ? major : root.width - major - root.gap
            height: count >= 3 && index > 0 ? (root.height - root.gap) / 2 : root.height
            onLoadedChanged: root.recount()
            onFailedChanged: root.recount()
            onOpened: Software.viewScreenshots(root.urls, tile.index)
        }
    }
}
