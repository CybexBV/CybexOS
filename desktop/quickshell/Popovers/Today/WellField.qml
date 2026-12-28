import QtQuick
import "../../Common"

// A line to type in: cut into the tile it is on, or laid on the well of a
// tray (`raised`). What stands at its ends are its children.
Rectangle {
    id: root

    property alias input: line
    property alias text: line.text
    property string placeholder: ""
    property string glyph: ""
    property bool raised: false
    property bool invalid: false
    property string accessibleName: placeholder
    default property alias extras: end.data
    signal edited()
    signal accepted()

    implicitHeight: Theme.scaled(34)
    height: implicitHeight
    radius: Theme.controlRowRadius
    color: raised ? Theme.controlTile : Theme.controlWell
    border.width: invalid || line.activeFocus ? 1.5 : 0
    border.color: invalid ? Theme.redText : Theme.accentText

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.IBeamCursor
        onClicked: line.forceActiveFocus()
    }

    Sym {
        id: lead
        visible: root.glyph !== ""
        anchors.left: parent.left
        anchors.leftMargin: Theme.scaled(10)
        anchors.verticalCenter: parent.verticalCenter
        width: visible ? implicitWidth : 0
        name: root.glyph
        size: Theme.iconMedium
        color: Theme.textMid
    }

    TextInput {
        id: line
        anchors.left: lead.right
        anchors.leftMargin: lead.visible ? Theme.scaled(8) : 0
        anchors.right: end.left
        anchors.rightMargin: end.width > 0 ? Theme.scaled(6) : Theme.scaled(10)
        height: parent.height
        verticalAlignment: TextInput.AlignVCenter
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.control
        color: Theme.textHi
        selectionColor: Theme.accentBg
        selectedTextColor: Theme.textHi
        selectByMouse: true
        activeFocusOnTab: true
        clip: true
        Accessible.role: Accessible.EditableText
        Accessible.name: root.accessibleName
        onTextEdited: root.edited()
        onAccepted: root.accepted()

        Text {
            visible: line.text === "" && line.preeditText === ""
            anchors.fill: parent
            verticalAlignment: Text.AlignVCenter
            text: root.placeholder
            elide: Text.ElideRight
            font: line.font
            color: Theme.textDim
            Accessible.ignored: true
        }
    }

    Row {
        id: end
        anchors.right: parent.right
        anchors.rightMargin: width > 0 ? Theme.scaled(4) : 0
        anchors.verticalCenter: parent.verticalCenter
    }
}
