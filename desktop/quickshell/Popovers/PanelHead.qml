import QtQuick
import "../Common"
import "Drawer"

// The first line of a window over the desktop (Capture, Dictations, a Wi-Fi's
// code, the shortcuts): its mark, its name, a line that says something, and
// the buttons that are always possible there (`HeadButton`s, its children),
// with closing it as the last one.
Item {
    id: root

    property string glyph: ""
    property color tint: Theme.accent
    property string title: ""
    property string detail: ""
    // As many lines as its name and what it says may each take.
    property int lines: 1
    // Its mark changes along with what it is about, at once (Software Update's
    // states), rather than fading from one glyph into the next.
    property alias still: mark.still
    // "" where it can't be closed from here.
    property string closeName: I18n.tr("Close")
    property alias closeButton: close
    // False while something takes the place of the mark and the names: a
    // search field, as wide as `room`.
    property bool named: true
    readonly property real room: row.x - Theme.controlGap
    default property alias buttons: row.data
    signal closed()

    width: parent ? parent.width : implicitWidth
    implicitHeight: Math.max(Theme.scaled(43), names.implicitHeight + Theme.scaled(9))
    height: implicitHeight

    ControlMark {
        id: mark
        x: Theme.scaled(4)
        anchors.verticalCenter: names.verticalCenter
        visible: root.named && root.glyph !== ""
        width: root.glyph !== "" ? Theme.scaled(34) : 0
        glyph: root.glyph
        glyphSize: Theme.iconLarge
        tint: root.tint
        on: true
    }

    Column {
        id: names
        visible: root.named
        anchors.left: mark.right
        anchors.leftMargin: root.glyph !== "" ? Theme.scaled(11) : 0
        anchors.right: row.left
        anchors.rightMargin: Theme.controlGap
        y: Math.round((root.height - Theme.scaled(8) - height) / 2)
        spacing: Theme.scaled(1)

        Text {
            objectName: "panelTitle"
            width: parent.width
            text: root.title
            textFormat: Text.PlainText
            wrapMode: root.lines > 1 ? Text.Wrap : Text.NoWrap
            maximumLineCount: root.lines
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.heading
            font.weight: Theme.weightSemibold
            font.letterSpacing: -0.2
            color: Theme.textHi
            Accessible.role: Accessible.Heading
            Accessible.name: text
        }

        Text {
            width: parent.width
            visible: text !== ""
            text: root.detail
            textFormat: Text.PlainText
            wrapMode: root.lines > 1 ? Text.Wrap : Text.NoWrap
            maximumLineCount: root.lines
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textMid
            Accessible.name: text
        }
    }

    Row {
        id: row
        anchors.right: close.left
        anchors.rightMargin: close.visible ? Theme.scaled(5) : 0
        anchors.verticalCenter: names.verticalCenter
        spacing: Theme.scaled(5)
    }

    HeadButton {
        id: close
        anchors.verticalCenter: names.verticalCenter
        anchors.right: parent.right
        visible: root.closeName !== ""
        width: visible ? Theme.scaled(34) : 0
        height: Theme.scaled(34)
        glyph: "close"
        accessibleName: root.closeName
        onClicked: root.closed()
    }
}
