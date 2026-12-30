pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/ControlTiles.js" as ControlTiles
import "../Common/SettingsHelpers.js" as SettingsHelpers

// The Control Center's page: the tiles on it and their order, what else it
// shows (with the Island also the widgets from plugins), its button's icon,
// and how the menubar's panels open.
// Tile rows reorder by drag or by the same keyboard grammar the Widgets page
// uses: Space picks up, arrows move, Space drops, Escape cancels.
SettingsPage {
    id: page

    pageReset: true
    resetSection: "control"
    // The full bar has plugin widgets on it; the Island shows them here.
    readonly property bool island: Settings.barStyle === "island"
    readonly property var contentRows: [
        { key: "media", label: I18n.tr("Now playing"),
            description: I18n.tr("The music and its controls, across the top") },
        { key: "sliders", label: I18n.tr("Volume and brightness"),
            description: I18n.tr("The two blocked bars") },
        { key: "tiles", label: I18n.tr("Connections and tiles"),
            description: I18n.tr("Wi-Fi, Bluetooth and the tiles chosen above") },
        { key: "updates", label: I18n.tr("Updates"),
            description: I18n.tr("A system update that waits for you") },
        { key: "processes", label: I18n.tr("Readings"),
            description: I18n.tr("Processor, memory, disk and heat, with the busiest apps behind them") }
    ]
    // Those on it in their order, then the rest.
    readonly property var tiles: {
        const on = Settings.shownTiles;
        return on.concat(SettingsHelpers.CONTROL_TILE_IDS.filter(id => on.indexOf(id) === -1))
            .filter(id => id !== "dictate" || Dictation.available);
    }
    readonly property int tilesOn: tiles.filter(id => Settings.shownTiles.indexOf(id) !== -1).length

    function tileName(id) {
        return I18n.tr(ControlTiles.tile(id).label);
    }

    // ---- tile reorder state ------------------------------------------------
    property int dragIndex: -1
    property int dropIndex: -1
    property real dragY: 0
    property string announcement: ""
    readonly property bool tileDragActive: dragIndex !== -1
    readonly property int tilePitch: 36

    function beginDrag(index) {
        dragIndex = index;
        dropIndex = index;
        announcement = I18n.format("%1 picked up. Use arrow keys to move.",
            [page.tileName(page.tiles[index])]);
    }

    function moveDrop(delta) {
        if (!tileDragActive)
            return;
        dropIndex = Math.max(0, Math.min(page.tilesOn - 1,
            dropIndex + delta));
    }

    function cancelTileDrag() {
        dragIndex = -1;
        dropIndex = -1;
    }

    function commitTileDrag() {
        if (!tileDragActive) {
            return;
        }
        const from = dragIndex;
        const to = dropIndex;
        cancelTileDrag();
        if (from === to)
            return;
        const moved = page.tiles[from];
        Settings.placeControlTile(moved, to);
        announcement = I18n.format("%1 moved to position %2.", [page.tileName(moved), to + 1]);
    }

    Column {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Theme.settingsGroupSpacing

        SettingsGroup {
            width: parent.width
            title: I18n.tr("Tiles")
            // Where search and Ask Cybex point for the tiles.
            property string searchAnchor: "controlTiles"

            SettingsHint {
                width: parent.width
                text: I18n.tr("Drag a tile to put it somewhere else; switch one off to take it away")
            }

            Item {
                width: parent.width
                height: page.tiles.length * page.tilePitch

                Column {
                    width: parent.width
                    spacing: 2

                    Repeater {
                        id: tileRepeater
                        model: page.tiles

                        delegate: Rectangle {
                            id: tileRow

                            required property string modelData
                            required property int index

                            readonly property bool on: Settings.shownTiles.indexOf(modelData) !== -1
                            readonly property bool dragged: page.dragIndex === index

                            width: parent.width
                            height: page.tilePitch - 2
                            radius: Theme.rowRadius
                            color: "transparent"
                            opacity: tileRow.dragged ? 0.35 : 1
                            border.width: Theme.focusWidth(activeFocus)
                            border.color: Theme.focusRing
                            activeFocusOnTab: index === 0
                            Accessible.role: Accessible.ListItem
                            Accessible.name: page.tileName(tileRow.modelData)
                            Accessible.description: page.tileDragActive ? I18n.tr("Drag in progress")
                                : tileRow.on ? I18n.tr("Press Space to pick up") : I18n.tr("Off")
                            Accessible.selected: tileRow.dragged

                            Keys.onPressed: event => {
                                if (event.key === Qt.Key_Space) {
                                    if (page.tileDragActive)
                                        page.commitTileDrag();
                                    else if (tileRow.on)
                                        page.beginDrag(index);
                                    event.accepted = true;
                                } else if (event.key === Qt.Key_Escape && page.tileDragActive) {
                                    page.cancelTileDrag(); event.accepted = true;
                                } else if (page.tileDragActive && (event.key === Qt.Key_Up
                                        || event.key === Qt.Key_Down)) {
                                    page.moveDrop(event.key === Qt.Key_Up ? -1 : 1);
                                    event.accepted = true;
                                } else if (!page.tileDragActive && (event.key === Qt.Key_Up
                                        || event.key === Qt.Key_Down)) {
                                    const next = tileRepeater.itemAt(index
                                        + (event.key === Qt.Key_Up ? -1 : 1));
                                    if (next)
                                        next.forceActiveFocus();
                                    event.accepted = true;
                                }
                            }

                            MouseArea {
                                id: tileDragArea
                                anchors.left: parent.left
                                anchors.top: parent.top
                                anchors.bottom: parent.bottom
                                width: tileToggle.x
                                cursorShape: page.tileDragActive
                                    ? Qt.ClosedHandCursor : tileRow.on ? Qt.OpenHandCursor : Qt.ArrowCursor
                                preventStealing: true

                                property real pressY

                                onPressed: mouse => pressY = mouse.y
                                onPositionChanged: mouse => {
                                    if (!page.tileDragActive) {
                                        if (!tileRow.on || Math.abs(mouse.y - pressY) < 4)
                                            return;
                                        page.beginDrag(tileRow.index);
                                    }
                                    const local = tileDragArea.mapToItem(
                                        tileRow.parent, mouse.x, mouse.y);
                                    page.dragY = local.y;
                                    page.dropIndex = Math.max(0, Math.min(
                                        page.tilesOn - 1,
                                        Math.floor(local.y / page.tilePitch)));
                                }
                                onReleased: {
                                    if (page.tileDragActive)
                                        page.commitTileDrag();
                                }
                                onCanceled: page.cancelTileDrag()
                                onClicked: tileRow.forceActiveFocus()
                            }

                            // The rule between rows, as SettingsRow draws it.
                            Rectangle {
                                visible: tileRow.index > 0
                                x: Theme.settingsMarkInset
                                y: -2
                                width: Math.max(0, parent.width - x)
                                height: 1
                                color: Theme.hairlineSoft
                            }

                            // The grip sits in the modified-mark gutter so the
                            // icon and name line up with row labels.
                            Sym {
                                id: handle
                                visible: tileRow.on
                                x: Math.max(0, Math.round((Theme.settingsMarkInset - width) / 2) - 1)
                                anchors.verticalCenter: parent.verticalCenter
                                name: "drag_indicator"
                                size: Theme.iconSmall
                                color: Theme.textDim
                            }

                            Sym {
                                id: tileGlyph
                                x: Theme.settingsMarkInset
                                anchors.verticalCenter: parent.verticalCenter
                                name: ControlTiles.tile(tileRow.modelData).glyph
                                size: Theme.iconMedium
                                color: tileRow.on ? Theme.icon : Theme.textFaint
                            }

                            Text {
                                id: labelText
                                anchors.left: tileGlyph.right
                                anchors.leftMargin: 10
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.right: tileToggle.left
                                anchors.rightMargin: 10
                                text: page.tileName(tileRow.modelData)
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.control
                                font.weight: Theme.weightMedium
                                color: tileRow.on ? Theme.textHi : Theme.textMid
                                elide: Text.ElideRight
                            }

                            Toggle {
                                id: tileToggle
                                // Ends where every row's control ends, clear
                                // of the reset column.
                                anchors.right: parent.right
                                anchors.rightMargin: Theme.chipHeight + 2
                                anchors.verticalCenter: parent.verticalCenter
                                metrics: Theme.switchCompact
                                objectName: "controlTile-" + tileRow.modelData
                                checked: tileRow.on
                                accessibleName: page.tileName(tileRow.modelData)
                                onToggled: value => Settings.placeControlTile(tileRow.modelData,
                                    value ? Settings.shownTiles.length : -1)
                            }
                        }
                    }
                }

                // Insertion caret in the row gap — an overlay, so rows never
                // move while a drag is in flight.
                Rectangle {
                    visible: page.tileDragActive
                    x: 2
                    width: parent.width - 4
                    height: 2
                    radius: 1
                    y: Math.max(0, page.dropIndex) * page.tilePitch - 1
                        + (page.dropIndex > page.dragIndex ? page.tilePitch - 2 : 0)
                    color: Theme.accent
                    z: 10
                }
            }
        }

        SettingsGroup {
            width: parent.width
            title: I18n.tr("Contents")

            Repeater {
                model: page.contentRows

                delegate: SwitchRow {
                    required property var modelData
                    width: parent.width
                    label: modelData.label
                    description: modelData.description
                    checked: Settings.drawerOverview[modelData.key] === true
                    dirty: Settings.drawerOverview[modelData.key]
                        !== Settings.defaults.drawerOverview[modelData.key]
                    onToggled: value =>
                        Settings.setDrawerOverviewKey(modelData.key, value)
                    onResetRequested: Settings.setDrawerOverviewKey(modelData.key,
                        Settings.defaults.drawerOverview[modelData.key])
                }
            }
        }

        PluginWidgetsGroup {
            width: parent.width
            visible: page.island
        }

        ControlIconGroup {
            width: parent.width
        }

        SettingsGroup {
            width: parent.width
            title: I18n.tr("Behaviour")

            PickerRow {
                width: parent.width
                disabledReason: page.island ? I18n.tr("For the full bar's icons; the island opens at its clock") : ""
                label: I18n.tr("Open on hover")
                settingKey: "drawerHover"
                hint: Settings.drawerHover === "always"
                    ? I18n.tr("Pointing at a menubar icon opens its panel")
                    : Settings.drawerHover === "open"
                    ? I18n.tr("While a panel is open, pointing at another menubar icon opens that one's")
                    : I18n.tr("Click a menubar icon to open its panel")
                model: [
                    { value: "off", label: I18n.tr("Off") },
                    { value: "open", label: I18n.tr("While open") },
                    { value: "always", label: I18n.tr("Always") }
                ]
            }

            SliderRow {
                width: parent.width
                label: I18n.tr("Width")
                settingKey: "drawerWidth"
                min: 320; max: 480; step: 10; unit: "px"
                valueWidth: 52
            }
        }
    }

    Item {
        width: 1
        height: 1
        opacity: 0
        Accessible.role: Accessible.AlertMessage
        Accessible.name: page.announcement
    }
}
