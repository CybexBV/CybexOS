pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import QtQuick.Window
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import "Common"
import "Common/WindowCommands.js" as WindowCommands

// Floating spatial Alt+Tab window switcher filmstrip. Renders live
// ScreencopyView cards ordered by most-recently-used with a spring-gliding
// selection lens; unloads completely when closed so idle capture cost is zero.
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
                grower: middle
                smallest: Theme.reducedMotion ? 1 : 0.96
            }

            Connections {
                target: WindowSwitcher
                function onOpenChanged() {
                    if (WindowSwitcher.open)
                        motion.open();
                    else
                        motion.close();
                }
            }

            readonly property int cardWidth: Theme.scaled(196)
            readonly property int cardHeight: Theme.scaled(146)
            readonly property int cardGap: Theme.scaled(10)
            readonly property int pad: Theme.scaled(14)
            readonly property real maxStripWidth: Math.max(cardWidth + pad * 2,
                stage.width - Theme.scaled(64))
            readonly property real naturalStripWidth: WindowSwitcher.items.length * cardWidth
                + Math.max(0, WindowSwitcher.items.length - 1) * cardGap + pad * 2

            property bool capturesReady: false
            // Require real pointer movement before hover steals keyboard selection;
            // otherwise opening the centred filmstrip under a resting cursor
            // immediately selects whichever card appeared beneath it.
            property bool hoverUnlocked: false
            property real hoverStartX: -1
            property real hoverStartY: -1
            Component.onCompleted: {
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

            // Click outside the filmstrip cancels without switching.
            MouseArea {
                anchors.fill: parent
                onClicked: WindowSwitcher.cancel()
            }

            Item {
                id: middle
                anchors.centerIn: parent
            }

            RectangularShadow {
                parent: middle
                visible: !Theme.glassActive
                anchors.fill: strip
                radius: strip.radius
                blur: Theme.scaled(22)
                spread: 0
                offset.y: Theme.scaled(6)
                color: Theme.shadowColor
            }

            Rectangle {
                id: strip
                parent: middle
                anchors.centerIn: parent
                width: Math.min(stage.maxStripWidth, stage.naturalStripWidth)
                height: stage.cardHeight + stage.pad * 2 + footerRow.height + Theme.scaled(8)
                radius: Theme.panelRadius + 2
                color: Theme.panelSurface
                border.width: Math.max(1, Theme.surfaceBorderWidth)
                border.color: Theme.surfaceBorderWidth > 0 ? Theme.surfaceBorderColor : Theme.stroke

                // Block backdrop cancel clicks on the card itself.
                MouseArea { anchors.fill: parent }

                ListView {
                    id: filmstrip
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: stage.pad
                    height: stage.cardHeight
                    orientation: ListView.Horizontal
                    spacing: stage.cardGap
                    clip: true
                    cacheBuffer: 0
                    boundsBehavior: Flickable.StopAtBounds
                    currentIndex: WindowSwitcher.selectedIndex
                    model: WindowSwitcher.items

                    highlightFollowsCurrentItem: false

                    // The accent frame glides to the next window, and keeps its
                    // speed while Tab goes on. It is one item above the cards
                    // rather than a border on each, and a strip longer than the
                    // screen scrolls along at the same pace.
                    Spring {
                        id: frame
                        to: filmstrip.currentIndex * (stage.cardWidth + stage.cardGap)
                    }
                    Spring {
                        id: scroll
                        onValueChanged: filmstrip.contentX = value
                    }

                    onCurrentIndexChanged: {
                        const from = contentX;
                        positionViewAtIndex(currentIndex, ListView.Contain);
                        const there = contentX;
                        if (Theme.reducedMotion || !stage.capturesReady || there === from) {
                            scroll.to = there;
                            scroll.jump();
                            return;
                        }
                        contentX = from;
                        const speed = scroll.speed;
                        scroll.to = there;
                        scroll.release(from, speed);
                    }

                    Rectangle {
                        visible: filmstrip.count > 0 && Theme.opticalEffects
                        z: -1
                        x: frame.value - 3
                        y: -3
                        width: stage.cardWidth + 6
                        height: stage.cardHeight + 6
                        radius: Theme.rowRadius + 5
                        color: Theme.accentAlpha(Theme.dark ? 0.24 : 0.16)
                    }

                    Rectangle {
                        visible: filmstrip.count > 0
                        z: 2
                        x: frame.value
                        width: stage.cardWidth
                        height: stage.cardHeight
                        radius: Theme.rowRadius + 2
                        color: "transparent"
                        border.width: 2
                        border.color: Theme.accent
                    }

                    delegate: Item {
                        id: card
                        required property var modelData
                        required property int index
                        readonly property bool chosen: index === WindowSwitcher.selectedIndex
                        readonly property var appEntry: DesktopEntries.heuristicLookup(modelData.appClass)

                        width: stage.cardWidth
                        height: stage.cardHeight

                        Rectangle {
                            anchors.fill: parent
                            radius: Theme.rowRadius + 2
                            color: card.chosen ? Theme.chipHover : Theme.chip
                            border.width: Theme.cardEdgeWidth
                            border.color: Theme.cardEdge

                            Behavior on color {
                                ColorAnimation { duration: Theme.chipFadeDuration }
                            }

                            Rectangle {
                                visible: Theme.glassActive
                                anchors.fill: parent
                                radius: parent.radius
                                gradient: Gradient {
                                    GradientStop { position: 0.0; color: Theme.cardSheenTop }
                                    GradientStop { position: 0.55; color: "transparent" }
                                }
                            }
                        }

                        // Thumbnail viewport (never inside ClippingRectangle so ScreencopyView stays safe).
                        Item {
                            id: previewBox
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: Theme.scaled(6)
                            height: stage.cardHeight - Theme.scaled(42)
                            clip: true

                            Rectangle {
                                anchors.fill: parent
                                radius: Theme.rowRadius - 2
                                color: Theme.background
                            }

                            ScreencopyView {
                                id: liveThumb
                                anchors.fill: parent
                                visible: !card.modelData.minimized
                                captureSource: stage.capturesReady && WindowSwitcher.open && !card.modelData.minimized
                                    && card.modelData.toplevel ? card.modelData.toplevel.wayland : null
                                live: stage.capturesReady && WindowSwitcher.open && !card.modelData.minimized
                                paintCursor: false
                            }

                            IconImage {
                                visible: !liveThumb.hasContent || card.modelData.minimized
                                anchors.centerIn: parent
                                width: Theme.scaled(36)
                                height: Theme.scaled(36)
                                source: card.appEntry && card.appEntry.icon
                                    ? Icons.path(card.appEntry.icon) : ""
                                asynchronous: true
                            }

                            Rectangle {
                                visible: card.modelData.workspaceLabel !== ""
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: Theme.scaled(5)
                                height: Theme.scaled(18)
                                width: Math.max(height, wsText.implicitWidth + Theme.scaled(8))
                                radius: height / 2
                                color: Qt.rgba(0.1, 0.1, 0.1, 0.72)

                                Text {
                                    id: wsText
                                    anchors.centerIn: parent
                                    text: card.modelData.workspaceLabel
                                    font.family: Theme.fontNumeric
                                    font.pixelSize: Theme.typography.metadata
                                    font.weight: Theme.weightSemibold
                                    color: "#f2f0ea"
                                }
                            }
                        }

                        Row {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            anchors.leftMargin: Theme.scaled(8)
                            anchors.rightMargin: Theme.scaled(8)
                            anchors.bottomMargin: Theme.scaled(7)
                            spacing: Theme.scaled(6)

                            IconImage {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Theme.scaled(16)
                                height: Theme.scaled(16)
                                source: card.appEntry && card.appEntry.icon
                                    ? Icons.path(card.appEntry.icon) : ""
                                asynchronous: true
                                visible: status === Image.Ready
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - Theme.scaled(22)
                                text: card.modelData.title
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.secondary
                                font.weight: card.chosen ? Theme.weightSemibold : Theme.weightMedium
                                color: card.chosen ? Theme.textHi : Theme.textMid
                                elide: Text.ElideRight
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onEntered: {
                                if (stage.hoverUnlocked)
                                    WindowSwitcher.selectIndex(card.index);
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
                                    WindowSwitcher.selectIndex(card.index);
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

                Item {
                    id: footerRow
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.leftMargin: stage.pad
                    anchors.rightMargin: stage.pad
                    anchors.bottomMargin: Theme.scaled(10)
                    height: Theme.scaled(18)

                    Text {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width * 0.65
                        text: {
                            const cur = WindowSwitcher.items[WindowSwitcher.selectedIndex];
                            return cur ? cur.title : "";
                        }
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                        font.weight: Theme.weightMedium
                        color: Theme.textHi
                        elide: Text.ElideRight
                    }

                    Text {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        text: I18n.tr("Release Alt to switch · Esc to cancel")
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                        color: Theme.textDim
                    }
                }

                OpticalRim {
                    anchors.fill: parent
                    z: 50
                    radius: strip.radius
                }
            }
        }
    }
}
