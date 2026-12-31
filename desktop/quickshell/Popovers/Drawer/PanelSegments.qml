pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "DrawerFormat.js" as DrawerFormat

// One choice out of a few, side by side: the chosen one is filled. It answers
// the keyboard as a radio group does: Tab reaches the chosen one, the arrows,
// Home and End move and choose, Enter and Space choose
// (DrawerFormat.segmentTarget). Focus moves before the choice does:
// activeFocusOnTab follows the choice, and Qt will not clear it on the item
// that still holds focus.
Rectangle {
    id: root

    // [{ value, label, glyph }]; the mark is optional.
    property var model: []
    property var current
    property string accessibleName: ""
    signal chosen(var value)

    readonly property real inset: Theme.px(3)
    readonly property bool anyChosen: model.some(entry => entry.value === current)
    readonly property real widest: {
        let most = 0;
        for (let i = 0; i < segments.count; i++) {
            const item = segments.itemAt(i) as Segment;
            most = Math.max(most, item ? item.natural : 0);
        }
        return most;
    }
    // Where the labels do not fit beside each other, they go under each other.
    readonly property bool stacked: width > 0
        && (width - inset * 2 - row.spacing * (model.length - 1)) / Math.max(1, model.length) < widest

    function choose(index) {
        const entry = model[index];
        if (entry !== undefined && entry.value !== current)
            root.chosen(entry.value);
    }

    width: parent ? parent.width : 0
    height: row.implicitHeight + inset * 2
    radius: Theme.px(13)
    color: Theme.chip
    Accessible.role: Accessible.Grouping
    Accessible.name: accessibleName

    component Segment: Rectangle {
        id: segment

        required property var modelData
        required property int index
        readonly property bool on: root.current === modelData.value
        readonly property real natural: face.implicitWidth + Theme.px(16)

        width: root.stacked ? root.width - root.inset * 2
            : (root.width - root.inset * 2 - row.spacing * (root.model.length - 1)) / root.model.length
        height: Math.max(Theme.px(30), face.implicitHeight + Theme.px(8))
        radius: Theme.concentricRadius(root.radius, root.inset)
        color: on && Island.styled ? Qt.alpha(Island.ink, 0.16) : on ? Theme.accent : mouse.containsMouse ? Theme.chip : "transparent"
        opacity: root.enabled ? 1 : 0.5
        activeFocusOnTab: on || (!root.anyChosen && index === 0)
        Accessible.role: Accessible.RadioButton
        Accessible.checked: on
        Accessible.name: modelData.label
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
            root.choose(next);
            event.accepted = true;
        }

        Rectangle {
            anchors.fill: parent
            anchors.margins: segment.on ? Theme.px(2) : 0
            radius: segment.radius - anchors.margins
            color: "transparent"
            border.width: Theme.focusWidth(segment.activeFocus)
            border.color: segment.on ? Theme.textOnAccent : Theme.focusRing
        }

        Row {
            id: face
            anchors.centerIn: parent
            spacing: Theme.px(7)

            Sym {
                visible: name !== ""
                anchors.verticalCenter: parent.verticalCenter
                name: segment.modelData.glyph || ""
                size: Theme.type(16)
                color: words.color
            }

            Text {
                id: words
                anchors.verticalCenter: parent.verticalCenter
                text: segment.modelData.label
                font.family: Theme.fontMenu
                font.pixelSize: Island.active ? Theme.type(13) : Theme.typography.control
                font.weight: Theme.weightMedium
                color: segment.on ? (Island.styled ? Island.ink : Theme.textOnAccent) : Theme.textMid
                Accessible.ignored: true
            }
        }

        MouseArea {
            id: mouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                segment.forceActiveFocus();
                root.choose(segment.index);
            }
        }
    }

    Grid {
        id: row
        x: root.inset
        y: root.inset
        columns: root.stacked ? 1 : Math.max(1, root.model.length)
        spacing: Theme.px(2)

        Repeater {
            id: segments
            model: root.model
            delegate: Segment {}
        }
    }
}
