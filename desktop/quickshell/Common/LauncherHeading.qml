import QtQuick

// The small heading over a group of the launcher's results, and a quiet note
// at its right.
Item {
    property string text: ""
    property string note: ""

    Accessible.role: Accessible.Heading
    Accessible.name: text

    Text {
        anchors.left: parent.left
        anchors.leftMargin: Theme.scaled(8)
        anchors.right: noteText.left
        anchors.rightMargin: Theme.scaled(8)
        anchors.verticalCenter: parent.verticalCenter
        text: parent.text.toUpperCase()
        font.family: Theme.fontLabel
        font.pixelSize: Theme.typography.section
        font.weight: Theme.weightSemibold
        font.letterSpacing: 0.8
        color: Theme.textDim
        elide: Text.ElideRight
    }

    Text {
        id: noteText
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(8)
        anchors.verticalCenter: parent.verticalCenter
        text: parent.note
        font.family: Theme.fontNumeric
        font.pixelSize: Theme.typography.metadata
        color: Theme.textDim
    }
}
