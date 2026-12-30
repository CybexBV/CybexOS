pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/WidgetEditor.js" as Editor

// The widgets from plugins on the Control Center's page. With the Island they
// are at its foot; the full bar has them in its lanes (ModulesPage).
SettingsGroup {
    id: group

    readonly property var pluginWidgets: Editor.catalog({}, UserPlugins.widgets, {})
    title: I18n.tr("Widgets from plugins")

    Repeater {
        model: group.pluginWidgets

        delegate: Item {
            id: widgetRow
            required property var modelData
            width: parent.width
            height: widgetSwitch.height
            SwitchRow {
                id: widgetSwitch
                width: parent.width
                label: widgetRow.modelData.name
                description: widgetRow.modelData.descriptor.error || widgetRow.modelData.description
                checked: widgetRow.modelData.enabled
                enabled: !UserPlugins.busy
                onToggled: value => UserPlugins.configureWidget(widgetRow.modelData.descriptor, { enabled: value })
            }
            // The row has nothing to reset; its options take that place.
            SettingsAction {
                anchors.right: parent.right
                y: Math.round((widgetSwitch.lineHeight - height) / 2)
                compact: true
                glyph: "settings"
                text: I18n.format("%1 options", [widgetRow.modelData.name])
                onTriggered: Settings.openWidgetSettings(widgetRow.modelData.key)
            }
        }
    }
    SettingsHint {
        width: parent.width
        text: UserPlugins.error || (group.pluginWidgets.length > 0 ? ""
            : I18n.tr("Widgets from plugins you add show up here."))
        tone: UserPlugins.error ? "error" : "info"
    }
    ResponsiveActionRow {
        width: parent.width
        SettingsAction {
            text: I18n.tr("Manage plugins")
            glyph: "extension"
            onTriggered: Settings.selectPage("plugins")
        }
    }
}
