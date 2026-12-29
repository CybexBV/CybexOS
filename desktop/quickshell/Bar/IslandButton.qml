import QtQuick
import QtQuick.Controls as Controls
import "../Common"

// One hit target per action for its entire life. Only the clock can open
// on hover, so an active indicator is safe to point at for as long as needed.
Item {
    id: root

    required property Bar host
    PointerCheck {
        id: pointer
        host: root.host
        target: root
        hovered: mouse.containsMouse
    }
    required property string glyph
    required property string label
    property bool selected: false
    property bool checkable: false
    property bool on: false
    property bool filled: false
    property bool recording: false
    property string elapsed: ""
    property bool bottomEdge: false
    signal triggered(int button)

    activeFocusOnTab: true
    Accessible.role: checkable ? Accessible.CheckBox : Accessible.Button
    Accessible.checked: checkable && on
    Accessible.name: label
    Accessible.description: elapsed
    Accessible.onPressAction: triggered(Qt.LeftButton)
    Accessible.onToggleAction: triggered(Qt.LeftButton)
    Keys.onPressed: event => {
        if ([Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space].includes(event.key)) {
            root.triggered(Qt.LeftButton);
            event.accepted = true;
        }
    }

    Rectangle {
        anchors.centerIn: parent
        width: Math.min(root.width - 3, Math.max(height, row.width + Theme.px(10)))
        height: Math.min(root.height - 2, Theme.px(34))
        radius: Theme.px(10)
        color: root.filled ? Theme.barTextHi
            : root.selected || pointer.over ? Theme.barChipHover : "transparent"
        border.width: Theme.focusWidth(root.activeFocus)
        border.color: Theme.focusRing
        Behavior on color { ColorAnimation { duration: Theme.chipFadeDuration } }

        Rectangle {
            visible: root.selected
            color: Theme.barTextHi
            anchors.horizontalCenter: parent.horizontalCenter
            y: parent.height - height - 2
            width: Theme.px(11)
            height: 2
            radius: 1
        }
    }

    Row {
        id: row
        anchors.centerIn: parent
        spacing: Theme.px(5)
        scale: mouse.pressed && !Theme.reducedMotion ? 0.91 : 1
        Behavior on scale { NumberAnimation { duration: Theme.pressDuration; easing.type: Easing.OutCubic } }
        Sym {
            anchors.verticalCenter: parent.verticalCenter
            visible: !root.recording
            name: root.glyph
            size: Theme.type(18)
            color: root.filled ? Theme.barBg
                : root.selected || root.on || pointer.over ? Theme.barTextHi : Theme.barTextDim
        }
        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            visible: root.recording
            width: Theme.px(10)
            height: width
            radius: pointer.over ? 2 : width / 2
            color: Theme.barRedText
        }
        Text {
            visible: text !== ""
            anchors.verticalCenter: parent.verticalCenter
            text: root.elapsed
            color: Theme.barRedText
            font.family: Theme.fontMenu
            font.features: Theme.tabularNumberFeatures
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightSemibold
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
        onClicked: event => {
            root.forceActiveFocus();
            root.triggered(event.button);
        }
    }
    Controls.ToolTip {
        visible: pointer.over && root.visible && root.enabled && root.label !== ""
        delay: 440
        timeout: 1750
        text: root.label
        y: root.bottomEdge ? -height - 5 : root.height + 5
    }
}
