import QtQuick
import "../Common"

// An app on a tile: its icon, its name, one line about it, and its button at
// the end (its child). The rest of the tile opens its page. Cards beside each
// other are as tall as the tallest (CardGrid).
Rectangle {
    id: root

    property var app: null
    // A Flathub app's icon, from Flathub.
    property string url: ""
    property string name: ""
    property string line: ""
    property bool verified: false
    default property alias action: end.data
    signal opened()

    implicitHeight: Math.max(icon.height, words.implicitHeight) + Theme.scaled(19)
    radius: Theme.controlTileRadius
    color: mouse.containsMouse ? Theme.controlTileHover : Theme.controlTile
    readonly property int ringWidth: Theme.focusWidth(activeFocus)
    border.width: ringWidth > 0 ? ringWidth : Theme.dark ? 0 : Theme.cardEdgeWidth
    border.color: ringWidth > 0 ? Theme.focusRing : Theme.cardEdge
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: root.name
    Accessible.description: root.line
    Accessible.onPressAction: root.opened()

    Behavior on color {
        ColorAnimation { duration: Theme.chipFadeDuration }
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            root.opened();
            event.accepted = true;
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.opened()
    }

    AppIcon {
        id: icon
        x: Theme.scaled(9.5)
        anchors.verticalCenter: parent.verticalCenter
        app: root.app
        url: root.url
        name: root.name
        size: Theme.scaled(36)
    }
    Column {
        id: words
        x: icon.x + icon.width + Theme.scaled(9.5)
        anchors.verticalCenter: parent.verticalCenter
        width: Math.max(0, end.x - x - (end.width > 0 ? Theme.controlSpacing : 0))

        Row {
            width: parent.width
            spacing: Theme.scaled(4)
            Text {
                id: title
                width: Math.min(implicitWidth, parent.width - (tick.visible ? tick.width + parent.spacing : 0))
                text: root.name
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightSemibold
                color: Theme.textHi
                Accessible.ignored: true
            }
            Sym {
                id: tick
                visible: root.verified
                anchors.verticalCenter: title.verticalCenter
                name: "circle-check"
                size: Theme.iconSmall
                color: Theme.textMid
                Accessible.role: Accessible.StaticText
                Accessible.name: I18n.tr("Verified by Flathub")
            }
        }
        Text {
            width: parent.width
            visible: text !== ""
            text: root.line
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textMid
            Accessible.ignored: true
        }
    }
    Row {
        id: end
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(9.5)
        anchors.verticalCenter: parent.verticalCenter
    }
}
