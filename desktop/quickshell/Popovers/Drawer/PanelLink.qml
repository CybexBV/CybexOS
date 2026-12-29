import QtQuick
import "../../Common"

// A way to somewhere else, in the words of where it goes: the shell's ink over
// a hairline that lights up under the pointer.
Text {
    id: root

    property string accessibleName: text
    property bool quiet: false
    signal clicked()

    textFormat: Text.PlainText
    font.family: Theme.fontMenu
    font.pixelSize: Theme.typography.control
    font.weight: Theme.weightMedium
    color: quiet && !mouse.containsMouse ? Theme.textMid : Theme.textHi
    bottomPadding: Theme.px(2)
    activeFocusOnTab: visible
    Accessible.role: Accessible.Link
    Accessible.name: accessibleName
    Accessible.onPressAction: root.clicked()

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            root.clicked();
            event.accepted = true;
        }
    }

    Rectangle {
        anchors.bottom: parent.bottom
        width: parent.width
        height: 1
        color: mouse.containsMouse ? Theme.textHi : Theme.hairline
    }

    Rectangle {
        anchors.fill: parent
        anchors.margins: -Theme.px(4)
        radius: Theme.px(6)
        color: "transparent"
        border.width: Theme.focusWidth(root.activeFocus)
        border.color: Theme.focusRing
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        anchors.margins: -Theme.px(6)
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            root.forceActiveFocus();
            root.clicked();
        }
    }
}
