pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "../Common"

// One virtualized grid for local files and Wallhaven results. Enter selects;
// the containing picker decides whether to preview or immediately apply it.
//
// Marks (2026-11-24 review): the previewed picture wears the selected tile's
// 2 px accent border, the wallpaper in use an accent check, and keyboard
// focus only the shared ring, inside the border with a concentric corner.
GridView {
    id: root
    property var items: []
    property string selectedKey: ""
    property bool online: false
    signal selected(var item)
    readonly property int gap: Theme.controlGap
    readonly property int columnCount: width >= 300 ? 3 : width >= 190 ? 2 : 1
    // The last picture in a row ends on the view's own edge.
    cellWidth: Math.floor((width + gap) / columnCount)
    rightMargin: -gap
    // Rows share the viewport out whole: the 16:10 height a cell would like,
    // stretched or squeezed (the thumbnails crop to fit) so the rows at rest
    // end on the view's edge. A third row cut through its middle read as a
    // broken layout (2026-11 council review); the "Show more" or page edge
    // below already says there is more.
    readonly property int naturalCellHeight: Math.floor((cellWidth - gap) * 10 / 16) + gap
    readonly property int wholeRows: Math.max(1, Math.round(height / Math.max(1, naturalCellHeight)))
    // Rounded up: the gap under the last row takes what that is too much.
    cellHeight: height >= naturalCellHeight ? Math.ceil(height / wholeRows) : naturalCellHeight
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    model: ScriptModel { values: root.items }
    currentIndex: 0

    function focusItem(index) {
        const next = Math.max(0, Math.min(count - 1, index));
        positionViewAtIndex(next, GridView.Contain);
        const item = itemAtIndex(next);
        if (item)
            item.forceActiveFocus();
        currentIndex = next;
        if (!item)
            Qt.callLater(() => { if (root.currentItem) root.currentItem.forceActiveFocus(); });
    }

    delegate: Item {
        id: cell
        required property var modelData
        required property int index
        readonly property string key: modelData.id || modelData.path
        readonly property string resolution: modelData.width > 0
            ? modelData.width + " × " + modelData.height : modelData.label
        readonly property bool chosen: root.selectedKey === key
        readonly property bool inUse: (modelData.fileName || "") !== "" && modelData.fileName === Settings.wall
        readonly property bool downloading: root.online && OnlineWallpapers.downloadingId === modelData.id
        width: root.cellWidth
        height: root.cellHeight
        activeFocusOnTab: index === root.currentIndex
        Accessible.role: Accessible.Button
        Accessible.name: I18n.format("Select wallpaper %1", [modelData.label || modelData.fileName])
        Accessible.selected: chosen
        Accessible.description: inUse ? I18n.tr("In use") : ""
        Accessible.onPressAction: activate()
        function activate() {
            root.currentIndex = index;
            root.selected(modelData);
        }
        Component.onCompleted: { if (!root.online) Wallpaper.requestThumbnail(modelData.path); }
        Keys.onPressed: event => {
            let next = -1;
            if (event.key === Qt.Key_Left) next = index - 1;
            else if (event.key === Qt.Key_Right) next = index + 1;
            else if (event.key === Qt.Key_Up) next = index - root.columnCount;
            else if (event.key === Qt.Key_Down) next = index + root.columnCount;
            else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                activate(); event.accepted = true; return;
            }
            if (next >= 0 && next < root.count) {
                root.focusItem(next);
                event.accepted = true;
            }
        }
        PreviewFrame {
            id: tile
            anchors.fill: parent
            anchors.rightMargin: root.gap
            anchors.bottomMargin: root.gap
            radius: Theme.controlRowRadius
            color: Theme.controlTile
            surround: Theme.background
            outline: Settings.highContrast ? Theme.textMid : Theme.cardEdge
            Image {
                anchors.fill: parent
                source: root.online ? cell.modelData.thumb : Wallpaper.thumbnailFor(cell.modelData.path)
                asynchronous: true
                fillMode: Image.PreserveAspectCrop
                sourceSize.width: 360
            }
            // The size or name badge shows whole or not at all: an elided
            // "256…440" reads as a different size. The preview names it too.
            Rectangle {
                id: badgeBox
                anchors.left: parent.left
                anchors.leftMargin: 6
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 6
                visible: width <= parent.width - 12 && height <= parent.height - 12
                width: badge.implicitWidth + 10
                height: badge.implicitHeight + 6
                radius: Theme.concentricRadius(tile.radius, 6)
                color: Qt.rgba(0, 0, 0, 0.65)
                Text {
                    id: badge
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    text: cell.resolution
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    color: "#ffffff"
                }
            }
            // Micro accent palette dots when the tile already carries extracted colours.
            Rectangle {
                id: paletteDots
                readonly property var dots: (cell.modelData && (Array.isArray(cell.modelData.colors) || cell.modelData.colors instanceof Array))
                    ? cell.modelData.colors.slice(0, 4) : []
                visible: dots.length > 0 && width + badgeBox.width + 18 <= parent.width
                anchors.right: parent.right
                anchors.rightMargin: 6
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 6
                height: 14
                width: dotRow.implicitWidth + 8
                radius: 7
                color: Qt.rgba(0, 0, 0, 0.58)

                Row {
                    id: dotRow
                    anchors.centerIn: parent
                    spacing: 3

                    Repeater {
                        model: paletteDots.dots
                        Rectangle {
                            required property string modelData
                            width: 7
                            height: 7
                            radius: 3.5
                            color: modelData
                        }
                    }
                }
            }
            // The wallpaper in use, wherever the preview is.
            Rectangle {
                visible: cell.inUse
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 6
                width: 18; height: 18; radius: 9
                color: Theme.accent
                Sym { anchors.centerIn: parent; name: "check"; size: Theme.iconSmall; color: Theme.accentFg }
            }
            Rectangle {
                visible: cell.downloading
                anchors.left: parent.left
                anchors.bottom: parent.bottom
                height: 4
                width: parent.width * OnlineWallpapers.downloadProgress / 100
                color: Theme.accent
            }
            // The previewed picture's ring.
            Rectangle {
                z: 2
                anchors.fill: parent
                radius: tile.radius
                color: "transparent"
                visible: cell.chosen
                border.width: Theme.selectedBorderWidth
                border.color: Theme.selectedMark
            }
            Rectangle {
                id: focusRing
                z: 2
                readonly property int inset: cell.chosen ? Theme.selectedBorderWidth + 1 : 0
                anchors.fill: parent
                anchors.margins: inset
                radius: Theme.concentricRadius(tile.radius, inset)
                color: "transparent"
                visible: border.width > 0
                border.width: Theme.focusWidth(cell.activeFocus)
                border.color: Theme.focusRing
            }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: { cell.forceActiveFocus(); cell.activate(); }
            }
        }
    }
}
