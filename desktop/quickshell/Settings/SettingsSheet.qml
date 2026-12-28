import QtQuick
import "../Common"
import "../Popovers"

// What lies over the window (Review changes, Add an account, recording a
// shortcut): one card as round as a panel, whose first line is a PanelHead.
// Its content scrolls between that line and the answers at its foot, which
// stay in sight. What is behind it is dimmed so the card reads, no more.
Item {
    id: root

    default property alias content: body.data
    property alias answers: foot.data
    property alias card: card
    property alias list: scroll
    property alias closeButton: head.closeButton
    // "" where one of the answers is the only way out.
    property alias closeName: head.closeName
    property alias glyph: head.glyph
    property alias tint: head.tint
    property alias title: head.title
    property alias detail: head.detail
    property real sheetWidth: Theme.scaled(560, Theme.typeScale)
    signal dismissed()

    readonly property int margin: Theme.scaled(11)

    Accessible.role: Accessible.Dialog
    Accessible.name: title

    // A press beside the card puts it away; it is not a button, so no hand.
    Rectangle {
        anchors.fill: parent
        color: Theme.scrim

        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.AllButtons
            cursorShape: Qt.ArrowCursor
            onClicked: root.dismissed()
            onWheel: wheel => wheel.accepted = true
        }
    }

    Rectangle {
        id: card
        width: Math.min(root.sheetWidth, root.width - Theme.scaled(28))
        height: Math.min(head.height + body.implicitHeight + (foot.visible ? foot.height + root.margin : 0) + root.margin * 2,
            root.height - Theme.scaled(28))
        anchors.centerIn: parent
        radius: Theme.controlPanelRadius
        color: Theme.popBg
        border.width: Settings.highContrast ? 2 : 1
        border.color: Settings.highContrast ? Theme.textMid : Theme.cardEdge

        // A press on the card never reaches what is behind it.
        MouseArea { anchors.fill: parent }

        PanelHead {
            id: head
            x: root.margin
            y: root.margin
            width: parent.width - x * 2
            onClosed: root.dismissed()
        }

        Flickable {
            id: scroll
            x: root.margin
            y: head.y + head.height
            width: parent.width - x * 2
            height: Math.max(0, (foot.visible ? foot.y : card.height) - root.margin - y)
            contentHeight: body.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentHeight > height

            Column {
                id: body
                width: scroll.width
                spacing: Theme.settingsGroupSpacing
            }
        }

        ScrollChrome {
            anchors.fill: scroll
            target: scroll
            visible: overflow
            edgeColor: Theme.popBg
        }

        Row {
            id: foot
            visible: children.length > 0
            anchors.right: parent.right
            anchors.rightMargin: root.margin
            y: card.height - root.margin - height
            spacing: Theme.controlGap
        }
    }
}
