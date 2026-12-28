import QtQuick
import "../Common"
import "../Popovers/Drawer"

// What a key just switched, in words: a mark in its colour while it is on,
// what it is now, and what that means.
Item {
    id: root

    property string title: ""
    property string detail: ""
    property string glyph: ""
    // A letter in the mark instead of a glyph (Caps Lock).
    property string letter: ""
    property color tint: Theme.accent
    property bool on: false
    // A song: its cover in the mark's place, and whether it plays at the end.
    property var player: null
    readonly property bool song: player !== null
    property real most: Theme.scaled(400)

    implicitHeight: Theme.scaled(42)
    implicitWidth: Math.min(most, Math.max(Theme.scaled(178), words.anchors.leftMargin + words.anchors.rightMargin
        + Math.ceil(Math.max(titleSize.advanceWidth, detailSize.advanceWidth))))
    Accessible.role: Accessible.StaticText
    Accessible.name: detail === "" ? title : title + ", " + detail

    TextMetrics {
        id: titleSize
        font: heading.font
        text: root.title
    }

    TextMetrics {
        id: detailSize
        font: line.font
        text: root.detail
    }

    ControlMark {
        id: mark
        visible: !root.song
        x: Theme.scaled(4)
        anchors.verticalCenter: parent.verticalCenter
        width: Theme.scaled(34)
        glyph: root.letter === "" ? root.glyph : ""
        glyphSize: Theme.iconLarge
        tint: root.tint
        on: root.on

        Text {
            anchors.centerIn: parent
            visible: root.letter !== ""
            text: root.letter
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.title
            font.weight: Theme.weightSemibold
            color: !root.on ? Theme.textMid : Settings.highContrast ? Theme.background : "#ffffff"
            Accessible.ignored: true
        }
    }

    MediaArt {
        visible: root.song
        x: Theme.scaled(3)
        anchors.verticalCenter: parent.verticalCenter
        width: Theme.scaled(36)
        height: width
        radius: Theme.controlRowRadius
        player: root.player
    }

    Column {
        id: words
        anchors.left: parent.left
        anchors.leftMargin: Theme.scaled(48)
        anchors.right: parent.right
        anchors.rightMargin: root.song ? state.width + Theme.scaled(23) : Theme.scaled(13)
        anchors.verticalCenter: parent.verticalCenter

        Text {
            id: heading
            width: parent.width
            text: root.title
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightSemibold
            color: Theme.textHi
            Accessible.ignored: true
        }

        Text {
            id: line
            visible: text !== ""
            width: parent.width
            text: root.detail
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textMid
            Accessible.ignored: true
        }
    }

    Sym {
        id: state
        visible: root.song
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(13)
        anchors.verticalCenter: parent.verticalCenter
        name: root.song && root.player.isPlaying ? "play_arrow" : "pause"
        blend: true
        size: Theme.scaled(18, Theme.typeScale)
        color: Theme.textMid
    }
}
