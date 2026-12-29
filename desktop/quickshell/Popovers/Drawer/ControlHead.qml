pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "../../Common/BatteryViewHelpers.js" as BatteryView
import "ControlHelpers.js" as ControlHelpers
import "DrawerFormat.js" as DrawerFormat

// The Control Center's first line says how the computer is doing: how long
// the battery lasts, or for one on mains power whether anything needs a look.
// It opens the tray behind it. Beside it: lock, Settings and the session.
Item {
    id: root

    property string openTray: ""
    signal trayRequested(string name)

    readonly property bool battery: Battery.isLaptop
    readonly property int level: Math.round(Battery.percent)
    readonly property bool discharging: !Battery.pluggedIn
    readonly property bool critical: battery && discharging && level <= Settings.modOpts.batt.critAt
    readonly property bool warning: battery && discharging && level <= Settings.modOpts.batt.warnAt
    readonly property color warningColor: critical ? Theme.redText : Theme.amber
    readonly property string tray: battery ? "power" : "system"
    readonly property string profile: !PowerProfileState.ready ? ""
        : PowerProfileState.powerSaver ? I18n.tr("Saver")
        : PowerProfileState.profile === PowerProfileState.performanceValue ? I18n.tr("Performance")
        : I18n.tr("Balanced")

    readonly property var lasting: ControlHelpers.batteryHeadline({
        charging: Battery.charging,
        pluggedIn: Battery.pluggedIn,
        seconds: !Battery.device ? 0 : Battery.charging ? Battery.device.timeToFull : Battery.device.timeToEmpty
    })
    // What is wrong with a computer that has no battery to speak of, if
    // anything is. Only what asks for something to be done now.
    readonly property string concern: ControlHelpers.concern({
        disk: SysInfo.rootFsKnown && ControlHelpers.severity(SysInfo.rootFsUsage, 80, 90) === 2 ? 2 : 0,
        memory: SysInfo.memKnown && ControlHelpers.severity(SysInfo.memUsage, 85, 95) === 2 ? 2 : 0,
        heat: SysInfo.cpuTempKnown && ControlHelpers.severity(SysInfo.cpuTemp, 90, 97) === 2 ? 2 : 0
    })

    readonly property string headline: battery
        ? (lasting.kind === "left" ? I18n.format("%1 left", [BatteryView.formatDuration(lasting.seconds)])
            : lasting.kind === "charging" ? I18n.format("Full in %1", [BatteryView.formatDuration(lasting.seconds)])
            : lasting.kind === "level" ? I18n.format("%1% left", [level])
            : Battery.statusText)
        : concern === "disk" ? I18n.tr("The disk is almost full")
        : concern === "memory" ? I18n.tr("Memory is almost full")
        : concern === "heat" ? I18n.tr("The computer is running hot")
        : I18n.tr("Everything is fine")
    readonly property string detail: (battery
        ? [level + "%", profile]
        : [Updates.checkedAt && !Updates.hasUpdates && !Updates.ready && Updates.error === "" ? I18n.tr("Up to date") : "",
            SysInfo.uptimeKnown ? I18n.format("On for %1", [DrawerFormat.shortUptime(SysInfo.uptimeSecs)]) : "",
            profile]).filter(Boolean).join(" · ")

    width: parent ? parent.width : 0
    implicitHeight: Math.max(Theme.scaled(41), copy.implicitHeight + Theme.scaled(8))
    height: implicitHeight

    Claim {
        active: root.visible
        onClaimed: {
            Battery.ensure();
            PowerProfileState.ensure();
        }
    }

    Rectangle {
        id: state
        objectName: "controlState"
        anchors.left: parent.left
        anchors.right: buttons.left
        anchors.rightMargin: Theme.scaled(5)
        height: parent.height
        radius: Theme.controlMarkRadius
        color: stateMouse.containsMouse || root.openTray === root.tray ? Theme.controlTile : "transparent"
        border.width: Theme.focusWidth(activeFocus)
        border.color: Theme.focusRing
        activeFocusOnTab: true
        Accessible.role: Accessible.ButtonMenu
        Accessible.name: root.headline
        Accessible.description: root.detail
        Accessible.onPressAction: root.trayRequested(root.tray)

        Behavior on color {
            ColorAnimation { duration: Theme.chipFadeDuration }
        }

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                root.trayRequested(root.tray);
                event.accepted = true;
            }
        }

        // The battery, filled as far as it is charged.
        Item {
            id: cell
            visible: root.battery
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(7)
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.scaled(38)
            height: Theme.scaled(18)

            Rectangle {
                width: parent.width - Theme.scaled(4)
                height: parent.height
                radius: Theme.scaled(6)
                color: "transparent"
                border.width: 1.5
                border.color: Theme.textMid

                Rectangle {
                    x: Theme.scaled(2.6)
                    y: x
                    width: Math.max(Theme.scaled(2), (parent.width - 2 * x) * Math.max(0, Math.min(100, root.level)) / 100)
                    height: parent.height - 2 * y
                    radius: Math.min(width / 2, Theme.scaled(3.6))
                    color: root.critical ? Theme.red : root.warning ? Theme.amber : Theme.ok
                }
            }

            Rectangle {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.scaled(2.2)
                height: Theme.scaled(7)
                radius: width / 2
                color: Theme.textMid
            }

            Sym {
                visible: Battery.pluggedIn
                x: (parent.width - Theme.scaled(4) - width) / 2
                anchors.verticalCenter: parent.verticalCenter
                name: "bolt"
                size: Theme.iconSmall
                color: Theme.dark ? "#ffffff" : Theme.textHi
            }
        }

        Rectangle {
            id: emblem
            visible: !root.battery
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(4)
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.scaled(33)
            height: width
            radius: Theme.scaled(10)
            color: Theme.chipHover

            BrandIcon {
                anchors.centerIn: parent
                width: Theme.scaled(19)
                height: width
                name: "cybexos"
            }
        }

        Column {
            id: copy
            anchors.left: root.battery ? cell.right : emblem.right
            anchors.leftMargin: Theme.scaled(10)
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(6)
            anchors.verticalCenter: parent.verticalCenter

            Text {
                width: parent.width
                text: root.headline
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.heading
                font.weight: Theme.weightSemibold
                font.letterSpacing: -0.2
                color: root.warning ? root.warningColor : root.concern !== "" ? Theme.amber : Theme.textHi
                Accessible.ignored: true
            }

            Text {
                width: parent.width
                visible: text !== ""
                text: root.detail
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.features: Theme.tabularNumberFeatures
                color: Theme.textMid
                Accessible.ignored: true
            }
        }

        MouseArea {
            id: stateMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                state.forceActiveFocus();
                root.trayRequested(root.tray);
            }
        }
    }

    component HeadButton: DrawerIconButton {
        property bool held: false
        anchors.verticalCenter: parent ? parent.verticalCenter : undefined
        width: Theme.scaled(34)
        height: width
        radius: Theme.controlMarkRadius
        glyphSize: Theme.scaled(16, Theme.typeScale)
        color: held ? Theme.controlTileHover : Theme.controlTile
        tint: held ? Theme.textHi : Theme.textMid
    }

    Row {
        id: buttons
        anchors.right: parent.right
        height: parent.height
        spacing: Theme.scaled(5)

        HeadButton {
            objectName: "controlLock"
            glyph: "lock"
            accessibleName: I18n.tr("Lock")
            onClicked: {
                Popouts.close();
                Session.lock();
            }
        }
        HeadButton {
            objectName: "controlSettings"
            glyph: "settings"
            accessibleName: I18n.tr("Settings")
            onClicked: Settings.showPanel(undefined, Popouts.hostScreenName)
        }
        HeadButton {
            objectName: "controlSession"
            glyph: "power_settings_new"
            held: root.openTray === "session"
            accessibleName: I18n.tr("Sleep, restart or shut down")
            Accessible.role: Accessible.ButtonMenu
            onClicked: root.trayRequested("session")
        }
    }
}
