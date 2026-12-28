pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "../Drawer"

// The month beside the day. Choosing a date shows that day, or puts it in the
// event being made; `picking` says it waits for one. The next month comes in
// from the right, an earlier one from the left.
Rectangle {
    id: root

    required property var today
    required property var selected
    property var events: []
    property bool picking: false
    signal chosen(var date)
    // Another month is on show: its events may still have to be read.
    signal browsed(var month)

    // The month shown, as an offset from this one.
    property int offset: 0
    property int turnedFrom: 0
    property bool turns: false
    readonly property var month: new Date(today.getFullYear(), today.getMonth() + offset, 1)

    function offsetOf(date) {
        return (date.getFullYear() - today.getFullYear()) * 12 + date.getMonth() - today.getMonth();
    }

    // Opening on a month is no turn of the page.
    function show(date, turning) {
        turns = turning === true;
        offset = offsetOf(date);
        turns = true;
    }

    onOffsetChanged: {
        const way = Math.sign(offset - turnedFrom);
        if (turns && visible && !Theme.reducedMotion && way !== 0) {
            outgoing.month = new Date(today.getFullYear(), today.getMonth() + turnedFrom, 1);
            leaving.play(way);
            entering.play(way);
        }
        turnedFrom = offset;
    }

    // Not with the offset: the month still is the one before it then.
    onMonthChanged: root.browsed(month)

    implicitHeight: content.implicitHeight + Theme.scaled(17)
    radius: Theme.controlTileRadius
    color: Theme.controlTile
    border.width: picking ? Theme.selectedBorderWidth : Theme.cardEdgeWidth
    border.color: picking ? Theme.selectedMark : Theme.cardEdge

    Column {
        id: content
        x: Theme.scaled(8)
        y: Theme.scaled(8)
        width: parent.width - 2 * x
        spacing: Theme.scaled(4)

        Item {
            width: parent.width
            height: Theme.scaled(26)

            Text {
                objectName: "todayMonth"
                anchors.left: parent.left
                anchors.leftMargin: Theme.scaled(7)
                anchors.right: turnsRow.left
                anchors.verticalCenter: parent.verticalCenter
                text: root.picking ? I18n.tr("Choose a day")
                    : I18n.formatDate(root.month, root.month.getFullYear() === root.today.getFullYear() ? "MMMM" : "MMMM yyyy")
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightSemibold
                color: root.picking ? Theme.accentText : Theme.textHi
                Accessible.role: Accessible.Heading
                Accessible.name: text
            }

            Row {
                id: turnsRow
                anchors.right: parent.right
                height: parent.height

                DrawerIconButton {
                    objectName: "todayPreviousMonth"
                    width: Theme.scaled(26)
                    height: width
                    glyph: "chevron_left"
                    accessibleName: I18n.tr("Previous month")
                    onClicked: root.offset--
                }

                DrawerIconButton {
                    objectName: "todayNextMonth"
                    width: Theme.scaled(26)
                    height: width
                    glyph: "chevron_right"
                    accessibleName: I18n.tr("Next month")
                    onClicked: root.offset++
                }
            }
        }

        Item {
            width: parent.width
            height: grid.height

            MonthGrid {
                id: grid
                objectName: "todayMonthGrid"
                width: parent.width
                month: root.month
                today: root.today
                selected: root.selected
                events: root.events
                onChosen: date => root.chosen(date)
            }

            Loader {
                id: outgoing
                property var month: null
                width: parent.width
                active: month !== null
                enabled: false
                Accessible.ignored: true
                sourceComponent: MonthGrid {
                    month: outgoing.month
                    today: root.today
                    events: root.events
                }
            }

            PageEnter { id: entering; page: grid }
            PageLeave {
                id: leaving
                page: outgoing
                onLeft: outgoing.month = null
            }
        }
    }
}
