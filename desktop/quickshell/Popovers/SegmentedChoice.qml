pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "Drawer/DrawerFormat.js" as DrawerFormat

// One choice out of a few, side by side (docs/shell-states.md, "Popovers"):
// the chosen one is a raised segment. It answers the keyboard as a radio
// group does: Tab reaches the chosen one, the arrows, Home and End move and
// choose, Enter and Space choose (DrawerFormat.segmentTarget). Focus moves
// before the choice does: activeFocusOnTab follows the choice, and Qt will
// not clear it on the item that still holds focus.
Rectangle {
    id: root

    // [{ value, label, glyph?, spoken?, count?, dot? }]: `spoken` is its whole
    // name, where the label is short to fit; `count` is how many wait there,
    // and `dot` says something does when nobody knows how many.
    property var model: []
    // What the segments are called for a test to find: this and their value.
    property string segmentName: ""
    property var current
    property string accessibleName: ""
    // Its segments as wide as their labels instead of sharing its width.
    property bool natural: false
    property real segmentHeight: Theme.scaled(29)
    // On a window's own surface it is cut in, as a field beside it is.
    property color trough: Theme.chip
    property real labelPadding: Theme.scaled(14)
    // Choosing the chosen one again is a choice too: back to where a tab
    // starts.
    property bool repeats: false
    // The pages under a field that keeps the keyboard (the launcher): a press
    // chooses one and takes no focus, and Tab passes them by.
    property bool pages: false
    signal chosen(var value)

    readonly property real inset: Theme.scaled(3)
    readonly property bool anyChosen: model.some(entry => entry.value === current)
    readonly property real naturalWidth: {
        let total = inset * 2 + Math.max(0, model.length - 1) * row.spacing;
        for (let i = 0; i < segments.count; i++) {
            const item = segmentAt(i);
            total += item ? item.naturalWidth : 0;
        }
        return total;
    }
    // Where the labels do not fit beside each other, they go under each other.
    readonly property bool stacked: !natural && naturalWidth > width && width > 0

    function segmentAt(index: int): var {
        return segments.itemAt(index);
    }

    function choose(index) {
        const entry = model[index];
        if (entry !== undefined && (repeats || entry.value !== current))
            root.chosen(entry.value);
    }

    width: natural ? naturalWidth : parent ? parent.width : 0
    height: row.implicitHeight + inset * 2
    radius: Theme.controlRowRadius
    color: trough
    Accessible.role: pages ? Accessible.PageTabList : Accessible.Grouping
    Accessible.name: accessibleName

    Grid {
        id: row
        x: root.inset
        y: root.inset
        columns: root.stacked ? 1 : Math.max(1, root.model.length)
        spacing: Theme.scaled(2)

        Repeater {
            id: segments

            model: root.model

            delegate: Rectangle {
                id: segment

                required property var modelData
                required property int index
                readonly property bool on: root.current === modelData.value
                readonly property real naturalWidth: content.implicitWidth + root.labelPadding

                objectName: root.segmentName === "" ? "" : root.segmentName + modelData.value
                width: root.natural ? naturalWidth
                    : root.stacked ? root.width - root.inset * 2
                    : (root.width - root.inset * 2 - row.spacing * (root.model.length - 1)) / root.model.length
                height: Math.max(root.segmentHeight, content.implicitHeight + Theme.scaled(8))
                radius: Theme.concentricRadius(root.radius, root.inset)
                color: on ? Theme.segmentSelected : "transparent"
                activeFocusOnTab: !root.pages && (on || (!root.anyChosen && index === 0))
                readonly property int ringWidth: Theme.focusWidth(activeFocus)
                border.width: ringWidth > 0 ? ringWidth : on && Settings.highContrast ? Theme.chosenEdge : 0
                border.color: ringWidth > 0 ? Theme.focusRing : Theme.chosenInk
                Accessible.role: root.pages ? Accessible.PageTab : Accessible.RadioButton
                Accessible.checked: on
                Accessible.selected: on
                Accessible.name: modelData.spoken || modelData.label
                Accessible.onPressAction: root.choose(index)

                Behavior on color {
                    ColorAnimation { duration: Theme.chipFadeDuration }
                }

                Keys.onPressed: event => {
                    const next = DrawerFormat.segmentTarget(event.key, index, segments.count);
                    if (next < 0)
                        return;
                    if (next !== index)
                        segments.itemAt(next).forceActiveFocus();
                    else
                        segmentState.pulseCenter();
                    root.choose(next);
                    event.accepted = true;
                }

                StateLayer {
                    id: segmentState
                    anchors.fill: parent
                    radius: parent.radius
                    hovered: segmentMouse.containsMouse
                    pressed: segmentMouse.pressed
                    tint: Theme.textHi
                    pressPoint: Qt.point(segmentMouse.mouseX, segmentMouse.mouseY)
                }

                Row {
                    id: content
                    anchors.centerIn: parent
                    spacing: Theme.iconTextSpacing

                    Sym {
                        visible: !!segment.modelData.glyph
                        anchors.verticalCenter: parent.verticalCenter
                        name: segment.modelData.glyph || ""
                        size: Theme.iconMedium
                        color: segment.on ? Theme.textHi : Theme.textMid
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: segment.modelData.label
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        font.weight: Theme.weightSemibold
                        color: segment.on ? Theme.textHi : Theme.textMid
                        Accessible.ignored: true
                    }

                    Rectangle {
                        visible: segment.modelData.dot === true
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.scaled(6)
                        height: width
                        radius: width / 2
                        color: Theme.accent
                    }

                    Rectangle {
                        visible: (segment.modelData.count || 0) > 0
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.max(height, countText.implicitWidth + Theme.scaled(10))
                        height: Theme.scaled(16)
                        radius: height / 2
                        color: Theme.accent

                        Text {
                            id: countText
                            anchors.centerIn: parent
                            text: segment.modelData.count || ""
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.metadata
                            font.weight: Theme.weightSemibold
                            color: Theme.textOnAccent
                            Accessible.ignored: true
                        }
                    }
                }

                MouseArea {
                    id: segmentMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (!root.pages)
                            segment.forceActiveFocus();
                        root.choose(segment.index);
                    }
                }
            }
        }
    }
}
