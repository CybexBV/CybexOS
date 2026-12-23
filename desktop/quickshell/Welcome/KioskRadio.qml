import QtQuick

// The installer's mark for the one choice taken (screens/system.slint): a
// tick in an off-white disc, or an empty ring. The empty ring keeps 3:1
// against the page, as the switch's off track does.
Rectangle {
    property bool checked: false
    property real designSize: 28
    implicitWidth: Kiosk.px(designSize)
    implicitHeight: implicitWidth
    radius: width / 2
    color: checked ? Kiosk.accent : "transparent"
    border.width: checked ? 0 : Math.max(1, Kiosk.px(2))
    border.color: checked ? Kiosk.accent : Kiosk.faint
    KioskIcon {
        anchors.centerIn: parent
        visible: parent.checked
        name: "check"
        designSize: Math.round(parent.designSize * 0.6)
        color: Kiosk.accentInk
    }
}
