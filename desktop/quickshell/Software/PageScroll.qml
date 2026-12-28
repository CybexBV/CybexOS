import QtQuick
import QtQuick.Controls as Controls
import "../Common"

// A page's scrolling column. Keyboard focus moving onto a control below or
// above the view scrolls it into sight.
Flickable {
    id: root

    default property alias content: column.data
    property real margin: Theme.scaled(10)
    // Captions bring the air over a group; tiles in one stand
    // Theme.controlGap apart in a Column or CardGrid of their own.
    property real spacing: 0
    // What the bar floating over the page's foot covers.
    property real tail: 0
    readonly property real innerWidth: column.width
    readonly property Item focusedItem: Window.activeFocusItem

    contentWidth: width
    contentHeight: column.implicitHeight + Theme.scaled(12) + tail
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    flickableDirection: Flickable.VerticalFlick
    Controls.ScrollBar.vertical: Controls.ScrollBar {}

    function reveal(item) {
        for (let node = item; node; node = node.parent) {
            if (node === column) {
                const point = item.mapToItem(column, 0, 0);
                const top = point.y - Theme.scaled(12);
                const bottom = point.y + item.height + Theme.scaled(12) + tail;
                if (top < contentY)
                    contentY = Math.max(0, top);
                else if (bottom > contentY + height)
                    contentY = Math.min(Math.max(0, contentHeight - height), bottom - height);
                return;
            }
        }
    }
    onFocusedItemChanged: {
        if (focusedItem && visible)
            reveal(focusedItem);
    }

    Column {
        id: column
        x: root.margin
        width: root.width - root.margin * 2
        spacing: root.spacing
    }
}
