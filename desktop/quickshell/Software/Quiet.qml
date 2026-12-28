import QtQuick
import "../Common"

// A line of explanation under or between tiles.
Text {
    width: parent ? parent.width : implicitWidth
    leftPadding: Theme.scaled(5)
    rightPadding: Theme.scaled(5)
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
    color: Theme.textDim
    font.family: Theme.fontMenu
    font.pixelSize: Theme.typography.secondary
}
