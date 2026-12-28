pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"

// What a row of the Control Center opens under itself: the networks under
// Wi-Fi, the outputs under the volume. The rest stays where it is and moves
// down, so nothing is ever a page away. One place holds the trays of one row,
// each built the first time it is opened and kept for the next.
//
// It opens on the same spring as the card around it (PopoutHost), which is
// told where this ends rather than where it is: `settling` is the part still
// to come.
Item {
    id: root

    // [{ name, content }]
    property var trays: []
    // The tray that is out, "" for none; anything not in `trays` is none.
    property string current: ""
    property bool animated: true
    property real gap: Theme.controlGap

    readonly property bool open: trays.some(tray => tray.name === current)
    // Held while it closes, so what goes away is what was there.
    property string shown: ""
    readonly property real full: {
        if (!open)
            return 0;
        for (let i = 0; i < pages.count; i++) {
            const page = pageAt(i);
            if (page && page.modelData.name === current && page.item)
                return page.item.implicitHeight + box.inset * 2 + gap;
        }
        return 0;
    }
    readonly property real settling: full - height
    readonly property Item box: box

    function pageAt(index: int): var {
        return pages.itemAt(index);
    }

    function follow() {
        if (trays.some(tray => tray.name === current))
            shown = current;
    }

    onCurrentChanged: follow()
    Component.onCompleted: follow()

    width: parent ? parent.width : 0
    height: Math.max(0, reveal.value)
    implicitHeight: height
    visible: open || height > 0.5
    enabled: open
    clip: true
    Accessible.role: Accessible.Grouping

    Spring {
        id: reveal
        to: root.full
        live: root.animated
        length: Theme.popoutMorphDuration
    }

    Rectangle {
        id: box

        readonly property real inset: Theme.scaled(7)

        y: root.gap
        width: parent.width
        height: Math.max(0, (root.open ? root.full : Math.max(root.height, lastFull)) - root.gap)
        // Closing, it keeps the height it had and is covered from below.
        property real lastFull: 0
        radius: Theme.controlTileRadius
        color: Theme.controlWell

        Connections {
            target: root
            function onFullChanged() {
                if (root.full > 0)
                    box.lastFull = root.full;
            }
        }

        Repeater {
            id: pages

            model: root.trays

            delegate: Loader {
                id: page

                required property var modelData
                readonly property bool out: root.shown === modelData.name && root.visible
                property bool visited: false

                x: box.inset
                y: box.inset
                width: box.width - box.inset * 2
                active: visited || root.current === modelData.name
                visible: out
                sourceComponent: modelData.content
                // The panel may be gone before the turn ends.
                onLoaded: Qt.callLater(() => { if (page) page.visited = true; })
            }
        }
    }
}
