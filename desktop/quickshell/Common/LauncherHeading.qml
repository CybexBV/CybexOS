pragma ComponentBehavior: Bound
import QtQuick

// The quiet name over a group of the launcher's results, with a note or the
// keys that reach it at its end.
Item {
    id: root

    property string text: ""
    property string note: ""
    property var keys: []

    Accessible.role: Accessible.Heading
    Accessible.name: text

    Text {
        id: caption
        anchors.left: parent.left
        anchors.leftMargin: Theme.scaled(5)
        anchors.right: end.left
        anchors.rightMargin: Theme.scaled(8)
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.scaled(5)
        text: root.text
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        font.weight: Theme.weightSemibold
        color: Theme.textDim
        elide: Text.ElideRight
        Accessible.ignored: true
    }

    Row {
        id: end
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(5)
        anchors.verticalCenter: caption.verticalCenter
        spacing: Theme.scaled(3)

        Text {
            visible: text !== ""
            text: root.note
            textFormat: Text.PlainText
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textDim
        }

        Repeater {
            model: root.keys

            delegate: KeyCap {
                required property string modelData
                anchors.verticalCenter: end.verticalCenter
                label: modelData
            }
        }
    }
}
