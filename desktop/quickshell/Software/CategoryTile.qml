import QtQuick
import "../Common"
import "../Common/SoftwareHelpers.js" as Helpers
import "../Common/TablerGlyphs.js" as Tabler
import "../Popovers/Drawer"

// One of the things people want to do: its mark, in a Settings page's colour,
// over its name.
Rectangle {
    id: root

    property var category: ({})

    implicitHeight: mark.height + name.implicitHeight + Theme.scaled(26)
    radius: Theme.controlTileRadius
    color: mouse.containsMouse ? Theme.controlTileHover : Theme.controlTile
    readonly property int ringWidth: Theme.focusWidth(activeFocus)
    border.width: ringWidth > 0 ? ringWidth : Theme.dark ? 0 : Theme.cardEdgeWidth
    border.color: ringWidth > 0 ? Theme.focusRing : Theme.cardEdge
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: Software.label(category.name || "")
    Accessible.description: Software.label(category.summary || "")
    Accessible.onPressAction: Software.openCategory(category.id)

    Behavior on color {
        ColorAnimation { duration: Theme.chipFadeDuration }
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            Software.openCategory(root.category.id);
            event.accepted = true;
        }
    }

    ControlMark {
        id: mark
        x: Theme.scaled(9.5)
        y: Theme.scaled(9.5)
        width: Theme.scaled(26)
        glyph: Helpers.glyph(root.category.icon, Tabler.has)
        glyphSize: Theme.scaled(15, Theme.typeScale)
        tint: Helpers.categoryColour(root.category)
        on: true
    }
    Text {
        id: name
        x: mark.x
        y: mark.y + mark.height + Theme.scaled(7)
        width: parent.width - x * 2
        text: Software.label(root.category.name || "")
        textFormat: Text.PlainText
        elide: Text.ElideRight
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.primary
        font.weight: Theme.weightSemibold
        color: Theme.textHi
        Accessible.ignored: true
    }
    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: Software.openCategory(root.category.id)
    }
}
