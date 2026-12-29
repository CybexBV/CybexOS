pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "../../Common/PanelRegistryData.js" as PanelRegistry

// The compact Control Center's header (Settings.compactControls, the
// approved 2026-12 design), in place of the tab strip. On Overview it is the
// title with two actions: Settings, and the round session button whose menu
// (Sleep, Restart…, Shut down…, Log out…) the session row owns
// (DrawerSessionFooter.headerPowerOpener). On every other tab it is a back
// button named after the tab, which returns to Overview, and Close.
//
// Every tab stays reachable without the strip: Wi-Fi and Bluetooth from
// their cards, Sound from the volume row, Power and Notifications from the
// foot, and each bar glyph and IPC name as before.
Item {
    id: root

    property string tab: "overview"
    readonly property bool overview: tab === "overview"
    // The session button, for the session row's Power menu to hang from.
    readonly property Item powerButton: sessionButton
    signal powerMenuRequested()

    // The same names the tab strip shows in full (DrawerTabs.tabMeta).
    readonly property var titles: ({
        overview: I18n.tr("Control Center"),
        sound: I18n.tr("Sound"),
        network: I18n.tr("Network"),
        bluetooth: I18n.tr("Bluetooth"),
        power: I18n.tr("Power"),
        notifications: I18n.tr("Notifications")
    })
    readonly property string title: titles[tab] || titles.overview

    width: parent ? parent.width : 0
    height: implicitHeight
    implicitHeight: Math.max(Theme.scaled(40), titleText.implicitHeight + Theme.scaled(8))
    Accessible.role: Accessible.Grouping
    Accessible.name: title

    function goBack() {
        const name = PanelRegistry.nameForTab("overview");
        if (name !== "")
            Popouts.openPanel(name, Popouts.island);
    }

    // ---- Overview: title, Settings, session ------------------------------
    Text {
        id: titleText
        visible: root.overview
        anchors.left: parent.left
        anchors.leftMargin: Theme.scaled(4)
        anchors.right: overviewActions.left
        anchors.rightMargin: Theme.controlSpacing
        anchors.verticalCenter: parent.verticalCenter
        text: root.titles.overview
        elide: Text.ElideRight
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.title
        font.weight: Theme.weightSemibold
        color: Theme.textHi
        Accessible.role: Accessible.Heading
        Accessible.name: text
    }

    Row {
        id: overviewActions
        visible: root.overview
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.scaled(6)

        DrawerIconButton {
            objectName: "compactSettings"
            anchors.verticalCenter: parent.verticalCenter
            glyph: "settings"
            radius: width / 2
            color: Theme.chip
            accessibleName: I18n.tr("Settings")
            onClicked: Settings.showPanel(undefined, Popouts.hostScreenName)
        }

        DrawerIconButton {
            id: sessionButton
            objectName: "compactSession"
            anchors.verticalCenter: parent.verticalCenter
            glyph: "power_settings_new"
            radius: width / 2
            color: Theme.chip
            accessibleName: I18n.tr("Session and power")
            Accessible.role: Accessible.ButtonMenu
            Accessible.description: I18n.tr("Sleep, restart, shut down or log out")
            Keys.onUpPressed: root.powerMenuRequested()
            Keys.onDownPressed: root.powerMenuRequested()
            onClicked: root.powerMenuRequested()
        }
    }

    // ---- other tabs: back, Close ------------------------------------------
    Rectangle {
        id: backButton
        objectName: "compactBack"
        visible: !root.overview
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(backRow.implicitWidth + Theme.scaled(8) * 2,
            parent.width - closeButton.width - Theme.controlSpacing)
        height: Math.max(Theme.inlineActionHeight, backRow.implicitHeight + Theme.scaled(6))
        radius: Theme.chipRadius
        color: "transparent"
        border.width: Theme.focusWidth(activeFocus)
        border.color: Theme.focusRing
        activeFocusOnTab: visible
        Accessible.role: Accessible.Button
        Accessible.name: I18n.tr("Back to Control Center")
        Accessible.description: root.title
        Accessible.onPressAction: root.goBack()

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                    || event.key === Qt.Key_Space || event.key === Qt.Key_Backspace) {
                root.goBack();
                event.accepted = true;
            }
        }

        StateLayer {
            anchors.fill: parent
            radius: parent.radius
            hovered: backMouse.containsMouse
            pressed: backMouse.pressed
            tint: Theme.textHi
            pressPoint: Qt.point(backMouse.mouseX, backMouse.mouseY)
        }

        Row {
            id: backRow
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(4)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.scaled(4)

            Sym {
                anchors.verticalCenter: parent.verticalCenter
                name: "chevron_left"
                size: Theme.iconMedium
                color: Theme.textHi
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.title
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.title
                font.weight: Theme.weightSemibold
                color: Theme.textHi
                Accessible.ignored: true
            }
        }

        MouseArea {
            id: backMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.goBack()
        }
    }

    DrawerIconButton {
        id: closeButton
        objectName: "compactClose"
        visible: !root.overview
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        glyph: "close"
        radius: width / 2
        color: Theme.hoverFill
        accessibleName: I18n.tr("Close")
        onClicked: Popouts.close()
    }
}
