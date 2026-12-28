import QtQuick
import "../Common"
import "../Popovers/Drawer"

// A page's own first lines: an app's icon or a mark, what it is, a quieter
// line, and its buttons at the end (its children). They go under the names
// where there is no room beside them.
Item {
    id: root

    property var app: null
    property string icon: ""
    property string url: ""
    // A mark instead of an icon.
    property string glyph: ""
    property color tint: "#525c72"
    property string title: ""
    property string detail: ""
    property string titleName: ""
    default property alias actions: buttons.data

    readonly property real iconSize: Theme.scaled(glyph !== "" ? 38 : 65)
    readonly property real start: Theme.scaled(4) + iconSize + Theme.scaled(glyph !== "" ? 11 : 14)
    readonly property bool stacked: buttons.width > 0 && width - start - buttons.width < Theme.scaled(190)

    width: parent ? parent.width : implicitWidth
    implicitHeight: Theme.scaled(4) + Math.max(iconSize, names.implicitHeight, stacked ? 0 : buttons.height)
        + (stacked ? Theme.controlSpacing + buttons.height : 0) + Theme.scaled(12)
    height: implicitHeight

    AppIcon {
        id: art
        visible: root.glyph === ""
        x: Theme.scaled(4)
        y: Theme.scaled(4)
        app: root.app
        icon: root.icon
        url: root.url
        name: root.title
        size: root.iconSize
    }
    ControlMark {
        visible: root.glyph !== ""
        x: art.x
        y: art.y
        width: root.iconSize
        glyph: root.glyph
        glyphSize: Theme.iconLarge
        tint: root.tint
        on: true
    }
    Column {
        id: names
        x: root.start
        y: art.y + Math.max(0, (root.iconSize - height) / 2)
        width: (root.stacked || buttons.width === 0 ? root.width : buttons.x - Theme.controlSpacing) - x
        spacing: Theme.scaled(1)
        Text {
            objectName: root.titleName
            width: parent.width
            text: root.title
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.display
            font.weight: Theme.weightSemibold
            font.letterSpacing: -0.5
            color: Theme.textHi
            Accessible.role: Accessible.Heading
            Accessible.name: text
        }
        Text {
            width: parent.width
            visible: text !== ""
            text: root.detail
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            color: Theme.textMid
        }
    }
    Row {
        id: buttons
        x: root.stacked ? root.start : root.width - width - Theme.scaled(4)
        y: root.stacked ? names.y + Math.max(names.height, root.iconSize - names.y + art.y) + Theme.controlSpacing
            : art.y + (root.iconSize - height) / 2
        spacing: Theme.controlGap
    }
}
