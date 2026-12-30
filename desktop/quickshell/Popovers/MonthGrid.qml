pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/CalendarHelpers.js" as CalendarHelpers

// A Monday-first month: weekday initials over six weeks of dates. Calendar
// colours become small event marks; only three are drawn so a busy date stays
// a date rather than a chart. Today wears the accent pill, as the bar's
// current workspace does; a chosen date is a selected tile
// (docs/shell-states.md). The month shown is drawn in textHi and the dates
// either side in textFaint: clearly quieter, but they can still be chosen,
// so they keep the 4.5:1 text floor (2026-11-24 review; textMid against
// textFaint read as undimmed, and textDisabled's 3:1 as unavailable). The Day sheet draws it
// and decides what choosing a date does.
Grid {
    id: root

    // Any date in the month shown.
    required property var month
    required property var today
    // The chosen date, or null for none.
    property var selected: null
    property bool circular: false
    // Calendar.events, or [] to draw no marks.
    property var events: []
    // Every date is a pointer target at least 32 px tall.
    property real cellHeight: Math.max(32, Theme.scaled(32))

    signal chosen(var date)

    readonly property var first: new Date(month.getFullYear(), month.getMonth(), 1)
    readonly property int startOffset: (first.getDay() + 6) % 7
    readonly property var dayDots: CalendarHelpers.monthDayDots(root.events, root.first, 3)

    function sameDay(left, right) {
        return !!left && !!right && left.getFullYear() === right.getFullYear()
            && left.getMonth() === right.getMonth()
            && left.getDate() === right.getDate();
    }

    columns: 7
    rowSpacing: 1

    Repeater {
        // Monday-first initials in the session's language.
        model: [1, 2, 3, 4, 5, 6, 0].map(weekday =>
            Qt.locale().dayName(weekday, Locale.ShortFormat).slice(0, 2))

        delegate: Text {
            required property string modelData
            width: root.width / 7
            height: Math.round(root.cellHeight * 0.75)
            text: modelData
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            font.family: root.circular ? Theme.fontMenu : Theme.fontMono
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightMedium
            color: Theme.textFaint
        }
    }

    Repeater {
        model: 42

        delegate: Rectangle {
            id: day

            required property int index
            readonly property var cell: new Date(root.first.getFullYear(),
                root.first.getMonth(), 1 - root.startOffset + index)
            readonly property bool inMonth: cell.getMonth() === root.first.getMonth()
                && cell.getFullYear() === root.first.getFullYear()
            readonly property bool isToday: root.sameDay(cell, root.today)
            readonly property bool isSelected: root.sameDay(cell, root.selected)
            readonly property var dots: root.dayDots[index] || []

            width: root.width / 7
            height: root.cellHeight
            radius: Theme.chipRadius
            readonly property color tileColor: isToday ? Theme.accent
                : isSelected ? Theme.selectedFill
                : dayMouse.containsMouse ? Theme.hoverFillStrong : "transparent"
            color: root.circular ? "transparent" : tileColor
            Rectangle {
                anchors.centerIn: parent
                visible: root.circular
                width: Math.min(parent.width, parent.height)
                height: width
                radius: width / 2
                color: day.isToday ? Island.ink : day.tileColor
            }
            // The keyboard ring replaces the selected border while it shows.
            readonly property int ringWidth: Theme.focusWidth(activeFocus)
            border.width: ringWidth > 0 ? ringWidth
                : isSelected && !isToday ? Theme.selectedBorderWidth
                : isToday && !root.circular && Theme.opticalEffects ? 1 : 0
            border.color: ringWidth > 0 ? Theme.focusRing
                : isToday ? Qt.rgba(1, 1, 1, Theme.dark ? 0.34 : 0.45) : Theme.selectedMark
            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.name: I18n.formatDate(cell, "dddd d MMMM")
                + (dots.length > 0 ? ", " + I18n.format("%1 events", [dots.length]) : "")
            Accessible.onPressAction: root.chosen(day.cell)

            // Luminous backlit glow + liquid-glass dome sheen on Today's pill.
            Rectangle {
                visible: day.isToday && !root.circular && Theme.opticalEffects
                anchors.fill: parent
                anchors.margins: -3
                z: -1
                radius: parent.radius + 3
                color: Theme.accentGlow
                opacity: 0.24
            }

            Rectangle {
                visible: day.isToday && !root.circular && Theme.opticalEffects
                anchors.fill: parent
                radius: parent.radius
                gradient: Gradient {
                    GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0.36) }
                    GradientStop { position: 0.55; color: Qt.rgba(1, 1, 1, 0.04) }
                    GradientStop { position: 1.0; color: Qt.rgba(0, 0.08, 0.24, 0.22) }
                }
            }

            Keys.onPressed: event => {
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                        || event.key === Qt.Key_Space) {
                    root.chosen(day.cell);
                    event.accepted = true;
                }
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: day.dots.length > 0 ? -Theme.scaled(2) : 0
                text: day.cell.getDate()
                font.family: root.circular ? Theme.fontMenu : Theme.fontMono
                font.pixelSize: Theme.typography.primary
                font.weight: day.isToday || day.isSelected
                    ? Theme.weightSemibold : Theme.weightRegular
                font.features: Theme.tabularNumberFeatures
                color: day.isToday ? (root.circular ? Island.inkForeground : Theme.accentFg)
                    : day.inMonth || day.isSelected ? Theme.textHi : Theme.textFaint
            }

            Row {
                visible: day.dots.length > 0
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 3
                spacing: 2

                Rectangle {
                    visible: day.dots.length > 0
                    width: 3
                    height: 3
                    radius: 2
                    color: day.isToday ? (root.circular ? Island.inkForeground : Theme.accentFg)
                        : (day.dots.length > 0 ? day.dots[0] : "transparent")
                }

                Rectangle {
                    visible: day.dots.length > 1
                    width: 3
                    height: 3
                    radius: 2
                    color: day.isToday ? (root.circular ? Island.inkForeground : Theme.accentFg)
                        : (day.dots.length > 1 ? day.dots[1] : "transparent")
                }

                Rectangle {
                    visible: day.dots.length > 2
                    width: 3
                    height: 3
                    radius: 2
                    color: day.isToday ? (root.circular ? Island.inkForeground : Theme.accentFg)
                        : (day.dots.length > 2 ? day.dots[2] : "transparent")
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
