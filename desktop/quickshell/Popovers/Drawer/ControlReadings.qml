pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "../../Common/SysInfoHelpers.js" as SysInfoHelpers
import "ControlHelpers.js" as ControlHelpers

// How the computer is doing, as four numbers. A press opens the busiest apps
// behind them. A number that needs a look turns amber, one that needs doing
// something about it red. Storage is decimal and memory binary
// (docs/shell-states.md).
Item {
    id: root

    property bool open: false
    readonly property var shown: [
        { label: I18n.tr("Processor"), value: SysInfo.cpuUsageKnown ? Math.round(SysInfo.cpuUsage) + "%" : "–", severity: 0 },
        { label: I18n.tr("Memory"), value: SysInfo.memKnown ? SysInfoHelpers.formatIecBytes(SysInfo.memUsedBytes) : "–",
            severity: SysInfo.memKnown ? ControlHelpers.severity(SysInfo.memUsage, 85, 95) : 0 },
        { label: I18n.tr("Disk free"), value: SysInfo.rootFsKnown
            ? SysInfoHelpers.formatStorageBytes(SysInfo.rootFsAvailableBytes) : "–",
            severity: SysInfo.rootFsKnown ? ControlHelpers.severity(SysInfo.rootFsUsage, 80, 90) : 0 },
        { label: I18n.tr("Heat"), value: SysInfo.cpuTempKnown ? SysInfo.cpuTemp + "°" : "",
            severity: SysInfo.cpuTempKnown ? ControlHelpers.severity(SysInfo.cpuTemp, 90, 97) : 0 }
    ]
    signal pressed()

    width: parent ? parent.width : 0
    height: row.implicitHeight + Theme.px(14)
    activeFocusOnTab: visible
    Accessible.role: Accessible.Button
    Accessible.name: open ? I18n.tr("Hide the busiest apps") : I18n.tr("Show the busiest apps")
    Accessible.description: shown.filter(item => item.value !== "").map(item => item.label + " " + item.value).join(", ")
    Accessible.onPressAction: root.pressed()

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            root.pressed();
            event.accepted = true;
        }
    }

    Row {
        id: row
        y: Theme.px(12)
        width: parent.width

        Repeater {
            model: 4

            delegate: Column {
                id: cell
                required property int index
                readonly property var reading: root.shown[index]
                readonly property color ink: reading.severity === 2 ? Theme.redText
                    : reading.severity === 1 ? Theme.amber : Theme.textHi
                width: row.width / 4
                opacity: reading.value === "" ? 0 : 1

                Text {
                    width: parent.width
                    text: cell.reading.value
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.type(17)
                    font.weight: Theme.weightBold
                    font.letterSpacing: -0.2
                    font.features: Theme.tabularNumberFeatures
                    color: cell.ink
                    Accessible.ignored: true
                }

                Text {
                    width: parent.width
                    text: cell.reading.label
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.type(12.5)
                    color: mouse.containsMouse ? Theme.textHi : Theme.textMid
                    Accessible.ignored: true
                }
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        anchors.margins: -Theme.px(4)
        radius: Theme.px(10)
        color: "transparent"
        border.width: Theme.focusWidth(root.activeFocus)
        border.color: Theme.focusRing
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            root.forceActiveFocus();
            root.pressed();
        }
    }
}
