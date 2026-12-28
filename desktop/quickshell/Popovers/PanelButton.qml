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
    // It is doing what it says: its glyph turns.
    property bool busy: false
    // On a picture or an app's own colour it wears these instead.
    property color ownInk: "transparent"
    property color ownFace: "transparent"
    // A dialog's buttons are a size up (Dialogs/DialogButton.qml).
    property real sidePadding: Theme.scaled(quiet ? 15 : 20)
    property int textSize: Theme.typography.secondary
    property real glyphSize: label === "" ? Theme.iconMedium : Theme.iconSmall
    // The widest it gets, for words that aren't ours; 0 for as wide as they are.
    property real widest: 0
    // Its whole name on hover, where its label alone says less.
    property bool tips: label === "" || accessibleName !== label
    readonly property bool filled: primary || chosen
    readonly property color ink: ownInk.a > 0 ? ownInk : filled ? Theme.textOnAccent : danger ? Theme.redText
        : choice || quiet && !mouse.containsMouse ? Theme.textMid : Theme.textHi
    signal triggered()

    implicitWidth: label === "" ? height : content.implicitWidth + sidePadding
    width: implicitWidth
    height: Theme.scaled(25)
    radius: Theme.concentricRadius(Theme.controlRowRadius, 1)
    color: ownFace.a > 0 ? ownFace : filled ? Theme.accent : quiet ? (mouse.containsMouse ? Theme.controlTile : "transparent")
        : mouse.containsMouse || !choice ? Theme.controlTileHover : Theme.controlTile
    opacity: enabled ? 1 : 0.45
    scale: mouse.pressed && enabled && !Theme.reducedMotion ? 0.96 : 1
    activeFocusOnTab: enabled && visible
    // By day it is white on a white tile: an edge says where it is.
    readonly property int ringWidth: Theme.focusWidth(activeFocus)
    border.width: ringWidth > 0 ? ringWidth : Theme.dark || filled || quiet || ownFace.a > 0 ? 0 : Theme.cardEdgeWidth
    border.color: ringWidth === 0 ? Theme.cardEdge : ownInk.a > 0 ? ownInk : filled ? Theme.textOnAccent : Theme.focusRing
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
        visible: (root.filled || root.ownFace.a > 0) && mouse.containsMouse
        radius: parent.radius
        color: Qt.rgba(1, 1, 1, 0.14)
    }

    Row {
        id: content
        anchors.centerIn: parent
        spacing: Theme.scaled(5)
        layoutDirection: root.glyphLast ? Qt.RightToLeft : Qt.LeftToRight

        Sym {
            id: mark
            visible: root.glyph !== "" || root.busy
            anchors.verticalCenter: parent.verticalCenter
            name: root.busy ? "loader-2" : root.glyph
            size: root.glyphSize
            color: root.ink

            RotationAnimator {
                target: mark
                from: 0
                to: 360
                duration: Theme.turn
                loops: Animation.Infinite
                running: root.busy && root.visible && !Theme.reducedMotion
                onRunningChanged: if (!running) mark.rotation = 0
            }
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
        text: root.tips ? root.accessibleName : ""
        wanted: mouse.containsMouse || (root.activeFocus && FocusModality.keyboard)
    }

    MouseArea {
        id: mouse
        // Reaches 32 px where the button is drawn lower.
        anchors.fill: parent
        anchors.topMargin: Math.min(0, (root.height - Theme.inlineActionHeight) / 2)
        anchors.bottomMargin: anchors.topMargin
        enabled: root.enabled
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            root.forceActiveFocus();
            root.triggered();
        }
    }
}
