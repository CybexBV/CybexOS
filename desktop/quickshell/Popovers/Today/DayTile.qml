pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import ".."

// The day: its name, what lasts all of it, its hours, and the line to add
// something. When a calendar can't be read it says so here, above the hours,
// which still hold the reminders.
Rectangle {
    id: root

    property alias timeline: timeline
    default property alias foot: foot.data
    property string title: ""
    property var whole: []
    property string notice: ""
    property string noticeDetail: ""
    property string noticeAction: ""
    property bool noticeBad: false
    // What the hours take when there is room, and the least they do with.
    readonly property real natural: rest + Theme.scaled(337)
    readonly property real least: rest + Theme.scaled(210)
    readonly property real rest: first.height + (notice.visible ? notice.implicitHeight : 0) + 1 + last.height
    signal opened(var event)
    signal noticeClicked()

    implicitHeight: natural
    radius: Theme.controlTileRadius
    color: Theme.controlTile
    border.width: Theme.cardEdgeWidth
    border.color: Theme.cardEdge

    Column {
        id: content
        width: parent.width

        Item {
            id: first
            width: parent.width
            height: Math.max(Theme.scaled(33), chips.height + Theme.scaled(10))

            Text {
                id: name
                objectName: "todayDayName"
                x: Theme.scaled(13)
                y: Math.round((Theme.scaled(33) - height) / 2) + Theme.scaled(1)
                text: root.title
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightSemibold
                color: Theme.textHi
                Accessible.role: Accessible.Heading
                Accessible.name: text
            }

            Flow {
                id: chips
                anchors.right: parent.right
                anchors.rightMargin: Theme.scaled(8)
                y: Theme.scaled(6)
                width: parent.width - name.x - name.width - Theme.scaled(16)
                layoutDirection: Qt.RightToLeft
                spacing: Theme.scaled(4)

                Repeater {
                    model: root.whole

                    delegate: Rectangle {
                        id: chip
                        required property var modelData
                        objectName: "event-" + modelData.summary
                        readonly property color shade: modelData.color

                        width: Math.min(label.implicitWidth + Theme.scaled(18), chips.width)
                        height: Theme.scaled(23)
                        radius: Theme.scaled(8)
                        color: Qt.rgba(shade.r, shade.g, shade.b, (Theme.dark ? 0.4 : 0.24) + (chipMouse.containsMouse ? 0.08 : 0))
                        border.width: Theme.focusWidth(activeFocus)
                        border.color: Theme.focusRing
                        activeFocusOnTab: true
                        Accessible.role: Accessible.Button
                        Accessible.name: modelData.summary
                        Accessible.description: I18n.tr("All day") + ", " + modelData.calendar
                        Accessible.onPressAction: root.opened(chip.modelData)

                        Keys.onPressed: event => {
                            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                                root.opened(chip.modelData);
                                event.accepted = true;
                            }
                        }

                        Text {
                            id: label
                            anchors.centerIn: parent
                            width: Math.min(implicitWidth, parent.width - Theme.scaled(14))
                            text: chip.modelData.summary
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.secondary
                            font.weight: Theme.weightMedium
                            color: Theme.textHi
                            Accessible.ignored: true
                        }

                        MouseArea {
                            id: chipMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                chip.forceActiveFocus();
                                root.opened(chip.modelData);
                            }
                        }
                    }
                }
            }
        }

        Column {
            id: notice
            objectName: "todayNotice"
            visible: root.notice !== ""
            x: Theme.scaled(13)
            width: parent.width - 2 * x
            bottomPadding: Theme.scaled(8)
            spacing: Theme.scaled(3)

            Text {
                width: parent.width
                text: root.notice
                wrapMode: Text.Wrap
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: root.noticeBad ? Theme.amber : Theme.textMid
                Accessible.role: Accessible.AlertMessage
                Accessible.name: text
            }
            Text {
                visible: text !== ""
                width: parent.width
                text: root.noticeDetail
                wrapMode: Text.Wrap
                maximumLineCount: 3
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
                color: Theme.textDim
            }
            LinkText {
                objectName: "todayNoticeAction"
                visible: text !== ""
                text: root.noticeAction
                font.pixelSize: Theme.typography.secondary
                font.weight: Theme.weightSemibold
                onClicked: root.noticeClicked()
            }
        }

        Timeline {
            id: timeline
            width: parent.width
            height: Math.max(0, root.height - root.rest)
            dayMs: 0
            todayMs: 0
            nowMs: 0
            onOpened: event => root.opened(event)
        }

        Rectangle {
            width: parent.width
            height: 1
            color: Theme.hairlineSoft
        }

        Item {
            id: last
            width: parent.width
            height: foot.height + Theme.scaled(14)

            Column {
                id: foot
                x: Theme.scaled(7)
                y: Theme.scaled(7)
                width: parent.width - 2 * x
            }
        }
    }
}
