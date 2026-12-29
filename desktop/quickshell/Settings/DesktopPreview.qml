pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Widgets
import Quickshell.Hyprland
import "../Common"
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

    component Level: Row {
        id: level
        required property int percent
        required property string glyph
        spacing: 9 * preview.unit
        Sym {
            name: level.glyph
            size: 15 * preview.unit
            color: Theme.textHi
        }
        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(0, parent.width - 24 * preview.unit)
            height: 5 * preview.unit
            radius: height / 2
            color: Theme.chipHover
            Rectangle {
                height: parent.height
                width: parent.width * Math.min(1, Math.max(0, level.percent / 100))
                radius: parent.radius
                color: Theme.accent
            }
        }
    }

    Rectangle {
        id: controls
        objectName: "desktopPreviewControls"
        width: parent.width * (Settings.compactControls ? 0.29 : 0.33)
        height: body.implicitHeight + 20 * preview.unit
        x: parent.width - width - parent.width * 0.03
        y: preview.barAtTop ? preview.desktopTop + 10 * preview.unit
            : parent.height - preview.desktopBottom - height - 10 * preview.unit
        visible: height < parent.height - preview.barDepth
        radius: Math.min(Theme.panelRadius * preview.unit, height / 3)
        color: Theme.glassActive ? Qt.rgba(Theme.popBg.r, Theme.popBg.g, Theme.popBg.b, 0.86) : Theme.popBg
        border.width: Settings.highContrast ? 2 : 1
        border.color: Theme.opticalEffects ? Theme.cardSheenEdge : Theme.hairline
        Column {
            id: body
            anchors.centerIn: parent
            width: Math.max(0, parent.width - 22 * preview.unit)
            spacing: 8 * preview.unit
            Row {
                width: parent.width
                spacing: 8 * preview.unit
                Rectangle {
                    id: net
                    width: 24 * preview.unit
                    height: width
                    radius: width / 2
                    color: Theme.accent
                    Sym {
                        anchors.centerIn: parent
                        name: WifiState.connected ? "wifi" : "network"
                        size: 15 * preview.unit
                        color: Theme.textOnAccent
                    }
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(0, parent.width - net.width - 30 * preview.unit)
                    text: preview.network
                    textFormat: Text.PlainText
                    color: Theme.textHi
                    font.family: Theme.fontMenu
                    font.pixelSize: preview.type.metadata
                    elide: Text.ElideRight
                }
                Sym {
                    anchors.verticalCenter: parent.verticalCenter
                    name: "chevron-right"
                    size: 14 * preview.unit
                    color: Theme.textMid
                }
            }
            Level {
                width: parent.width
                visible: SysInfo.brightness >= 0
                glyph: "sun"
                percent: SysInfo.brightness
            }
            Level {
                width: parent.width
                glyph: Audio.muted ? "volume-off" : "volume"
                percent: Audio.muted ? 0 : Audio.volume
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
