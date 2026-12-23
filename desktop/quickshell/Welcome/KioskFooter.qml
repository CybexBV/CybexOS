import QtQuick
import "../Common"

// The one way forward, bottom right above the step line, where every
// installer screen has it (screens/shared.slint, Next). A step puts its note,
// or what waits for the person, on the same row at the left.
Item {
    id: root
    property string nextText: I18n.tr("Continue")
    property bool nextEnabled: true
    default property alias note: middle.data
    signal next()
    x: Kiosk.px(56)
    y: Kiosk.px(622)
    width: Kiosk.px(1168)
    height: Kiosk.px(68)
    Item {
        id: middle
        anchors.left: parent.left
        anchors.right: primary.left
        anchors.rightMargin: Kiosk.px(32)
        height: parent.height
    }
    KioskButton {
        id: primary
        anchors.right: parent.right
        kind: "primary"
        text: root.nextText
        icon: "chevron_right"
        iconRight: true
        enabled: root.nextEnabled
        onClicked: root.next()
    }
}
