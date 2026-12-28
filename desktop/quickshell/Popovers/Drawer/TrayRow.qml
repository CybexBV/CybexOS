import QtQuick
import "../../Common"

// One row in a Control Center tray: a mark, a name, a quiet detail and, for
// the one in use, a tick. The row in use rests on the tile fill. Buttons that
// belong to it are its children, at its end.
Rectangle {
    id: root

    property string glyph: ""
    property string label: ""
    property string detail: ""
    property color detailColor: Theme.textDim
    property bool selected: false
    property bool ticked: selected
    // A glyph at the end that says something ("lock").
    property string endGlyph: ""
    property bool spinning: false
    property bool pressable: true
    property string accessibleName: label
    default property alias extras: extraRow.data
    signal pressed()

    width: parent ? parent.width : 0
    height: Math.max(Theme.scaled(36), labelText.implicitHeight + Theme.scaled(14))
    radius: Theme.controlRowRadius
    color: selected || mouse.containsMouse ? Theme.controlTile : "transparent"
    border.width: Theme.focusWidth(activeFocus)
    border.color: Theme.focusRing
    activeFocusOnTab: pressable
    Accessible.role: pressable ? Accessible.Button : Accessible.StaticText
    Accessible.name: accessibleName
    Accessible.description: detail
    Accessible.selected: selected
    Accessible.onPressAction: if (pressable) root.pressed()

    Behavior on color {
        ColorAnimation { duration: Theme.chipFadeDuration }
    }

    Keys.onPressed: event => {
        if (!root.pressable)
            return;
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            root.pressed();
            event.accepted = true;
        } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
            const next = root.nextItemInFocusChain(event.key === Qt.Key_Down);
            if (next)
                next.forceActiveFocus();
            event.accepted = true;
        }
    }

    Sym {
        id: mark
        visible: root.glyph !== ""
        anchors.left: parent.left
        anchors.leftMargin: Theme.scaled(9)
        anchors.verticalCenter: parent.verticalCenter
        width: visible ? implicitWidth : 0
        name: root.spinning ? "progress_activity" : root.glyph
        size: Theme.iconMedium
        color: root.selected ? Theme.textHi : Theme.textMid

        RotationAnimator on rotation {
            running: root.spinning && mark.visible && !Theme.reducedMotion
            from: 0
            to: 360
            duration: Theme.turn
            loops: Animation.Infinite
            onRunningChanged: if (!running) mark.rotation = 0
        }
    }

    Text {
        id: labelText
        anchors.left: mark.right
        anchors.leftMargin: mark.visible ? Theme.scaled(10) : Theme.scaled(9)
        anchors.right: detailText.left
        anchors.rightMargin: Theme.controlSpacing
        anchors.verticalCenter: parent.verticalCenter
        text: root.label
        textFormat: Text.PlainText
        elide: Text.ElideRight
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.primary
        font.weight: Theme.weightMedium
        color: Theme.textHi
        Accessible.ignored: true
    }

    // Never more than half the row: the name is what it is chosen by.
    Text {
        id: detailText
        anchors.right: end.left
        anchors.rightMargin: end.width > 0 ? Theme.scaled(8) : 0
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(implicitWidth, root.width * 0.5)
        text: root.detail
        textFormat: Text.PlainText
        elide: Text.ElideRight
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        font.features: Theme.tabularNumberFeatures
        color: root.detailColor
        Accessible.ignored: true
    }

    // Under the buttons, so a press on one of them is theirs.
    MouseArea {
        id: mouse
        anchors.fill: parent
        enabled: root.pressable
        hoverEnabled: true
        cursorShape: root.pressable ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: {
            root.forceActiveFocus();
            root.pressed();
        }
    }

    Row {
        id: end
        anchors.right: parent.right
        anchors.rightMargin: extraRow.width > 0 ? Theme.scaled(4) : Theme.scaled(9)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.scaled(8)

        Sym {
            visible: root.endGlyph !== ""
            anchors.verticalCenter: parent.verticalCenter
            name: root.endGlyph
            size: Theme.iconSmall
            color: Theme.textDim
        }

        Sym {
            visible: root.ticked
            anchors.verticalCenter: parent.verticalCenter
            name: "check"
            size: Theme.iconMedium
            color: Theme.accentText
        }

        Row {
            id: extraRow
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.scaled(4)
        }
    }
}
