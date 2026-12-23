import QtQuick

// One line of facts on a step, as on the installer's You screen: what it is
// in fog, and beside it, from one column on, how it stands.
Item {
    id: root
    property string label: ""
    default property alias value: slot.data
    property real designColumn: 134
    readonly property real column: Kiosk.px(designColumn)
    width: parent ? parent.width : 0
    implicitHeight: Kiosk.px(35)
    KioskText {
        anchors.verticalCenter: parent.verticalCenter
        width: root.column - Kiosk.px(10)
        text: root.label
        size: 18
        tone: "fog"
        elide: Text.ElideRight
    }
    Item {
        id: slot
        x: root.column
        width: root.width - x
        height: root.height
    }
}
