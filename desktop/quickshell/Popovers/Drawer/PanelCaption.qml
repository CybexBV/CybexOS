import QtQuick
import "../../Common"

// What the rows under it have in common, in a quiet word.
Text {
    topPadding: Theme.px(16)
    bottomPadding: Theme.px(4)
    textFormat: Text.PlainText
    font.family: Theme.fontMenu
    font.pixelSize: Theme.typography.secondary
    font.weight: Theme.weightMedium
    color: Theme.textFaint
    Accessible.role: Accessible.Heading
    Accessible.name: text
}
