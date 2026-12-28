import QtQuick
import "Monogram.js" as Monogram

// An app in the launcher: its icon, its name and whether it is open.
Item {
    id: root

    property var entry: null
    property bool selected: false
    readonly property var running: LauncherProviders.runningOf(entry)
    readonly property string iconUrl: entry ? LauncherProviders.iconSource(entry.icon) : ""
    readonly property var monogram: Monogram.tile(entry ? entry.title : "", Theme.dark)
    // Where a window that starts from this tile grows out of.
    readonly property alias icon: picture

    Column {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width - Theme.scaled(6)
        spacing: Theme.scaled(6)

        Item {
            id: picture

            anchors.horizontalCenter: parent.horizontalCenter
            width: Theme.scaled(36)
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
                visible: root.running !== null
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
            color: Theme.textHi
            elide: Text.ElideRight
        }
    }
}
