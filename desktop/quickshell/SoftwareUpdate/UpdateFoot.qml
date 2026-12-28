import QtQuick
import "../Common"
import "../Dialogs"

// The answers at the foot of the window, under a line of their own, with
// what is good to know before giving one.
Item {
    id: root

    property string glyph: ""
    property string text: ""
    property color ink: Theme.textDim
    default property alias buttons: foot.buttons
    readonly property real inset: Theme.scaled(10)

    width: parent ? parent.width : implicitWidth
    implicitHeight: foot.implicitHeight + inset * 2 + 1
    height: implicitHeight

    Rectangle {
        width: parent.width
        height: 1
        color: Theme.hairlineSoft
    }

    Sym {
        id: lead
        visible: root.glyph !== "" && root.text !== ""
        x: root.inset + Theme.scaled(2)
        y: root.inset + 1 + (foot.stacked ? 0 : Math.round((foot.height - height) / 2))
        width: visible ? implicitWidth : 0
        name: root.glyph
        size: Theme.iconMedium
        color: Theme.ok
    }

    DialogFoot {
        id: foot
        x: lead.visible ? lead.x + lead.width + Theme.scaled(5) : root.inset
        y: root.inset + 1
        width: root.width - x - root.inset
        lead: 0
        text: root.text
        ink: root.ink
    }
}
