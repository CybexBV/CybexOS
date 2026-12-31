pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Services.Notifications
import "../../Common"
import "../../Common/NotifPolicy.js" as Policy
import ".."

// The bell count is cleared on opening the list. Reading a specific message
// is a separate choice, kept with that entry until it leaves the session.
IslandPanes {
    id: root
    fraction: 0.43
    property bool unreadOnly: false
    property string chosen: ""
    property var groups: ({})
    readonly property var unread: Notifs.entries.filter(item => !item.read)
    readonly property var fold: Policy.historyFold(unreadOnly ? unread : Notifs.entries, groups, NotificationUrgency.Critical)
    readonly property var rows: fold.entries.filter(item => !fold.fold[item.key].hidden)
    readonly property var selection: rows.find(item => item.key === chosen) ?? rows[0] ?? null
    readonly property real extent: Theme.px(330)
    property double nowMs: Date.now()
    onRowsChanged: {
        if (rows.length && !rows.some(item => item.key === chosen))
            chosen = rows[0].key;
    }

    leading: Column {
        width: parent.width
        spacing: Theme.px(12)
        PanelSegments {
            id: filter
            objectName: "inboxFilter"
            model: [{value: false, label: I18n.tr("All")},
                {value: true, label: I18n.format("Unread · %1", [root.unread.length])}]
            current: root.unreadOnly
            accessibleName: I18n.tr("Notifications")
            onChosen: value => root.unreadOnly = value
        }
        ListView {
            id: list
            width: parent.width
            height: root.extent - filter.height - parent.spacing
            spacing: Theme.px(5)
            model: root.rows
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            delegate: PanelRow {
                id: row
                required property var modelData
                required property int index
                readonly property var group: root.fold.fold[modelData.key]
                readonly property bool multiple: !!group?.lead && group.count > 1
                objectName: "inboxRow" + index
                width: list.width
                reach: Theme.px(10)
                x: 0
                height: Theme.px(60)
                selected: modelData.key === root.selection?.key
                ticked: false
                glyph: modelData.reminder ? "alarm" : modelData.urgency === NotificationUrgency.Critical
                    ? "warning" : modelData.read ? "notifications" : "chat"
                label: modelData.displaySummary || modelData.displayAppName
                note: (modelData.displayAppName || I18n.tr("Notification")) + (multiple ? " · " + group.count : "")
                    + (modelData.read ? "" : "  ●")
                detail: Qt.formatDateTime(new Date(modelData.arrived), Settings.timeFormat)
                endGlyph: multiple ? (group.open ? "expand_less" : "expand_more") : ""
                selectedColor: Qt.alpha(root.ink, 0.15)
                onActiveFocusChanged: if (activeFocus) list.positionViewAtIndex(index, ListView.Contain)
                onPressed: {
                    root.chosen = modelData.key;
                    if (multiple)
                        root.groups = Object.assign({}, root.groups, { [group.source]: !group.open });
                }
            }
            ScrollChrome { anchors.fill: parent; target: list }
        }
    }

    readonly property color ink: Settings.highContrast ? Theme.accentText : Theme.dark ? "#ceb7ff" : "#61449c"
    trailing: Item {
        width: parent.width
        height: Math.max(root.extent, detail.height + Theme.inlineActionHeight + Theme.px(14))
        Timer {
            running: root.visible
            interval: 60000
            repeat: true
            onTriggered: root.nowMs = Date.now()
        }
        DrawerEmptyState {
            visible: !root.selection
            anchors.centerIn: parent
            glyph: "notifications"
            title: root.unreadOnly ? I18n.tr("No unread notifications") : I18n.tr("No notifications")
        }
        // Replace the editor with the sender. A draft can never be sent to a
        // new notification that takes the previous one's place.
        Loader {
            id: detail
            active: false
            width: parent.width
            property string key: root.selection?.key ?? ""
            onKeyChanged: {
                active = false;
                active = key !== "";
            }
            sourceComponent: NotifCard {
                entry: root.selection ?? ({})
                nowMs: root.nowMs
                keyboardEnabled: true
                allowTextExpansion: true
                textExpandedByUser: true
                showIcon: true
                framedIcon: true
                iconExtent: Theme.px(38)
                iconSize: Theme.type(26)
                padH: Theme.px(2)
                color: urgent ? Theme.redBgSoft : "transparent"
                border.width: 0
                style: ({
                    face: Theme.fontMenu, header: Theme.type(19),
                    body: Theme.type(16), bodyColor: Theme.textLow, bodyLines: 8, bodyLeading: 1.4,
                    stampFace: Theme.fontMenu, stampSize: Theme.fontCaption, target: Theme.px(28),
                    closeAlways: true, close: Theme.iconMedium, closeColor: Theme.textMid, pill: Theme.fontCaption
                })
                onActivated: Notifs.activate(entry)
                onCloseRequested: Notifs.dismiss(entry)
            }
        }
        ActionButton {
            objectName: "inboxMark"
            visible: !!root.selection
            anchors.bottom: parent.bottom
            glyph: "check"
            flat: true
            tint: root.ink
            label: root.selection?.read ? I18n.tr("Mark as unread") : I18n.tr("Mark as read")
            onTriggered: Notifs.updateEntry(root.selection.key, { read: !root.selection.read })
        }
        ActionButton {
            visible: !!root.selection && !root.selection.reminder
            anchors.bottom: parent.bottom
            anchors.right: parent.right
            flat: true
            label: I18n.tr("Dismiss")
            onTriggered: Notifs.dismiss(root.selection)
        }
    }
}
