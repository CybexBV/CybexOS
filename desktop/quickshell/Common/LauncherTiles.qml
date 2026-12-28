pragma ComponentBehavior: Bound
import QtQuick
import "LauncherNavigation.js" as Navigation

// The launcher's grids: the apps, and the emoji. A list of lines, each up to
// `columns` tiles wide with its group's heading over the first, so thousands
// of tiles cost no more than the few lines in view. The view keeps the
// selection; this draws it and says what the pointer did.
Item {
    id: root

    property var items: []
    property int columns: 6
    property int selected: 0
    property real gap: Theme.scaled(7)
    property real lineGap: 0
    property real headingHeight: Theme.scaled(31)
    // Whether the view is on screen, which is when its marks may move.
    property bool live: false
    // What a group is called, and the keys at the end of its heading.
    required property var headingOf
    property var keysOf: () => []
    // How tall a group's tiles are.
    required property var heightOf
    // One tile. It has an `entry` and a `selected`, which are set here.
    required property Component tile

    signal hovered(int index)
    signal pressed(int index, bool other)
    signal menuAsked(int index)

    readonly property var lines: Navigation.tileLines(items, columns)
    readonly property int line: Navigation.lineOf(lines, selected)
    readonly property real tileWidth: Math.floor((width - gap * (columns - 1)) / columns)
    readonly property alias view: list

    function reveal(): void {
        if (lines.length === 0)
            return;
        // The property may still name the line before this one.
        const line = Navigation.lineOf(lines, selected);
        // A line brings its heading along, which is part of it.
        list.positionViewAtIndex(line, ListView.Contain);
        // And stays clear of the fade at the bottom.
        const item = list.itemAtIndex(line);
        const over = item ? item.y + item.height + chrome.fadeSize * 0.7 - list.contentY - list.height : 0;
        if (over > 0)
            list.contentY = Math.min(list.contentY + over, Math.max(list.originY, list.originY + list.contentHeight - list.height));
    }

    function toStart(): void {
        list.positionViewAtBeginning();
    }

    // Puts a group's heading at the top.
    function toLine(index): void {
        list.positionViewAtIndex(index, ListView.Beginning);
    }

    // The tile at `index`, for a window to grow out of; null out of view.
    function tileAt(index): var {
        const at = Navigation.lineOf(lines, index);
        const item = list.itemAtIndex(at) as Line;
        return item ? item.tileAt(index - lines[at].first) : null;
    }

    onSelectedChanged: reveal()

    // The selection glides from tile to tile, as the list's lens does.
    readonly property Line current: list.currentItem as Line
    Spring {
        id: lensX
        live: root.live && Theme.opticalEffects
        length: Theme.quick
        to: (root.selected - (root.lines[root.line] || { first: 0 }).first) * (root.tileWidth + root.gap)
    }
    Spring {
        id: lensY
        live: root.live && Theme.opticalEffects
        length: Theme.quick
        to: root.current ? root.current.y + root.current.headingSpace : 0
    }

    ListView {
        id: list

        anchors.fill: parent
        clip: true
        model: root.lines
        reuseItems: true
        currentIndex: root.line
        highlightFollowsCurrentItem: false
        interactive: contentHeight > height
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        cacheBuffer: Math.max(0, Math.round(height / 2))

        Rectangle {
            id: lens

            parent: list.contentItem
            z: -1
            visible: root.items.length > 0 && root.current !== null
            x: lensX.value
            y: lensY.value
            width: root.tileWidth
            height: root.current ? root.current.tileHeight : 0
            radius: Theme.concentricRadius(Theme.controlTileRadius, 2)
            color: Theme.controlTileHover
            border.width: Theme.launcherChosenEdge
            border.color: Theme.launcherChosenInk
        }

        delegate: Line {}
    }

    component Line: Item {
        id: lineItem

        required property var modelData
        readonly property real headingSpace: modelData.heading ? root.headingHeight : 0
        readonly property real tileHeight: root.heightOf(modelData.section)

        function tileAt(place): var {
            const loader = tiles.itemAt(place) as Loader;
            return loader ? loader.item : null;
        }

        width: list.width
        height: headingSpace + tileHeight + root.lineGap

        LauncherHeading {
            visible: lineItem.modelData.heading
            width: parent.width
            height: root.headingHeight
            text: lineItem.modelData.heading ? root.headingOf(root.items[lineItem.modelData.first]) : ""
            keys: lineItem.modelData.heading ? root.keysOf(lineItem.modelData.section) : []
        }

        Repeater {
            id: tiles
            model: lineItem.modelData.count

            delegate: Loader {
                id: slot

                required property int index
                readonly property int place: lineItem.modelData.first + index
                readonly property var entry: root.items[place] || null

                x: index * (root.tileWidth + root.gap)
                y: lineItem.headingSpace
                width: root.tileWidth
                height: lineItem.tileHeight
                sourceComponent: root.tile

                Binding { target: slot.item; property: "entry"; value: slot.entry; when: slot.item && slot.entry !== null }
                Binding { target: slot.item; property: "selected"; value: slot.place === root.selected; when: slot.item }

                Accessible.role: Accessible.ListItem
                Accessible.name: entry ? entry.title : ""
                Accessible.selected: place === root.selected
                Accessible.onPressAction: root.pressed(place, false)

                MouseArea {
                    anchors.fill: parent
                    z: 1
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    // Only a pointer that moves chooses. Tiles that scroll
                    // under a resting one don't take the selection along.
                    onPositionChanged: mouse => {
                        if (gate.moved(this, mouse))
                            root.hovered(slot.place);
                    }
                    onClicked: mouse => {
                        if (mouse.button === Qt.RightButton)
                            root.menuAsked(slot.place);
                        else
                            root.pressed(slot.place, (mouse.modifiers & Qt.ShiftModifier) !== 0);
                    }
                }
            }
        }
    }

    LauncherPointerGate {
        id: gate
        frame: root
    }

    ScrollChrome {
        id: chrome
        anchors.fill: parent
        // Its thumb runs beside the tiles, in the card's own margin.
        anchors.rightMargin: -Theme.scaled(8)
        target: list
        fadeSize: Theme.scaled(30)
    }
}
