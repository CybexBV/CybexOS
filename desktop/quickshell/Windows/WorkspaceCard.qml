pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Widgets
import "../Common"
import "../Common/OverviewHelpers.js" as OverviewHelpers

// A workspace in the overview's strip: the wallpaper with its windows where
// they are, and its number under it. The last card makes a new one.
//
// Its pictures are taken once and stay as they were; only the large ones
// below follow their windows.
Item {
    id: root

    required property var modelData
    required property int index
    // The overview (OverviewView.qml): what is on each workspace, and what a
    // click or a drop does.
    required property var view

    readonly property var cell: view.strip.cells[index] ?? null
    readonly property bool isNew: modelData.isNew
    readonly property var monitorState: DesktopWorkspaces.monitor(modelData.monitor)
    readonly property bool current: !isNew && (monitorState && modelData.kind === "numbered"
        ? monitorState.activeWorkspace === modelData.id
        : view.workspaceRecords.some(entry => entry.id === modelData.id && entry.active))
    readonly property bool dropTarget: view.dropIndex === index
    readonly property bool keyed: view.selectedTileIndex === index
    readonly property bool previewed: !isNew && !view.searching && view.previewWorkspaceId === modelData.id
    readonly property bool marked: dropTarget || keyed || previewed
    readonly property bool hasMatch: !view.searching || isNew
        || view.shown.some(entry => entry.workspaceId === modelData.id)

    readonly property var own: isNew ? [] : view.windows.filter(window => window.workspaceId === modelData.id)
    readonly property var screen: Quickshell.screens.find(screen => screen.name === modelData.monitor) ?? view.output
    // A workspace of a screen with another shape keeps that shape.
    readonly property var room: OverviewHelpers.fitAspect(surface.width, surface.height, screen.width / Math.max(1, screen.height))
    readonly property var places: OverviewHelpers.windowRects(own.filter(window => !window.minimized), screen,
        room.width, room.height, { minSize: Theme.scaled(10) })
    // Through a string, which notifies only when the windows really change.
    readonly property string placedKey: JSON.stringify(Object.keys(places).sort())
    readonly property string awayKey: JSON.stringify(OverviewHelpers.stripMarks(own.filter(window => window.minimized),
        modelData.id, 4))

    visible: cell !== null
    x: cell ? cell.x : 0
    y: cell ? cell.y : 0
    width: cell ? cell.width : 0
    height: cell ? cell.height : 0
    opacity: hasMatch ? 1 : 0.45
    objectName: "workspace-" + (isNew ? "new" : modelData.name)

    Accessible.role: Accessible.Button
    Accessible.name: isNew ? I18n.tr("New workspace")
        : current ? I18n.format("Workspace %1, current", [modelData.name])
        : I18n.format("Workspace %1", [modelData.name])
    Accessible.onPressAction: view.activateWorkspace(modelData)

    Behavior on opacity {
        NumberAnimation { duration: Theme.chipFadeDuration; easing.type: Easing.OutCubic }
    }

    Item {
        id: surface

        readonly property real radius: Theme.controlTileRadius

        width: parent.width
        height: root.cell ? root.cell.tileHeight : 0

        HoverHandler {
            id: hover
            blocking: false
        }

        // The new one is glass: a shadow would show through it.
        RectangularShadow {
            visible: !root.isNew
            anchors.fill: parent
            anchors.topMargin: Theme.scaled(9)
            anchors.leftMargin: Theme.scaled(5)
            anchors.rightMargin: anchors.leftMargin
            radius: surface.radius
            blur: Theme.scaled(20)
            color: Qt.rgba(0, 0, 0, Theme.dark ? 0.55 : 0.36)
        }

        Item {
            anchors.fill: parent
            visible: !root.isNew
            clip: !layer.enabled
            layer.enabled: visible && GraphicsInfo.api !== GraphicsInfo.Software && width >= 1 && height >= 1
            layer.smooth: true
            layer.effect: RoundedCut { radius: surface.radius }

            Rectangle {
                anchors.fill: parent
                color: Theme.background
            }

            Image {
                anchors.fill: parent
                source: root.isNew ? "" : root.view.wallpaper
                sourceSize.width: root.view.wallpaperWidth
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
            }

            Repeater {
                model: JSON.parse(root.placedKey)

                delegate: WindowPicture {
                    required property string modelData
                    readonly property var place: root.places[modelData] ?? null
                    readonly property var info: root.view.windowFor(modelData)

                    visible: place !== null
                    x: root.room.x + (place ? place.x : 0)
                    y: root.room.y + (place ? place.y : 0)
                    z: place ? place.z : 0
                    width: place ? place.width : 0
                    height: place ? place.height : 0
                    radius: Theme.scaled(5)
                    fills: true
                    ground: Theme.popBg
                    // The windows that glide in come first.
                    toplevel: root.view.settled ? root.view.toplevelByAddress[modelData] ?? null : null
                    icon: root.view.iconFor(info ? info.appClass : "")
                    iconSize: Theme.scaled(26)
                }
            }
        }

        Rectangle {
            anchors.fill: parent
            radius: surface.radius
            color: !root.isNew ? "transparent" : hover.hovered ? Theme.controlTileHover : Theme.controlTile
            border.width: 1
            border.color: Theme.stroke
        }

        Sym {
            anchors.centerIn: parent
            visible: root.isNew
            name: "add"
            size: Theme.iconLarge
            color: Theme.textMid
        }

        // The minimized ones have no place on it: their apps stand below.
        Rectangle {
            id: shelf
            readonly property var away: JSON.parse(root.awayKey)

            visible: away.shown.length > 0
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Theme.scaled(5)
            width: icons.width + Theme.scaled(8)
            height: icons.height + Theme.scaled(6)
            radius: Theme.controlRowRadius
            color: Theme.panelSurface

            Row {
                id: icons
                anchors.centerIn: parent
                spacing: Theme.scaled(3)

                Repeater {
                    model: shelf.away.shown

                    delegate: IconImage {
                        required property var modelData
                        implicitSize: Theme.scaled(16)
                        source: root.view.iconFor(modelData.appClass)
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: shelf.away.more > 0
                    text: "+" + shelf.away.more
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    font.features: Theme.tabularNumberFeatures
                    color: Theme.textMid
                }
            }
        }

        // A click shows its windows; on the one already shown it goes there
        // (pickWorkspace).
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.view.pickWorkspace(root.modelData)
            onDoubleClicked: root.view.activateWorkspace(root.modelData)
        }

        // The half a dragged window would take.
        Rectangle {
            readonly property string zone: root.view.dropZone
            readonly property real inset: Theme.scaled(4)

            visible: root.dropTarget && zone !== "move"
            x: zone === "right" ? surface.width / 2 + inset / 2 : inset
            y: zone === "bottom" ? surface.height / 2 + inset / 2 : inset
            width: Math.max(0, zone === "left" || zone === "right" ? (surface.width - inset * 3) / 2 : surface.width - inset * 2)
            height: Math.max(0, zone === "top" || zone === "bottom" ? (surface.height - inset * 3) / 2 : surface.height - inset * 2)
            radius: Theme.concentricRadius(surface.radius, inset)
            color: Theme.accentAlpha(0.28)
            border.width: 2
            border.color: Theme.selectedMark
        }

        // How its windows are laid out, and the next way to do it.
        Rectangle {
            objectName: "layout-" + root.modelData.name
            visible: !root.isNew && (hover.hovered || root.keyed) && root.view.dragAddress === ""
                && DesktopWorkspaces.canSetLayout(root.modelData)
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Theme.scaled(6)
            width: Math.min(parent.width - Theme.scaled(12), mode.width + Theme.scaled(16))
            height: Theme.scaled(25)
            radius: Theme.concentricRadius(surface.radius, Theme.scaled(6))
            color: Theme.panelSurface
            border.width: 1
            border.color: Theme.stroke
            Accessible.role: Accessible.Button
            Accessible.name: I18n.tr("Cycle workspace layout") + ": " + modeName.text
            Accessible.onPressAction: DesktopWorkspaces.cycleLayout(root.modelData)

            Row {
                id: mode
                anchors.centerIn: parent
                spacing: Theme.scaled(5)

                Sym {
                    anchors.verticalCenter: parent.verticalCenter
                    name: DesktopWorkspaces.layoutGlyph(root.modelData.layout)
                    size: Theme.iconSmall
                    color: modeMouse.containsMouse ? Theme.textHi : Theme.textMid
                }
                Text {
                    id: modeName
                    anchors.verticalCenter: parent.verticalCenter
                    visible: surface.width > Theme.scaled(120)
                    text: root.modelData.layout ? DesktopWorkspaces.layoutLabel(root.modelData.layout, root.modelData.nativeLayout) : ""
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    font.weight: Theme.weightSemibold
                    color: modeMouse.containsMouse ? Theme.textHi : Theme.textMid
                }
            }

            MouseArea {
                id: modeMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: DesktopWorkspaces.cycleLayout(root.modelData)
            }
        }
    }

    // The workspace whose windows are below, the keyboard's and a drop's.
    Rectangle {
        readonly property real edge: 2.5
        readonly property real outset: root.view.stripScrolls ? 0 : edge

        visible: root.marked
        x: -outset
        y: -outset
        width: surface.width + outset * 2
        height: surface.height + outset * 2
        radius: surface.radius + outset
        color: "transparent"
        border.width: edge
        border.color: Theme.selectedMark
    }

    Row {
        id: label
        anchors.horizontalCenter: parent.horizontalCenter
        y: surface.height + Theme.scaled(5)
        height: Math.max(0, root.height - y)
        spacing: Theme.iconTextSpacing

        // Where you are, once you look at another.
        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(root.width, number.implicitWidth + (here ? Theme.scaled(14) : 0))
            height: Theme.scaled(20)
            radius: height / 2
            readonly property bool here: root.current && !root.previewed
            color: here ? Theme.accent : "transparent"

            Text {
                id: number
                anchors.centerIn: parent
                width: Math.min(implicitWidth, root.width)
                elide: Text.ElideRight
                text: root.isNew ? I18n.tr("New") : root.modelData.name
                textFormat: Text.PlainText
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.weight: Theme.weightSemibold
                font.features: Theme.tabularNumberFeatures
                color: parent.here ? Theme.accentFg : Theme.textHi
            }
        }

        Text {
            readonly property string detail: [root.isNew || Quickshell.screens.length < 2 ? "" : root.modelData.monitor,
                root.modelData.guest ? I18n.tr("Visiting workspace") : ""].filter(part => part !== "").join(" · ")

            anchors.verticalCenter: parent.verticalCenter
            visible: detail !== ""
            width: Math.min(implicitWidth, Math.max(0, root.width - number.width - label.spacing * 2))
            elide: Text.ElideRight
            text: detail
            textFormat: Text.PlainText
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textMid
        }
    }
}
