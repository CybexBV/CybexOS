pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "../../Common/SysInfoHelpers.js" as SysInfoHelpers
import "ControlHelpers.js" as ControlHelpers
import "DrawerFormat.js" as DrawerFormat

// The tray over the footer's readings: how busy the processor is, how full
// memory and disk are, and the processes behind it. A reading that needs a
// look turns amber, one that needs doing something red. Storage is decimal
// and memory binary (docs/shell-states.md).
Column {
    id: root

    property int maxRows: 3

    width: parent ? parent.width : 0
    topPadding: Theme.scaled(3)

    component Meter: Item {
        id: meter

        required property string label
        required property bool known
        required property real percent
        required property string reading
        property int severity: 0

        width: root.width
        height: Math.max(Theme.scaled(27), name.implicitHeight + Theme.scaled(8))
        Accessible.role: Accessible.StaticText
        Accessible.name: label + ": " + reading

        Text {
            id: name
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(9)
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.scaled(62)
            text: meter.label
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightMedium
            color: Theme.textHi
            Accessible.ignored: true
        }

        Rectangle {
            anchors.left: name.right
            anchors.right: value.left
            anchors.rightMargin: Theme.scaled(10)
            anchors.verticalCenter: parent.verticalCenter
            height: Theme.scaled(5)
            radius: height / 2
            color: Theme.chipHover

            Rectangle {
                width: meter.known ? Math.max(parent.height, parent.width * Math.max(0, Math.min(100, meter.percent)) / 100) : 0
                height: parent.height
                radius: parent.radius
                color: meter.severity === 2 ? Theme.red : meter.severity === 1 ? Theme.amber : Theme.accent

                Behavior on width {
                    NumberAnimation { duration: Theme.expandDuration; easing.type: Easing.OutCubic }
                }
            }
        }

        Text {
            id: value
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(9)
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.scaled(112)
            horizontalAlignment: Text.AlignRight
            text: meter.reading
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.features: Theme.tabularNumberFeatures
            color: meter.severity === 2 ? Theme.redText : meter.severity === 1 ? Theme.amber : Theme.textMid
            Accessible.ignored: true
        }
    }

    Meter {
        label: I18n.tr("CPU")
        known: SysInfo.cpuUsageKnown
        percent: SysInfo.cpuUsage
        reading: [SysInfo.cpuUsageKnown ? Math.round(SysInfo.cpuUsage) + "%" : I18n.tr("Unavailable"),
            SysInfo.cpuTempKnown ? SysInfo.cpuTemp + " °C" : ""].filter(Boolean).join(" · ")
        severity: SysInfo.cpuTempKnown ? ControlHelpers.severity(SysInfo.cpuTemp, 90, 97) : 0
    }
    Meter {
        label: I18n.tr("Memory")
        known: SysInfo.memKnown
        percent: SysInfo.memUsage
        reading: SysInfo.memKnown ? DrawerFormat.pair(SysInfoHelpers.formatIecBytes(SysInfo.memUsedBytes),
            SysInfoHelpers.formatIecBytes(SysInfo.memTotalBytes)) : I18n.tr("Unavailable")
        severity: SysInfo.memKnown ? ControlHelpers.severity(SysInfo.memUsage, 85, 95) : 0
    }
    Meter {
        label: I18n.tr("Disk")
        known: SysInfo.rootFsKnown
        percent: SysInfo.rootFsUsage
        reading: SysInfo.rootFsKnown
            ? I18n.format("%1 free", [SysInfoHelpers.formatStorageBytes(SysInfo.rootFsAvailableBytes)])
            : I18n.tr("Unavailable")
        severity: SysInfo.rootFsKnown ? ControlHelpers.severity(SysInfo.rootFsUsage, 80, 90) : 0
    }

    Rectangle {
        x: Theme.scaled(4)
        width: parent.width - 2 * x
        height: 1
        color: Theme.hairlineSoft
    }

    DrawerProcesses {
        x: Theme.scaled(2)
        width: parent.width - 2 * x
        maxRows: root.maxRows
    }
}
