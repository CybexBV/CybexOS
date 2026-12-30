import QtQuick
import QtQuick.Controls as Controls
import "../Common"
import "../Common/UpdatesHelpers.js" as Helpers
import "../Common/NotesHelpers.js" as NotesHelpers
import "../Common/ExternalUrl.js" as ExternalUrl

// What's new in a kept Cybex OS release: its release notes and important
// changes, as the update's review showed them, read from the worker's
// record (UpdatesHelpers.keptRelease). Nothing is fetched. Back, in the
// window's header (HeaderBar), returns to the status.
Item {
    id: root

    property var release: ({ version: "", notes: "", components: [] })

    // The shell's Markdown, its links in the accent; release notes never
    // load images or raw HTML.
    readonly property string notes: NotesHelpers.styleMarkdownLinks(Helpers.releaseNotes(release.notes),
        Theme.accentText.toString())

    Flickable {
        id: flick
        anchors.fill: parent
        contentWidth: width
        contentHeight: column.implicitHeight + Theme.scaled(40)
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        Controls.ScrollBar.vertical: Controls.ScrollBar {}

        Column {
            id: column
            width: Math.min(flick.width - Theme.scaled(56), Theme.scaled(560))
            x: Math.round((flick.width - width) / 2)
            y: Theme.scaled(16)
            spacing: Theme.scaled(10)

            // Decorative: the heading says it. The same tile as the
            // status pages' (StatusPage), in the accent.
            Rectangle {
                id: statusIcon
                objectName: "updateStatusIcon"
                readonly property string glyph: "sparkles"
                readonly property string tone: "accent"
                anchors.horizontalCenter: parent.horizontalCenter
                width: Theme.scaled(64)
                height: width
                radius: width / 2
                color: Theme.accentBgSoft
                Accessible.ignored: true

                Sym {
                    anchors.centerIn: parent
                    name: statusIcon.glyph
                    size: Theme.scaled(30)
                    color: Theme.accentText
                }
            }

            Item {
                width: 1
                height: Theme.scaled(4)
            }

            Text {
                objectName: "updateTitle"
                width: parent.width
                text: root.release.version ? I18n.format("What's new in Cybex OS %1", [root.release.version]) : I18n.tr("What's new")
                color: Theme.textHi
                horizontalAlignment: Text.AlignHCenter
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.heading
                font.weight: Theme.weightSemibold
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                Accessible.role: Accessible.Heading
                Accessible.name: text
            }

            SectionTitle {
                text: I18n.tr("Release notes")
            }
            Rectangle {
                width: parent.width
                height: notesText.implicitHeight + Theme.scaled(28)
                radius: Theme.chipRadius + 3
                color: Theme.cardFill
                border.width: 1
                border.color: Theme.hairlineSoft
                // Release notes are prose: at most 72 characters a line, at
                // the prose line height (docs/updates.md).
                FontMetrics {
                    id: noteMetrics
                    font: notesText.font
                }
                Text {
                    id: notesText
                    objectName: "updateReleaseNotes"
                    x: Theme.scaled(16)
                    y: Theme.scaled(14)
                    width: Math.min(parent.width - Theme.scaled(32), noteMetrics.averageCharacterWidth * 72)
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

            SectionTitle {
                visible: root.release.components.length > 0
                text: I18n.tr("Important changes")
            }
            ComponentChanges {
                width: parent.width
                components: root.release.components
            }
        }
    }
}
