import QtQuick
import "../../Common"

// A round button with one mark: 40 px, or what it is given. `on` is a switch
// that is on or the one main control (filled), `bare` rests without a fill.
Rectangle {
    id: root

    property string glyph: ""
    property real glyphSize: Theme.type(18)
    property bool on: false
    property bool bare: false
    // A mark of its own: a switch that can't be used, on a picture.
    property color ink: !enabled ? Theme.textDisabled : on ? Theme.textOnAccent : Theme.textHi
    property color rest: on ? Theme.accent : bare ? "transparent" : Theme.chip
    property color lit: on ? Theme.accent : Theme.chipHover
    property bool checkable: false
    property string accessibleName: ""
    property string tip: ""
    signal clicked()

    implicitWidth: Theme.px(40)
    implicitHeight: implicitWidth
    width: implicitWidth
    height: width
    radius: width / 2
    color: mouse.containsMouse ? lit : rest
    scale: mouse.pressed && !Theme.reducedMotion ? 0.94 : 1
    activeFocusOnTab: enabled
    Accessible.role: checkable ? Accessible.CheckBox : Accessible.Button
    Accessible.checked: checkable && on
    Accessible.name: accessibleName
    Accessible.description: tip
    Accessible.onPressAction: root.clicked()
    Accessible.onToggleAction: root.clicked()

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
        radius: width / 2
        color: "transparent"
        border.width: Theme.focusWidth(root.activeFocus)
        border.color: Theme.focusRing
    }

    Sym {
        anchors.centerIn: parent
        name: root.glyph
        size: root.glyphSize
        color: root.ink
        blend: true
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
