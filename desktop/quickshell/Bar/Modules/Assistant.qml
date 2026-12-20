import QtQuick
import ".."
import "../../Common"

// Ask Cybex opens on this output. The clock reports background work.
BarModule {
    id: root

    moduleId: "assistant"

    BarIcon {
        id: icon
        host: root.host
        isle: root.isle
        anchorItem: root.groupAnchor ?? icon
        glyph: "graphic_eq"
        glyphWidth: Theme.barIconSize
        idleColor: Assistant.present || Assistant.unread ? Theme.barAccent : Theme.barIcon
        compact: root.compact
        tooltip: Assistant.waiting ? I18n.tr("The assistant needs your answer")
            : Assistant.busy ? I18n.tr("The assistant is working")
            : Assistant.unread ? I18n.tr("The assistant has replied")
            : Assistant.present ? I18n.tr("Hide the assistant")
            : I18n.tr("Ask Cybex")
        tooltipAlign: 1
        Accessible.role: Accessible.Button
        Accessible.name: I18n.tr("Ask Cybex")
        onClicked: Assistant.toggleShown(root.host ? root.host.outputName : "")
    }
}
