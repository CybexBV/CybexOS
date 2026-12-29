import QtQuick
import "../../Common"

// One plain row on a page: a mark, a name, a quieter line under it or beside
// it and, for the one in use, a tick. No card: the row in use rests on a thin
// tint that reaches past the text on both sides. Buttons that belong to it are
// its children, at its end.
Rectangle {
    id: root

    property string glyph: ""
    // A product's own mark in place of the glyph (Common/BrandIcons.qml).
    property string brand: ""
    property color tone: Theme.textHi
    property string label: ""
    // A second line under the name.
    property string note: ""
    // A word at its end.
    property string detail: ""
    property bool selected: false
    property bool ticked: selected
    // A mark at the end that says something ("lock").
    property string endGlyph: ""
    property bool spinning: false
    property bool pressable: true
    property string accessibleName: label
    default property alias extras: extraRow.data
    signal pressed()

    property real reach: Theme.px(12)

    x: -reach
    width: (parent ? parent.width : 0) + reach * 2
    height: Math.max(Theme.px(40), names.implicitHeight + Theme.px(note === "" ? 18 : 16))
    radius: Theme.px(12)
    color: selected ? Theme.chip : mouse.containsMouse ? Theme.hairlineSoft : "transparent"
    border.width: Theme.focusWidth(activeFocus)
    border.color: Theme.focusRing
    activeFocusOnTab: pressable
    Accessible.role: pressable ? Accessible.Button : Accessible.StaticText
    Accessible.name: accessibleName
    Accessible.description: [note, detail].filter(Boolean).join(", ")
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
        visible: root.glyph !== "" || root.brand !== ""
        x: root.reach
        anchors.verticalCenter: parent.verticalCenter
        name: root.spinning ? "progress_activity" : root.glyph
        size: Theme.type(18)
        color: root.tone

        BrandIcon {
            visible: root.brand !== ""
            anchors.centerIn: parent
            name: root.brand
        }

        RotationAnimator on rotation {
            running: root.spinning && mark.visible && !Theme.reducedMotion
            from: 0
            to: 360
            duration: Theme.turn
            loops: Animation.Infinite
            onRunningChanged: if (!running) mark.rotation = 0
        }
    }

    Column {
        id: names
        anchors.left: mark.visible ? mark.right : mark.left
        anchors.leftMargin: mark.visible ? Theme.px(12) : 0
        anchors.right: detailText.left
        anchors.rightMargin: Theme.controlSpacing
        anchors.verticalCenter: parent.verticalCenter

        Text {
            width: parent.width
            text: root.label
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: root.selected ? Theme.weightMedium : Theme.weightRegular
            color: Theme.textHi
            Accessible.ignored: true
        }

        Text {
            width: parent.width
            visible: text !== ""
            text: root.note
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.features: Theme.tabularNumberFeatures
            color: Theme.textMid
            Accessible.ignored: true
        }
    }

    // Never more than half the row: the name is what it is chosen by.
    Text {
        id: detailText
        anchors.right: end.left
        anchors.rightMargin: end.width > 0 ? Theme.px(10) : 0
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(implicitWidth, root.width * 0.5)
        text: root.detail
        textFormat: Text.PlainText
        elide: Text.ElideRight
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        font.features: Theme.tabularNumberFeatures
        color: Theme.textMid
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
        anchors.rightMargin: root.reach
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.px(10)

        Sym {
            visible: root.endGlyph !== ""
            anchors.verticalCenter: parent.verticalCenter
            name: root.endGlyph
            size: Theme.type(16)
            color: Theme.textMid
        }

        Sym {
            visible: root.ticked
            anchors.verticalCenter: parent.verticalCenter
            name: "check"
            size: Theme.type(18)
            color: Theme.textHi
        }

        Row {
            id: extraRow
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.px(8)
        }
    }
}
