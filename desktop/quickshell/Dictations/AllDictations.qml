import QtQuick
import "../Common"
import "../Popovers"

// Under the last dictation: how long they are kept, and all of them gone.
Item {
    id: root

    property string kept: ""
    property bool asking: false
    signal asked(bool on)
    signal cleared()

    implicitHeight: Math.max(Theme.scaled(27), words.implicitHeight)
    height: implicitHeight

    Text {
        id: words
        anchors.left: parent.left
        anchors.leftMargin: Theme.scaled(5.4)
        anchors.right: actions.left
        anchors.rightMargin: Theme.controlGap
        anchors.verticalCenter: parent.verticalCenter
        text: root.asking ? I18n.tr("Delete every dictation?") : root.kept
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        color: root.asking ? Theme.textHi : Theme.textDim
        Accessible.role: Accessible.StaticText
        Accessible.name: text
    }

    Row {
        id: actions
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.scaled(5)

        PanelButton {
            objectName: "dictationsClear"
            danger: root.asking
            quiet: !root.asking
            label: root.asking ? I18n.tr("Delete all") : I18n.tr("Clear")
            Accessible.name: root.asking ? label : I18n.tr("Clear history")
            onTriggered: if (root.asking) root.cleared(); else root.asked(true)
        }
        PanelButton {
            objectName: "dictationsKeep"
            visible: root.asking
            quiet: true
            label: I18n.tr("Keep")
            onTriggered: root.asked(false)
        }
    }
}
