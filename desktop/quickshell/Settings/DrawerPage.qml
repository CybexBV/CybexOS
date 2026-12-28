pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/ControlTiles.js" as ControlTiles
import "../Common/SettingsHelpers.js" as SettingsHelpers

// The Control Center's page: its button's icon, the tiles on it, what else it
// shows and how it opens. The Control Center's own Edit puts the tiles in
// order; here they are only on or off.
SettingsPage {
    id: page

    readonly property var contentRows: [
        { key: "media", label: I18n.tr("Now playing"),
            description: I18n.tr("The music and its controls, or your next appointment") },
        { key: "sliders", label: I18n.tr("Sliders"),
            description: I18n.tr("Brightness and volume, always in reach") },
        { key: "tiles", label: I18n.tr("Connections and tiles"),
            description: I18n.tr("Wi-Fi, Bluetooth and the tiles chosen above") },
        { key: "updates", label: I18n.tr("Updates"),
            description: I18n.tr("A system update that waits for you") },
        { key: "notifications", label: I18n.tr("Notifications"),
            description: I18n.tr("The newest ones; the bell always shows them all") },
        { key: "system", label: I18n.tr("System readings"),
            description: I18n.tr("Processor, memory and disk, with the busiest processes behind them") }
    ]
    readonly property var tiles: SettingsHelpers.CONTROL_TILE_IDS.filter(id =>
        id !== "dictate" || Dictation.available)

    Column {
        id: column
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Theme.settingsGroupSpacing

        ControlIconGroup {
            width: parent.width
        }

        SettingsGroup {
            width: parent.width
            title: I18n.tr("Tiles")
            // Where search and Ask Cybex point for the tiles.
            property string searchAnchor: "controlTiles"

            SettingsHint {
                width: parent.width
                text: I18n.tr("Edit, at the foot of the Control Center, puts them in the order you like")
            }

            Repeater {
                model: page.tiles

                delegate: SwitchRow {
                    required property string modelData
                    readonly property bool usual: Settings.defaults.controlTiles.indexOf(modelData) !== -1
                    objectName: "controlTile-" + modelData
                    width: parent.width
                    label: I18n.tr(ControlTiles.tile(modelData).label)
                    checked: Settings.controlTiles.indexOf(modelData) !== -1
                    dirty: checked !== usual
                    onToggled: value => Settings.placeControlTile(modelData,
                        value ? Settings.controlTiles.length : -1)
                    onResetRequested: Settings.placeControlTile(modelData,
                        usual ? Settings.controlTiles.length : -1)
                }
            }
        }

        SettingsGroup {
            width: parent.width
            title: I18n.tr("Contents")

            Repeater {
                model: page.contentRows

                delegate: SwitchRow {
                    required property var modelData
                    width: parent.width
                    label: modelData.label
                    description: modelData.description
                    checked: Settings.drawerOverview[modelData.key] === true
                    dirty: Settings.drawerOverview[modelData.key]
                        !== Settings.defaults.drawerOverview[modelData.key]
                    onToggled: value =>
                        Settings.setDrawerOverviewKey(modelData.key, value)
                    onResetRequested: Settings.setDrawerOverviewKey(modelData.key,
                        Settings.defaults.drawerOverview[modelData.key])
                }
            }
        }

        SettingsGroup {
            width: parent.width
            title: I18n.tr("Behaviour")

            PickerRow {
                width: parent.width
                label: I18n.tr("Open on hover")
                settingKey: "drawerHover"
                hint: Settings.drawerHover === "always"
                    ? I18n.tr("Pointing at a bar icon opens it")
                    : Settings.drawerHover === "open"
                    ? I18n.tr("While the Control Center is open, pointing at another bar icon opens that one")
                    : I18n.tr("Click a bar icon to open it")
                model: [
                    { value: "off", label: I18n.tr("Off") },
                    { value: "open", label: I18n.tr("While open") },
                    { value: "always", label: I18n.tr("Always") }
                ]
            }

            SliderRow {
                width: parent.width
                label: I18n.tr("Width")
                settingKey: "drawerWidth"
                min: 320; max: 480; step: 10; unit: "px"
                valueWidth: 52
            }
        }
    }
}
