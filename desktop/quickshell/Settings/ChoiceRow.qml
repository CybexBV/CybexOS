import QtQuick
import "../Common"
import "../Common/PageColours.js" as PageColours
import "../Popovers/Drawer"

// One entry in a list whose rows are the control: an output device, a saved
// connection. The mark says what kind of thing it is, the label which one,
// `detail` adds a quieter second line and `meta` a short status at the right
// ("Connected"). The chosen entry's mark has the page's colour and a tick
// stands at its end; the others' are grey. Hover stays neutral and keyboard
// focus is the ring alone. A list whose choice opens settings further down
// the page sets `opens`: every row then ends in a chevron instead.
//
// Tab reaches each entry; Up and Down step to the neighbouring entry and Enter
// or Space picks it.
Item {
    id: root

    property string glyph: ""
    property string label: ""
    property string detail: ""
    property string meta: ""
    property bool checked: false
    property bool opens: false
    signal activated()

    // What its mark wears when it is chosen.
    property color tint: PageColours.of(Settings.page)
    readonly property real contentRight: width - Theme.scaled(10)

    // Up and Down look for siblings by this name, so a list can mix entries
    // with other items without them joining the arrow-key order.
    objectName: "settingsChoiceRow"
    width: parent ? parent.width : 0
    height: Math.max(Theme.scaled(40), copy.implicitHeight + Theme.scaled(12))
    opacity: enabled ? 1 : 0.5
    activeFocusOnTab: enabled && visible
    Accessible.role: opens ? Accessible.Button : Accessible.RadioButton
    Accessible.name: root.label
    Accessible.description: [root.detail, root.meta].filter(part => part !== "").join(", ")
    Accessible.checkable: !root.opens
    Accessible.checked: root.checked
    Accessible.onPressAction: root.pick()

    function pick() {
        if (!root.enabled)
            return;
        root.activated();
    }

    function neighbour(step) {
        const rows = root.parent ? root.parent.children : [];
        let at = -1;
        for (let i = 0; i < rows.length; i++) {
            if (rows[i] === root)
                at = i;
        }
        for (let i = at + step; at >= 0 && i >= 0 && i < rows.length; i += step) {
            const row = rows[i];
            if (row.objectName === root.objectName && row.visible && row.enabled)
                return row;
        }
        return null;
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                || event.key === Qt.Key_Space) {
            root.pick();
            event.accepted = true;
        } else if (event.key === Qt.Key_Up || event.key === Qt.Key_Down) {
            const next = root.neighbour(event.key === Qt.Key_Up ? -1 : 1);
            if (next)
                next.forceActiveFocus(Qt.TabFocusReason);
            event.accepted = true;
        }
    }

    Rectangle {
        id: fill
        width: root.width
        height: parent.height
        radius: Theme.concentricRadius(Theme.controlTileRadius, Theme.scaled(3))
        color: mouse.containsMouse ? Theme.controlTileHover : "transparent"
        border.width: Theme.focusWidth(root.activeFocus)
        border.color: Theme.focusRing

        Behavior on color {
            ColorAnimation { duration: Theme.chipFadeDuration }
        }
    }

    ControlMark {
        id: icon
        visible: root.glyph !== ""
        x: Theme.scaled(9.5)
        anchors.verticalCenter: parent.verticalCenter
        width: Theme.scaled(26)
        glyph: root.glyph
        glyphSize: Theme.scaled(15, Theme.typeScale)
        tint: root.checked ? root.tint : "#525c72"
        on: true
    }

    Column {
        id: copy
        x: icon.visible ? icon.x + icon.width + Theme.scaled(9.5) : Theme.settingsMarkInset
        width: Math.max(0, trail.x - Theme.controlSpacing - x)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.scaled(1)

        Text {
            width: parent.width
            text: root.label
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.control
            font.weight: Theme.weightSemibold
            color: Theme.textHi
            elide: Text.ElideRight
        }
        Text {
            width: parent.width
            visible: text !== ""
            text: root.detail
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textMid
            elide: Text.ElideRight
        }
    }

    Row {
        id: trail
        x: root.contentRight - width
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.controlSpacing

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: text !== ""
            text: root.meta
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textMid
        }
        // The mark keeps its slot while hidden, so choosing an entry does not
        // shift its status text sideways.
        Sym {
            anchors.verticalCenter: parent.verticalCenter
            name: root.opens ? "chevron_right" : "check"
            size: Theme.iconMedium
            color: root.opens ? Theme.textMid : Theme.textHi
            opacity: root.opens || root.checked ? 1 : 0
        }
    }

    MouseArea {
        id: mouse
        x: fill.x
        width: fill.width
        height: parent.height
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            root.forceActiveFocus(Qt.MouseFocusReason);
            root.activated();
        }
    }
}
