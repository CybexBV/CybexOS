pragma ComponentBehavior: Bound
import QtQuick
import "EmojiHelpers.js" as EmojiHelpers

// A button for every group of emoji: it takes the grid there, and the group
// the selection is in stands out.
Item {
    id: root

    // The group of the selected emoji, as its section ("group-3").
    property string current: ""
    signal chosen(string section)

    Rectangle {
        id: well
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width
        height: Theme.scaled(31)
        radius: Theme.controlRowRadius
        color: Theme.controlWell
    }

    Row {
        id: row
        x: Theme.scaled(3)
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width - x * 2

        Repeater {
            model: [{ section: "used", label: "Recent", glyph: EmojiHelpers.USED_GLYPH }].concat(
                EmojiHelpers.GROUPS.map((group, index) => ({ section: "group-" + index, label: group.label, glyph: group.glyph })))

            delegate: Item {
                id: slot

                required property var modelData
                readonly property bool active: root.current === modelData.section
                    || modelData.section === "used" && root.current === "popular"

                width: row.width / 10
                height: well.height - Theme.scaled(6)
                Accessible.role: Accessible.Button
                Accessible.name: I18n.tr(modelData.label)
                Accessible.onPressAction: root.chosen(modelData.section)

                Rectangle {
                    anchors.fill: parent
                    radius: Theme.concentricRadius(well.radius, Theme.scaled(3))
                    color: slot.active ? Theme.segmentSelected : area.containsMouse ? Theme.chip : "transparent"

                    Behavior on color { ColorAnimation { duration: Theme.chipFadeDuration } }
                }

                Sym {
                    anchors.centerIn: parent
                    name: slot.modelData.glyph
                    size: Theme.iconMedium
                    color: slot.active ? Theme.textHi : Theme.textMid
                }

                MouseArea {
                    id: area
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.chosen(slot.modelData.section)
                }
            }
        }
    }
}
