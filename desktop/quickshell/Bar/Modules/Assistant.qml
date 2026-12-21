import QtQuick
import ".."
import "../../Common"

// Ask Cybex opens on this output. The clock reports background work.
BarModule {
    id: root

    moduleId: "assistant"

    BarIcon {
        id: icon
        readonly property bool lit: Assistant.present || Assistant.unread
            || Assistant.busy || Assistant.waiting
        host: root.host
        isle: root.isle
        anchorItem: root.groupAnchor ?? icon
        shape: "round"
        glyph: "graphic_eq"
        glyphWidth: Theme.barIconSize
        restFill: lit
            ? Qt.rgba(Theme.barAccent.r, Theme.barAccent.g, Theme.barAccent.b, 0.22)
            : Qt.rgba(Theme.barAccent.r, Theme.barAccent.g, Theme.barAccent.b, 0.11)
        idleColor: Theme.barAccent
        hoverColor: Theme.barTextHi
        border.width: 1
        border.color: lit
            ? Qt.rgba(Theme.barAccent.r, Theme.barAccent.g, Theme.barAccent.b, 0.55)
            : Qt.rgba(Theme.barAccent.r, Theme.barAccent.g, Theme.barAccent.b, 0.28)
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

        // Luminous cyan aura halo around the Ask Cybex orb when active or working.
        Rectangle {
            visible: icon.lit && Theme.opticalEffects
            anchors.fill: parent
            anchors.margins: -3
            z: -1
            radius: width / 2
            color: Theme.barAccentGlow
            opacity: Assistant.busy ? 0.45 : 0.28

            SequentialAnimation on opacity {
                running: Assistant.busy && icon.visible && Theme.opticalEffects
                loops: Animation.Infinite
                NumberAnimation { to: 0.52; duration: 900; easing.type: Easing.InOutSine }
                NumberAnimation { to: 0.22; duration: 900; easing.type: Easing.InOutSine }
            }
        }
    }
}
