pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

Item {
    id: root
    required property var note
    signal edit()
    signal remove()
    onNoteChanged: body.contentY = 0

    Text {
        visible: !root.note
        anchors.centerIn: parent
        text: I18n.tr("No matching notes")
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.primary
        color: Theme.textMid
    }
    Column {
        visible: !!root.note
        width: parent.width
        spacing: Theme.px(12)
        Item {
            id: tools
            width: parent.width
            height: Theme.inlineActionHeight
            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: pin.x
                text: root.note ? I18n.format("Edited %1", [new Date(root.note.updatedAt).toLocaleString()]) : ""
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textMid
            }
            IconButton {
                id: pin
                objectName: "notePin"
                anchors.right: trash.left
                symbol: "pin"
                tint: root.note?.pinned ? Theme.amber : Theme.textMid
                accessibleName: root.note?.pinned ? I18n.tr("Unpin note") : I18n.tr("Pin note")
                onTriggered: Notes.togglePin(root.note.id)
            }
            IconButton {
                id: trash
                anchors.right: parent.right
                symbol: "delete"
                accessibleName: I18n.tr("Delete note")
                onTriggered: root.remove()
            }
        }
        Flickable {
            id: body
            width: parent.width
            height: Math.max(1, root.height - tools.height - footer.height - parent.spacing * 2)
            contentHeight: copy.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            Column {
                id: copy
                width: parent.width
                spacing: Theme.px(14)
                Text {
                    width: parent.width
                    text: root.note?.title ?? ""
                    font.pixelSize: Theme.type(22)
                    font.weight: Theme.weightBold
                    font.family: Theme.fontMenu
                    color: Theme.textHi
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                }
                Text {
                    width: parent.width
                    text: root.note?.body ?? ""
                    textFormat: Text.PlainText
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    color: Theme.textLow
                    wrapMode: Text.Wrap
                    lineHeight: 1.4
                }
            }
            TapHandler { onTapped: root.edit() }
            ScrollChrome { anchors.fill: parent; target: body }
        }
        Item {
            id: footer
            width: parent.width
            height: Theme.inlineActionHeight
            Text {
                anchors.verticalCenter: parent.verticalCenter
                readonly property int words: root.note ? (root.note.body.match(/\S+/g) || []).length : 0
                text: words === 1 ? I18n.tr("1 word") : I18n.format("%1 words", [words])
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
                color: Theme.textMid
            }
            ActionButton {
                objectName: "editPreview"
                anchors.right: parent.right
                glyph: "edit"
                label: I18n.tr("Edit")
                onTriggered: root.edit()
            }
        }
    }
}
