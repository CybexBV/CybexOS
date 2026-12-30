pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/SettingsHelpers.js" as SettingsHelpers
import "../Common/WidgetCatalog.js" as WidgetCatalog

// What stays beside the island's clock (Settings.islandItems), from left to
// right: one row for each item with when it shows. The clock and its date are
// the middle and stay where they are; dragging a row past them puts it on the
// other side. Rows move by the same keyboard grammar as Control Center's
// tiles: Space picks up, arrows move, Space drops, Escape cancels.
SettingsGroup {
    id: group

    title: I18n.tr("Beside the clock")
    // Where search and Ask Cybex point for the list.
    property string searchAnchor: "islandItems"
    signal optionsRequested(string widget)

    readonly property var items: Settings.islandItems
    readonly property int clockAt: items.findIndex(item => item.id === "clock")
    readonly property bool narrow: width < Theme.settingsNarrowWidth
    readonly property int pitch: narrow ? Theme.scaled(76) : Theme.scaled(48)
    readonly property bool changed: Settings.revision >= 0
        && JSON.stringify(items) !== JSON.stringify(Settings.defaults.islandItems)
    readonly property var choices: ({
        always: { value: "always", label: I18n.tr("Always") },
        needed: { value: "needed", label: I18n.tr("When needed") },
        open: { value: "open", label: I18n.tr("When open") }
    })

    // The widget whose options the button beside the choice opens.
    readonly property var options: ({ clock: "clock", weather: "weather", vol: "vol", batt: "batt",
        updates: "updates", reminders: "indicators", modes: "indicators" })
    function fixed(id) {
        return id === "clock" || id === "date";
    }
    function name(id) {
        return I18n.tr(WidgetCatalog.islandItem(id).name);
    }
    // What "when needed" waits for, once it is chosen, or what is missing first.
    function detail(id, show) {
        switch (id) {
        case "clock": return I18n.tr("Without it, a small mark keeps the island in reach");
        case "date": return "";
        case "weather": return Weather.locationSet ? Weather.place : I18n.tr("Set a location first");
        case "batt": if (!Battery.isLaptop) return I18n.tr("No battery in this computer"); break;
        case "assistant": if (!Settings.assistantConfigured) return I18n.tr("Not set up yet"); break;
        case "bt": if (!BluetoothState.adapter) return I18n.tr("No Bluetooth in this computer"); break;
        }
        return show === "needed" ? I18n.tr(WidgetCatalog.islandItem(id).needed) : "";
    }

    property int dragIndex: -1
    property int dropIndex: -1
    readonly property bool dragActive: dragIndex !== -1
    property string announcement: ""

    function beginDrag(index) {
        if (fixed(items[index].id))
            return;
        dragIndex = index;
        dropIndex = index;
        announcement = I18n.format("%1 picked up. Use arrow keys to move.", [name(items[index].id)]);
    }
    // The gap between the clock and its date is no place to drop.
    function aim(index, delta) {
        let to = Math.max(0, Math.min(items.length - 1, index));
        const between = dragIndex < clockAt ? clockAt : clockAt + 1;
        if (to === between)
            to += delta < 0 ? -1 : 1;
        dropIndex = to;
    }
    function moveDrop(delta) {
        if (dragActive)
            aim(dropIndex + delta, delta);
    }
    function cancelDrag() {
        dragIndex = -1;
        dropIndex = -1;
    }
    function commitDrag() {
        if (!dragActive)
            return;
        const id = items[dragIndex].id;
        const to = dropIndex;
        const same = to === dragIndex;
        cancelDrag();
        if (same)
            return;
        Settings.moveIslandItem(id, to);
        announcement = items.findIndex(item => item.id === id) < clockAt
            ? I18n.format("%1 moved. It is left of the clock.", [name(id)])
            : I18n.format("%1 moved. It is right of the clock.", [name(id)]);
    }

    SettingsHint {
        width: parent.width
        text: I18n.tr("Always stays there. When needed comes up by itself. When open waits in the island's header or in Control Center. Drag an item past the clock to put it on the other side.")
    }

    Item {
        width: parent.width
        height: group.items.length * group.pitch

        Repeater {
            id: rows
            model: group.items.length

            delegate: Rectangle {
                id: row

                required property int index
                readonly property var item: group.items[index] || ({ id: "clock", show: "always" })
                readonly property string itemId: item.id
                readonly property bool fixed: group.fixed(itemId)
                readonly property bool missing: IslandItems.missing[itemId] === true
                readonly property string note: group.detail(itemId, item.show)
                readonly property bool dragged: group.dragIndex === index

                objectName: "islandItem-" + itemId
                y: index * group.pitch
                width: parent.width
                height: group.pitch - 2
                radius: Theme.rowRadius
                // The middle reads as the clock's own place.
                color: fixed ? Theme.chip : "transparent"
                opacity: dragged ? 0.35 : 1
                border.width: Theme.focusWidth(activeFocus)
                border.color: Theme.focusRing
                activeFocusOnTab: index === 0
                Accessible.role: Accessible.ListItem
                Accessible.name: group.name(itemId)
                Accessible.description: group.dragActive ? I18n.tr("Drag in progress")
                    : fixed ? note : I18n.tr("Press Space to pick up")
                Accessible.selected: dragged

                Keys.onPressed: event => {
                    const step = event.key === Qt.Key_Up ? -1 : event.key === Qt.Key_Down ? 1 : 0;
                    if (event.key === Qt.Key_Space) {
                        if (group.dragActive)
                            group.commitDrag();
                        else
                            group.beginDrag(row.index);
                    } else if (event.key === Qt.Key_Escape && group.dragActive) {
                        group.cancelDrag();
                    } else if (step !== 0 && group.dragActive) {
                        group.moveDrop(step);
                    } else if (step !== 0) {
                        const next = rows.itemAt(row.index + step);
                        if (next)
                            next.forceActiveFocus();
                    } else {
                        return;
                    }
                    event.accepted = true;
                }

                Rectangle {
                    visible: row.index > 0 && !row.fixed && row.index !== group.clockAt + 2
                    x: Theme.settingsMarkInset
                    y: -2
                    width: Math.max(0, parent.width - x)
                    height: 1
                    color: Theme.hairlineSoft
                }

                MouseArea {
                    id: dragArea
                    width: group.narrow ? parent.width : choice.x
                    height: group.narrow ? choice.y : parent.height
                    enabled: !row.fixed
                    cursorShape: group.dragActive ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                    preventStealing: true
                    property real pressY

                    onPressed: mouse => pressY = mouse.y
                    onPositionChanged: mouse => {
                        if (!group.dragActive) {
                            if (Math.abs(mouse.y - pressY) < 4)
                                return;
                            group.beginDrag(row.index);
                        }
                        const at = Math.floor(dragArea.mapToItem(row.parent, mouse.x, mouse.y).y / group.pitch);
                        group.aim(at, at < group.dragIndex ? -1 : 1);
                    }
                    onReleased: if (group.dragActive) group.commitDrag()
                    onCanceled: group.cancelDrag()
                    onClicked: row.forceActiveFocus()
                }

                // The grip sits in the modified-mark gutter so the icon and
                // name line up with row labels.
                Sym {
                    visible: !row.fixed
                    x: Math.max(0, Math.round((Theme.settingsMarkInset - width) / 2) - 1)
                    y: Math.round((head.height - height) / 2)
                    name: "drag_indicator"
                    size: Theme.iconSmall
                    color: Theme.textDim
                }

                Item {
                    id: head
                    x: Theme.settingsMarkInset
                    width: Math.max(0, (group.narrow ? row.width : choice.x - Theme.controlSpacing) - x)
                    height: group.narrow ? choice.y : row.height

                    Sym {
                        id: mark
                        anchors.verticalCenter: parent.verticalCenter
                        name: WidgetCatalog.islandItem(row.itemId).glyph
                        size: Theme.iconMedium
                        color: row.missing ? Theme.textFaint : Theme.icon
                    }
                    Column {
                        anchors.left: mark.right
                        anchors.leftMargin: 10
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        Text {
                            width: parent.width
                            text: group.name(row.itemId)
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.control
                            font.weight: Theme.weightMedium
                            color: row.missing ? Theme.textMid : Theme.textHi
                            elide: Text.ElideRight
                        }
                        Text {
                            visible: text !== ""
                            width: parent.width
                            text: row.note
                            textFormat: Text.PlainText
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.secondary
                            color: Theme.textFaint
                            elide: Text.ElideRight
                        }
                    }
                }

                PillRow {
                    id: choice
                    objectName: "islandShow-" + row.itemId
                    // Ends where every row's control ends; the options button
                    // has the reset column to itself.
                    x: group.narrow ? Theme.settingsMarkInset : Math.max(0, row.width - Theme.chipHeight - width)
                    y: group.narrow ? row.height - height - Theme.scaled(4) : Math.round((row.height - height) / 2)
                    width: Math.min(naturalWidth, row.width - Theme.chipHeight)
                    model: SettingsHelpers.islandShows(row.itemId).map(show => group.choices[show])
                    current: row.item.show
                    onPicked: value => Settings.showIslandItem(row.itemId, value)
                }

                SettingsAction {
                    visible: group.options[row.itemId] !== undefined
                    anchors.right: parent.right
                    y: choice.y + Math.round((choice.height - height) / 2)
                    compact: true
                    glyph: "settings"
                    text: I18n.format("%1 options", [group.name(row.itemId)])
                    onTriggered: group.optionsRequested(group.options[row.itemId])
                }
            }
        }

        // Insertion caret in the row gap: rows never move during a drag.
        Rectangle {
            visible: group.dragActive
            x: 2
            z: 1
            width: parent.width - 4
            height: 2
            radius: 1
            y: (group.dropIndex + (group.dropIndex > group.dragIndex ? 1 : 0)) * group.pitch - 2
            color: Theme.accent
        }
    }

    ResponsiveActionRow {
        width: parent.width
        description: I18n.tr("A recording, dictation, the camera and the microphone always show while in use")
        SettingsAction {
            visible: group.changed
            text: I18n.tr("Reset")
            glyph: "undo"
            Accessible.name: I18n.tr("Reset what stays beside the clock")
            onTriggered: Settings.resetKeys(["islandItems"], group.title)
        }
    }

    Item {
        width: 1
        height: 1
        opacity: 0
        Accessible.role: Accessible.AlertMessage
        Accessible.name: group.announcement
    }
}
