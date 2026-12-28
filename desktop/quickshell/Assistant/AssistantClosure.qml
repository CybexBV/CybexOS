pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// What a built system change adds, removes and updates, in package names
// (AssistantHelpers.closureChanges).
Column {
    id: root

    property var closure: ({ rows: [], more: 0 })

    width: parent ? parent.width : 0
    spacing: Theme.scaled(2)

    Repeater {
        model: root.closure.rows

        delegate: Text {
            required property var modelData
            width: root.width
            text: (modelData.kind === "added" ? "+ " : modelData.kind === "removed" ? "− " : "~ ")
                + modelData.name + "  " + modelData.change
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: modelData.kind === "added" ? Theme.ok : modelData.kind === "removed" ? Theme.redText : Theme.textMid
            font.family: Theme.fontMono
            font.pixelSize: Theme.typography.metadata
        }
    }

    Text {
        visible: root.closure.more > 0 || root.closure.rows.length === 0
        text: root.closure.rows.length === 0 ? I18n.tr("No package changes; configuration only.")
            : I18n.format("and %1 more", [root.closure.more])
        color: Theme.textLow
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.metadata
    }
}
