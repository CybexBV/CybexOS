pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/AssistantHelpers.js" as AssistantHelpers

// What goes with the next question, above a field that asks it (the
// composer's and the reply's): the attached screenshot with its thumbnail,
// then a chip per window, selection, file or image, each with its own
// remove button. Both read the one list in Assistant, so what is attached in
// one field is there in the other until it is sent. A dropped image is
// copied first: its chip says "Attaching…" until the copy is there, or
// "Could not be attached" in red; neither goes with the question.
Column {
    id: root

    // A block across the box's width takes the box's inner corner.
    property real blockRadius: Theme.assistantBlockRadius
    readonly property bool hasAny: Assistant.screenAttached || Assistant.attachments.length > 0

    visible: hasAny
    spacing: Theme.scaled(6)

    // ---- the attached screenshot ------------------------------------------------
    Rectangle {
        objectName: "assistantScreenChip"
        width: root.width
        height: visible ? Theme.scaled(46) : 0
        visible: Assistant.screenAttached
        radius: root.blockRadius
        color: Theme.chip

        Row {
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(6)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.scaled(10)

            Rectangle {
                width: Theme.scaled(56)
                height: Theme.scaled(34)
                radius: Theme.concentricRadius(root.blockRadius, Theme.scaled(6))
                color: Theme.well
                clip: true

                Image {
                    anchors.fill: parent
                    source: Assistant.screenAttached ? "file://" + Assistant.screenPath : ""
                    sourceSize.width: Theme.scaled(112)
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: false
                }
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter

                Text {
                    text: I18n.format("Screen · %1", [Assistant.screenOutput])
                    color: Theme.textHi
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                }
                Text {
                    text: I18n.tr("Sent with this question only")
                    color: Theme.textLow
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                }
            }
        }

        AssistantButton {
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(6)
            anchors.verticalCenter: parent.verticalCenter
            glyph: "close"
            accessibleName: I18n.tr("Remove the screenshot")
            controlHeight: Theme.scaled(26)
            color: "transparent"
            onTriggered: Assistant.detachScreen()
        }
    }

    // ---- windows, selections, files and images -------------------------------------
    Flow {
        id: chips
        width: root.width
        spacing: Theme.scaled(5)
        visible: Assistant.attachments.length > 0

        Repeater {
            model: Assistant.attachments

            delegate: Rectangle {
                id: attachmentChip
                required property var modelData
                readonly property bool pending: attachmentChip.modelData.status === "pending"
                readonly property bool failed: attachmentChip.modelData.status === "failed"
                readonly property string detail: attachmentChip.pending ? I18n.tr("Attaching…")
                    : attachmentChip.failed ? I18n.tr("Could not be attached")
                    : attachmentChip.modelData.detail || ""
                objectName: "assistantAttachment_" + attachmentChip.modelData.id
                height: Theme.scaled(26)
                width: Math.min(chips.width * 0.8, chipRow.implicitWidth + Theme.scaled(6))
                radius: height / 2
                color: attachmentChip.failed ? Theme.redBgSoft : Theme.chip
                border.width: 1
                border.color: attachmentChip.failed ? Theme.red : Theme.hairline
                clip: true
                Accessible.role: Accessible.StaticText
                Accessible.name: attachmentChip.detail !== ""
                    ? attachmentChip.modelData.label + ", " + attachmentChip.detail : attachmentChip.modelData.label

                Row {
                    id: chipRow
                    anchors.left: parent.left
                    anchors.leftMargin: Theme.scaled(8)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Theme.scaled(5)

                    Sym {
                        anchors.verticalCenter: parent.verticalCenter
                        name: attachmentChip.pending ? "progress_activity" : attachmentChip.failed ? "error"
                            : AssistantHelpers.attachmentGlyph(attachmentChip.modelData.kind)
                        size: Theme.iconSmall
                        color: attachmentChip.failed ? Theme.redText : Theme.textLow
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(implicitWidth, chips.width * 0.8 - Theme.scaled(80))
                        text: attachmentChip.modelData.label
                        elide: Text.ElideMiddle
                        textFormat: Text.PlainText
                        color: Theme.textMid
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: attachmentChip.detail !== ""
                        text: attachmentChip.detail
                        color: attachmentChip.failed ? Theme.redText : Theme.textFaint
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                    }
                    AssistantButton {
                        anchors.verticalCenter: parent.verticalCenter
                        glyph: "close"
                        accessibleName: I18n.format("Remove %1", [attachmentChip.modelData.label])
                        controlHeight: Theme.scaled(18)
                        color: "transparent"
                        onTriggered: Assistant.removeAttachment(attachmentChip.modelData.id)
                    }
                }
            }
        }
    }
}
