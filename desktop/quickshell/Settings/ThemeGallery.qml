pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/ThemeHelpers.js" as ThemeHelpers

// Appearance's themes as a gallery (2026-10 redesign): each one drawn in its
// own colors as a desktop in miniature — its base, a bar, a raised panel, two
// lines of text and the accent — rather than named in a dropdown. Picking one
// is the same single undoable change the dropdown made (Themes.apply). The
// last tile saves the current look as a theme of its own.
//
// States (docs/shell-states.md): the chosen theme wears a ring in the accent,
// a dark line between it and the picture, and a check. They hold for a pack
// whose accent sits close to its own edge colours. Keyboard focus is a separate ring just outside
// the picture, so focus never reads as the choice. In a narrow column
// (`compact`, below ~560 px) the previews drop to 72 px and more of them
// share a row; the page around the gallery keeps its order.
Item {
    id: root

    property var entries: Themes.entries
    property string current: Themes.current.value
    // { dark|light: { background, surface, raised, text, dim } }
    property var references: ({})
    property bool compact: width < Theme.scaled(560, Theme.typeScale)
    signal saveRequested()

    readonly property int gap: Theme.scaled(9)
    // Room around the tiles for the focus ring, so the gallery's own edge
    // (and the page's clip beyond it) never cuts the ring off.
    readonly property int edge: Theme.focusRingWidth + 2
    // As far from the tile's edge as the rows' names.
    readonly property int side: Theme.settingsMarkInset - Theme.scaled(3)
    readonly property int minimumTile: Theme.scaled(root.compact ? 92 : 104, Theme.typeScale)
    readonly property real innerWidth: Math.max(0, width - side * 2)
    readonly property int columns: Math.max(2, Math.floor((innerWidth + gap) / (minimumTile + gap)))
    readonly property real tileWidth: (innerWidth - gap * (columns - 1)) / columns
    readonly property real thumbHeight: root.compact ? Theme.scaled(72) : Math.round(tileWidth * 0.56)
    readonly property real tileHeight: thumbHeight + Theme.scaled(6) + nameMetrics.height
    readonly property int count: entries.length + 1

    implicitHeight: Math.ceil(count / columns) * (tileHeight + gap) - gap + side * 2

    TextMetrics {
        id: nameMetrics
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        text: "Theme" // i18n: untranslated (a line-height sample, never drawn)
    }

    Repeater {
        model: root.entries

        delegate: Item {
            id: tile
            required property var modelData
            required property int index
            readonly property var colors: ThemeHelpers.preview(modelData, root.references)
                || ({ background: Theme.chip, surface: Theme.chip, raised: Theme.chip,
                      accent: Theme.accent, text: Theme.textHi, dim: Theme.textLow })
            readonly property bool selected: modelData.id === root.current

            x: root.side + (index % root.columns) * (root.tileWidth + root.gap)
            y: root.side + Math.floor(index / root.columns) * (root.tileHeight + root.gap)
            width: root.tileWidth
            height: root.tileHeight
            activeFocusOnTab: true
            Accessible.role: Accessible.RadioButton
            Accessible.name: tile.modelData.name
            Accessible.checked: tile.selected
            Accessible.onPressAction: Themes.apply(tile.modelData.id)
            Keys.onPressed: event => {
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                    Themes.apply(tile.modelData.id);
                    event.accepted = true;
                }
            }

            Rectangle {
                id: thumb
                width: parent.width
                height: root.thumbHeight
                radius: Theme.controlRowRadius
                color: tile.colors.background
                clip: true

                // The bar along the top, with the accent as its one mark.
                Rectangle {
                    width: parent.width
                    height: Math.round(parent.height * 0.15)
                    color: tile.colors.surface
                    Rectangle {
                        x: parent.height * 0.6
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.height * 1.4
                        height: Math.max(2, parent.height * 0.32)
                        radius: height / 2
                        color: tile.colors.accent
                    }
                }
                // A panel: two lines of copy and an accent control.
                Rectangle {
                    anchors.right: parent.right
                    anchors.rightMargin: parent.width * 0.07
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: parent.height * 0.12
                    width: parent.width * 0.56
                    height: parent.height * 0.6
                    radius: Theme.scaled(4)
                    color: tile.colors.raised
                    Column {
                        x: parent.width * 0.12
                        y: parent.height * 0.18
                        width: parent.width * 0.76
                        spacing: Math.max(2, parent.height * 0.11)
                        Rectangle { width: parent.width * 0.85; height: Math.max(2, thumb.height * 0.05); radius: height / 2; color: tile.colors.text }
                        Rectangle { width: parent.width * 0.55; height: Math.max(2, thumb.height * 0.05); radius: height / 2; color: tile.colors.dim }
                        Rectangle { width: parent.width * 0.38; height: Math.max(3, thumb.height * 0.1); radius: height / 2; color: tile.colors.accent }
                    }
                }

                StateLayer {
                    anchors.fill: parent
                    radius: parent.radius
                    hovered: tileMouse.containsMouse
                    pressed: tileMouse.pressed
                    tint: Theme.textHi
                    pressPoint: Qt.point(tileMouse.mouseX, tileMouse.mouseY)
                }
            }

            // An edge for pale themes, and the chosen one's ring.
            Rectangle {
                anchors.fill: thumb
                radius: thumb.radius
                color: "transparent"
                border.width: tile.selected ? Theme.selectedBorderWidth : 1
                border.color: tile.selected ? Theme.selectedMark : Settings.highContrast ? Theme.textMid : Theme.cardEdge

                // Between the ring and a picture drawn in the same accent.
                Rectangle {
                    visible: tile.selected
                    anchors.fill: parent
                    anchors.margins: Theme.selectedBorderWidth
                    radius: Theme.concentricRadius(parent.radius, Theme.selectedBorderWidth)
                    color: "transparent"
                    border.width: 2
                    border.color: Theme.popBg
                }
            }

            // Keyboard focus, 2 px clear of the picture.
            Rectangle {
                anchors.fill: thumb
                anchors.margins: -root.edge
                radius: thumb.radius + root.edge
                color: "transparent"
                visible: border.width > 0
                border.width: Theme.focusWidth(tile.activeFocus)
                border.color: Theme.focusRing
            }

            // The check, haloed in the window surface so it stands off a
            // preview drawn in the same accent.
            Rectangle {
                visible: tile.selected
                x: thumb.width - width - Theme.scaled(5)
                y: Theme.scaled(5)
                width: Theme.scaled(20)
                height: width
                radius: width / 2
                color: Theme.accent
                border.width: 2
                border.color: Theme.popBg
                Sym {
                    anchors.centerIn: parent
                    name: "check"
                    size: Theme.scaled(12)
                    color: Theme.textOnAccent
                }
            }

            Text {
                y: thumb.height + Theme.scaled(6)
                width: parent.width
                text: tile.selected && Themes.current.modified
                    ? I18n.format("%1 (modified)", [tile.modelData.name]) : tile.modelData.name
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.weight: Theme.weightSemibold
                color: tile.selected ? Theme.textHi : Theme.textMid
            }

            MouseArea {
                id: tileMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    tile.forceActiveFocus();
                    Themes.apply(tile.modelData.id);
                }
            }
        }
    }

    // "Save current…": an empty place, since there is no theme to draw yet.
    Item {
        id: saveTile
        readonly property int index: root.entries.length
        x: root.side + (index % root.columns) * (root.tileWidth + root.gap)
        y: root.side + Math.floor(index / root.columns) * (root.tileHeight + root.gap)
        width: root.tileWidth
        height: root.tileHeight
        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: I18n.tr("Save current as theme…")
        Accessible.onPressAction: root.saveRequested()
        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                root.saveRequested();
                event.accepted = true;
            }
        }

        Rectangle {
            id: place
            width: parent.width
            height: root.thumbHeight
            radius: Theme.controlRowRadius
            color: saveMouse.containsMouse ? Theme.controlTileHover : Theme.controlWell
            border.width: Settings.highContrast ? 1 : 0
            border.color: Theme.textMid
            Sym {
                anchors.centerIn: parent
                name: "add"
                size: Theme.iconMedium
                color: Theme.textMid
            }
        }
        Rectangle {
            anchors.fill: place
            anchors.margins: -root.edge
            radius: Theme.controlRowRadius + root.edge
            color: "transparent"
            visible: border.width > 0
            border.width: Theme.focusWidth(saveTile.activeFocus)
            border.color: Theme.focusRing
        }
        Text {
            y: place.height + Theme.scaled(6)
            width: parent.width
            text: I18n.tr("Save current…")
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightSemibold
            color: Theme.textMid
        }
        MouseArea {
            id: saveMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.saveRequested()
        }
    }
}
