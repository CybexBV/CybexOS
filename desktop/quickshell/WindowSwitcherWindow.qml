pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import QtQuick.Window
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import "Common"
import "Common/SwitcherHelpers.js" as SwitcherHelpers
import "Common/WindowCommands.js" as WindowCommands
import "Windows"

// The window switcher (Alt+Tab): a panel with a card for every window, the
// one used last first, and a tile that glides to the chosen one. The cards
// show the windows as they are now, so all of it is there only while it is
// open: closed, nothing is captured.
PanelWindow {
    id: root

    // Whether any of it is still to be seen; the stage says so itself.
    property bool showing: false
    visible: WindowSwitcher.open || showing
    screen: WindowSwitcher.screen ?? Screens.focused
    anchors {
        top: true
        left: true
        right: true
        bottom: true
    }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "qs-switcher"
    WlrLayershell.keyboardFocus: WindowSwitcher.open
        ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    property bool hadKeyboardFocus: false
    // Count rendered frames after wl_keyboard.leave so both
    // set_keyboard_interactivity(None) and hyprland_focus_grab_v1.destroy()
    // have completed a full Wayland FIFO roundtrip before dispatching
    // focuswindow over Hyprland's separate IPC socket.
    property int postLeaveFrames: 0
    readonly property bool keyboardActive: root.contentItem.Window.active
    onKeyboardActiveChanged: {
        WindowSwitcher.surfaceKeyboardActive = keyboardActive;
        if (keyboardActive) {
            hadKeyboardFocus = true;
            postLeaveFrames = 0;
        } else if (!WindowSwitcher.open && WindowSwitcher.pendingActivation) {
            postLeaveFrames = 0;
            if (!root.visible)
                WindowSwitcher.flushPendingActivation();
        }
    }
    onVisibleChanged: {
        if (!visible && !WindowSwitcher.open && WindowSwitcher.pendingActivation)
            Qt.callLater(WindowSwitcher.flushPendingActivation);
    }
    Connections {
        target: root.contentItem.Window.window
        enabled: target !== null && !WindowSwitcher.open && !root.keyboardActive
            && WindowSwitcher.pendingActivation !== null
        function onFrameSwapped() {
            root.postLeaveFrames++;
            if (root.postLeaveFrames >= 2)
                WindowSwitcher.flushPendingActivation();
        }
    }
    Connections {
        target: WindowSwitcher
        function onOpenChanged() {
            if (WindowSwitcher.open) {
                root.hadKeyboardFocus = false;
                root.postLeaveFrames = 0;
            }
        }
    }
    Component.onCompleted: WindowSwitcher.surfaceKeyboardActive = keyboardActive

    HyprlandFocusGrab {
        active: WindowSwitcher.open
        windows: [root]
        onCleared: {
            if (WindowSwitcher.open && root.hadKeyboardFocus)
                WindowSwitcher.cancel();
        }
    }

    IpcHandler {
        target: "switcher"
        function next(): void { WindowSwitcher.step(1); }
        function prev(): void { WindowSwitcher.step(-1); }
        function close(): void { WindowSwitcher.cancel(); }
    }

    Loader {
        id: stageLoader
        active: root.visible && root.screen !== null
        anchors.fill: parent

        sourceComponent: Item {
            id: stage
            width: stageLoader.width
            height: stageLoader.height
            opacity: 0
            focus: true

            Binding {
                target: root
                property: "showing"
                value: motion.present
                restoreMode: Binding.RestoreNone
            }

            // It comes in while the pictures of the windows are still arriving.
            SurfaceMotion {
                id: motion
                mover: stage
                grower: panel
                smallest: Theme.reducedMotion ? 1 : 0.96
            }

            Connections {
                target: WindowSwitcher
                function onOpenChanged() {
                    if (WindowSwitcher.open)
                        motion.open();
                    else if (stage.opacity > 0)
                        motion.close();
                    else // A quick Alt+Tab: it goes at once, before it was in.
                        root.showing = false;
                }
                function onItemsChanged() { stage.take(); }
                function onSelectedIndexChanged() { stage.take(); }
            }

            // What it shows. Closing leaves it standing: the panel fades away
            // with the windows that were on it.
            property var shown: []
            property int chosen: 0
            function take() {
                if (WindowSwitcher.items.length === 0)
                    return;
                if (shown !== WindowSwitcher.items)
                    shown = WindowSwitcher.items;
                chosen = WindowSwitcher.selectedIndex;
            }

            readonly property int padding: Theme.scaled(11)
            readonly property int gap: Theme.scaled(8)
            readonly property int cardPadding: Theme.scaled(6)
            // The accent edge lies around the card, not on it.
            readonly property real edge: 2.5
            readonly property var grid: SwitcherHelpers.grid(shown.length,
                width - Theme.scaled(28) * 2 - padding * 2, height - Theme.scaled(28) * 2 - padding * 2, {
                    cardWidth: Theme.scaled(196), minWidth: Theme.scaled(124), ratio: 112 / 202,
                    padding: cardPadding, nameHeight: Theme.scaled(29), gap: gap
                })

            property bool capturesReady: false
            // Require real pointer movement before hover steals keyboard selection;
            // otherwise opening the panel under a resting cursor immediately
            // selects whichever card appeared beneath it.
            property bool hoverUnlocked: false
            property real hoverStartX: -1
            property real hoverStartY: -1
            // The pointer never scrolls the rows: they would move on under it.
            property bool byPointer: false
            function point(index) {
                byPointer = true;
                WindowSwitcher.selectIndex(index);
                byPointer = false;
            }

            Component.onCompleted: {
                take();
                forceActiveFocus();
                motion.rest();
                if (WindowSwitcher.open)
                    motion.open();
                Qt.callLater(() => { capturesReady = true; });
            }
            // Its display went away halfway.
            Component.onDestruction: root.showing = false

            Keys.onPressed: event => {
                if (event.key === Qt.Key_Tab || event.key === Qt.Key_Right) {
                    WindowSwitcher.step(1);
                    event.accepted = true;
                } else if (event.key === Qt.Key_Backtab || event.key === Qt.Key_Left) {
                    WindowSwitcher.step(-1);
                    event.accepted = true;
                } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
                    WindowSwitcher.selectIndex(SwitcherHelpers.rowStep(WindowSwitcher.selectedIndex,
                        WindowSwitcher.items.length, grid.columns, event.key === Qt.Key_Down ? 1 : -1));
                    event.accepted = true;
                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                        || event.key === Qt.Key_Space) {
                    WindowSwitcher.commit();
                    event.accepted = true;
                } else if (event.key === Qt.Key_Escape) {
                    WindowSwitcher.cancel();
                    event.accepted = true;
                }
            }

            Keys.onReleased: event => {
                if (event.key === Qt.Key_Alt || event.key === Qt.Key_Meta) {
                    WindowSwitcher.commit();
                    event.accepted = true;
                }
            }

            // Click outside the panel cancels without switching.
            MouseArea {
                anchors.fill: parent
                onClicked: WindowSwitcher.cancel()
            }

            Item {
                id: panel

                objectName: "switcher"
                anchors.centerIn: parent
                width: stage.grid.width + stage.padding * 2
                height: stage.grid.height + stage.padding * 2
                Accessible.role: Accessible.List
                Accessible.name: I18n.tr("Windows")

                RectangularShadow {
                    visible: !Theme.glassActive
                    anchors.fill: parent
                    radius: strip.radius
                    blur: Theme.scaled(22)
                    spread: 0
                    offset.y: Theme.scaled(6)
                    color: Theme.shadowColor
                }

                Rectangle {
                    id: strip
                    anchors.fill: parent
                    radius: Theme.controlPanelRadius
                    color: Theme.panelSurface
                    border.width: Math.max(1, Theme.surfaceBorderWidth)
                    border.color: Theme.surfaceBorderWidth > 0 ? Theme.surfaceBorderColor : Theme.stroke
                }

                // Block backdrop cancel clicks on the panel itself.
                MouseArea { anchors.fill: parent }

                Flickable {
                    id: cards

                    x: stage.padding - stage.edge
                    y: stage.padding - stage.edge
                    width: stage.grid.width + stage.edge * 2
                    height: stage.grid.height + stage.edge * 2
                    contentWidth: width
                    contentHeight: stage.grid.contentHeight + stage.edge * 2
                    boundsBehavior: Flickable.StopAtBounds
                    interactive: stage.grid.contentHeight > stage.grid.height
                    clip: interactive

                    readonly property int row: Math.floor(stage.chosen / stage.grid.columns)
                    readonly property real rowStep: stage.grid.cardHeight + stage.gap
                    readonly property real columnStep: stage.grid.cardWidth + stage.gap

                    // The tile and its edge glide to the next window, and keep
                    // their speed while Tab goes on. They are one item under
                    // the cards rather than a fill on each, and rows that don't
                    // fit scroll along at the same pace.
                    Spring {
                        id: frame
                        to: (stage.chosen % stage.grid.columns) * cards.columnStep
                    }
                    Spring {
                        id: frameRow
                        to: cards.row * cards.rowStep
                    }
                    Spring {
                        id: scroll
                        onValueChanged: cards.contentY = value
                    }

                    function reveal() {
                        const there = SwitcherHelpers.reveal(contentY, row * rowStep, stage.grid.cardHeight, stage.grid.height);
                        if (stage.byPointer || there === contentY && !scroll.moving)
                            return;
                        const speed = scroll.speed;
                        scroll.to = there;
                        if (stage.capturesReady)
                            scroll.release(contentY, speed);
                        else
                            scroll.jump();
                    }
                    onRowChanged: reveal()

                    Rectangle {
                        objectName: "chosen"
                        visible: stage.shown.length > 0
                        x: frame.value
                        y: frameRow.value
                        width: stage.grid.cardWidth + stage.edge * 2
                        height: stage.grid.cardHeight + stage.edge * 2
                        radius: Theme.controlTileRadius + stage.edge
                        color: Theme.controlTileHover
                        border.width: stage.edge
                        border.color: Theme.selectedMark
                    }

                    Repeater {
                        model: stage.shown

                        delegate: SwitcherCard {
                            id: card

                            x: stage.edge + (index % stage.grid.columns) * cards.columnStep
                            y: stage.edge + Math.floor(index / stage.grid.columns) * cards.rowStep
                            width: stage.grid.cardWidth
                            height: stage.grid.cardHeight
                            padding: stage.cardPadding
                            pictureHeight: stage.grid.pictureHeight
                            // Rows out of sight ask for nothing.
                            pictured: stage.capturesReady && y < cards.contentY + cards.height && y + height > cards.contentY
                            live: pictured && WindowSwitcher.open

                            MouseArea {
                                anchors.fill: parent
                                acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onEntered: {
                                    if (stage.hoverUnlocked)
                                        stage.point(card.index);
                                }
                                onPositionChanged: mouse => {
                                    const pt = mapToItem(stage, mouse.x, mouse.y);
                                    if (stage.hoverStartX < 0) {
                                        stage.hoverStartX = pt.x;
                                        stage.hoverStartY = pt.y;
                                        return;
                                    }
                                    if (!stage.hoverUnlocked
                                            && (Math.abs(pt.x - stage.hoverStartX) >= 4
                                                || Math.abs(pt.y - stage.hoverStartY) >= 4))
                                        stage.hoverUnlocked = true;
                                    if (stage.hoverUnlocked)
                                        stage.point(card.index);
                                }
                                onClicked: mouse => {
                                    if (mouse.button === Qt.MiddleButton) {
                                        const cmd = WindowCommands.closeWindow(card.modelData.address);
                                        if (cmd !== "")
                                            Hyprland.dispatch(cmd);
                                        WindowSwitcher.cancel();
                                        return;
                                    }
                                    WindowSwitcher.selectIndex(card.index);
                                    WindowSwitcher.commit();
                                }
                            }
                        }
                    }
                }

                ScrollChrome {
                    anchors.fill: cards
                    target: cards
                }

                OpticalRim {
                    anchors.fill: parent
                    z: 100
                    radius: strip.radius
                }
            }
        }
    }
}
