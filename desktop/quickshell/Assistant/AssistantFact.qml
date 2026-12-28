pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Popovers/Drawer"

// One line of a tile (AssistantTile): a coloured mark, what it is about, a
// quiet line under it and what can be done with it (its children, at the
// end). `before` and `after` show a change as it reads: the old value struck
// out, then the new one.
Item {
    id: root

    property string glyph: ""
    property color tint: Theme.accent
    property string label: ""
    property string detail: ""
    property color detailColor: Theme.textMid
    property string before: ""
    property string after: ""
    // Taken back: it no longer counts.
    property bool undone: false
    // A line over it, between two of them.
    property bool divided: false
    property bool monospaceDetail: false
    // In the mark's place, for an app with an icon of its own.
    property alias lead: leadSlot.data
    default property alias extras: end.data
    readonly property real markSize: Theme.scaled(31)

    width: parent ? parent.width : 0
    height: Math.max(Theme.scaled(43), words.implicitHeight + Theme.scaled(12), end.height + Theme.scaled(12))

    Rectangle {
        visible: root.divided
        width: parent.width
        height: 1
        color: Theme.hairlineSoft
    }

    Item {
        id: leadSlot
        anchors.verticalCenter: parent.verticalCenter
        width: root.markSize
        height: width

        ControlMark {
            visible: root.glyph !== ""
            width: parent.width
            glyph: root.glyph
            glyphSize: Theme.scaled(17, Theme.typeScale)
            tint: root.tint
            on: true
            opacity: root.undone ? 0.5 : 1
        }
    }

    Column {
        id: words
        anchors.left: leadSlot.right
        anchors.leftMargin: Theme.scaled(10)
        anchors.right: end.left
        anchors.rightMargin: end.width > 0 ? Theme.scaled(8) : 0
        anchors.verticalCenter: parent.verticalCenter

        Text {
            objectName: "assistantFactLabel"
            width: parent.width
            text: root.label
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: root.undone ? Theme.textLow : Theme.textHi
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.control
            font.weight: Theme.weightSemibold
            font.strikeout: root.undone
        }

        Text {
            objectName: "assistantFactDetail"
            width: parent.width
            visible: text !== ""
            text: root.detail
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            elide: Text.ElideRight
            color: root.detailColor
            font.family: root.monospaceDetail ? Theme.fontMono : Theme.fontMenu
            font.pixelSize: root.monospaceDetail ? Theme.typography.metadata : Theme.typography.secondary
        }

        // Old and new, both as the person reads them: never "default".
        Row {
            width: parent.width
            visible: root.after !== ""
            spacing: Theme.scaled(5)

            Text {
                id: old
                objectName: "assistantChangeBefore"
                visible: text !== ""
                width: Math.min(implicitWidth, parent.width * 0.45)
                text: root.before
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: Theme.textDim
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.strikeout: true
            }

            Text {
                objectName: "assistantChangeAfter"
                width: Math.min(implicitWidth, parent.width - (old.visible ? old.width + parent.spacing : 0))
                text: root.after
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: Theme.textMid
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
            }
        }
    }

    Row {
        id: end
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.scaled(5)
    }
}
