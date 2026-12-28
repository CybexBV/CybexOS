import QtQuick
import "../Common"

// One line of the dock's menu: a glyph, or whatever stands in front of it
// (`lead`), and what it does.
Rectangle {
    id: root

    property string label: ""
    property string glyph: ""
    property bool danger: false
    // Room its own things take, in front of the words and after them.
    property real lead: glyph === "" ? 0 : Theme.scaled(17)
    property real tail: 0
    readonly property bool pointed: mouse.containsMouse
    readonly property color ink: danger ? Theme.redText : Theme.textHi
    signal triggered()

    width: parent ? parent.width : 0
    height: Math.max(Theme.scaled(31), words.implicitHeight + Theme.scaled(8))
    radius: Theme.controlMarkRadius
    color: pointed ? Theme.controlTileHover : "transparent"
    activeFocusOnTab: true
    border.width: Theme.focusWidth(activeFocus)
    border.color: Theme.focusRing
    Accessible.role: Accessible.MenuItem
    Accessible.name: label
    Accessible.onPressAction: root.triggered()

    Behavior on color {
        ColorAnimation { duration: Theme.chipFadeDuration }
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            root.triggered();
            event.accepted = true;
        }
    }

    Sym {
        x: Theme.scaled(8)
        anchors.verticalCenter: parent.verticalCenter
        visible: root.glyph !== ""
        name: root.glyph
        size: Theme.iconMedium
        color: root.danger ? Theme.redText : Theme.textMid
    }

    Text {
        id: words
        anchors.left: parent.left
        anchors.leftMargin: Theme.scaled(8) + (root.lead > 0 ? root.lead + Theme.scaled(9) : 0)
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(8) + (root.tail > 0 ? root.tail + Theme.scaled(6) : 0)
        anchors.verticalCenter: parent.verticalCenter
        text: root.label
        textFormat: Text.PlainText
        elide: Text.ElideRight
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.control
        font.weight: Theme.weightMedium
        color: root.ink
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.triggered()
    }
}
