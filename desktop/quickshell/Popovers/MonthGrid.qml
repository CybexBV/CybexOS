pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/CalendarHelpers.js" as CalendarHelpers

// A Monday-first month: weekday initials over the weeks it needs, which share
// its height. A dot is something on that date that isn't there every day, in
// its calendar's colour; only three are drawn, so a busy date stays a date
// rather than a chart. What lasts longer than a day is a bar through the weeks.
// Today is a filled circle and the chosen date a ring. The month shown is
// drawn in textHi and the dates either side in textFaint: clearly quieter, but
// they can still be chosen, so they keep the 4.5:1 text floor (2026-11-24
// review; textMid against textFaint read as undimmed, and textDisabled's 3:1
// as unavailable). The Day sheet draws it and decides what choosing a date does.
Item {
    id: root

    // Any date in the month shown.
    required property var month
    required property var today
    // The chosen date, or null for none.
    property var selected: null
    // The events to mark, or [] for none.
    property var events: []

    signal chosen(var date)

    readonly property var first: new Date(month.getFullYear(), month.getMonth(), 1)
    readonly property int startOffset: (first.getDay() + 6) % 7
    readonly property int weeks: CalendarHelpers.monthWeeks(first, selected)
    readonly property real weekdaysHeight: Theme.px(25)
    // Every date is a pointer target at least 32 px tall.
    readonly property real leastHeight: weekdaysHeight + 6 * Math.max(32, Theme.scaled(32))
    readonly property real cellHeight: (height - weekdaysHeight) / weeks
    readonly property int laneLimit: cellHeight < Theme.px(44) ? 1 : 2
    readonly property var marks: CalendarHelpers.monthMarks(events, first, laneLimit)

    readonly property color todayFill: Island.active ? Island.ink : Theme.accent
    readonly property color todayInk: Island.active ? Island.inkForeground : Theme.accentFg

    // Under the date: a bar or two, then the dots.
    readonly property real barHeight: Theme.px(3)
    readonly property real lanePitch: barHeight + Theme.px(2)
    readonly property real dotSize: Theme.px(4)
    readonly property real circle: Math.min(Theme.px(30), cellHeight - lanePitch - dotSize - Theme.px(2))
    readonly property real circleTop: Math.max(0, (cellHeight - circle - lanePitch - dotSize - Theme.px(2)) / 2)
    readonly property real marksTop: circleTop + circle + Theme.px(2)

    implicitHeight: leastHeight

    function sameDay(left, right) {
        return !!left && !!right && left.getFullYear() === right.getFullYear()
            && left.getMonth() === right.getMonth()
            && left.getDate() === right.getDate();
    }

    component Dot: Rectangle {
        property var colors: []
        property int place: 0
        visible: place < colors.length
        width: root.dotSize
        height: width
        radius: width / 2
        color: visible ? colors[place] : "transparent"
    }

    Row {
        Repeater {
            // Monday-first initials in the session's language.
            model: [1, 2, 3, 4, 5, 6, 0].map(weekday =>
                Qt.locale().dayName(weekday, Locale.ShortFormat).slice(0, 2))

            delegate: Text {
                required property string modelData
                width: root.width / 7
                height: root.weekdaysHeight
                text: modelData
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.weight: Theme.weightMedium
                color: Theme.textFaint
            }
        }
    }

    Repeater {
        model: root.marks.bars

        delegate: Rectangle {
            id: bar
            required property var modelData
            readonly property real cellWidth: root.width / 7
            // Its first and last date end inside their cells; a week it runs
            // through it crosses from edge to edge.
            readonly property real inset: Theme.px(9)

            visible: modelData.week < root.weeks
            x: modelData.from * cellWidth + (modelData.begins ? inset : 0)
            y: root.weekdaysHeight + modelData.week * root.cellHeight + root.marksTop
                + modelData.lane * root.lanePitch
            width: modelData.days * cellWidth - (modelData.begins ? inset : 0) - (modelData.ends ? inset : 0)
            height: root.barHeight
            topLeftRadius: modelData.begins ? height / 2 : 0
            bottomLeftRadius: topLeftRadius
            topRightRadius: modelData.ends ? height / 2 : 0
            bottomRightRadius: topRightRadius
            color: modelData.color
            opacity: 0.8
        }
    }

    Repeater {
        model: 42

        delegate: Item {
            id: day

            required property int index
            readonly property var cell: new Date(root.first.getFullYear(),
                root.first.getMonth(), 1 - root.startOffset + index)
            readonly property bool inMonth: cell.getMonth() === root.first.getMonth()
                && cell.getFullYear() === root.first.getFullYear()
            readonly property bool isToday: root.sameDay(cell, root.today)
            readonly property bool isSelected: root.sameDay(cell, root.selected)
            readonly property var dots: root.marks.dots[index]
            readonly property int count: dots.length + root.marks.lanes[index]

            visible: index < root.weeks * 7
            x: index % 7 * width
            y: root.weekdaysHeight + Math.floor(index / 7) * root.cellHeight
            width: root.width / 7
            height: root.cellHeight
            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.name: I18n.formatDate(cell, "dddd d MMMM")
                + (count === 1 ? ", " + I18n.tr("1 event")
                    : count > 1 ? ", " + I18n.format("%1 events", [count]) : "")
            Accessible.selected: isSelected
            Accessible.onPressAction: root.chosen(day.cell)

            Rectangle {
                id: disc
                anchors.horizontalCenter: parent.horizontalCenter
                y: root.circleTop
                width: root.circle
                height: width
                radius: width / 2
                color: day.isToday ? root.todayFill
                    : dayMouse.containsMouse ? Theme.hoverFillStrong : "transparent"
                // The keyboard ring replaces the chosen date's while it shows.
                readonly property int ringWidth: Theme.focusWidth(day.activeFocus)
                border.width: ringWidth > 0 ? ringWidth : day.isSelected && !day.isToday ? 1.5 : 0
                border.color: ringWidth > 0 ? Theme.focusRing : root.todayFill

                // The liquid-glass dome on the full bar's accent.
                Rectangle {
                    visible: day.isToday && !Island.active && Theme.opticalEffects
                    anchors.fill: parent
                    radius: parent.radius
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0.36) }
                        GradientStop { position: 0.55; color: Qt.rgba(1, 1, 1, 0.04) }
                        GradientStop { position: 1.0; color: Qt.rgba(0, 0.08, 0.24, 0.22) }
                    }
                }

                Text {
                    anchors.centerIn: parent
                    text: day.cell.getDate()
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    font.weight: day.isToday || day.isSelected
                        ? Theme.weightSemibold : Theme.weightRegular
                    font.features: Theme.tabularNumberFeatures
                    color: day.isToday ? root.todayInk
                        : day.inMonth || day.isSelected ? Theme.textHi : Theme.textFaint
                }
            }

            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                y: root.marksTop + root.marks.lanes[day.index] * root.lanePitch
                spacing: Theme.px(3)

                Dot { colors: day.dots; place: 0 }
                Dot { colors: day.dots; place: 1 }
                Dot { colors: day.dots; place: 2 }
            }

            Keys.onPressed: event => {
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                        || event.key === Qt.Key_Space) {
                    root.chosen(day.cell);
                    event.accepted = true;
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
