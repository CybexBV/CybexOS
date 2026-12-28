import QtQuick
import "../Common"
import "../Popovers/Drawer"

// A button at the end of the panel's line: a glyph or a brand mark, with
// nothing behind it until the pointer is there. `round` is the one that
// sends or stops what the line is about.
Rectangle {
    id: root

    property string glyph: ""
    property string brand: ""
    property string accessibleName: ""
    // What it says on hover, when that is not its name.
    property string tip: accessibleName
    // What it opened is out, or what it adds is there.
    property bool held: false
    property bool round: false
    property bool primary: false
    property bool danger: false
    readonly property color ink: primary ? Theme.textOnAccent : danger ? Theme.redText
        : held || mouse.containsMouse ? Theme.textHi : Theme.textMid
    signal triggered()

    width: Theme.scaled(33)
    height: width
    radius: round ? width / 2 : Theme.controlRowRadius
    color: primary ? Theme.accent : round ? Theme.controlTileHover
        : held || mouse.containsMouse ? Theme.controlTile : "transparent"
    opacity: enabled ? 1 : 0.45
    scale: mouse.pressed && enabled && !Theme.reducedMotion ? 0.94 : 1
    activeFocusOnTab: enabled && visible
    border.width: Theme.focusWidth(activeFocus)
    border.color: primary ? Theme.textOnAccent : Theme.focusRing
    Accessible.role: Accessible.Button
    Accessible.name: accessibleName
    Accessible.onPressAction: if (root.enabled) root.triggered()

    Behavior on color {
        ColorAnimation { duration: Theme.chipFadeDuration }
    }
    Behavior on scale {
        NumberAnimation { duration: Theme.pressDuration; easing.type: Easing.OutCubic }
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            root.triggered();
            event.accepted = true;
        }
    }

    BrandIcon {
        anchors.centerIn: parent
        visible: root.brand !== ""
        width: Theme.scaled(17, Theme.typeScale)
        height: width
        name: root.brand
    }

    Sym {
        anchors.centerIn: parent
        visible: root.brand === "" && root.glyph !== ""
        name: root.glyph
        size: Theme.scaled(17, Theme.typeScale)
        color: root.ink
    }

    ControlTip {
        text: root.tip
        wanted: mouse.containsMouse || (root.activeFocus && FocusModality.keyboard)
    }

    // It leaves the keyboard with the line.
    MouseArea {
        id: mouse
        anchors.fill: parent
        enabled: root.enabled
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.triggered()
    }
}
