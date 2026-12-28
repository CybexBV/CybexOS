import QtQuick
import "../Common"
import "../Popovers"

// The quiet name over a group of tiles or rows. `link` is what else there is
// of it, at its end.
Item {
    id: root

    property string text: ""
    property string link: ""
    // The first thing under a window's head needs less air over it.
    property bool first: false
    property string linkName: ""
    signal followed()

    width: parent ? parent.width : implicitWidth
    implicitHeight: caption.implicitHeight + Theme.scaled(first ? 7 : 16)
    height: implicitHeight
    Accessible.role: Accessible.Heading
    Accessible.name: text

    Text {
        id: caption
        x: Theme.scaled(5)
        y: Theme.scaled(root.first ? 2 : 11)
        width: parent.width - x * 2 - (more.visible ? more.width + Theme.controlSpacing : 0)
        text: root.text
        textFormat: Text.PlainText
        elide: Text.ElideRight
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        font.weight: Theme.weightSemibold
        color: Theme.textDim
        Accessible.ignored: true
    }

    LinkText {
        id: more
        objectName: root.linkName
        visible: root.link !== ""
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(5)
        anchors.verticalCenter: caption.verticalCenter
        text: root.link
        font.pixelSize: Theme.typography.secondary
        font.weight: Theme.weightSemibold
        onClicked: root.followed()
    }
}
