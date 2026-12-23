import QtQuick

// The installer's switch (widgets.slint, Toggle), 48×28 or, on a step, the
// `large` 64×36. Off is a quiet track with a 1 px fog edge and a smaller fog
// knob, like the shell's switches (Common/Toggle.qml, Theme.switchOff*): the
// track fill alone was about 1.5:1 against the page, the edge gives it the
// 3:1 a control's boundary needs (2026-11-24 review). On is the accent track.
Rectangle {
    id: root
    property bool checked: false
    property bool large: false
    property string label: ""
    signal toggled()
    implicitWidth: Kiosk.px(large ? 64 : 48)
    implicitHeight: Kiosk.px(large ? 36 : 28)
    radius: height / 2
    color: checked ? Kiosk.accent : Kiosk.switchOffTrack
    border.width: checked ? 0 : Math.max(1, Kiosk.px(1))
    border.color: Kiosk.fog
    opacity: enabled ? 1 : 0.4
    activeFocusOnTab: enabled && visible
    Accessible.role: Accessible.CheckBox
    Accessible.name: label
    Accessible.checkable: true
    Accessible.checked: checked
    Accessible.onToggleAction: if (root.enabled) root.toggled()
    Accessible.onPressAction: if (root.enabled) root.toggled()
    Keys.onPressed: event => {
        if ([Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space].includes(event.key)) {
            if (!event.isAutoRepeat && root.enabled)
                root.toggled();
            event.accepted = true;
        }
    }
    KioskFocusRing { visible: root.activeFocus; baseRadius: root.radius }
    // The desktop's knob: 4 px less than the track when on, 8 px when off.
    Rectangle {
        width: root.height - Kiosk.px((root.checked ? 4 : 8) + (root.large ? 6 : 0))
        height: width
        radius: width / 2
        anchors.verticalCenter: parent.verticalCenter
        x: root.checked ? root.width - (root.height + width) / 2 : (root.height - width) / 2
        color: root.checked ? Kiosk.accentInk : Kiosk.fog
    }
    MouseArea {
        anchors.fill: parent
        enabled: root.enabled
        cursorShape: Qt.PointingHandCursor
        onClicked: root.toggled()
    }
}
