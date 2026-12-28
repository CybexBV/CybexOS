import QtQuick
import "../../Common"

// Search, in the place of the panel's name.
Rectangle {
    id: root

    property alias text: input.text
    readonly property bool active: input.activeFocus
    signal leftDown()
    signal accepted()

    radius: Theme.controlRowRadius
    color: Theme.controlWell
    border.width: input.activeFocus ? Theme.focusRingWidth : 0
    border.color: Theme.focusRing

    function takeFocus() {
        input.forceActiveFocus();
    }

    Sym {
        id: glyph
        anchors.left: parent.left
        anchors.leftMargin: Theme.scaled(10)
        anchors.verticalCenter: parent.verticalCenter
        name: "search"
        size: Theme.iconMedium
        color: Theme.textMid
    }

    TextInput {
        id: input
        objectName: "noteQuery"
        anchors.left: glyph.right
        anchors.leftMargin: Theme.scaled(8)
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(10)
        height: parent.height
        verticalAlignment: TextInput.AlignVCenter
        clip: true
        selectByMouse: true
        activeFocusOnTab: true
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.control
        color: Theme.textHi
        selectionColor: Theme.accentBg
        selectedTextColor: Theme.textHi
        Accessible.role: Accessible.EditableText
        Accessible.name: I18n.tr("Search notes")
        Accessible.searchEdit: true
        onAccepted: root.accepted()

        Keys.onDownPressed: root.leftDown()

        Text {
            anchors.fill: parent
            verticalAlignment: Text.AlignVCenter
            visible: input.text === "" && input.preeditText === ""
            text: I18n.tr("Search notes")
            elide: Text.ElideRight
            font: input.font
            color: Theme.textDim
            Accessible.ignored: true
        }
    }
}
