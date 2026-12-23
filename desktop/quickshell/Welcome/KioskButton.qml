import QtQuick
import "../Common"

// installer/kiosk/ui/widgets.slint, Btn: a 68 px pill, or 40 px small.
// Return, Enter and Space activate it; a held key does not repeat it. A
// ghost button's edge lightens on hover and on keyboard focus, not on the
// focus a click leaves behind.
Rectangle {
    id: root
    property string text: ""
    property string icon: ""
    property bool iconRight: false
    // ghost or primary.
    property string kind: "ghost"
    property bool small: false
    signal clicked()
    readonly property color ink: !enabled ? Kiosk.faint : kind === "ghost" ? Kiosk.ink : Kiosk.accentInk
    readonly property bool lit: kind === "primary" && enabled
    readonly property real pad: Kiosk.px(small ? 18 : 34)
    implicitHeight: Kiosk.px(small ? 40 : 68)
    implicitWidth: content.implicitWidth + pad * 2
    radius: height / 2
    color: !lit ? Kiosk.card2 : mouse.containsMouse ? "#ffffff" : Kiosk.accent
    border.width: kind === "primary" ? 0 : Kiosk.hair
    border.color: (mouse.containsMouse || activeFocus && FocusModality.keyboard) && enabled ? Kiosk.fog : Kiosk.line
    activeFocusOnTab: enabled && visible
    Accessible.role: Accessible.Button
    Accessible.name: text
    Accessible.onPressAction: if (root.enabled) root.clicked()
    Keys.onPressed: event => {
        if ([Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space].includes(event.key)) {
            if (!event.isAutoRepeat && root.enabled)
                root.clicked();
            event.accepted = true;
        }
    }
    KioskFocusRing { visible: root.activeFocus; baseRadius: root.radius }
    Row {
        id: content
        anchors.centerIn: parent
        spacing: Kiosk.px(9)
        layoutDirection: root.iconRight ? Qt.RightToLeft : Qt.LeftToRight
        KioskIcon {
            anchors.verticalCenter: parent.verticalCenter
            visible: root.icon !== ""
            name: root.icon
            designSize: root.small ? 18 : 23
            color: root.ink
        }
        KioskText {
            anchors.verticalCenter: parent.verticalCenter
            visible: root.text !== ""
            text: root.text
            size: root.small ? 15 : 21
            font.weight: root.small ? Font.Medium : Font.Bold
            color: root.ink
        }
    }
    MouseArea {
        id: mouse
        anchors.fill: parent
        enabled: root.enabled
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
