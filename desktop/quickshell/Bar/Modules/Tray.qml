pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Services.SystemTray
import ".."
import "../../Common"

// The system tray, collapsed to a chevron until it is wanted.
//
// Tray icons are the least designed pixels on any desktop — every application
// ships its own, at its own weight, in its own palette — so the redesign keeps
// them behind a disclosure rather than letting them set the tone of the bar.
// The strip slides out of zero width; nothing pops.
BarModule {
    id: root

    moduleId: "tray"

    // Session state, seeded from the module's setting. Deliberately not
    // written back on every toggle: this is a glance, not a preference, and
    // persisting it would rewrite settings.json on a chevron click.
    property bool expanded: Settings.modOpts.tray.expanded || !folds
    // Off where it has a line of its own: the icons are simply there.
    property bool folds: true

    Rectangle {
        id: pill

        implicitWidth: layout.implicitWidth + 8
        implicitHeight: Theme.chipHeight
        radius: Theme.chipRadius
        color: "transparent"
        anchors.verticalCenter: parent.verticalCenter

        Behavior on color {
            ColorAnimation { duration: Theme.surfaceDuration }
        }

        Row {
            id: layout
            anchors.verticalCenter: parent.verticalCenter
            x: 4
            spacing: 0

            Item {
                id: chevron
                objectName: "trayChevron"
                visible: root.folds

                width: 24
                height: 24
                anchors.verticalCenter: parent.verticalCenter

                BarHover {
                    id: chevronHover
                    anchors.fill: parent
                    host: root.host
                    target: chevron
                    hitArea: chevronMouse
                    radius: Theme.chipRadius
                    pressed: chevronMouse.pressed
                    tint: Theme.barTextHi
                    pressPoint: Qt.point(chevronMouse.mouseX,
                        chevronMouse.mouseY + chevronMouse.y)
                }

                Sym {
                    anchors.centerIn: parent
                    name: "chevron_left"
                    size: Theme.iconMedium
                    symWeight: 600
                    color: chevronHover.over || root.expanded
                        ? Theme.barTextHi : Theme.barIcon
                    rotation: root.expanded ? 180 : 0

                    Behavior on rotation {
                        NumberAnimation {
                            duration: Theme.expandDuration
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: Theme.springCurve
                        }
                    }
                }

                // The bar's full height, like every bar target.
                MouseArea {
                    id: chevronMouse
                    anchors.centerIn: parent
                    width: parent.width
                    height: Math.max(parent.height, Theme.barHeight)
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.expanded = !root.expanded
                }

                BarTooltip {
                    check: chevronHover.check
                    text: root.expanded ? I18n.tr("Hide the apps in the tray")
                        : SystemTray.items.values.length === 1 ? I18n.tr("1 app in the tray")
                        : I18n.format("%1 apps in the tray", [SystemTray.items.values.length])
                    y: 32
                    x: (24 - width) / 2
                }
            }

            Item {
                anchors.verticalCenter: parent.verticalCenter
                width: root.expanded ? icons.implicitWidth : 0
                height: 26
                // Only while it opens or closes: an icon's name hangs below it.
                clip: width !== icons.implicitWidth
                opacity: root.expanded ? 1 : 0
                // Hidden once collapsed so the icons behind the zero-width
                // clip stop answering the bar-wide hover check.
                visible: root.expanded || width > 0.5

                // The icons fade over the whole reveal, so they arrive as
                // the clip opens rather than ahead of it. Both stop under
                // reduced motion; an added constant would not.
                Behavior on width {
                    NumberAnimation {
                        duration: Theme.expandDuration
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Theme.springCurve
                    }
                }

                Behavior on opacity {
                    NumberAnimation { duration: Theme.expandDuration }
                }

                Row {
                    id: icons
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2

                    Repeater {
                        model: SystemTray.items

                        delegate: Rectangle {
                            id: trayItem
                            objectName: "tray-" + modelData.id

                            required property SystemTrayItem modelData

                            width: 26
                            height: 26
                            radius: Theme.chipRadius
                            color: "transparent"
                            scale: itemMouse.pressed && !Theme.reducedMotion ? 0.88 : 1

                            BarHover {
                                id: itemHover
                                anchors.fill: parent
                                host: root.host
                                target: trayItem
                                radius: trayItem.radius
                                pressed: itemMouse.pressed
                                tint: Theme.barTextHi
                                pressPoint: Qt.point(itemMouse.mouseX, itemMouse.mouseY)
                            }

                            // Its menu is out.
                            Rectangle {
                                anchors.fill: parent
                                visible: TrayMenu.open && TrayMenu.item === trayItem.modelData
                                radius: parent.radius
                                color: Theme.barChipHover
                            }

                            Behavior on scale {
                                NumberAnimation {
                                    duration: Theme.pressDuration
                                    easing.type: Easing.BezierSpline
                                    easing.bezierCurve: Theme.springCurve
                                }
                            }

                            Image {
                                id: trayIcon
                                anchors.centerIn: parent
                                width: 15
                                height: 15
                                sourceSize: Qt.size(30, 30)
                                fillMode: Image.PreserveAspectFit
                                source: trayItem.modelData.icon
                                smooth: true
                            }

                            MouseArea {
                                id: itemMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                                cursorShape: Qt.PointingHandCursor
                                onClicked: mouse => {
                                    // An item that only offers a menu has
                                    // nothing to activate; opening the menu is
                                    // the primary action for it.
                                    if (mouse.button === Qt.RightButton
                                            || trayItem.modelData.onlyMenu) {
                                        if (trayItem.modelData.hasMenu)
                                            TrayMenu.toggle(trayItem.modelData, root.host, root.isle, trayItem);
                                        return;
                                    }
                                    if (mouse.button === Qt.MiddleButton) {
                                        trayItem.modelData.secondaryActivate();
                                        return;
                                    }
                                    trayItem.modelData.activate();
                                }
                                onWheel: wheel => {
                                    const delta = wheel.angleDelta.y !== 0
                                        ? wheel.angleDelta.y : wheel.angleDelta.x;
                                    if (delta !== 0)
                                        trayItem.modelData.scroll(delta, false);
                                    wheel.accepted = true;
                                }
                            }

                            BarTooltip {
                                check: itemHover.check
                                text: TrayMenu.nameOf(trayItem.modelData)
                                y: trayItem.height + 11
                                x: (trayItem.width - width) / 2
                            }
                        }
                    }
                }
            }
        }
    }
}
