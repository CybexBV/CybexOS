import QtQuick

// installer/kiosk/ui/widgets.slint, LinkButton: words that act, over a rule.
// `quiet` has no rule and is faint until the pointer is on it, for a place
// of its own (Back).
KioskText {
    id: root
    property bool quiet: false
    signal clicked()
    size: 18
    color: tone === "amber" ? Kiosk.amber : quiet && !mouse.containsMouse ? Kiosk.faint : Kiosk.ink
    font.weight: Font.Medium
    activeFocusOnTab: enabled && visible
    opacity: enabled ? 1 : 0.45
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
    Rectangle {
        visible: !root.quiet
        y: (parent.height + parent.contentHeight) / 2 + Kiosk.px(1)
        width: Math.min(parent.width, parent.contentWidth)
        height: Math.max(1, Kiosk.px(1.5))
        color: mouse.containsMouse ? root.color : Kiosk.line2
    }
    KioskFocusRing { visible: root.activeFocus; gap: 5; baseRadius: Kiosk.px(3) }
    MouseArea {
        id: mouse
        anchors.fill: parent
        anchors.margins: -Kiosk.px(6)
        enabled: root.enabled
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
