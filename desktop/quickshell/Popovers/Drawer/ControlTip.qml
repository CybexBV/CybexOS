pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as Controls
import "../../Common"

// The name of a mark without one, on the panel's own surface and ink rather
// than in Qt's yellow box (as Settings/SettingsTooltip.qml). Declared inside
// what it names, and made only while it is wanted.
Loader {
    id: root

    property string text: ""
    property bool wanted: false
    property int delay: 500

    active: wanted && text !== ""
    sourceComponent: Controls.ToolTip {
        id: tip
        parent: root.parent
        visible: true
        text: root.text
        delay: root.delay
        timeout: -1
        margins: Theme.scaled(6)
        padding: 0
        y: -height - Theme.scaled(5)

        contentItem: Text {
            text: tip.text
            leftPadding: Theme.scaled(8)
            rightPadding: Theme.scaled(8)
            topPadding: Theme.scaled(4)
            bottomPadding: Theme.scaled(4)
            textFormat: Text.PlainText
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.tooltip
            color: Theme.textHi
        }

        background: Rectangle {
            radius: Theme.chipRadius
            color: Theme.popBg
            border.width: 1
            border.color: Theme.stroke
        }
    }
}
