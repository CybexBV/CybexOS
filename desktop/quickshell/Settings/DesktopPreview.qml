pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Widgets
import Quickshell.Hyprland
import "../Common"
import "../Common/ControlTiles.js" as ControlTiles
import "../Common/Typography.js" as Typography
import "../Common/WidgetCatalog.js" as WidgetCatalog
import "../Common/WidgetEditor.js" as Editor
import "../Common/DockHelpers.js" as DockHelpers

// A miniature of this session, never a screen capture. Use the same bar
// geometry, wallpaper, colour tokens and app identities as the desktop.
// The controls are part of the illustration, not a second set of sliders.
PreviewFrame {
    id: preview
    objectName: "settingsDesktopPreview"
    readonly property bool live: visible && Settings.panelOpen
    readonly property real unit: Math.min(width / 600, height / 214)
    // Resolve the shared type scale at the miniature desktop's own size.
    readonly property var type: Typography.resolve(Theme.typography.primary * Math.min(1, unit))
    readonly property bool barAtTop: Settings.position === "top"
    readonly property real barDepth: bar.visible ? bar.edgeInset + bar.barHeight : 0
    readonly property real desktopTop: barAtTop ? barDepth : 0
    readonly property real desktopBottom: barAtTop ? 0 : barDepth
    readonly property var monitor: live && Screens.focused
        ? Hyprland.monitorFor(Screens.focused) : null
    readonly property var workspace: monitor ? monitor.activeWorkspace : null
    readonly property bool dockShown: live && DockHelpers.showOnWorkspace(Settings.dock, workspace,
        DesktopWorkspaces.workspace(workspace ? workspace.id : 0))
    readonly property string network: WifiState.connected ? WifiState.name
        : NetworkStatus.online ? I18n.tr("Online")
        : NetworkStatus.known ? I18n.tr("Offline") : I18n.tr("Network")

    implicitHeight: Math.round(Math.min(width * 0.39, Theme.scaled(196)))
    Accessible.role: Accessible.Graphic
    Accessible.name: I18n.tr("Desktop preview")
    Accessible.description: I18n.format("%1, %2", [Theme.dark ? I18n.tr("Dark") : I18n.tr("Light"),
        Settings.wall || I18n.tr("Cybex OS default")])

    Image {
        objectName: "desktopPreviewWallpaper"
        anchors.fill: parent
        source: preview.live ? Wallpaper.current : ""
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        retainWhileLoading: true
        sourceSize: Qt.size(1280, 720)
    }

    BarPreview {
        id: bar
        anchors.fill: parent
        visible: !OmarchyPlugins.replacementActive
        desktop: true
        interactive: false
        entries: preview.live && visible ? Editor.catalog(Settings.mods, UserPlugins.widgets, WidgetCatalog.WIDGETS) : []
    }

    // A soft scrim keeps the clock readable over a bright wallpaper.
    Rectangle {
        anchors.fill: parent
        anchors.topMargin: preview.desktopTop
        anchors.bottomMargin: preview.desktopBottom
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "#640c1424" }
            GradientStop { position: 0.65; color: "transparent" }
        }
    }

    Column {
        x: Math.round(parent.width * 0.065)
        y: preview.desktopTop + Math.max(0, (parent.height - preview.barDepth - height) * 0.27)
        width: parent.width * 0.50
        Text {
            text: Qt.formatDateTime(WallClock.date, Settings.timeFormat)
            font.family: Theme.fontMenu
            font.pixelSize: preview.type.displayLarge
            font.weight: Theme.weightSemibold
            color: "white"
            style: Text.Raised
            styleColor: "#64000000"
        }
        Text {
            width: parent.width
            text: I18n.formatDate(WallClock.date, "dddd, d MMMM")
            font.family: Theme.fontMenu
            font.pixelSize: preview.type.primary
            color: "white"
            style: Text.Raised
            styleColor: "#80000000"
            elide: Text.ElideRight
        }
    }

    component Level: Rectangle {
        id: level
        required property string glyph
        required property real percent
        required property color fill
        width: 30 * preview.unit
        height: 60 * preview.unit
        radius: 9 * preview.unit
        color: Theme.controlWell
        Item {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: parent.height * Math.min(1, Math.max(0, level.percent / 100))
            clip: true
            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: level.height
                radius: level.radius
                color: level.fill
            }
        }
        Sym {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 5 * preview.unit
            name: level.glyph
            size: 14 * preview.unit
            color: level.percent > 30 ? "#17131f" : Theme.textHi
        }
    }

    Rectangle {
        id: controls
        objectName: "desktopPreviewControls"
        width: parent.width * 0.29
        height: body.implicitHeight + 20 * preview.unit
        x: parent.width - width - parent.width * 0.03
        y: preview.barAtTop ? preview.desktopTop + 10 * preview.unit
            : parent.height - preview.desktopBottom - height - 10 * preview.unit
        visible: height < parent.height - preview.barDepth
        radius: Math.min(Theme.panelRadius * preview.unit, height / 3)
        color: Theme.glassActive ? Qt.rgba(Theme.popBg.r, Theme.popBg.g, Theme.popBg.b, 0.86) : Theme.popBg
        border.width: Settings.highContrast ? 2 : 1
        border.color: Theme.opticalEffects ? Theme.cardSheenEdge : Theme.hairline
        // The Control Center in small: the connection, and the two upright
        // levels beside it (Popovers/Drawer/DrawerPopover.qml).
        Row {
            id: body
            anchors.centerIn: parent
            width: Math.max(0, parent.width - 18 * preview.unit)
            height: implicitHeight
            spacing: 6 * preview.unit

            Rectangle {
                width: parent.width - levels.width - parent.spacing
                height: levels.height
                radius: 9 * preview.unit
                color: Theme.chip

                Rectangle {
                    id: net
                    x: 7 * preview.unit
                    y: 7 * preview.unit
                    width: 24 * preview.unit
                    height: width
                    radius: 7 * preview.unit
                    color: ControlTiles.CONNECTIONS.wifi
                    Sym {
                        anchors.centerIn: parent
                        name: WifiState.connected ? "wifi" : "network"
                        size: 15 * preview.unit
                        color: "#ffffff"
                    }
                }
                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: 8 * preview.unit
                    anchors.right: parent.right
                    anchors.rightMargin: 4 * preview.unit
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 6 * preview.unit
                    text: preview.network
                    textFormat: Text.PlainText
                    color: Theme.textHi
                    font.family: Theme.fontMenu
                    font.pixelSize: preview.type.metadata
                    elide: Text.ElideRight
                }
            }
            Row {
                id: levels
                spacing: 6 * preview.unit
                Level {
                    visible: SysInfo.brightness >= 0
                    glyph: "sun"
                    percent: SysInfo.brightness
                    fill: "#fff0cb"
                }
                Level {
                    glyph: Audio.muted ? "volume-off" : "volume"
                    percent: Audio.muted ? 0 : Audio.volume
                    fill: Theme.accent
                }
            }
        }
    }

    Rectangle {
        visible: apps.implicitWidth > 0
        anchors.horizontalCenter: parent.horizontalCenter
        y: parent.height - preview.desktopBottom - height - 9 * preview.unit
        width: apps.implicitWidth + 18 * preview.unit
        height: 37 * preview.unit
        radius: height * 0.34
        color: Theme.surfaceMenu
        border.width: 1
        border.color: Theme.hairline
        opacity: Settings.dockAutoHide ? 0.65 : 1
        Row {
            id: apps
            anchors.centerIn: parent
            spacing: 8 * preview.unit
            Repeater {
                model: preview.dockShown ? Dock.apps.slice(0, 8) : []
                delegate: IconImage {
                    required property var modelData
                    implicitSize: Math.max(1, Math.round(25 * preview.unit))
                    asynchronous: true
                    source: Dock.iconFor(modelData)
                }
            }
        }
    }
}
