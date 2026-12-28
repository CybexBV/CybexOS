import QtQuick
import QtQuick.Effects
import QtQuick.Window
import Quickshell
import Quickshell.Wayland
import "../Common"

// The surface of the dock's menu. It is one of its own, there only while the
// menu is: glass the size of an open menu over every window's lower edge, all
// day, would be blurred again with each frame those windows draw.
//
// It sits where the dock does, between the same edges, so an icon has the
// same x on both.
PanelWindow {
    id: root

    // The dock's app whose menu is open, or "" once it goes.
    required property string menuKey
    // The middle of that app's icon, and what of the dock is under this
    // surface's lower edge.
    required property real middle
    required property real under
    // Anything of it still to be seen.
    readonly property bool present: motion.present
    signal finished()

    // The menu that was open stays as it was while it goes.
    property var app: null
    property var actions: []
    readonly property var liveApp: menuKey !== "" ? Dock.appByKey[menuKey] ?? null : null
    readonly property var liveActions: menuKey !== "" ? Dock.menuActions(menuKey) : []
    onLiveAppChanged: take()
    onLiveActionsChanged: take()

    function take() {
        if (!liveApp)
            return;
        const other = !app || app.key !== liveApp.key;
        app = liveApp;
        actions = liveActions;
        if (other && motion.inward)
            Qt.callLater(menu.start);
    }

    readonly property int gap: Theme.scaled(11)
    // Room for the shadow it has without glass.
    readonly property int margin: Theme.scaled(26)

    anchors.bottom: true
    exclusionMode: ExclusionMode.Normal
    exclusiveZone: 0
    implicitHeight: menu.implicitHeight + margin + gap + under
    color: "transparent"
    mask: Region {
        x: card.x
        y: card.y
        width: card.width
        height: card.height
    }

    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "qs-dock-menu"
    // Arrows, Enter and Esc reach it at once, as in any menu.
    WlrLayershell.keyboardFocus: menuKey !== "" ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    onMenuKeyChanged: {
        if (menuKey !== "")
            motion.open();
        else
            motion.close();
    }
    Component.onCompleted: {
        take();
        motion.rest();
        motion.open();
        menu.start();
    }

    // Hyprland gives no window the keyboard while this surface has it. The
    // window that was chosen gets it once the keyboard has left, as from the
    // window switcher (WindowSwitcherWindow.qml).
    property string next: ""
    property int framesSince: 0
    readonly property bool keyboardActive: root.contentItem.Window.active

    function go() {
        const address = next;
        next = "";
        if (address !== "")
            Dock.goTo(address);
    }

    onKeyboardActiveChanged: framesSince = 0
    onPresentChanged: if (!present) go()
    Component.onDestruction: go()
    Connections {
        target: root.contentItem.Window.window
        enabled: target !== null && root.next !== "" && !root.keyboardActive
        function onFrameSwapped() {
            if (++root.framesSince >= 2)
                root.go();
        }
    }

    SurfaceMotion {
        id: motion
        mover: stage
        grower: grown
        travel: Theme.popoutTravel
        smallest: Theme.popoutInitialScale
    }

    Item {
        id: stage
        width: root.width
        height: root.height

        Item {
            id: card
            x: Math.round(Math.max(root.margin, Math.min(root.width - root.margin - width, root.middle - width / 2)))
            y: root.height - root.under - root.gap - height
            width: menu.implicitWidth
            height: menu.implicitHeight

            Item {
                id: grown
                anchors.fill: parent
                transformOrigin: Item.Bottom

                RectangularShadow {
                    visible: !Theme.glassActive
                    anchors.fill: parent
                    radius: surface.radius
                    blur: Theme.scaled(18)
                    spread: 0
                    offset.y: Theme.scaled(4)
                    color: Theme.shadowColor
                }

                Rectangle {
                    id: surface
                    anchors.fill: parent
                    radius: Math.round(Theme.panelRadius * 1.25)
                    color: Theme.panelSurface
                    border.width: Math.max(1, Theme.surfaceBorderWidth)
                    border.color: Theme.surfaceBorderWidth > 0 ? Theme.surfaceBorderColor : Theme.stroke
                }

                DockMenu {
                    id: menu
                    objectName: "dockMenu"
                    anchors.fill: parent
                    focus: true
                    app: root.app
                    actions: root.actions
                    onFinished: root.finished()
                    onChosen: address => {
                        root.next = address;
                        root.finished();
                    }
                }

                OpticalRim {
                    anchors.fill: parent
                    z: 100
                    radius: surface.radius
                }
            }
        }
    }

    // Pointer vs keyboard modality for the menu's focus rings
    // (Common/FocusModality): a right click opens it without rings, the
    // first arrow key shows where focus is.
    FocusModalityObserver {}
}
