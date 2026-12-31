pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as Controls
import "../Common"

// A focusable forecast cell. Hover previews, activation pins the choice.
Controls.AbstractButton {
    id: root

    required property string label
    property bool selected: false
    property color tint: Theme.wxRain
    property real corner: Theme.px(8)

    padding: 0
    hoverEnabled: true
    activeFocusOnTab: enabled && visible
    Accessible.role: Accessible.Button
    Accessible.name: label
    Accessible.selected: selected
    Keys.onReturnPressed: click()
    Keys.onEnterPressed: click()

    background: Rectangle {
        radius: root.corner
        color: root.down ? Theme.hoverFillStrong
            : root.selected ? Qt.alpha(root.tint, 0.14)
            : root.hovered ? Theme.hoverFill : "transparent"
        border.width: Theme.focusWidth(root.activeFocus)
        border.color: Theme.focusRing
    }

    HoverHandler { cursorShape: Qt.PointingHandCursor }
}
