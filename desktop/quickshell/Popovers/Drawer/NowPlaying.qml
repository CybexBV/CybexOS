import QtQuick
import "../../Common"

// What is playing, over its own cover (NowCover): the app, the title, who made
// it, the three keys and how far it is. Everything else about it is on the
// music panel, which a press on the words opens.
Item {
    id: root

    readonly property var player: Media.player
    property real inset: Theme.px(20)

    Accessible.role: Accessible.Grouping
    Accessible.name: [title.text, artist.text].filter(Boolean).join(", ")

    Row {
        id: source
        // The title comes first where there is no room for both.
        visible: words.y > y + height + Theme.px(6)
        x: root.inset
        y: Theme.px(18)
        spacing: Theme.px(8)

        MediaArt {
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.px(18)
            height: width
            player: root.player
            markOnly: true
            tile: false
            markColor: "#ffffff"
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, root.width - root.inset * 2 - Theme.px(26))
            text: root.player ? root.player.identity || "" : ""
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightMedium
            color: "#ffffff"
            Accessible.ignored: true
        }
    }

    Item {
        id: words
        objectName: "nowWords"
        anchors.left: parent.left
        anchors.leftMargin: root.inset
        anchors.right: keys.left
        anchors.rightMargin: Theme.px(12)
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.px(20)
        height: copy.implicitHeight
        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: I18n.tr("Open the music panel")
        Accessible.onPressAction: words.open()

        function open() {
            Popouts.openPanel("media");
        }

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                words.open();
                event.accepted = true;
            }
        }

        Column {
            id: copy
            width: parent.width
            spacing: Theme.px(3)

            Text {
                id: title
                width: parent.width
                text: root.player ? root.player.trackTitle || "" : ""
                textFormat: Text.PlainText
                elide: Text.ElideRight
                wrapMode: Text.Wrap
                maximumLineCount: root.height >= Theme.px(150) ? 2 : 1
                lineHeight: 1.08
                font.family: Theme.fontMenu
                font.pixelSize: Theme.type(25)
                font.weight: Theme.weightBold
                font.letterSpacing: -0.6
                color: "#ffffff"
                Accessible.ignored: true
            }

            Text {
                id: artist
                width: parent.width
                visible: text !== ""
                text: root.player ? root.player.trackArtist || "" : ""
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                color: Qt.rgba(1, 1, 1, 0.84)
                Accessible.ignored: true
            }
        }

        Rectangle {
            anchors.fill: parent
            anchors.margins: -Theme.px(6)
            radius: Theme.px(10)
            color: "transparent"
            border.width: Theme.focusWidth(words.activeFocus)
            border.color: "#ffffff"
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                words.forceActiveFocus();
                words.open();
            }
        }
    }

    component Key: RoundButton {
        bare: !on
        ink: on ? "#101014" : enabled ? "#ffffff" : Qt.rgba(1, 1, 1, 0.4)
        rest: on ? "#ffffff" : "transparent"
        lit: on ? "#ffffff" : Qt.rgba(1, 1, 1, 0.16)
    }

    Row {
        id: keys
        anchors.right: parent.right
        anchors.rightMargin: root.inset
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.px(20)
        spacing: Theme.px(12)

        Key {
            glyph: "skip_previous"
            enabled: root.player !== null && root.player.canGoPrevious
            accessibleName: I18n.tr("Previous track")
            onClicked: root.player.previous()
        }
        Key {
            objectName: "nowPlay"
            on: true
            glyph: Media.playing ? "pause" : "play_arrow"
            accessibleName: Media.playing ? I18n.tr("Pause") : I18n.tr("Play")
            onClicked: if (root.player) root.player.togglePlaying()
        }
        Key {
            glyph: "skip_next"
            enabled: root.player !== null && root.player.canGoNext
            accessibleName: I18n.tr("Next track")
            onClicked: root.player.next()
        }
    }

    Rectangle {
        visible: Media.length > 0
        // On paper its white would run into the panel below it.
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.dark ? 0 : height
        width: parent.width
        height: Theme.px(3)
        color: Qt.rgba(1, 1, 1, 0.24)

        Rectangle {
            width: Math.round(parent.width * Media.progress)
            height: parent.height
            color: "#ffffff"
        }
    }
}
