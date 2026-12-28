import QtQuick
import "../Common"

// The small buttons on Today and Notes: `primary` for the one thing to do,
// `danger` for one that takes something away, and the rest on a tile.
Rectangle {
    id: root

    property string label: ""
    property string glyph: ""
    property bool primary: false
    property bool danger: false
    // One of a few: the chosen one is filled (what a typed line becomes).
    property bool choice: false
    property bool chosen: false
    readonly property bool filled: primary || chosen
    readonly property color ink: filled ? Theme.textOnAccent : danger ? Theme.redText : choice ? Theme.textMid : Theme.textHi
    signal triggered()

    implicitWidth: content.implicitWidth + Theme.scaled(20)
    width: implicitWidth
    height: Theme.scaled(25)
    radius: Theme.concentricRadius(Theme.controlRowRadius, Theme.scaled(3))
    color: filled ? Theme.accent : mouse.containsMouse || !choice ? Theme.controlTileHover : Theme.controlTile
    opacity: enabled ? 1 : 0.45
    scale: mouse.pressed && enabled && !Theme.reducedMotion ? 0.96 : 1
    activeFocusOnTab: enabled && visible
    border.width: Theme.focusWidth(activeFocus)
    border.color: filled ? Theme.textOnAccent : Theme.focusRing
    Accessible.role: choice ? Accessible.RadioButton : Accessible.Button
    Accessible.checked: chosen
    Accessible.name: label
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

    Rectangle {
        anchors.fill: parent
        visible: root.filled && mouse.containsMouse
        radius: parent.radius
        color: Qt.rgba(1, 1, 1, 0.14)
    }

    Row {
        id: content
        anchors.centerIn: parent
        spacing: Theme.scaled(5)

        Sym {
            visible: root.glyph !== ""
            anchors.verticalCenter: parent.verticalCenter
            name: root.glyph
            size: Theme.iconSmall
            color: root.ink
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: root.label
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightSemibold
            color: root.ink
            Accessible.ignored: true
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        enabled: root.enabled
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            root.forceActiveFocus();
            root.triggered();
        }
    }
}
