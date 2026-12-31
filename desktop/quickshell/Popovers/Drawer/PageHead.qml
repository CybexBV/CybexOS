import QtQuick
import "../../Common"

// The line a page of the Control Center or a menubar icon's panel starts with:
// its name, a way back where it has one, and at the end the switch or the link
// that belongs to all of it (its children).
Item {
    id: root

    property string title: ""
    property bool back: false
    default property alias extras: extraRow.data
    // What is at the end may be narrower than the room it takes (a switch).
    property real extrasInset: 0
    signal backPressed()

    function focusBack() {
        backButton.forceActiveFocus();
    }

    width: parent ? parent.width : 0
    height: Math.max(Theme.px(back ? 40 : 28), name.implicitHeight)

    RoundButton {
        id: backButton
        objectName: "pageBack"
        visible: root.back
        x: -Theme.px(10)
        anchors.verticalCenter: parent.verticalCenter
        bare: true
        glyph: "arrow_back"
        accessibleName: I18n.tr("Back to Control Center")
        onClicked: root.backPressed()
    }

    Text {
        id: name
        anchors.left: parent.left
        anchors.leftMargin: root.back ? Theme.px(42) : 0
        anchors.right: extraRow.left
        anchors.rightMargin: Theme.controlSpacing
        anchors.verticalCenter: parent.verticalCenter
        text: root.title
        textFormat: Text.PlainText
        elide: Text.ElideRight
        font.family: Theme.fontMenu
        font.pixelSize: Theme.type(Island.active ? 24 : 19)
        font.weight: Theme.weightBold
        font.letterSpacing: -0.2
        color: Theme.textHi
        Accessible.role: Accessible.Heading
        Accessible.name: text
    }

    Row {
        id: extraRow
        anchors.right: parent.right
        anchors.rightMargin: root.extrasInset
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.px(16)
    }
}
