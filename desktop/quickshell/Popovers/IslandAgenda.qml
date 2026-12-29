pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/CalendarHelpers.js" as CalendarHelpers
import "Drawer"

// A day at a glance. Calendar and the Day sheet still own the month, service
// lifetime and editors. The next local midnight can be 23 or 25 hours away.
Item {
    id: root

    required property date selected
    required property bool today
    readonly property real midnight: new Date(selected.getFullYear(), selected.getMonth(), selected.getDate() + 1).getTime()
    readonly property var events: Calendar.enabled && Calendar.available
        ? CalendarHelpers.eventsInRange(Calendar.events, Calendar.dayStart(selected), midnight) : []
    signal schedule()
    signal detail(var event)

    Row {
        id: summary
        spacing: Theme.px(11)
        Text {
            id: day
            text: root.selected.getDate()
            font.family: Theme.fontMenu
            font.pixelSize: Theme.type(44)
            font.weight: Theme.weightMedium
            color: Theme.textHi
        }
        Column {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(0, root.width - day.width - summary.spacing)
            Text {
                width: parent.width
                text: I18n.formatDate(root.selected, "dddd")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightSemibold
                color: Theme.textHi
                elide: Text.ElideRight
            }
            Text {
                width: parent.width
                text: root.today ? I18n.tr("Today") : I18n.formatDate(root.selected, "d MMM")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textDim
                elide: Text.ElideRight
            }
        }
    }

    ListView {
        id: list
        anchors.top: summary.bottom
        anchors.topMargin: Theme.px(10)
        anchors.bottom: more.top
        // As wide as the row under it, so a lit one is whole.
        x: more.x
        width: more.width
        model: root.events
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        delegate: PanelRow {
            id: entry
            required property var modelData
            width: list.width
            label: modelData.summary
            detail: modelData.allDay ? I18n.tr("All day") : Qt.formatDateTime(new Date(modelData.startMs), Settings.timeFormat)
            onPressed: root.detail(modelData)
        }

        Text {
            x: more.reach
            width: parent.width - 2 * x
            visible: list.count === 0
            text: !Calendar.enabled ? I18n.tr("Calendar events are turned off.")
                : !Calendar.available ? I18n.tr("Calendar events can't be shown right now.")
                : Calendar.loading && !Calendar.ready ? I18n.tr("Loading…") : I18n.tr("No events on this day")
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textDim
            wrapMode: Text.Wrap
        }
    }

    PanelRow {
        id: more
        objectName: "islandSchedule"
        anchors.bottom: parent.bottom
        label: I18n.tr("Schedule")
        endGlyph: "chevron_right"
        onPressed: root.schedule()
    }
}
