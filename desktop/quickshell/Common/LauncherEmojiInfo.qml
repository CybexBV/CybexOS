pragma ComponentBehavior: Bound
import QtQuick
import "EmojiHelpers.js" as EmojiHelpers

// The chosen emoji, large, with its name and what else finds it. One with a
// skin shows the tones: a click there is the tone from now on, for them all.
Item {
    id: root

    property var entry: null
    readonly property bool toned: entry !== null && entry.toned !== ""

    Rectangle {
        anchors.fill: parent
        radius: Theme.controlTileRadius
        color: Theme.controlTile
        border.width: Theme.dark ? 0 : Theme.cardEdgeWidth
        border.color: Theme.cardEdge
    }

    Text {
        id: large
        x: Theme.scaled(10)
        anchors.verticalCenter: parent.verticalCenter
        text: root.entry ? root.entry.value || "" : ""
        textFormat: Text.PlainText
        font.pixelSize: Theme.emojiLarge
        renderType: Text.NativeRendering
    }

    Column {
        anchors.left: large.right
        anchors.leftMargin: Theme.scaled(12)
        anchors.right: tones.left
        anchors.rightMargin: Theme.scaled(12)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.scaled(1)

        Text {
            width: parent.width
            text: root.entry ? root.entry.title : ""
            textFormat: Text.PlainText
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightSemibold
            color: Theme.textHi
            elide: Text.ElideRight
        }

        Text {
            visible: text !== ""
            width: parent.width
            text: root.entry ? root.entry.subtitle : ""
            textFormat: Text.PlainText
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textMid
            elide: Text.ElideRight
        }
    }

    Row {
        id: tones
        visible: root.toned
        width: root.toned ? implicitWidth : 0
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(8)
        anchors.verticalCenter: parent.verticalCenter

        Repeater {
            model: EmojiHelpers.TONES

            delegate: Rectangle {
                id: slot

                required property var modelData
                readonly property bool chosen: LauncherProviders.emojiUsage.tone === modelData.id

                width: Theme.scaled(32)
                height: width
                radius: Theme.controlRowRadius
                color: chosen ? Theme.segmentSelected : area.containsMouse ? Theme.controlTile : "transparent"
                border.width: chosen ? Theme.launcherChosenEdge : 0
                border.color: Theme.launcherChosenInk
                Accessible.role: Accessible.RadioButton
                Accessible.name: I18n.tr(modelData.label)
                Accessible.checked: chosen
                Accessible.onPressAction: LauncherProviders.setTone(modelData.id)

                Text {
                    anchors.centerIn: parent
                    text: root.toned ? EmojiHelpers.withTone(root.entry.entry, slot.modelData.id) : ""
                    textFormat: Text.PlainText
                    font.pixelSize: Theme.emojiSmall
                    renderType: Text.NativeRendering
                }

                MouseArea {
                    id: area
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: LauncherProviders.setTone(slot.modelData.id)
                }
            }
        }
    }
}
