import QtQuick
import "../Common"
import "../Popovers"
import "../Popovers/Drawer"

// One thing about this computer, or one page further in: a mark, what it is,
// a quiet line, and how full it is when that says something.
Rectangle {
    id: root

    property string glyph: ""
    property color tint: "#525c72"
    property string title: ""
    property string detail: ""
    property color detailColor: Theme.textMid
    // From 0 to 1; below zero, no line.
    property real level: -1
    property color levelColor: tint
    property bool pressable: true
    property string accessibleName: title
    signal pressed()

    width: parent ? parent.width : implicitWidth
    implicitHeight: words.implicitHeight + Theme.scaled(20) + (level < 0 ? 0 : Theme.scaled(13))
    height: implicitHeight
    radius: Theme.controlTileRadius
    color: pressable && mouse.containsMouse ? Theme.controlTileHover : Theme.controlTile
    readonly property int ringWidth: Theme.focusWidth(activeFocus)
    border.width: ringWidth > 0 ? ringWidth : Theme.dark ? 0 : Theme.cardEdgeWidth
    border.color: ringWidth > 0 ? Theme.focusRing : Theme.cardEdge
    activeFocusOnTab: pressable && enabled && visible
    Accessible.role: pressable ? Accessible.Button : Accessible.StaticText
    Accessible.name: accessibleName
    Accessible.description: detail
    Accessible.onPressAction: if (root.pressable && root.enabled) root.pressed()

    Behavior on color {
        ColorAnimation { duration: Theme.chipFadeDuration }
    }

    Keys.onPressed: event => {
        if (!root.pressable)
            return;
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            root.pressed();
            event.accepted = true;
        }
    }

    ControlMark {
        id: mark
        x: Theme.scaled(10)
        y: Theme.scaled(10) + Math.round((words.implicitHeight - height) / 2)
        width: Theme.scaled(26)
        glyph: root.glyph
        glyphSize: Theme.scaled(15, Theme.typeScale)
        tint: root.tint
        on: true
    }

    Column {
        id: words
        x: mark.x + mark.width + Theme.scaled(9)
        y: Theme.scaled(10)
        width: Math.max(0, parent.width - x - Theme.scaled(10))

        Text {
            width: parent.width
            text: root.title
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightSemibold
            color: Theme.textHi
            Accessible.ignored: true
        }

        Text {
            width: parent.width
            text: root.detail
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: root.detailColor
            Accessible.ignored: true
        }
    }

    ProgressLine {
        visible: root.level >= 0
        x: Theme.scaled(10)
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.scaled(10)
        width: parent.width - x * 2
        value: root.level
        fill: root.levelColor
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        enabled: root.pressable
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            root.forceActiveFocus();
            root.pressed();
        }
    }
}
