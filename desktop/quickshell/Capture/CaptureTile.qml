pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Popovers/Drawer"

// One way to capture: its mark, its name, and the keys that do it without
// this window.
Rectangle {
    id: root

    property string glyph: ""
    property color tint: Theme.accent
    property string label: ""
    // ["Super", "Shift", "O"]; the note takes their place.
    property var keys: []
    property string note: ""
    // What there is to know first, by its name.
    property string caution: ""
    readonly property real least: mark.height + words.implicitHeight + Theme.scaled(8) + mark.x * 2
    readonly property int ringWidth: Theme.focusWidth(activeFocus)
    signal chosen()

    implicitHeight: Math.max(Theme.scaled(92.4), least)
    radius: Theme.controlTileRadius
    color: mouse.containsMouse ? Theme.controlTileHover : Theme.controlTile
    border.width: ringWidth > 0 ? ringWidth : Settings.highContrast ? 1 : Theme.cardEdgeWidth
    border.color: ringWidth > 0 ? Theme.focusRing : Settings.highContrast ? Theme.stroke : Theme.cardEdge
    scale: mouse.pressed && !Theme.reducedMotion ? 0.975 : 1
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: label
    Accessible.description: [note !== "" ? note : keys.join("+"), caution].filter(Boolean).join(". ")
    Accessible.onPressAction: root.chosen()

    Behavior on color {
        ColorAnimation { duration: Theme.chipFadeDuration }
    }
    Behavior on scale {
        NumberAnimation { duration: Theme.pressDuration; easing.type: Easing.OutCubic }
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            root.chosen();
            event.accepted = true;
        }
    }

    ControlMark {
        id: mark
        x: Theme.scaled(11)
        y: x
        width: Theme.scaled(31)
        glyph: root.glyph
        glyphSize: Theme.scaled(17.2, Theme.typeScale)
        tint: root.tint
        on: true
    }

    Column {
        id: words
        x: mark.x
        width: parent.width - x * 2
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.scaled(11)
        spacing: Theme.scaled(1)

        Text {
            width: parent.width
            text: root.label
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightSemibold
            color: Theme.textHi
            Accessible.ignored: true
        }

        Flow {
            visible: root.note === "" && root.keys.length > 0
            width: parent.width
            spacing: Theme.scaled(3.5)

            Repeater {
                model: root.keys

                KeyCap {
                    required property string modelData
                    label: modelData
                }
            }
        }

        Text {
            visible: root.note !== ""
            width: parent.width
            // As high as the keys beside it, so the names stay level.
            height: Math.max(implicitHeight, Theme.scaled(17))
            verticalAlignment: Text.AlignVCenter
            text: root.note
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textDim
            Accessible.ignored: true
        }
    }

    ControlTip {
        text: root.caution
        wanted: mouse.containsMouse || (root.activeFocus && FocusModality.keyboard)
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            root.forceActiveFocus();
            root.chosen();
        }
    }
}
