pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "../../Common/PanelRegistryData.js" as PanelRegistry
import ".."

// The small panel a status icon on the menubar opens, under that icon: the
// sound, Wi-Fi, Bluetooth, the battery or the notifications, and nothing else
// (owner's decision, 2026-12-29). The Control Center shows the same pages.
//
// One instance presents them all, by the panel's name (PanelRegistryData), so
// going from one icon to the next is one panel that moves and changes rather
// than a row of them.
Surface {
    id: root

    // The page of the panel name being presented.
    property string page: "sound"
    readonly property bool inbox: page === "notifications" && Island.active && width >= Theme.px(650)

    padding: Theme.px(20)
    spacing: 0
    readonly property real preferred: Island.active && availableWidth > 0 ? availableWidth : Theme.px(380)
    implicitWidth: availableWidth > 0 ? Math.min(preferred, availableWidth) : preferred
    implicitHeight: headRoom + headGap + viewport.height + padding * 2 + arrivalRoom + inboxTools.height

    // The battery's number says what the panel is about; the rest have a name.
    readonly property bool named: page !== "power" || !Battery.isLaptop || Island.active
    readonly property real headGap: named ? Theme.px(10) : 0
    readonly property real headRoom: named ? head.height : 0
    readonly property real arrivalRoom: arrival.showing ? arrival.height + Theme.px(12) : 0
    readonly property real bodyLimit: availableHeight > 0
        ? Math.max(1, availableHeight - padding * 2 - headRoom - headGap - arrivalRoom - inboxTools.height) : Infinity

    // Held here, or Qt 6.12's garbage collector may drop its properties
    // (tests/quickshell/scroll-held-objects.test.cjs).
    readonly property var held: [view]

    Component.onCompleted: page = PanelRegistry.statusPage(Popouts.currentName) || "sound"

    // Another surface takes over: this is the outgoing half of a cross-fade
    // and keeps showing what it showed.
    function syncTarget(name: string): void {
        const next = Popouts.open ? PanelRegistry.statusPage(Popouts.currentName) : "";
        if (next !== "" && next !== root.page) {
            root.page = next;
            flick.contentY = 0;
        }
    }

    Connections {
        target: Popouts

        function onChanged() {
            root.syncTarget(Popouts.currentName);
        }
    }

    Claim {
        active: root.visible
        onClaimed: {
            WifiState.ensure();
            BluetoothState.ensure();
            Battery.ensure();
        }
    }

    PageHead {
        id: head
        visible: root.named
        title: root.page === "network" ? I18n.tr("Wi-Fi") : root.page === "bluetooth" ? I18n.tr("Bluetooth")
            : root.page === "power" ? (Battery.isLaptop ? I18n.tr("Battery") : I18n.tr("Power mode"))
            : root.page === "notifications" ? I18n.tr("Notifications") : I18n.tr("Sound")

        extrasInset: pageSwitch.visible ? (pageSwitch.trackWidth - pageSwitch.width) / 2 : 0

        PageSwitch { id: pageSwitch; page: root.page }

        Text {
            visible: root.inbox
            anchors.verticalCenter: parent.verticalCenter
            text: I18n.tr("Focus")
            color: Theme.textLow
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
        }
        Toggle {
            visible: root.inbox
            anchors.verticalCenter: parent.verticalCenter
            metrics: Theme.switchCompact
            checked: Notifs.dnd
            accessibleName: I18n.tr("Focus: silences notifications")
            onToggled: value => Notifs.setDnd(value)
        }

        PanelLink {
            objectName: "notificationsClear"
            visible: root.page === "notifications" && Notifs.count > 0
            anchors.verticalCenter: parent.verticalCenter
            quiet: true
            text: root.inbox ? I18n.tr("Clear all") : I18n.tr("Clear")
            accessibleName: I18n.tr("Clear all")
            onClicked: Notifs.clearAll()
        }
    }

    Item { visible: root.named; width: 1; height: root.headGap }

    Row {
        id: inboxTools
        width: parent.width
        height: visible ? Theme.px(36) : 0
        visible: root.page === "notifications" && Island.active && (Notifs.unreadMessages.length > 0 || InboxSession.canUndo)
        spacing: Theme.px(20)
        PanelLink {
            objectName: "inboxReadAll"
            visible: Notifs.unreadMessages.length > 0
            text: I18n.tr("Mark all as read")
            onClicked: InboxSession.markAll()
        }
        PanelLink {
            objectName: "inboxUndo"
            visible: InboxSession.canUndo
            text: I18n.tr("Undo dismiss")
            onClicked: InboxSession.undo()
        }
    }

    // What arrives while the panel covers the corner toasts use.
    Item {
        visible: arrival.showing
        width: parent.width
        height: root.arrivalRoom

        DrawerArrival {
            id: arrival
            width: parent.width
            currentTab: root.page
        }
    }

    Item {
        id: viewport
        // Rows light up past the text on both sides.
        readonly property real reach: Theme.px(12)
        x: -reach
        width: parent.width + reach * 2
        height: Math.min(view.implicitHeight, root.bodyLimit)

        Flickable {
            id: flick
            anchors.fill: parent
            contentWidth: width
            contentHeight: view.implicitHeight
            interactive: contentHeight > height + 1
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.VerticalFlick
            clip: interactive

            Loader {
                id: view
                x: viewport.reach
                width: flick.width - 2 * x
                sourceComponent: root.inbox ? inboxPage : root.page === "network" ? networkPage : root.page === "bluetooth" ? bluetoothPage
                    : root.page === "power" ? powerPage : root.page === "notifications" ? notificationsPage : soundPage
            }
        }

        ScrollChrome {
            anchors.fill: parent
            target: flick
            edgeColor: root.surfaceColor
        }
    }

    Component { id: soundPage; DrawerSound {} }
    Component { id: networkPage; DrawerNetwork {} }
    Component { id: bluetoothPage; DrawerBluetooth {} }
    Component { id: powerPage; DrawerPower {} }
    Component { id: inboxPage; IslandInbox {} }
    Component { id: notificationsPage; DrawerNotifications {} }
}
