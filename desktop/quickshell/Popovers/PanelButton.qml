import QtQuick
import "../Common"
import "Drawer"

// The small buttons on Today, Notes and Ask Cybex: `primary` for the one
// thing to do, `danger` for one that takes something away, `quiet` for one
// that has nothing behind it until the pointer is there, and the rest on a
// tile. One with a glyph alone is square and shows its name on hover.
Rectangle {
    id: root

    property string label: ""
    property string glyph: ""
    property bool primary: false
    property bool danger: false
    property bool quiet: false
    // One of a few: the chosen one is filled (what a typed line becomes).
    property bool choice: false
    property bool chosen: false
    property string accessibleName: label
    // Its glyph after the words: what opens something under it.
    property bool glyphLast: false
    // A dialog's buttons are a size up (Dialogs/DialogButton.qml).
    property real sidePadding: Theme.scaled(quiet ? 15 : 20)
    property int textSize: Theme.typography.secondary
    property real glyphSize: label === "" ? Theme.iconMedium : Theme.iconSmall
    // The widest it gets, for words that aren't ours; 0 for as wide as they are.
    property real widest: 0
    readonly property bool filled: primary || chosen
    readonly property color ink: filled ? Theme.textOnAccent : danger ? Theme.redText
        : choice || quiet && !mouse.containsMouse ? Theme.textMid : Theme.textHi
    signal triggered()

    implicitWidth: label === "" ? height : content.implicitWidth + sidePadding
    width: implicitWidth
    height: Theme.scaled(25)
    radius: Theme.concentricRadius(Theme.controlRowRadius, 1)
    color: filled ? Theme.accent : quiet ? (mouse.containsMouse ? Theme.controlTile : "transparent")
        : mouse.containsMouse || !choice ? Theme.controlTileHover : Theme.controlTile
    opacity: enabled ? 1 : 0.45
    scale: mouse.pressed && enabled && !Theme.reducedMotion ? 0.96 : 1
    activeFocusOnTab: enabled && visible
    // By day it is white on a white tile: an edge says where it is.
    readonly property int ringWidth: Theme.focusWidth(activeFocus)
    border.width: ringWidth > 0 ? ringWidth : Theme.dark || filled || quiet ? 0 : Theme.cardEdgeWidth
    border.color: ringWidth === 0 ? Theme.cardEdge : filled ? Theme.textOnAccent : Theme.focusRing
    Accessible.role: choice ? Accessible.RadioButton : Accessible.Button
    Accessible.checked: chosen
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
        layoutDirection: root.glyphLast ? Qt.RightToLeft : Qt.LeftToRight

        Sym {
            visible: root.glyph !== ""
            anchors.verticalCenter: parent.verticalCenter
            name: root.glyph
            size: root.glyphSize
            color: root.ink
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: root.label !== ""
            width: root.widest > 0 ? Math.min(implicitWidth, root.widest - root.sidePadding - x) : implicitWidth
            text: root.label
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: root.textSize
            font.weight: Theme.weightSemibold
            color: root.ink
            Accessible.ignored: true
        }
    }

    ControlTip {
        text: root.label === "" || root.accessibleName !== root.label ? root.accessibleName : ""
        wanted: mouse.containsMouse || (root.activeFocus && FocusModality.keyboard)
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
