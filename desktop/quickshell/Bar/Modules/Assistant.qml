import QtQuick
import ".."
import "../../Common"

// Shows and hides the Cybex OS Assistant. Lit while he is on screen; shown
// on another workspace (or hidden), a click brings him to the one this bar's
// display shows. Only the icon: what he is doing shows in the clock's live
// activity (Bar/LiveActivity.qml), and the tooltip says it too.
BarModule {
    id: root

    moduleId: "assistant"

    BarIcon {
        id: icon
        host: root.host
        isle: root.isle
        anchorItem: root.groupAnchor ?? icon
        glyph: "assistant"
        glyphWidth: Theme.barIconSize
        idleColor: Assistant.present ? Theme.barAccent : Theme.barIcon
        compact: root.compact
        tooltip: Assistant.waiting ? I18n.tr("The assistant needs your answer")
            : Assistant.busy ? I18n.tr("The assistant is working")
            : Assistant.unread ? I18n.tr("The assistant has replied")
            : Assistant.present ? I18n.tr("Hide the assistant")
            : Settings.assistantShown && !Assistant.here ? I18n.tr("Bring Whiz here")
            : I18n.tr("Show the assistant")
        tooltipAlign: 1
        Accessible.role: Accessible.Button
        Accessible.name: I18n.tr("Cybex OS Assistant")
        onClicked: Assistant.toggleShown(root.host ? root.host.outputName : "")
    }
}
