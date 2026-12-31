import QtQuick
import ".."
import "../../Common"

Column {
    id: root
    width: parent ? parent.width : 0
    spacing: Theme.px(12)
    readonly property var screen: Screens.byName(Popouts.hostScreenName)
    IslandPanes {
        id: panes
        split: Island.active && root.width >= Theme.px(620)
        fraction: 0.47
        spacing: Theme.px(12)
        leading: DeviceHeading {
            visible: panes.split
            glyph: "monitor"
            ink: Theme.amber
            title: root.screen ? root.screen.name : I18n.tr("Display")
            detail: root.screen ? root.screen.width + " × " + root.screen.height : ""
        }
    }

    Column {
        parent: panes.firstColumn
        width: parent.width
        spacing: Theme.px(12)
        PanelRow {
            visible: !panes.split
            glyph: "monitor"
            label: root.screen ? root.screen.name : I18n.tr("Display")
            note: root.screen ? root.screen.width + " × " + root.screen.height : ""
            endGlyph: "chevron_right"
            onPressed: Settings.showPanel("displays", Popouts.hostScreenName)
        }
        LevelRow {
            caption: I18n.tr("Brightness")
            ink: Theme.amber
            glyph: "light_mode"
            visible: SysInfo.brightness >= 0
            value: Math.max(0, SysInfo.brightness) / 100
            least: 0.01
            accessibleName: I18n.tr("Screen brightness")
            onMoved: value => SysInfo.setBrightness(value * 100)
        }
    }

    Column {
        parent: panes.secondColumn
        width: parent.width
        spacing: Theme.px(12)
        PanelRow {
            glyph: "sunset"
            label: I18n.tr("Night light")
            note: SysInfo.nightLightError
            selected: SysInfo.nightLightEffective
            spinning: SysInfo.nightLightPending
            onPressed: SysInfo.toggleNightLight()
        }
        PanelCaption {
            text: I18n.tr("Warmth") + " · " + Settings.warmth + " K"
        }
        LineSlider {
            width: parent.width
            ink: Theme.amber
            accessibleName: I18n.tr("Warmth")
            step: 50 / 2600
            value: (4500 - Settings.warmth) / 2600
            onMoved: level => Settings.set("warmth", 4500 - 50 * Math.round(level * 52))
        }
        PanelRow {
            glyph: "dark_mode"
            label: I18n.tr("Dark mode")
            selected: Theme.dark
            onPressed: Settings.set("themeMode", Theme.dark ? "light" : "dark")
        }
    }

    PanelLink {
        text: I18n.tr("Display settings")
        onClicked: Settings.showPanel("displays", Popouts.hostScreenName)
    }
}
