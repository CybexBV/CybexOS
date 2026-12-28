import QtQuick
import "../Common"
import "../Popovers/Drawer"

// "Advanced …": a row under a group's everyday ones that folds open the
// less-used ones beneath it. The revealed rows keep the page's grid; they
// only move out of the way until they are asked for.
//
// `open` is view state, not a setting. A search jump to a row inside opens
// it: set `keys` to the setting keys the disclosure holds.
Column {
    id: root

    default property alias content: body.data
    property string text: I18n.tr("Advanced")
    // A mark before its name, where the rows around it have one.
    property string glyph: ""
    property color tint: "#525c72"
    property bool open: false
    property var keys: []
    // A changed value inside a closed disclosure would otherwise be visible
    // only through the page's reset: the toggle wears the rows' own mark.
    readonly property bool dirty: Settings.revision >= 0 && keys.some(key =>
        JSON.stringify(Settings[key]) !== JSON.stringify(Settings.defaults[key]))

    spacing: 0

    Connections {
        target: Settings
        function onHighlightKeyChanged() {
            if (Settings.highlightKey !== "" && root.keys.indexOf(Settings.highlightKey) !== -1)
                root.open = true;
        }
    }
    Component.onCompleted: {
        if (Settings.highlightKey !== "" && keys.indexOf(Settings.highlightKey) !== -1)
            open = true;
    }

    Rectangle {
        id: toggle
        width: parent.width
        height: Math.max(Theme.scaled(40), label.implicitHeight + Theme.scaled(12))
        radius: Theme.concentricRadius(Theme.controlTileRadius, Theme.scaled(3))
        color: toggleMouse.containsMouse ? Theme.controlTileHover : "transparent"
        border.width: Theme.focusWidth(activeFocus)
        border.color: Theme.focusRing
        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: root.text
        Accessible.description: (root.open ? I18n.tr("Expanded") : "Collapsed")
            + (root.dirty ? ", holds changed settings" : "")
        Accessible.onPressAction: root.open = !root.open

        Behavior on color {
            ColorAnimation { duration: Theme.chipFadeDuration }
        }

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                    || event.key === Qt.Key_Space) {
                root.open = !root.open;
                event.accepted = true;
            }
        }

        Rectangle {
            visible: root.dirty && !root.open
            x: Math.round((Theme.settingsMarkInset - width) / 2)
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.scaled(5)
            height: width
            radius: width / 2
            color: Theme.accent
        }

        ControlMark {
            id: mark
            visible: root.glyph !== ""
            x: Theme.scaled(9.5)
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.scaled(26)
            glyph: root.glyph
            glyphSize: Theme.scaled(15, Theme.typeScale)
            tint: root.tint
            on: true
        }

        Text {
            id: label
            x: mark.visible ? mark.x + mark.width + Theme.scaled(9.5) : Theme.settingsMarkInset
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(0, chevron.x - x - Theme.controlSpacing)
            text: root.text
            wrapMode: Text.Wrap
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.control
            font.weight: Theme.weightSemibold
            color: Theme.textHi
        }

        Sym {
            id: chevron
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(10)
            anchors.verticalCenter: parent.verticalCenter
            name: "chevron-down"
            size: Theme.iconMedium
            color: Theme.textMid
            rotation: root.open ? 180 : 0
            Behavior on rotation { NumberAnimation { duration: Theme.chipFadeDuration } }
        }

        MouseArea {
            id: toggleMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                toggle.forceActiveFocus();
                root.open = !root.open;
            }
        }
    }

    Revealer {
        width: parent.width
        reveal: root.open

        Column {
            id: body
            width: root.width
        }
    }
}
