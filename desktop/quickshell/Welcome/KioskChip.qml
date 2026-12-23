import QtQuick

// installer/kiosk/ui/widgets.slint, Chip: an icon and a word in the top bar,
// or an icon alone, without a box around it.
Item {
    id: root
    property string text: ""
    property string icon: ""
    property bool warn: false
    signal clicked()
    readonly property color ink: warn ? Kiosk.amber : mouse.containsMouse ? Kiosk.ink : Kiosk.fog
    implicitHeight: Kiosk.px(36)
    implicitWidth: content.implicitWidth + Kiosk.px(12)
    opacity: enabled ? 1 : 0.55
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
    KioskFocusRing { visible: root.activeFocus; gap: 3; baseRadius: Kiosk.px(10) }
    Row {
        id: content
        anchors.centerIn: parent
        spacing: Kiosk.px(9)
        KioskIcon {
            anchors.verticalCenter: parent.verticalCenter
            visible: root.icon !== ""
            name: root.icon
            designSize: 22
            color: root.ink
        }
        KioskText {
            anchors.verticalCenter: parent.verticalCenter
            visible: root.text !== ""
            width: Math.min(implicitWidth, Kiosk.px(168))
            text: root.text
            size: 16
            color: root.ink
            elide: Text.ElideRight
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
