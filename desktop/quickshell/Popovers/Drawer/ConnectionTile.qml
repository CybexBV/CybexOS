pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"

// Wi-Fi or Bluetooth on the Control Center. The mark is its switch; the rest
// of the tile opens what there is to choose from, right under it.
Rectangle {
    id: root

    required property string glyph
    required property string title
    required property string subtitle
    required property color tint
    property bool on: false
    property bool switchable: true
    property bool open: false
    signal toggled()
    signal opened()

    height: Math.max(Theme.scaled(55), labels.implicitHeight + Theme.scaled(20))
    radius: Theme.controlTileRadius
    color: rest.containsMouse || open ? Theme.controlTileHover : Theme.controlTile
    border.width: open ? 2 : Theme.cardEdgeWidth
    border.color: open ? Qt.lighter(tint, Theme.dark ? 1.25 : 1) : Theme.cardEdge

    Behavior on color {
        ColorAnimation { duration: Theme.chipFadeDuration }
    }

    ControlMark {
        id: mark
        objectName: "switch"
        anchors.left: parent.left
        anchors.leftMargin: Theme.scaled(10)
        anchors.verticalCenter: parent.verticalCenter
        width: Theme.scaled(34)
        glyph: root.glyph
        glyphSize: Theme.scaled(18, Theme.typeScale)
        tint: root.tint
        on: root.on
        scale: markMouse.pressed && !Theme.reducedMotion ? 0.92 : 1
        activeFocusOnTab: root.switchable
        ringed: activeFocus
        Accessible.role: Accessible.CheckBox
        Accessible.checked: root.on
        Accessible.name: root.title
        Accessible.description: root.subtitle
        Accessible.ignored: !root.switchable
        Accessible.onToggleAction: root.toggled()

        Behavior on scale {
            NumberAnimation { duration: Theme.pressDuration; easing.type: Easing.OutCubic }
        }

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                root.toggled();
                event.accepted = true;
            }
        }

        MouseArea {
            id: markMouse
            // The whole end of the tile, not only what is drawn there.
            anchors.fill: parent
            anchors.margins: -Theme.scaled(7)
            enabled: root.switchable
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                mark.forceActiveFocus();
                root.toggled();
            }
        }
    }

    Item {
        id: opener
        objectName: "opener"
        anchors.left: mark.right
        anchors.leftMargin: Theme.scaled(7)
        anchors.right: parent.right
        height: parent.height
        activeFocusOnTab: true
        Accessible.role: Accessible.ButtonMenu
        Accessible.name: I18n.format("%1 details", [root.title])
        Accessible.description: root.subtitle
        Accessible.onPressAction: root.opened()

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                root.opened();
                event.accepted = true;
            }
        }

        MouseArea {
            id: rest
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                opener.forceActiveFocus();
                root.opened();
            }
        }

        Column {
            id: labels
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(3)
            anchors.right: chevron.left
            anchors.rightMargin: Theme.scaled(3)
            anchors.verticalCenter: parent.verticalCenter

            Text {
                width: parent.width
                text: root.title
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightSemibold
                color: Theme.textHi
                Accessible.ignored: true
            }

            Text {
                width: parent.width
                text: root.subtitle
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textMid
                Accessible.ignored: true
            }
        }

        Sym {
            id: chevron
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(8)
            anchors.verticalCenter: parent.verticalCenter
            name: root.open ? "expand_less" : "expand_more"
            size: Theme.iconSmall
            color: Theme.textDim
        }

        Rectangle {
            anchors.fill: parent
            anchors.margins: Theme.scaled(3)
            radius: Theme.controlRowRadius
            color: "transparent"
            border.width: Theme.focusWidth(opener.activeFocus)
            border.color: Theme.focusRing
        }
    }
}
