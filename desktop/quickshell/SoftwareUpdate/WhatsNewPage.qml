pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/UpdatesHelpers.js" as Helpers
import "../Common/NotesHelpers.js" as NotesHelpers
import "../Common/ExternalUrl.js" as ExternalUrl
import "../Panes"

// What's new in a Cybex OS release: all of its release notes, and the parts
// of the system it changed. For a release the person kept they come from the
// worker's record (UpdatesHelpers.keptRelease), for one that is still to come
// from the check or the review. Nothing is fetched.
Column {
    id: root

    property var release: ({ version: "", notes: "", components: [] })

    // The shell's Markdown, its links in the accent; release notes never
    // load images or raw HTML.
    readonly property string notes: NotesHelpers.styleMarkdownLinks(Helpers.releaseNotes(release.notes),
        Theme.accentText.toString())

    spacing: Theme.scaled(6)

    Rectangle {
        width: parent.width
        height: notesText.implicitHeight + Theme.scaled(22)
        radius: Theme.controlTileRadius
        color: Theme.controlTile
        border.width: Theme.dark ? 0 : Theme.cardEdgeWidth
        border.color: Theme.cardEdge

        // Release notes are prose: at most 72 characters a line, at the prose
        // line height (docs/updates.md).
        FontMetrics {
            id: noteMetrics
            font: notesText.font
        }
        Text {
            id: notesText
            objectName: "updateReleaseNotes"
            x: Theme.scaled(13)
            y: Theme.scaled(11)
            width: Math.min(parent.width - x * 2, noteMetrics.averageCharacterWidth * 72)
            text: root.notes !== "" ? root.notes : I18n.tr("No release notes were published for this version.")
            textFormat: root.notes !== "" ? Text.MarkdownText : Text.PlainText
            color: root.notes !== "" ? Theme.textMid : Theme.textDim
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            lineHeight: Theme.proseLineHeight
            wrapMode: Text.Wrap
            // Only web links open, in the browser.
            onLinkActivated: link => {
                const url = ExternalUrl.safeHttpUrl(link);
                if (url !== "") Qt.openUrlExternally(url);
            }
            HoverHandler {
                cursorShape: notesText.hoveredLink !== "" ? Qt.PointingHandCursor : Qt.ArrowCursor
            }
        }
    }

    PaneCaption {
        visible: root.release.components.length > 0
        text: I18n.tr("Also new")
    }
    PaneGroup {
        visible: root.release.components.length > 0
        Repeater {
            model: root.release.components
            delegate: ComponentRow {
                required property var modelData
                change: modelData
            }
        }
    }
}
