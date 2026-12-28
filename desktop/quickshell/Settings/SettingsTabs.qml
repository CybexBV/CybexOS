pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// The views of a page that holds more than one (Keyboard, Backup & storage):
// the segments Software and the launcher change their views with, as wide as
// their names. A choice in a row looks the same but stands in that row, after
// its label. Left and Right move between tabs, as the rail's arrows move
// between pages.
Item {
    id: root

    property var tabs: []
    property string current: ""
    signal picked(string id)
    // The pointer came to a tab, or left it.
    signal pointed(string id, bool inside)

    implicitHeight: Theme.scaled(31)
    Accessible.role: Accessible.PageTabList

    function step(delta) {
        const index = tabs.findIndex(entry => entry.id === current);
        const next = tabs[Math.max(0, Math.min(tabs.length - 1, index + delta))];
        if (!next || next.id === current)
            return;
        picked(next.id);
        Qt.callLater(() => {
            const item = tabRepeater.itemAt(tabs.indexOf(next));
            if (item)
                item.forceActiveFocus();
        });
    }

    Rectangle {
        width: Math.min(root.width, tabRow.width + tabRow.x * 2)
        height: root.height
        radius: Theme.controlRowRadius
        color: Theme.controlWell
    }

    Flickable {
        id: strip
        anchors.fill: parent
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: tabRow.width + tabRow.x * 2
        contentHeight: height
        interactive: contentWidth > width

        function reveal() {
            const item = tabRepeater.itemAt(root.tabs.findIndex(entry => entry.id === root.current));
            if (!item)
                return;
            const x1 = tabRow.x + item.x;
            contentX = Math.max(0, Math.min(x1, Math.max(contentX, x1 + item.width - width),
                contentWidth - width));
        }
        onWidthChanged: Qt.callLater(reveal)
        onContentWidthChanged: Qt.callLater(reveal)
        Connections {
            target: root
            function onCurrentChanged() { Qt.callLater(strip.reveal); }
        }
    }

    ScrollChrome {
        anchors.fill: strip
        target: strip
        orientation: Qt.Horizontal
        edgeColor: Theme.appSurface
        fadeSize: Theme.scaled(12)
    }

    Row {
        id: tabRow
        parent: strip.contentItem
        x: Theme.scaled(3)
        height: parent.height
        spacing: Theme.scaled(3)

        Repeater {
            id: tabRepeater
            model: root.tabs

            delegate: Rectangle {
                id: tab
                required property var modelData
                required property int index
                readonly property bool selected: modelData.id === root.current

                y: Theme.scaled(3)
                width: label.implicitWidth + Theme.scaled(20)
                height: tabRow.height - y * 2
                radius: Theme.concentricRadius(Theme.controlRowRadius, Theme.scaled(3))
                color: selected ? Theme.controlTileHover : "transparent"
                readonly property int ringWidth: Theme.focusWidth(activeFocus)
                border.width: ringWidth > 0 ? ringWidth : selected && !Theme.dark ? Theme.cardEdgeWidth : 0
                border.color: ringWidth > 0 ? Theme.focusRing : Theme.cardEdge
                activeFocusOnTab: selected
                Accessible.role: Accessible.PageTab
                Accessible.name: tab.modelData.label
                Accessible.selected: tab.selected
                Accessible.onPressAction: root.picked(tab.modelData.id)
                Keys.onPressed: event => {
                    // Alt+Left is Back, which the window handles.
                    if (event.modifiers & Qt.AltModifier) {
                        event.accepted = false;
                    } else if (event.key === Qt.Key_Left) {
                        root.step(-1);
                        event.accepted = true;
                    } else if (event.key === Qt.Key_Right) {
                        root.step(1);
                        event.accepted = true;
                    } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                            || event.key === Qt.Key_Space) {
                        root.picked(tab.modelData.id);
                        event.accepted = true;
                    }
                }

                Text {
                    id: label
                    anchors.centerIn: parent
                    text: tab.modelData.label
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    font.weight: Theme.weightSemibold
                    color: tab.selected || tabMouse.containsMouse ? Theme.textHi : Theme.textMid
                }
                MouseArea {
                    id: tabMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onContainsMouseChanged: root.pointed(tab.modelData.id, containsMouse)
                    onClicked: {
                        tab.forceActiveFocus();
                        root.picked(tab.modelData.id);
                    }
                }
            }
        }
    }
}
