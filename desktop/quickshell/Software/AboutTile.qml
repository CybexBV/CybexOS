pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/SoftwareHelpers.js" as Helpers
import "../Popovers"

// What an app does, where it comes from, and the small print: its licence,
// its package's name and its website, for whoever looks for them.
Rectangle {
    id: root

    property var description: []
    // What there is to say when the catalogue has no description.
    property string summary: ""
    property string source: ""
    property string sourceName: ""
    // [{label, value, link?}]; the ones without a value stay away.
    property var smallPrint: []
    signal followed(string link)

    readonly property var paragraphs: Helpers.paragraphs(description)
    // Prose keeps a measure of at most 84 characters a line.
    readonly property real measure: Math.min(width - Theme.scaled(26), metrics.averageCharacterWidth * 84)

    width: parent ? parent.width : implicitWidth
    implicitHeight: words.implicitHeight + Theme.scaled(23)
    height: implicitHeight
    radius: Theme.controlTileRadius
    color: Theme.controlTile
    border.width: Theme.dark ? 0 : Theme.cardEdgeWidth
    border.color: Theme.cardEdge

    FontMetrics {
        id: metrics
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.primary
    }

    component Prose: Text {
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        lineHeight: 1.15
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.primary
        color: Theme.textHi
    }

    Column {
        id: words
        x: Theme.scaled(13)
        y: Theme.scaled(11)
        width: parent.width - x * 2
        spacing: Theme.scaled(6)

        Repeater {
            model: root.paragraphs.length > 0 ? root.paragraphs : root.summary !== "" ? [{ text: root.summary, bullet: false }] : []
            delegate: Item {
                id: paragraph
                required property var modelData
                width: root.measure
                implicitHeight: body.implicitHeight
                Prose {
                    visible: paragraph.modelData.bullet
                    text: "•" // i18n: untranslated (list marker)
                    color: Theme.textDim
                }
                Prose {
                    id: body
                    x: paragraph.modelData.bullet ? Theme.scaled(13) : 0
                    width: parent.width - x
                    text: paragraph.modelData.text
                }
            }
        }
        Prose {
            objectName: root.sourceName
            visible: text !== ""
            width: root.measure
            text: root.source
            color: Theme.textMid
        }
        Flow {
            width: parent.width
            topPadding: Theme.scaled(3)
            spacing: Theme.scaled(14)
            Repeater {
                model: root.smallPrint.filter(entry => !!entry.value)
                delegate: Row {
                    id: entry
                    required property var modelData
                    spacing: Theme.scaled(5)
                    Text {
                        id: label
                        text: entry.modelData.label
                        textFormat: Text.PlainText
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        color: Theme.textDim
                    }
                    Text {
                        visible: !entry.modelData.link
                        width: Math.min(implicitWidth, words.width - label.width - entry.spacing)
                        text: entry.modelData.value
                        textFormat: Text.PlainText
                        wrapMode: Text.WrapAnywhere
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        color: Theme.textMid
                    }
                    LinkText {
                        visible: !!entry.modelData.link
                        text: entry.modelData.value
                        font.pixelSize: Theme.typography.secondary
                        onClicked: root.followed(entry.modelData.link)
                    }
                }
            }
        }
    }
}
