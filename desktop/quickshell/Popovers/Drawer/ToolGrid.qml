pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"

// What the island has no icon of its own for, on its Control Center: three
// beside each other, or two where the names need the room.
Grid {
    id: root

    readonly property var tools: [
        { glyph: "search", label: I18n.tr("Search"),
            open: () => Launcher.show(Screens.byName(Popouts.hostScreenName)) },
        { glyph: "overview", label: I18n.tr("Overview"),
            open: () => Overview.show(Screens.byName(Popouts.hostScreenName)) },
        { glyph: "assistant", label: I18n.tr("Ask Cybex"),
            open: () => Assistant.show(Popouts.hostScreenName) },
        { glyph: "sticky_note_2", label: I18n.tr("Notes"),
            open: () => Popouts.openPanel("notes") },
        { glyph: "alarm", label: I18n.tr("Reminders"),
            open: () => Popouts.openPanel("reminders") },
        { glyph: "partly_cloudy_night", label: I18n.tr("Weather"),
            open: () => Popouts.openPanel("weather") }
    ]
    readonly property real reach: Theme.px(10)
    // The mark, the room around it and the longest name (PanelRow).
    readonly property real widest: reach * 2 + Theme.type(18) + Theme.px(12) + Theme.controlSpacing
        + Math.max(...tools.map(tool => Math.ceil(metrics.advanceWidth(tool.label))))

    x: -reach
    width: (parent ? parent.width : 0) + reach * 2
    columns: width >= Theme.px(720) && widest <= width / 6 + Theme.px(20) ? 6 : widest * 3 + columnSpacing * 2 <= width ? 3 : 2
    columnSpacing: Theme.px(2)

    FontMetrics {
        id: metrics
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.primary
    }

    Repeater {
        model: root.tools

        delegate: PanelRow {
            required property var modelData
            required property int index
            objectName: "tool" + index
            x: 0
            width: Math.floor((root.width - root.columnSpacing * (root.columns - 1)) / root.columns)
            reach: root.columns === 6 ? Theme.px(5) : root.reach
            compact: root.columns === 6
            glyph: modelData.glyph
            label: modelData.label
            onPressed: modelData.open()
        }
    }
}
