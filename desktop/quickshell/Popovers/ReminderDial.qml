pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import "../Common"

Column {
    id: root
    required property double nowMs
    required property string remaining
    readonly property var next: Reminders.records[0] ?? null
    readonly property real fraction: next ? Math.max(0, Math.min(1,
        (Reminders.nextDue * 1000 - nowMs) / (Math.max(1, next.minutes || 1) * 60000))) : 0
    spacing: Theme.px(16)
    width: parent.width

    Item {
        id: dial
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(parent.width, Theme.px(180))
        height: width
        Rectangle {
            anchors.fill: parent
            radius: width / 2
            color: "transparent"
            border.width: Theme.px(5)
            border.color: Theme.chip
        }
        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeColor: Theme.ok
                strokeWidth: Theme.px(5)
                capStyle: ShapePath.RoundCap
                fillColor: "transparent"
                PathAngleArc {
                    centerX: dial.width / 2
                    centerY: dial.width / 2
                    radiusX: (dial.width - Theme.px(5)) / 2
                    radiusY: radiusX
                    startAngle: -90
                    sweepAngle: root.fraction * 360
                }
            }
        }
        Repeater {
            model: root.visible ? 60 : 0
            delegate: Item {
                id: tick
                required property int index
                anchors.fill: parent
                rotation: index * 6
                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: Theme.px(12)
                    width: 1
                    height: Theme.px(tick.index % 5 ? 3 : 7)
                    color: tick.index % 5 ? Theme.textFaint : Theme.ok
                }
            }
        }
        Column {
            anchors.centerIn: parent
            width: parent.width - Theme.px(48)
            spacing: Theme.px(6)
            Sym {
                anchors.horizontalCenter: parent.horizontalCenter
                name: "alarm"
                size: Theme.type(22)
                color: Theme.ok
            }
            Text {
                width: parent.width
                text: root.remaining
                font.family: Theme.fontNumeric
                font.pixelSize: Theme.type(36)
                font.weight: Theme.weightBold
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: Theme.type(14)
                horizontalAlignment: Text.AlignHCenter
                color: Theme.textHi
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: Reminders.nextDueLabel
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textMid
            }
        }
    }

    Text {
        width: parent.width
        text: root.next?.message || I18n.tr("Reminder")
        textFormat: Text.PlainText
        maximumLineCount: 2
        wrapMode: Text.Wrap
        elide: Text.ElideRight
        horizontalAlignment: Text.AlignHCenter
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.heading
        font.weight: Theme.weightSemibold
        color: Theme.textHi
    }

    Row {
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: Theme.px(8)
        ActionButton {
            objectName: "reminderLater"
            glyph: "alarm"
            label: I18n.tr("+5 min")
            onTriggered: {
                // Both the clock and the helper use whole minutes. Keep the
                // displayed due time five minutes later even mid-minute.
                const left = Math.floor(Reminders.nextDue / 60) - Math.floor(Date.now() / 60000);
                if (root.next)
                    Reminders.run(["snooze", root.next.id, String(Math.max(0, left) + 5)]);
            }
        }
        ActionButton {
            objectName: "reminderDone"
            glyph: "check"
            label: I18n.tr("Done")
            fill: Theme.ok
            tint: Theme.popoutSurface
            onTriggered: if (root.next) Reminders.cancel(root.next.id)
        }
    }
}
