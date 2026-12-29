import QtQuick
import "../../Common"

// A hairline with room on both sides, between what a page shows and where it
// leads to.
Item {
    property real gap: Theme.px(14)
    width: parent ? parent.width : 0
    height: gap * 2 + 1

    Rectangle {
        y: parent.gap
        width: parent.width
        height: 1
        color: Theme.hairlineSoft
    }
}
