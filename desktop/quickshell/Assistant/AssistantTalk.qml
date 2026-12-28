pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// While you talk: the orb in the middle, large, and what was heard under it,
// large too, so it can be read from where you sit. The words are the
// microphone's, on this computer; only the final ones are sent.
Item {
    id: root

    property real viewport: implicitHeight
    // Where the panel's orb goes, from the top of this view.
    readonly property real spot: Theme.scaled(136)
    readonly property real spotY: Theme.scaled(38) + spot / 2
    readonly property real most: 3 * metrics.lineSpacing

    objectName: "assistantTalk"
    implicitHeight: spotY + spot / 2 + Theme.scaled(38) + Math.max(Theme.scaled(56), viewportBox.height)
        + Theme.scaled(12)

    FontMetrics {
        id: metrics
        font: words.font
    }

    Item {
        id: viewportBox
        objectName: "assistantPreviewViewport"
        anchors.horizontalCenter: parent.horizontalCenter
        y: root.spotY + root.spot / 2 + Theme.scaled(38)
        width: Math.min(root.width, Theme.scaled(420))
        height: Math.min(words.implicitHeight, root.most)
        clip: true

        Text {
            id: words
            objectName: "assistantPreview"
            readonly property string heard: [Assistant.draft.trim(), Assistant.preview].filter(Boolean).join(" ")
            width: parent.width
            // The end of a long question stays in sight.
            anchors.bottom: parent.bottom
            text: heard !== "" ? heard : I18n.tr("Go ahead…")
            textFormat: Text.PlainText
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            color: heard !== "" ? Theme.textHi : Theme.textDim
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.display
            font.weight: Theme.weightSemibold
        }
    }
}
