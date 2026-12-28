pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/KeybindEditor.js" as Editor

// Key caps for canonical key strings ("SUPER + SHIFT + B"), drawn as the
// Super+K sheet draws them. Alternatives are separated by "or"; an empty
// list reads `emptyText`. Combinations in `lockedKeys` (a protected action's
// reserved defaults) are cut in rather than raised, with a lock: they cannot be
// removed.
Row {
    id: root

    property var keys: []
    property var lockedKeys: []
    property string emptyText: ""
    property bool large: false
    // Prepared cap labels, one array per combination, instead of `keys`.
    property var caps: null
    readonly property var combos: caps !== null ? caps
        : (keys || []).map(key => Editor.display(key)).filter(labels => labels.length > 0)
    readonly property var locked: caps !== null ? [] : (keys || []).filter(key => Editor.display(key).length > 0)
        .map(key => (lockedKeys || []).some(other => Editor.same(key, other)))

    spacing: Theme.iconTextSpacing
    Accessible.role: Accessible.StaticText
    Accessible.name: combos.length ? combos.map((labels, index) => root.locked[index]
        ? I18n.format("%1 (always kept)", [labels.join(" + ")]) : labels.join(" + ")).join(", ") : emptyText

    Text {
        visible: root.combos.length === 0 && root.emptyText !== ""
        anchors.verticalCenter: parent.verticalCenter
        text: root.emptyText
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        color: Theme.textMid
    }

    Repeater {
        model: root.combos

        delegate: Row {
            id: combo
            required property var modelData
            required property int index
            spacing: Theme.scaled(3)

            Text {
                visible: combo.index > 0
                anchors.verticalCenter: parent.verticalCenter
                rightPadding: Theme.scaled(3)
                text: I18n.tr("or")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textMid
            }

            Repeater {
                model: combo.modelData

                delegate: KeyCap {
                    required property string modelData
                    readonly property bool locked: !!root.locked[combo.index]
                    label: modelData
                    textSize: root.large ? Theme.typography.title : Theme.typography.secondary
                    ink: locked && !root.large ? Theme.textMid : Theme.textHi
                    width: root.large ? Math.max(height, implicitLabel + Theme.scaled(22)) : Math.max(height, implicitLabel + Theme.scaled(11))
                    height: root.large ? Theme.scaled(38) : Theme.scaled(20)
                    radius: root.large ? Theme.controlMarkRadius : Theme.scaled(6)
                    color: locked ? Theme.controlWell : Theme.controlTileHover
                }
            }
            Sym {
                visible: !!root.locked[combo.index]
                anchors.verticalCenter: parent.verticalCenter
                name: "lock"
                size: Theme.iconSmall
                color: Theme.textMid
            }
        }
    }
}
