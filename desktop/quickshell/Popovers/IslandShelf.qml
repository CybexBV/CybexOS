pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import "../Common/SysInfoHelpers.js" as Units
import "../Common"
import "../Common/ShelfHelpers.js" as Helpers

// Files at hand: dropped on the island in one place and dragged out of it in
// another, with the screenshots of today beside them. On wide screens a click previews one; the
// handle beside the title takes them all along.
Surface {
    id: root

    padding: Theme.px(20)
    spacing: Theme.px(12)
    readonly property bool wide: Island.active && width >= Theme.px(620) && Shelf.count > 0 && availableHeight >= Theme.px(350)
    implicitWidth: Island.active && availableWidth > 0 ? availableWidth : Math.min(availableWidth || Theme.px(500), Theme.px(500))
    // A single batch while open, with no change to the stored file list.
    readonly property var paths: visible && wide ? Shelf.items.map(item => item.path) : []
    property var metadata: ({})
    onPathsChanged: Qt.callLater(describe)
    function describe() {
        if (inspector.running || !paths.length)
            return;
        inspector.batch = JSON.stringify(paths);
        inspector.command = ["python3", "-B", Quickshell.shellDir + "/scripts/shelf-actions.py", "details"].concat(paths);
        inspector.running = true;
    }
    Process {
        id: inspector
        property string batch: ""
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.metadata = JSON.parse(text);
                } catch (error) {
                    root.metadata = {};
                }
            }
        }
        onRunningChanged: if (!running && batch !== JSON.stringify(root.paths)) Qt.callLater(root.describe)
    }
    // Something hangs over it, about to be dropped.
    readonly property bool offered: Shelf.offered

    // Nobody hears the end of a drag whose page is gone, and the island waits
    // for it before it watches for clicks beside it again.
    Component.onDestruction: Shelf.dragging = false

    // Dropped somewhere, or let go over nothing: then it stays open.
    function landed(item, action) {
        item.Drag.active = false;
        Shelf.dragging = false;
        if (action !== Qt.IgnoreAction)
            Popouts.close();
    }

    readonly property int columns: wide ? 1 : 4
    readonly property real tile: Math.floor((width - 2 * padding - (columns - 1) * Theme.px(10)) / columns)
    onVisibleChanged: if (visible) Shelf.check()
    Component.onCompleted: if (visible) Shelf.check()

    PopoverHeader {
        id: header
        glyph: "inbox"
        title: I18n.tr("Shelf")
        detail: !root.wide ? "" : Shelf.count === 1 ? I18n.tr("1 file") : I18n.format("%1 files", [Shelf.count])
        ActionButton {
            objectName: "shelfClear"
            visible: Shelf.count > 0
            label: I18n.tr("Clear")
            onTriggered: Shelf.clear()
        }
        Rectangle {
            id: all
            objectName: "shelfAll"
            visible: Shelf.count > 1
            width: allText.implicitWidth + Theme.px(24)
            height: Theme.inlineActionHeight
            radius: Theme.chipRadius
            color: allArea.containsMouse ? Theme.hoverFillStrong : Theme.hoverFill
            border.width: Theme.cardEdgeWidth
            border.color: Theme.cardEdge
            Text {
                id: allText
                anchors.centerIn: parent
                text: I18n.tr("Drag all")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.control
                font.weight: Theme.weightSemibold
                color: Theme.textLow
            }
            MouseArea {
                id: allArea
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.NoButton
                cursorShape: Qt.OpenHandCursor
            }
            Drag.onDragFinished: action => root.landed(all, action)
            FileCarry {
                piece: all
                paths: Shelf.items.map(item => item.path)
            }
        }
    }

    // Empty: what it is for.
    Item {
        visible: Shelf.count === 0
        width: parent.width
        height: Theme.px(118)
        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeColor: root.offered ? Theme.accent : Theme.stroke
                strokeWidth: 1.5
                strokeStyle: ShapePath.DashLine
                dashPattern: [4, 4]
                fillColor: root.offered ? Theme.hoverFill : "transparent"
                PathRectangle {
                    x: 1
                    y: 1
                    width: root.width - 2 * root.padding - 2
                    height: Theme.px(116)
                    radius: Theme.px(14)
                }
            }
        }
        Column {
            anchors.centerIn: parent
            width: parent.width - Theme.px(40)
            spacing: Theme.px(4)
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: root.offered ? I18n.tr("Let go to put it here") : I18n.tr("Drop files on the island")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightSemibold
                color: Theme.textHi
            }
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: Settings.islandShots ? I18n.tr("Drag them out again in another window. New screenshots land here too.")
                    : I18n.tr("Drag them out again in another window.")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textMid
            }
        }
    }

    IslandPanes {
        split: root.wide
        leading: Column {
            width: parent.width
            visible: Shelf.count > 0
            spacing: Theme.px(10)
            Text {
                visible: root.wide
                width: parent.width
                text: I18n.tr("Ctrl-click files to put them in one ZIP.")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textMid
                wrapMode: Text.Wrap
            }
            Item {
                visible: Shelf.count > 0
                width: parent.width
                height: root.wide ? Math.max(1, Math.min(Theme.px(310), root.availableHeight - header.height - 2 * root.padding - Theme.px(60))) : Math.min(grid.implicitHeight, Theme.px(330), Math.max(1, root.availableHeight
                    - 2 * (root.padding + root.spacing) - header.height - actions.height))
                Flickable {
                    id: scroll
                    anchors.fill: parent
                    contentHeight: grid.implicitHeight
                    interactive: contentHeight > height
                    boundsBehavior: Flickable.StopAtBounds
                    clip: interactive
                    Connections {
                        target: Shelf
                        function onItemsChanged() { scroll.contentY = 0; }
                    }
                    Grid {
                        id: grid
                        columns: root.columns
                        spacing: root.wide ? Theme.px(5) : Theme.px(10)
                        Repeater {
                            model: Shelf.items
                            delegate: File {}
                        }
                    }
                }
                ScrollChrome {
                    anchors.fill: parent
                    target: scroll
                    edgeColor: root.surfaceColor
                }
                Rectangle {
                    anchors.fill: parent
                    anchors.margins: -Theme.px(6)
                    visible: root.offered
                    radius: Theme.px(14)
                    color: "transparent"
                    border.width: 2
                    border.color: Theme.accent
                }
            }
        }

        trailing: Column {
            width: parent.width
            spacing: Theme.px(10)
            Rectangle {
                visible: root.wide
                width: parent.width
                height: Math.max(Theme.px(80), Math.min(Theme.px(225),
                    root.availableHeight - 2 * root.padding - header.height - actions.height - Theme.px(36)))
                radius: Theme.px(12)
                color: Theme.tile
                Image {
                    id: full
                    objectName: "shelfDetail"
                    anchors.fill: parent
                    anchors.margins: Theme.px(4)
                    source: root.wide && Helpers.image(actions.path) && !Shelf.folders[actions.path]
                        ? Helpers.uri(actions.path) : ""
                    sourceSize: Qt.size(Theme.px(900), Theme.px(500))
                    fillMode: Image.PreserveAspectFit
                    asynchronous: true
                    cache: false
                    mipmap: true
                }
                Sym {
                    anchors.centerIn: parent
                    visible: full.status !== Image.Ready
                    name: Helpers.glyph(actions.path, Shelf.folders[actions.path] === true)
                    size: Theme.type(54)
                    color: Island.appAccent
                }
                IconButton {
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.margins: Theme.px(8)
                    symbol: "open_in_new"
                    accessibleName: I18n.tr("Open file")
                    color: Theme.popoutSurface
                    onTriggered: {
                        Shelf.open(actions.path);
                        Popouts.close();
                    }
                }
            }
            IslandShelfActions {
                id: actions
                width: parent.width
            }
        }
    }

    component File: Rectangle {
        id: tile
        required property var modelData
        required property int index
        readonly property string path: modelData.path
        readonly property bool picture: Helpers.image(path) && !Shelf.folders[path]
        readonly property bool chosen: Shelf.selection.includes(path)
        objectName: "shelfFile" + index
        width: root.wide ? scroll.width : root.tile
        height: root.wide ? Theme.px(58) : Math.round(width * 0.92)
        radius: Theme.px(11)
        color: chosen ? Theme.selectedFill : area.containsMouse ? Theme.hoverFillStrong : Theme.tile
        border.width: Theme.focusWidth(activeFocus) || (chosen ? 1 : Theme.cardEdgeWidth)
        border.color: activeFocus ? Theme.focusRing : chosen ? Theme.selectedMark : Theme.cardEdge
        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: Helpers.name(path)
        Accessible.description: I18n.tr("Open, or drag it to another window")
        Accessible.onPressAction: open()
        function open() {
            Shelf.open(path);
            Popouts.close();
        }
        Keys.onPressed: event => {
            if (event.key === Qt.Key_Menu || event.key === Qt.Key_Space) {
                Shelf.select(path, !!(event.modifiers & Qt.ControlModifier));
                event.accepted = true;
            } else if ([Qt.Key_Return, Qt.Key_Enter].includes(event.key)) {
                open();
                event.accepted = true;
            } else if (event.key === Qt.Key_Delete) {
                Shelf.remove(path);
                event.accepted = true;
            }
        }
        Drag.onDragFinished: action => root.landed(tile, action)

        Item {
            id: face
            anchors.left: parent.left
            anchors.right: root.wide ? undefined : parent.right
            width: Theme.px(62)
            anchors.top: parent.top
            anchors.bottom: root.wide ? parent.bottom : words.top
            anchors.margins: Theme.px(6)
            anchors.bottomMargin: Theme.px(3)
            Image {
                id: preview
                objectName: "shelfPreview" + tile.index
                anchors.fill: parent
                visible: status === Image.Ready
                source: tile.picture ? Helpers.uri(tile.path) : ""
                sourceSize: Qt.size(Theme.px(240), 0)
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                cache: false
                mipmap: true
            }
            Sym {
                visible: !preview.visible
                anchors.centerIn: parent
                name: Helpers.glyph(tile.path, Shelf.folders[tile.path] === true)
                size: Theme.type(30)
                color: Theme.textMid
            }
        }
        Text {
            id: words
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: Theme.px(7)
            anchors.leftMargin: root.wide ? Theme.px(78) : Theme.px(7)
            anchors.rightMargin: root.wide ? Theme.px(31) : Theme.px(7)
            anchors.bottomMargin: root.wide ? (parent.height - height) / 2 + (facts.visible ? Theme.px(10) : 0) : Theme.px(7)
            text: Helpers.name(tile.path)
            textFormat: Text.PlainText
            elide: Text.ElideMiddle
            horizontalAlignment: root.wide ? Text.AlignLeft : Text.AlignHCenter
            font.family: Theme.fontMenu
            font.pixelSize: root.wide ? Theme.typography.secondary : Theme.typography.metadata
            color: Theme.textMid
        }
        Text {
            id: facts
            objectName: "shelfFacts" + tile.index
            readonly property var info: root.metadata[tile.path]
            visible: root.wide && text !== ""
            anchors.left: words.left
            anchors.right: words.right
            anchors.top: words.bottom
            anchors.topMargin: Theme.px(3)
            text: info?.bytes !== undefined ? [info.dimensions, Units.formatStorageBytes(info.bytes)].filter(Boolean).join(" · ") : ""
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
            color: Theme.textMid
        }
        MouseArea {
            id: area
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onDoubleClicked: mouse => {
                if (root.wide && mouse.button === Qt.LeftButton && !(mouse.modifiers & Qt.ControlModifier))
                    tile.open();
            }
            onClicked: mouse => {
                if (root.wide || mouse.modifiers & Qt.ControlModifier || mouse.button === Qt.RightButton)
                    Shelf.select(tile.path, !!(mouse.modifiers & Qt.ControlModifier));
                else
                    tile.open();
            }
        }
        IconButton {
            objectName: "shelfSelect" + tile.index
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.margins: Theme.px(3)
            controlSize: Theme.px(22)
            symbol: tile.chosen ? "check" : "more_horiz"
            color: tile.chosen ? Theme.accent : Theme.popoutSurface
            tint: tile.chosen ? Theme.textOnAccent : Theme.textHi
            accessibleName: I18n.format("Actions for %1", [Helpers.name(tile.path)])
            accessibleDescription: I18n.tr("Ctrl-click files to put them in one ZIP.")
            onTriggered: Shelf.select(tile.path, false)
        }
        IconButton {
            objectName: "shelfRemove" + tile.index
            visible: root.wide || area.containsMouse || hovering.hovered || activeFocus
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Theme.px(3)
            controlSize: Theme.px(22)
            symbol: "close"
            color: Theme.popoutSurface
            accessibleName: I18n.format("Take %1 off the shelf", [Helpers.name(tile.path)])
            onTriggered: Shelf.remove(tile.path)
            HoverHandler { id: hovering }
        }
        FileCarry {
            piece: tile
            paths: [tile.path]
        }
    }
}
