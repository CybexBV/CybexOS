pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "../../Common/PanelRegistryData.js" as PanelRegistry
import "../../Common/MotionHelpers.js" as MotionHelpers
import ".."

// The edge drawer: the one surface every status glyph opens, per the 2026-09
// redesign (Claude Design project 8cf85161, direction 2). A tab strip —
// Overview · Sound · Network · Bluetooth · Power · Notifications — sits above the
// tab body; the popout host attaches the surface flush under the bar and pins
// it to the right screen edge (PanelRegistryData `attached` + `edge`).
//
// Each established popout name (control, audio, wifi, battery, notifications,
// usage, …) presents one tab of this same component, so IPC names, the bar's
// held states and hover-crossing all keep working unchanged. The host keys
// its slots by source, so every one of those names reuses this same instance
// and a tab switch swaps content in place instead of cross-fading a clone.
//
// Only the body scrolls. The tabs stay above it and the session row
// (DrawerSessionFooter) stays pinned below it on every tab, so Lock and
// Restart are one click away however long a tab is. Tab order follows the
// layout: tabs, then the body, then the session row.
Surface {
    id: root

    property string tab: "overview"
    property bool closedSinceShown: false
    // Another panel is showing where the drawer was.
    property bool away: false
    // Prewarm DrawerNotifications right after the prewarmed drawer finishes
    // loading. Using a synchronous load once the drawer itself is ready ensures
    // Qt actually builds the tab behind the hidden window instead of stalling
    // an async incubator until Super+N opens.
    property bool notificationsWarm: false
    // The compact Control Center (Settings.compactControls, the approved
    // 2026-12 design): a header with Settings and the session button, or a
    // back button on a detail tab, in place of the tab strip; Overview's
    // compact layout; and the compact session row. Off keeps the drawer as
    // it was.
    readonly property bool compact: Settings.compactControls === true
    readonly property Item headerItem: compact ? compactHeader : drawerTabs

    padding: Theme.panelPadding
    spacing: Theme.scaled(14)
    implicitWidth: Theme.drawerWidth

    readonly property real bodyHeightLimit: availableHeight > 0
        ? Math.max(1, availableHeight - padding * 2
            - root.headerItem.height - spacing
            - (drawerArrival.visible ? drawerArrival.height + spacing : 0)
            - sessionFooter.height - spacing)
        : Math.max(1, bodyLoader.implicitHeight)
    // The same envelope for content that adapts to it (Overview's process
    // rows); 0 while the host gives none, so nothing reads its own height.
    readonly property real bodyHeightBudget: availableHeight > 0 ? bodyHeightLimit : 0
    // Values, links and switches stay 12 px clear of the scroll thumb's lane
    // (ScrollChrome: 2 px margin, 3 px thumb) while the body scrolls. Only a
    // body that already overflows narrows, and narrowing only makes it taller,
    // so the gutter cannot toggle itself back off.
    readonly property real scrollGutter: bodyFlick.interactive ? Theme.scaled(12) + 5 : 0

    onTabChanged: {
        bodyFlick.cancelFlick();
        bodyFlick.contentY = 0;
    }

    // One tab's body. Going deeper or further along the tabs it comes in
    // from the right, going back from the left, while the one before it
    // leaves the other way (PageEnter, PageLeave).
    component TabPage: Loader {
        id: page

        required property string name
        property bool visited: false
        property bool leaving: false
        // Where it was scrolled to when it was left.
        property real leftAt: 0
        readonly property bool selected: root.tab === name

        onSelectedChanged: if (selected) visited = true
        Component.onCompleted: if (selected) visited = true
        width: parent ? parent.width : 0
        y: leaving ? -leftAt : 0
        active: visited
        visible: selected || leaving
        transform: Translate { id: pageShift }

        function enter(way) {
            leave.settle();
            pageEnter.play(way);
        }

        // Before the tab changes, so its body is never hidden in between.
        function prepareToLeave(way) {
            pageEnter.stop();
            leftAt = bodyFlick.contentY;
            leaving = way !== 0;
        }

        PageEnter { id: pageEnter; page: page; shift: pageShift }
        PageLeave { id: leave; page: page; shift: pageShift; onLeft: page.leaving = false }

        function startLeaving(way) {
            leave.play(way);
        }
    }

    // Shows a tab; `turn` when the drawer was already showing another one.
    function showTab(name: string, turn: bool): void {
        if (name === root.tab)
            return;
        const way = turn ? MotionHelpers.direction(Settings.drawerTabs.map(entry => entry.id),
            root.tab, name, root.compact ? "overview" : "") : 0;
        const before = bodyLoader.pageFor(root.tab);
        before.prepareToLeave(way);
        root.tab = name;
        before.startLeaving(way);
        bodyLoader.pageFor(name).enter(way);
        headerEnter.play(root.compact ? way : 0);
    }

    PageEnter { id: headerEnter; page: compactHeader; shift: headerShift }

    function bodyContains(item) {
        let cursor = item;
        while (cursor) {
            if (cursor === bodyFlick.contentItem)
                return true;
            cursor = cursor.parent;
        }
        return false;
    }

    // Escape answers a pending session question, or closes the session row's
    // open menu, first; in the compact layout it then leaves a detail tab
    // for Overview; only then does it close the drawer
    // (PopoutPanel.handleEscape).
    function handleEscape(): bool {
        if (sessionFooter.confirming) {
            sessionFooter.cancel();
            return true;
        }
        if (sessionFooter.menuOpen) {
            sessionFooter.dismissMenu();
            return true;
        }
        // The compact layout's detail tabs step back to Overview first, as
        // their back button does.
        if (root.compact && root.tab !== "overview") {
            compactHeader.goBack();
            return true;
        }
        return false;
    }

    function revealFocus(item) {
        if (!item || !bodyFlick.interactive || !bodyContains(item))
            return;
        Qt.callLater(() => {
            if (!item || !item.visible || !root.bodyContains(item))
                return;
            const point = item.mapToItem(bodyFlick.contentItem, 0, 0);
            // Clear of the body's 24 px edge fades, not under them.
            const margin = bodyChrome.fadeSize + Theme.scaled(4);
            const itemHeight = Math.max(item.height, item.implicitHeight || 0);
            let next = bodyFlick.contentY;
            if (point.y < bodyFlick.contentY + margin)
                next = point.y - margin;
            else if (point.y + itemHeight
                    > bodyFlick.contentY + bodyFlick.height - margin)
                next = point.y + itemHeight - bodyFlick.height + margin;
            bodyFlick.contentY = Math.max(0, Math.min(next,
                bodyFlick.contentHeight - bodyFlick.height));
        });
    }

    Component.onCompleted: {
        const name = Popouts.currentName;
        tab = PanelRegistry.drawerTab(name) || "overview";
        // Built ahead of its first opening, which turns no page.
        closedSinceShown = !Popouts.open;
        Qt.callLater(() => { root.notificationsWarm = true; });
    }

    function syncTarget(name: string): void {
        if (!Popouts.open) {
            root.closedSinceShown = true;
            return;
        }
        if (name !== "" && name !== Popouts.currentName)
            return;
        const tab = PanelRegistry.drawerTab(Popouts.currentName);
        const turn = !root.closedSinceShown && !root.away;
        root.away = tab === "";
        if (tab === "")
            return;
        // A new opening forgets the heights the last one held.
        if (root.closedSinceShown) {
            root.closedSinceShown = false;
            bodyViewport.tabHeights = ({});
        }
        root.showTab(tab, turn);
        bodyViewport.remember();
    }

    // Follow the presenting name while it is a drawer name. When another
    // surface takes over (drawerTab resolves to ""), this instance is the
    // outgoing half of a cross-fade and must keep showing what it showed.
    Connections {
        target: Popouts

        function onChanged() {
            root.syncTarget(Popouts.currentName);
        }
    }

    DrawerTabs {
        id: drawerTabs
        visible: !root.compact
        width: parent.width
        current: root.tab
    }

    DrawerCompactHeader {
        id: compactHeader
        visible: root.compact
        width: parent.width
        tab: root.tab
        transform: Translate { id: headerShift }
        onPowerMenuRequested: sessionFooter.togglePowerMenu()
    }

    // New notifications that arrive while the drawer covers their corner
    // land here instead of as a toast over the drawer.
    DrawerArrival {
        id: drawerArrival
        width: parent.width
        currentTab: root.tab
        onOpenNotifications: root.showTab("notifications", true)
    }

    Item {
        id: bodyViewport

        // While the drawer stays open it is at least as tall as the other
        // tabs it has shown, so a tab switch never moves the session row
        // under the pointer. A tab's own content still grows and shrinks
        // (Overview's Show details), and the drawer starts over each time it
        // opens. Heights are the body's natural ones, before the scroll limit.
        property var tabHeights: ({})
        readonly property real otherTabsHeight: {
            let tallest = 0;
            for (const name in tabHeights) {
                if (name !== root.tab)
                    tallest = Math.max(tallest, tabHeights[name]);
            }
            return tallest;
        }
        readonly property real bodyHeight: bodyLoader.item ? bodyLoader.implicitHeight : 0

        function remember() {
            if (!Popouts.open || bodyHeight <= 1 || tabHeights[root.tab] === bodyHeight)
                return;
            const next = Object.assign({}, tabHeights);
            next[root.tab] = bodyHeight;
            tabHeights = next;
        }

        onBodyHeightChanged: remember()

        width: parent.width
        height: implicitHeight
        implicitHeight: Math.min(Math.max(bodyLoader.implicitHeight, otherTabsHeight),
            root.bodyHeightLimit)
        clip: true

        Flickable {
            id: bodyFlick

            anchors.fill: parent
            contentWidth: width
            contentHeight: bodyLoader.implicitHeight
            interactive: contentHeight > height + 1
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.VerticalFlick
            flickDeceleration: 3000
            clip: true

            // Keep visited tab bodies alive in per-tab Loaders (TabPage),
            // visible only while selected or for the moment they leave. Hidden tabs still release every
            // Claim immediately (visible === false), while switching tabs skips
            // destroying and rebuilding 500-850 line tab trees synchronously.
            Item {
                id: bodyLoader

                function pageFor(tab: string): Loader {
                    return tab === "sound" ? soundLoader
                        : tab === "network" ? networkLoader
                        : tab === "bluetooth" ? bluetoothLoader
                        : tab === "power" ? powerLoader
                        : tab === "notifications" ? notificationsLoader
                        : overviewLoader;
                }
                readonly property var activeLoader: pageFor(root.tab)
                readonly property var item: activeLoader ? activeLoader.item : null

                width: Math.max(0, bodyFlick.width - root.scrollGutter)
                implicitHeight: activeLoader ? activeLoader.implicitHeight : 0
                height: implicitHeight

                TabPage {
                    id: overviewLoader
                    name: "overview"
                    sourceComponent: overviewTab
                }
                TabPage {
                    id: soundLoader
                    name: "sound"
                    sourceComponent: soundTab
                }
                TabPage {
                    id: networkLoader
                    name: "network"
                    sourceComponent: networkTab
                }
                TabPage {
                    id: bluetoothLoader
                    name: "bluetooth"
                    sourceComponent: bluetoothTab
                }
                TabPage {
                    id: powerLoader
                    name: "power"
                    sourceComponent: powerTab
                }
                TabPage {
                    id: notificationsLoader
                    name: "notifications"
                    // DrawerNotifications holds no Claims, subprocesses or
                    // active timers while hidden; prewarming it once the drawer
                    // finishes loading makes cold Super+N instant.
                    active: visited || root.notificationsWarm
                    sourceComponent: notificationsTab
                }
            }
        }

        // A 24 px fade at whichever edge still has content past it.
        ScrollChrome {
            id: bodyChrome
            anchors.fill: parent
            target: bodyFlick
            edgeColor: root.surfaceColor
        }
    }

    DrawerSessionFooter {
        id: sessionFooter
        compact: root.compact
        headerPowerOpener: compactHeader.powerButton
        width: parent.width
        bottomInset: root.padding
    }

    Connections {
        target: root.Window.window
        enabled: target !== null
        function onActiveFocusItemChanged() {
            const item = root.Window.window
                ? root.Window.window.activeFocusItem : null;
            if (item)
                root.revealFocus(item);
        }
    }

    Component {
        id: overviewTab
        DrawerOverview {
            compact: root.compact
            bodyHeightBudget: root.bodyHeightBudget
            onSessionConfirmRequested: (action, origin, version) =>
                sessionFooter.ask(action, origin, version)
        }
    }

    Component {
        id: soundTab
        DrawerSound {}
    }

    Component {
        id: networkTab
        DrawerNetwork {}
    }

    Component {
        id: bluetoothTab
        DrawerBluetooth {}
    }

    Component {
        id: powerTab
        DrawerPower {}
    }

    Component {
        id: notificationsTab
        DrawerNotifications {}
    }
}
