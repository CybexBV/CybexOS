pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Popovers"

// What a view of the panel shows, scrolling when it is longer than the panel
// may be. The panel gives it its height (`viewport`), which it grows and
// shrinks along with, and the height it ends at (`resting`), so More never
// flickers by while it opens.
Item {
    id: root

    default property alias content: column.data
    property alias spacing: column.spacing
    readonly property alias flick: flick
    property real viewport: implicitHeight
    property real resting: viewport
    // It grows at its end, which stays in sight unless somebody scrolled up.
    property bool follows: false
    property bool held: false
    readonly property bool overflowing: column.implicitHeight > resting + 1
    readonly property bool atEnd: flick.contentY + flick.height >= flick.contentHeight - 1

    implicitHeight: column.implicitHeight
    height: viewport

    function toTop() {
        glide.stop();
        flick.contentY = 0;
        held = false;
    }

    function toEnd() {
        glide.stop();
        flick.contentY = Math.max(0, flick.contentHeight - flick.height);
    }

    function readOn() {
        glide.to = Math.min(flick.contentHeight - flick.height, flick.contentY + flick.height * 0.8);
        glide.restart();
    }

    Flickable {
        id: flick
        objectName: "assistantBody"
        width: root.width
        height: root.viewport
        contentWidth: width
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: root.overflowing
        onContentHeightChanged: if (root.follows && !root.held) root.toEnd()
        onHeightChanged: if (root.follows && !root.held) root.toEnd()
        onMovementEnded: root.held = !root.atEnd

        Column {
            id: column
            width: flick.width
        }
    }

    NumberAnimation {
        id: glide
        target: flick
        property: "contentY"
        duration: Theme.reducedMotion ? 0 : Theme.calm
        easing.type: Easing.OutCubic
    }

    // There is more under the edge.
    PanelButton {
        objectName: "assistantMore"
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.scaled(2)
        visible: root.overflowing && !root.atEnd && !root.follows
        glyph: "expand_more"
        label: I18n.tr("More")
        color: Theme.menuBg
        onTriggered: root.readOn()
    }
}
