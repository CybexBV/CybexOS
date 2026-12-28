pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "../Common"
import "../Common/AssistantHelpers.js" as AssistantHelpers
import "../Common/NotesHelpers.js" as NotesHelpers
import "../Popovers"

// A reply as the assistant shows it (docs/assistant.md), block by block
// (AssistantHelpers.markdownBlocks): paragraphs with room between them, a
// short line that introduces a list as a small label, a bullet list whose
// items start with a bold title as a grouped tile of rows, other lists with
// accent dots or numbers and a compact indent, and each fenced code block in
// its own well with the language and a Copy button. With `lead`, the answer's
// first sentence is its headline and the rest of that paragraph follows it. Inline Markdown
// is drawn as a small rich-text subset (AssistantHelpers.inlineHtml), `code`
// on a faint chip. Only web and mail links open; the agent wrote them.
Column {
    id: root

    property string text: ""
    property color color: Theme.textHi
    property bool plain: false
    // The first sentence as the headline; an answer sets it.
    property bool lead: false
    // How far a tile reaches past the words, on both sides.
    property real outset: 0
    readonly property var blocks: plain ? [{ kind: "plain", text: text }] : AssistantHelpers.markdownBlocks(text)
    // The blocks keyed by place and kind, so new words (an answer streaming
    // in) update the blocks they change in place: the others keep their
    // laid-out text instead of all being built again.
    readonly property var keyedBlocks: blocks.map((block, index) =>
        Object.assign({ blockKey: index + ":" + block.kind }, block))
    // The link under the pointer in any block, for the cursor.
    property string hoveredLink: ""
    // How inline Markdown draws: the link colour, the code chip, the monospace face.
    readonly property var inlineStyle: ({ link: Theme.accentText.toString(), code: Theme.chipHover.toString(),
        mono: Theme.fontMono })

    function openLink(link) {
        if (/^(https?|mailto):/i.test(link))
            AppEnvironment.openDefault(link);
    }

    function html(markdown) {
        return AssistantHelpers.inlineHtml(markdown, root.inlineStyle);
    }

    // The space above a block: a label sits close to its list, and a label or
    // heading stands a little apart from what came before.
    function gapAbove(index) {
        if (index <= 0 || index >= root.blocks.length)
            return 0;
        const kind = root.blocks[index].kind;
        if (root.blocks[index - 1].kind === "label")
            return Theme.scaled(4);
        return kind === "label" || kind === "heading" ? Theme.scaled(14) : Theme.scaled(10);
    }

    spacing: 0

    Repeater {
        model: ScriptModel {
            values: root.keyedBlocks
            objectProp: "blockKey"
        }

        delegate: Item {
            id: block
            required property var modelData
            required property int index
            readonly property real gap: root.gapAbove(index)
            // A string property changes only when its words do: a block whose
            // text is the same keeps its layout as the blocks around it change.
            readonly property string source: modelData.text || ""
            readonly property var headline: root.lead && block.index === 0 && modelData.kind === "text"
                ? AssistantHelpers.leadParts(block.source) : null

            width: root.width
            height: gap + loader.height

            Loader {
                id: loader
                y: block.gap
                width: block.width
                sourceComponent: {
                    switch (block.modelData.kind) {
                    case "code": return codeBlock;
                    case "heading": return headingBlock;
                    case "label": return labelBlock;
                    case "group": return groupBlock;
                    case "list": return listBlock;
                    case "quote": return quoteBlock;
                    case "table": return tableBlock;
                    case "rule": return ruleBlock;
                    case "plain": return plainBlock;
                    }
                    return block.headline !== null ? leadBlock : textBlock;
                }
            }

            // A failed reply's message, exactly as written.
            Component {
                id: plainBlock

                TextEdit {
                    width: block.width
                    readOnly: true
                    selectByMouse: true
                    textFormat: TextEdit.PlainText
                    text: block.modelData.text
                    wrapMode: TextEdit.Wrap
                    color: root.color
                    selectionColor: Theme.accentSoft
                    selectedTextColor: Theme.textHi
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.control
                }
            }

            // The answer in one sentence, and what follows it.
            Component {
                id: leadBlock

                Column {
                    width: block.width
                    spacing: Theme.scaled(3)

                    Words {
                        objectName: "assistantHeadline"
                        width: parent.width
                        text: root.html(block.headline ? block.headline.first : "")
                        color: root.color
                        font.pixelSize: Theme.typography.heading
                        font.weight: Theme.weightSemibold
                    }

                    Words {
                        width: parent.width
                        visible: block.headline !== null && block.headline.rest !== ""
                        text: root.html(block.headline ? block.headline.rest : "")
                    }
                }
            }

            Component {
                id: textBlock

                Words {
                    width: block.width
                    text: root.html(block.source)
                }
            }

            Component {
                id: headingBlock

                TextEdit {
                    width: block.width
                    readOnly: true
                    selectByMouse: true
                    textFormat: TextEdit.RichText
                    text: root.html(block.source)
                    wrapMode: TextEdit.Wrap
                    color: root.color
                    selectionColor: Theme.accentSoft
                    selectedTextColor: Theme.textHi
                    font.family: Theme.fontMenu
                    font.pixelSize: root.lead && block.index === 0 ? Theme.typography.heading
                        : block.modelData.level <= 2 ? Theme.typography.title : Theme.typography.control
                    font.weight: Theme.weightSemibold
                    onLinkActivated: link => root.openLink(link)
                    onHoveredLinkChanged: root.hoveredLink = hoveredLink

                    HoverHandler {
                        cursorShape: parent.hoveredLink !== "" ? Qt.PointingHandCursor : Qt.IBeamCursor
                    }
                }
            }

            // "The details:" before a list, as the list's small name.
            Component {
                id: labelBlock

                // A name, not prose: drawn, not selectable.
                Text {
                    width: block.width
                    textFormat: Text.RichText
                    text: root.html(block.source)
                    wrapMode: Text.Wrap
                    color: Theme.textLow
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    font.weight: Theme.weightSemibold
                }
            }

            // Items that each start with a bold title: one tile, a row each.
            Component {
                id: groupBlock

                Sheet {
                    implicitHeight: groupColumn.implicitHeight
                    radius: Theme.controlTileRadius
                    color: Theme.controlTile
                    edge: Theme.cardEdgeWidth

                    Column {
                        id: groupColumn
                        width: parent.width

                        Repeater {
                            model: block.modelData.items

                            delegate: Item {
                                id: groupRow
                                required property var modelData
                                required property int index

                                width: groupColumn.width
                                height: rowColumn.implicitHeight + Theme.scaled(19)

                                Rectangle {
                                    visible: groupRow.index > 0
                                    width: parent.width
                                    height: 1
                                    color: Theme.hairlineSoft
                                }

                                Column {
                                    id: rowColumn
                                    x: root.outset + Theme.scaled(7)
                                    y: Theme.scaled(9)
                                    width: parent.width - x * 2
                                    spacing: Theme.scaled(2)

                                    TextEdit {
                                        width: parent.width
                                        readOnly: true
                                        selectByMouse: true
                                        textFormat: TextEdit.RichText
                                        text: root.html(groupRow.modelData.title)
                                        wrapMode: TextEdit.Wrap
                                        color: Theme.textHi
                                        selectionColor: Theme.accentSoft
                                        selectedTextColor: Theme.textHi
                                        font.family: Theme.fontMenu
                                        font.pixelSize: Theme.typography.control
                                        font.weight: Theme.weightSemibold
                                        onLinkActivated: link => root.openLink(link)
                                        onHoveredLinkChanged: root.hoveredLink = hoveredLink
                                    }

                                    TextEdit {
                                        width: parent.width
                                        visible: groupRow.modelData.text !== ""
                                        readOnly: true
                                        selectByMouse: true
                                        textFormat: TextEdit.RichText
                                        text: root.html(groupRow.modelData.text)
                                        wrapMode: TextEdit.Wrap
                                        color: Theme.textMid
                                        selectionColor: Theme.accentSoft
                                        selectedTextColor: Theme.textHi
                                        font.family: Theme.fontMenu
                                        font.pixelSize: Theme.typography.control
                                        onLinkActivated: link => root.openLink(link)
                                        onHoveredLinkChanged: root.hoveredLink = hoveredLink

                                        HoverHandler {
                                            cursorShape: parent.hoveredLink !== "" ? Qt.PointingHandCursor
                                                : Qt.IBeamCursor
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Any other list: accent dots or numbers, a compact hanging indent.
            Component {
                id: listBlock

                Column {
                    id: listColumn
                    readonly property real gutter: block.modelData.ordered ? Theme.scaled(22) : Theme.scaled(14)

                    width: block.width
                    spacing: Theme.scaled(4)

                    Repeater {
                        model: block.modelData.items

                        delegate: Item {
                            id: listRow
                            required property var modelData

                            width: listColumn.width
                            height: itemText.implicitHeight

                            FontMetrics {
                                id: itemMetrics
                                font: itemText.font
                            }

                            Rectangle {
                                visible: !block.modelData.ordered
                                x: Theme.scaled(2)
                                y: Math.round(itemMetrics.height / 2 - height / 2)
                                width: Theme.scaled(5)
                                height: width
                                radius: width / 2
                                color: Theme.accent
                            }

                            Text {
                                visible: block.modelData.ordered
                                width: listColumn.gutter - Theme.scaled(6)
                                text: listRow.modelData.marker
                                horizontalAlignment: Text.AlignRight
                                color: Theme.textLow
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.control
                                font.features: Theme.tabularNumberFeatures
                            }

                            TextEdit {
                                id: itemText
                                x: listColumn.gutter
                                width: parent.width - listColumn.gutter
                                readOnly: true
                                selectByMouse: true
                                textFormat: TextEdit.RichText
                                text: root.html(listRow.modelData.text)
                                wrapMode: TextEdit.Wrap
                                color: root.color
                                selectionColor: Theme.accentSoft
                                selectedTextColor: Theme.textHi
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.control
                                onLinkActivated: link => root.openLink(link)
                                onHoveredLinkChanged: root.hoveredLink = hoveredLink

                                HoverHandler {
                                    cursorShape: parent.hoveredLink !== "" ? Qt.PointingHandCursor : Qt.IBeamCursor
                                }
                            }
                        }
                    }
                }
            }

            Component {
                id: quoteBlock

                Item {
                    width: block.width
                    height: quoteText.implicitHeight

                    Rectangle {
                        width: Theme.scaled(2)
                        height: parent.height
                        radius: width / 2
                        color: Theme.hairline
                    }

                    TextEdit {
                        id: quoteText
                        x: Theme.scaled(12)
                        width: parent.width - x
                        readOnly: true
                        selectByMouse: true
                        textFormat: TextEdit.RichText
                        text: root.html(block.source)
                        wrapMode: TextEdit.Wrap
                        color: Theme.textMid
                        selectionColor: Theme.accentSoft
                        selectedTextColor: Theme.textHi
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.control
                        onLinkActivated: link => root.openLink(link)
                        onHoveredLinkChanged: root.hoveredLink = hoveredLink
                    }
                }
            }

            // Tables stay with Qt's own Markdown, which lays out their cells.
            Component {
                id: tableBlock

                TextEdit {
                    width: block.width
                    readOnly: true
                    selectByMouse: true
                    textFormat: TextEdit.MarkdownText
                    text: NotesHelpers.styleMarkdownLinks(block.source, Theme.accentText.toString())
                    wrapMode: TextEdit.Wrap
                    color: root.color
                    selectionColor: Theme.accentSoft
                    selectedTextColor: Theme.textHi
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.control
                    onLinkActivated: link => root.openLink(link)
                    onHoveredLinkChanged: root.hoveredLink = hoveredLink
                }
            }

            Component {
                id: ruleBlock

                Item {
                    width: block.width
                    height: Theme.scaled(5)

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width
                        height: 1
                        color: Theme.hairline
                    }
                }
            }

            Component {
                id: codeBlock

                Sheet {
                    implicitHeight: codeHeader.height + codeText.contentHeight + Theme.scaled(16)
                    radius: Theme.controlRowRadius
                    color: Theme.controlWell

                    Item {
                        id: codeHeader
                        width: parent.width
                        height: Theme.scaled(26)

                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: root.outset + Theme.scaled(7)
                            anchors.verticalCenter: parent.verticalCenter
                            text: block.modelData.lang
                            color: Theme.textFaint
                            font.family: Theme.fontMono
                            font.pixelSize: Theme.typography.metadata
                        }

                        PanelButton {
                            id: copyCode
                            property bool copied: false
                            anchors.right: parent.right
                            anchors.rightMargin: Theme.scaled(2)
                            anchors.verticalCenter: parent.verticalCenter
                            glyph: copied ? "check" : "content_copy"
                            label: copied ? I18n.tr("Copied") : I18n.tr("Copy")
                            height: Theme.scaled(22)
                            quiet: true
                            onTriggered: {
                                Quickshell.clipboardText = block.modelData.text;
                                copied = true;
                                copiedReset.restart();
                            }

                            Timer {
                                id: copiedReset
                                interval: 1600
                                onTriggered: copyCode.copied = false
                            }
                        }

                        Rectangle {
                            anchors.bottom: parent.bottom
                            width: parent.width
                            height: 1
                            color: Theme.hairline
                        }
                    }

                    TextEdit {
                        id: codeText
                        x: root.outset + Theme.scaled(7)
                        y: codeHeader.height + Theme.scaled(7)
                        width: parent.width - x * 2
                        readOnly: true
                        selectByMouse: true
                        textFormat: TextEdit.PlainText
                        text: block.modelData.text
                        wrapMode: TextEdit.WrapAnywhere
                        color: Theme.textHi
                        selectionColor: Theme.accentSoft
                        selectedTextColor: Theme.textHi
                        font.family: Theme.fontMono
                        font.pixelSize: Theme.typography.control
                    }
                }
            }
        }
    }

    // A tile or a well as wide as the panel's others: the words beside it
    // stand in a little (`outset`).
    component Sheet: Item {
        id: sheet
        default property alias content: face.data
        property alias radius: face.radius
        property alias color: face.color
        property int edge: 0

        Rectangle {
            id: face
            x: -root.outset
            width: sheet.width + root.outset * 2
            height: sheet.height
            clip: true
            border.width: sheet.edge
            border.color: Theme.cardEdge
        }
    }

    // Words to read and select, with links that open.
    component Words: TextEdit {
        id: words
        readOnly: true
        selectByMouse: true
        textFormat: TextEdit.RichText
        wrapMode: TextEdit.Wrap
        color: root.lead ? Theme.textMid : root.color
        selectionColor: Theme.accentSoft
        selectedTextColor: Theme.textHi
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.control
        onLinkActivated: link => root.openLink(link)
        onHoveredLinkChanged: root.hoveredLink = hoveredLink

        HoverHandler {
            cursorShape: words.hoveredLink !== "" ? Qt.PointingHandCursor : Qt.IBeamCursor
        }
    }
}
