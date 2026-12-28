import QtQuick
import "../Common"
import "../Popovers"
import "../Popovers/Drawer"

// The same fix made more than once: always write it that way?
Rectangle {
    id: root

    // { heard, write, count }
    property var suggestion: null
    readonly property string heard: suggestion ? suggestion.heard : ""
    readonly property string written: suggestion ? suggestion.write : ""
    readonly property int count: suggestion ? suggestion.count : 0
    readonly property string what: count === 2 ? I18n.format("“%1” came out as “%2” twice.", [written, heard])
        : I18n.format("“%1” came out as “%2” %3 times.", [written, heard, count])
    signal answered(bool yes)

    implicitHeight: Math.max(mark.height, words.implicitHeight) + Theme.scaled(20)
    height: implicitHeight
    radius: Theme.controlTileRadius
    color: Theme.controlTile
    border.width: Settings.highContrast ? 1 : Theme.cardEdgeWidth
    border.color: Settings.highContrast ? Theme.stroke : Theme.cardEdge
    Accessible.role: Accessible.Grouping
    Accessible.name: what

    ControlMark {
        id: mark
        x: Theme.scaled(11)
        anchors.verticalCenter: parent.verticalCenter
        width: Theme.scaled(31)
        glyph: "sparkles"
        glyphSize: Theme.scaled(17.2, Theme.typeScale)
        tint: "#30a46c"
        on: true
    }

    Column {
        id: words
        anchors.left: mark.right
        anchors.leftMargin: Theme.scaled(10)
        anchors.right: answers.left
        anchors.rightMargin: Theme.controlGap
        anchors.verticalCenter: parent.verticalCenter

        Text {
            width: parent.width
            text: root.what
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            lineHeightMode: Text.FixedHeight
            lineHeight: Theme.scaled(17.2)
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightSemibold
            color: Theme.textHi
            Accessible.ignored: true
        }

        Text {
            width: parent.width
            text: I18n.format("Always write %1?", [root.written])
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            lineHeightMode: Text.FixedHeight
            lineHeight: Theme.scaled(17.2)
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            color: Theme.textMid
            Accessible.role: Accessible.StaticText
            Accessible.name: text
        }
    }

    Row {
        id: answers
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(8)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.scaled(5)

        PanelButton {
            objectName: "dictationYes"
            height: Theme.scaled(27)
            primary: true
            label: I18n.tr("Yes")
            onTriggered: root.answered(true)
        }
        PanelButton {
            objectName: "dictationNo"
            height: Theme.scaled(27)
            quiet: true
            label: I18n.tr("No")
            onTriggered: root.answered(false)
        }
    }
}
