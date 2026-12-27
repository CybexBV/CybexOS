import QtQuick
import "Monogram.js" as Monogram

// An app in the launcher: its icon, its name and whether it is open. The top
// row's are cards, which also name the window's place or the app's keys.
Item {
    id: root

    property var entry: null
    property bool selected: false
    readonly property bool card: entry !== null && entry.section === "frequent"
    readonly property var running: LauncherProviders.runningOf(entry)
    readonly property string iconUrl: entry ? LauncherProviders.iconSource(entry.icon) : ""
    readonly property var monogram: Monogram.tile(entry ? entry.title : "", Theme.dark)
    readonly property var keys: card ? LauncherProviders.shortcutKeys(entry) : []
    // Where a window that starts from this tile grows out of.
    readonly property alias icon: picture

    Rectangle {
        anchors.fill: parent
        visible: root.card && !root.selected
        radius: Theme.scaled(9)
        color: hover.hovered ? Theme.chipHover : Theme.dark ? Theme.tile : Theme.popBg
        border.width: 1
        border.color: Theme.hairlineSoft
    }

    HoverHandler { id: hover }

    Column {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width - Theme.scaled(6)
        spacing: Theme.scaled(5)

        Item {
            id: picture

            anchors.horizontalCenter: parent.horizontalCenter
            width: Theme.scaled(33)
            height: width

            Image {
                id: image
                anchors.fill: parent
                visible: source !== "" && status !== Image.Error
                source: root.iconUrl
                sourceSize: Qt.size(96, 96)
                fillMode: Image.PreserveAspectFit
                asynchronous: true
            }

            Rectangle {
                visible: root.iconUrl === "" || image.status === Image.Error
                anchors.fill: parent
                radius: Theme.scaled(8)
                color: root.monogram.fill

                Text {
                    anchors.centerIn: parent
                    text: root.monogram.letter
                    textFormat: Text.PlainText
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.title
                    font.weight: Theme.weightBold
                    color: root.monogram.ink
                }
            }

            Rectangle {
                visible: !root.card && root.running !== null
                x: parent.width + Theme.scaled(3)
                width: Theme.scaled(5)
                height: width
                radius: width / 2
                color: Theme.selectedMark
            }
        }

        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: root.entry ? root.entry.title : ""
            textFormat: Text.PlainText
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightMedium
            // A long name gets a little smaller before it is cut off.
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: Theme.typography.metadata - 1
            color: root.card || root.selected ? Theme.textHi : Theme.textMid
            elide: Text.ElideRight
        }

        // Kept when it is empty, so the icons in the row stay level.
        Item {
            visible: root.card
            width: parent.width
            height: Theme.scaled(12)

            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                height: parent.height
                spacing: Theme.scaled(4)

                Rectangle {
                    visible: root.running !== null
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.scaled(5)
                    height: width
                    radius: width / 2
                    color: Theme.selectedMark
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.running !== null ? I18n.tr("Running") : root.keys.join(" ")
                    textFormat: Text.PlainText
                    font.family: Theme.fontNumeric
                    font.pixelSize: Theme.typography.metadata
                    color: Theme.textDim
                }
            }
        }
    }
}
