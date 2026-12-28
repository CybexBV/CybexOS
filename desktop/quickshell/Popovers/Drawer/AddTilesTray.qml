pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "../../Common"
import "../../Common/ControlTiles.js" as ControlTiles
import "../../Common/SettingsHelpers.js" as SettingsHelpers

// The switches that are not on the Control Center, while it is being edited.
Column {
    id: root

    readonly property var missing: SettingsHelpers.CONTROL_TILE_IDS.filter(id =>
        Settings.controlTiles.indexOf(id) === -1 && (id !== "dictate" || Dictation.available))

    width: parent ? parent.width : 0

    Text {
        leftPadding: Theme.scaled(9)
        topPadding: Theme.scaled(4)
        bottomPadding: Theme.scaled(4)
        text: root.missing.length > 0 ? I18n.tr("Add a tile") : I18n.tr("Every tile is in use")
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.metadata
        font.weight: Theme.weightSemibold
        color: Theme.textDim
    }

    Grid {
        width: parent.width
        columns: 2
        columnSpacing: Theme.scaled(4)

        Repeater {
            model: ScriptModel {
                values: root.missing
            }

            delegate: TrayRow {
                required property string modelData
                objectName: "add-" + modelData
                width: (root.width - Theme.scaled(4)) / 2
                glyph: ControlTiles.tile(modelData).glyph
                label: I18n.tr(ControlTiles.tile(modelData).label)
                accessibleName: I18n.format("Add %1", [label])
                endGlyph: "add"
                onPressed: Settings.placeControlTile(modelData, Settings.controlTiles.length)
            }
        }
    }
}
