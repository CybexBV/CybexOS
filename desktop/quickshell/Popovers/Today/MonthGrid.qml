pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "../../Common/CalendarHelpers.js" as CalendarHelpers

// A Monday-first month: weekday initials over six weeks of dates. Calendar
// colours become small event marks; only three are drawn so a busy date stays
// a date rather than a chart. Today wears the accent; the chosen date is a
// raised cell with an accent edge. The month shown is drawn in textHi and the
// dates either side in textFaint: clearly quieter, but they can still be
// chosen, so they keep the 4.5:1 text floor.
//
// Tab reaches the chosen date; the arrows, Home and End go from there.
Grid {
    id: root

    // Any date in the month shown.
    required property var month
    required property var today
    // The chosen date, or null for none.
    property var selected: null
    // Calendar.events, or [] to draw no marks.
    property var events: []
    property real cellHeight: Theme.scaled(28)

    signal chosen(var date)

    readonly property var first: new Date(month.getFullYear(), month.getMonth(), 1)
    readonly property int startOffset: (first.getDay() + 6) % 7
    readonly property var dayDots: CalendarHelpers.monthDayDots(root.events, root.first, 3)

    function sameDay(left, right) {
        return !!left && !!right && left.getFullYear() === right.getFullYear()
            && left.getMonth() === right.getMonth()
            && left.getDate() === right.getDate();
    }

    function dayAt(index) {
        return new Date(first.getFullYear(), first.getMonth(), 1 - startOffset + index);
    }

    // Choosing with the keys keeps the keyboard's place on the chosen date.
    function step(from, days) {
        const next = new Date(from.getFullYear(), from.getMonth(), from.getDate() + days);
        root.chosen(next);
        Qt.callLater(() => {
            for (let index = 0; index < cells.count; index++) {
                if (root.sameDay(root.dayAt(index), next))
                    cells.itemAt(index).forceActiveFocus();
            }
        });
    }

    columns: 7

    Repeater {
        // Monday-first initials in the session's language.
        model: [1, 2, 3, 4, 5, 6, 0].map(weekday =>
            Qt.locale().dayName(weekday, Locale.ShortFormat).slice(0, 2))

        delegate: Text {
            required property string modelData
            width: root.width / 7
            height: Theme.scaled(18)
            text: modelData
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
            font.weight: Theme.weightMedium
            color: Theme.textDim
            Accessible.ignored: true
        }
    }

    Repeater {
        id: cells

        model: 42

        delegate: Rectangle {
            id: day

            required property int index
            readonly property var cell: root.dayAt(index)
            readonly property bool inMonth: cell.getMonth() === root.first.getMonth()
                && cell.getFullYear() === root.first.getFullYear()
            readonly property bool isToday: root.sameDay(cell, root.today)
            readonly property bool isSelected: root.sameDay(cell, root.selected)
            readonly property var dots: root.dayDots[index] || []

            width: root.width / 7
            height: root.cellHeight
            radius: Theme.controlRowRadius
            color: isToday ? Theme.accent
                : isSelected || dayMouse.containsMouse ? Theme.controlTileHover : "transparent"
            // The keyboard ring replaces the selected border while it shows.
            readonly property int ringWidth: Theme.focusWidth(activeFocus)
            border.width: ringWidth > 0 ? ringWidth
                : isSelected && !isToday ? Theme.selectedBorderWidth : 0
            border.color: ringWidth > 0 ? (isToday ? Theme.textHi : Theme.focusRing) : Theme.selectedMark
            activeFocusOnTab: isSelected || root.selected === null && isToday
            Accessible.role: Accessible.Button
            Accessible.name: I18n.formatDate(cell, "dddd d MMMM")
                + (dots.length > 0 ? ", " + I18n.format("%1 events", [dots.length]) : "")
            Accessible.onPressAction: root.chosen(day.cell)

            Keys.onPressed: event => {
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                        || event.key === Qt.Key_Space) {
                    root.chosen(day.cell);
                } else if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
                    root.step(day.cell, event.key === Qt.Key_Left ? -1 : 1);
                } else if (event.key === Qt.Key_Up || event.key === Qt.Key_Down) {
                    root.step(day.cell, event.key === Qt.Key_Up ? -7 : 7);
                } else if (event.key === Qt.Key_Home || event.key === Qt.Key_End) {
                    root.step(day.cell, (event.key === Qt.Key_Home ? 0 : 6) - day.index % 7);
                } else {
                    return;
                }
                event.accepted = true;
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: day.dots.length > 0 ? -Theme.scaled(2) : 0
                text: day.cell.getDate()
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.weight: day.isToday || day.isSelected
                    ? Theme.weightSemibold : Theme.weightMedium
                font.features: Theme.tabularNumberFeatures
                color: day.isToday ? Theme.accentFg
                    : day.inMonth || day.isSelected ? Theme.textHi : Theme.textFaint
            }

            Row {
                visible: day.dots.length > 0
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 3
                spacing: 2

                Repeater {
                    model: day.dots.length

                    delegate: Rectangle {
                        required property int index
                        width: 4
                        height: 4
                        radius: 2
                        color: day.isToday ? Theme.accentFg : day.dots[index] || "transparent"
                    }
                }
            }

            MouseArea {
                id: dayMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    day.forceActiveFocus();
                    root.chosen(day.cell);
                }
            }
        }
    }
}
