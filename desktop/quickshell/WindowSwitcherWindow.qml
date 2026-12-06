pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import "Common"
import "Common/Monogram.js" as Monogram
import "Common/WindowCommands.js" as WindowCommands

// Floating spatial Alt+Tab window switcher filmstrip. Renders live
// ScreencopyView cards ordered by most-recently-used with a spring-gliding
// selection lens; unloads completely when closed so idle capture cost is zero.
PanelWindow {
    id: root

    property real presence: WindowSwitcher.open ? 1 : 0
    Behavior on presence {
        NumberAnimation {
            duration: WindowSwitcher.open ? Theme.popoutFadeInDuration : Theme.popoutFadeOutDuration
            easing.type: Easing.OutCubic
        }
    }

    visible: WindowSwitcher.open || presence > 0.001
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

    HyprlandFocusGrab {
        active: WindowSwitcher.open
        windows: [root]
        onCleared: WindowSwitcher.cancel()
    }

    IpcHandler {
        target: "switcher"
        function next(): void { WindowSwitcher.step(1); }
        function prev(): void { WindowSwitcher.step(-1); }
        function close(): void { WindowSwitcher.cancel(); }
    }

    Loader {
        active: root.visible && root.screen !== null
        anchors.fill: parent

        sourceComponent: Item {
            id: stage
            anchors.fill: parent
            opacity: root.presence
            focus: true

            readonly property int cardWidth: Theme.scaled(196)
            readonly property int cardHeight: Theme.scaled(146)
            readonly property int cardGap: Theme.scaled(10)
            readonly property int pad: Theme.scaled(14)
            readonly property real maxStripWidth: Math.max(cardWidth + pad * 2,
                stage.width - Theme.scaled(64))
            readonly property real naturalStripWidth: WindowSwitcher.items.length * cardWidth
                + Math.max(0, WindowSwitcher.items.length - 1) * cardGap + pad * 2

            Component.onCompleted: forceActiveFocus()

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

            RectangularShadow {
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
                anchors.centerIn: parent
                width: Math.min(stage.maxStripWidth, stage.naturalStripWidth)
                height: stage.cardHeight + stage.pad * 2 + footerRow.height + Theme.scaled(8)
                radius: Theme.panelRadius + 2
                color: Theme.panelSurface
                border.width: Math.max(1, Theme.surfaceBorderWidth)
                border.color: Theme.surfaceBorderWidth > 0 ? Theme.surfaceBorderColor : Theme.stroke
                scale: 0.96 + 0.04 * root.presence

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
                    boundsBehavior: Flickable.StopAtBounds
                    currentIndex: WindowSwitcher.selectedIndex
                    model: WindowSwitcher.items

                    onCurrentIndexChanged: positionViewAtIndex(currentIndex, ListView.Contain)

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
                            border.width: card.chosen ? 2 : Theme.cardEdgeWidth
                            border.color: card.chosen ? Theme.accent : Theme.cardEdge

                            Behavior on border.color {
                                ColorAnimation { duration: Theme.chipFadeDuration }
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
                                captureSource: WindowSwitcher.open && !card.modelData.minimized
                                    && card.modelData.toplevel ? card.modelData.toplevel.wayland : null
                                live: WindowSwitcher.open && !card.modelData.minimized
                                paintCursor: false
                            }

                            IconImage {
                                visible: !liveThumb.hasContent || card.modelData.minimized
                                anchors.centerIn: parent
                                width: Theme.scaled(36)
                                height: Theme.scaled(36)
                                source: card.appEntry && card.appEntry.icon
                                    ? Quickshell.iconPath(card.appEntry.icon, true) : ""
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
                                    ? Quickshell.iconPath(card.appEntry.icon, true) : ""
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
                            onEntered: WindowSwitcher.selectIndex(card.index)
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
