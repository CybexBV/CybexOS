import QtQuick
import "../../Common"

// A button with words: filled when it is the one next step (`main`), a thin
// tint of the ink otherwise.
Rectangle {
    id: root

    property string label: ""
    property string glyph: ""
    property bool main: false
    property string accessibleName: label
    readonly property color ink: !enabled ? Theme.textDisabled : main ? Theme.textOnAccent : Theme.textHi
    signal clicked()

    implicitWidth: content.implicitWidth + Theme.px(34)
    implicitHeight: Theme.px(38)
    width: implicitWidth
    height: implicitHeight
    radius: height / 2
    color: main && enabled ? Theme.accent : mouse.containsMouse ? Theme.chipHover : Theme.chip
    scale: mouse.pressed && !Theme.reducedMotion ? 0.97 : 1
    activeFocusOnTab: visible && enabled
    Accessible.role: Accessible.Button
    Accessible.name: accessibleName
    Accessible.onPressAction: root.clicked()

    Behavior on color {
        ColorAnimation { duration: Theme.chipFadeDuration }
    }
    Behavior on scale {
        NumberAnimation { duration: Theme.pressDuration; easing.type: Easing.OutCubic }
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            root.clicked();
            event.accepted = true;
        }
    }

    Rectangle {
        anchors.fill: parent
        anchors.margins: -(Theme.focusRingWidth + 1)
        radius: height / 2
        color: "transparent"
        border.width: Theme.focusWidth(root.activeFocus)
        border.color: Theme.focusRing
    }

    Row {
        id: content
        anchors.centerIn: parent
        spacing: Theme.px(8)

        Sym {
            visible: root.glyph !== ""
            anchors.verticalCenter: parent.verticalCenter
            name: root.glyph
            size: Theme.type(18)
            color: root.ink
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: root.label
            textFormat: Text.PlainText
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.control
            font.weight: Theme.weightMedium
            color: root.ink
            Accessible.ignored: true
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            root.forceActiveFocus();
            root.clicked();
        }
    }
}
