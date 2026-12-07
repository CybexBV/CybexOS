pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// Compact inline calendar date picker for event editing. Reuses the shared
// MonthGrid so keyboard focus, contrast floors and event marks match the main
// popover, plus quick Today / Tomorrow shortcuts.
Rectangle {
    id: root

    required property var selectedDate
    required property var today
    property var events: []
    signal picked(var date)

    property var anchorMonth: new Date(today.getFullYear(), today.getMonth(), 1)
    property int monthOffset: 0

    readonly property var shownMonth: new Date(
        anchorMonth.getFullYear(), anchorMonth.getMonth() + monthOffset, 1)
    readonly property bool onTodayMonth:
        shownMonth.getFullYear() === today.getFullYear()
        && shownMonth.getMonth() === today.getMonth()

    function syncMonth() {
        const base = selectedDate instanceof Date ? selectedDate : today;
        anchorMonth = new Date(base.getFullYear(), base.getMonth(), 1);
        monthOffset = 0;
    }

    Component.onCompleted: syncMonth()

    onVisibleChanged: {
        if (visible)
            syncMonth();
    }

    onSelectedDateChanged: {
        if (!visible)
            syncMonth();
    }

    implicitHeight: pickerCol.implicitHeight + Theme.scaled(16)
    radius: Theme.cardRadius
    color: Theme.tile
    border.width: 1
    border.color: Theme.hairlineSoft

    Column {
        id: pickerCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Theme.scaled(8)
        spacing: Theme.scaled(6)

        Item {
            width: parent.width
            height: Theme.inlineActionHeight

            Text {
                anchors.left: parent.left
                anchors.leftMargin: Theme.scaled(4)
                anchors.right: navRow.left
                anchors.rightMargin: Theme.scaled(6)
                anchors.verticalCenter: parent.verticalCenter
                text: I18n.formatDate(root.shownMonth, "MMMM yyyy")
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.weight: Theme.weightSemibold
                color: Theme.textHi
            }

            Row {
                id: navRow
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2

                IconButton {
                    visible: !root.onTodayMonth
                    symbol: "today"
                    tint: Theme.textLow
                    controlSize: Theme.scaled(28)
                    accessibleName: I18n.tr("Today")
                    onTriggered: {
                        root.anchorMonth = new Date(root.today.getFullYear(),
                            root.today.getMonth(), 1);
                        root.monthOffset = 0;
                    }
                }

                IconButton {
                    symbol: "chevron_left"
                    tint: Theme.textLow
                    controlSize: Theme.scaled(28)
                    accessibleName: I18n.tr("Previous month")
                    onTriggered: root.monthOffset--
                }

                IconButton {
                    symbol: "chevron_right"
                    tint: Theme.textLow
                    controlSize: Theme.scaled(28)
                    accessibleName: I18n.tr("Next month")
                    onTriggered: root.monthOffset++
                }
            }
        }

        MonthGrid {
            width: parent.width
            month: root.shownMonth
            today: root.today
            selected: root.selectedDate
            events: root.events
            cellHeight: Math.max(32, Theme.scaled(32))
            onChosen: date => root.picked(date)
        }

        Row {
            width: parent.width
            spacing: Theme.scaled(6)

            ActionButton {
                label: I18n.tr("Today")
                hPadding: 14
                tint: Theme.textMid
                fill: Theme.chip
                onTriggered: root.picked(new Date(root.today.getFullYear(),
                    root.today.getMonth(), root.today.getDate()))
            }

            ActionButton {
                label: I18n.tr("Tomorrow")
                hPadding: 14
                tint: Theme.textMid
                fill: Theme.chip
                onTriggered: root.picked(new Date(root.today.getFullYear(),
                    root.today.getMonth(), root.today.getDate() + 1))
            }
        }
    }
}
