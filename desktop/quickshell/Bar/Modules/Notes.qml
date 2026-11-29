import QtQuick
import ".."
import "../../Common"

// Notes is intentionally icon-only: its content belongs in the Markdown
// popover, while the tooltip carries the one useful at-a-glance value.
BarModule {
    id: root

    moduleId: "notes"

    BarIcon {
        id: icon
        host: root.host
        panelName: "notes"
        isle: root.isle
        anchorItem: root.groupAnchor ?? icon
        glyph: "sticky_note_2"
        label: ""
        tooltip: Notes.count === 0 ? I18n.tr("Notes")
            : Notes.count === 1 ? I18n.tr("1 note") : I18n.format("%1 notes", [Notes.count])
    }
}
