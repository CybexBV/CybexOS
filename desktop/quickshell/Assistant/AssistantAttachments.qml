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
// "Could not be attached" in red; neither goes with the question. The
// working box's field shows its own chips the same way (`items`, `remove`),
// without the screenshot.
Column {
    id: root

    // A block across the box's width takes the box's inner corner.
    property real blockRadius: Theme.assistantBlockRadius
    property var items: Assistant.attachments
    property bool withScreen: true
    property var remove: id => Assistant.removeAttachment(id)
    readonly property bool screenShown: withScreen && Assistant.screenAttached
    readonly property bool hasAny: screenShown || items.length > 0

    visible: hasAny
    spacing: Theme.scaled(6)

    // ---- the attached screenshot ------------------------------------------------
    Rectangle {
        objectName: "assistantScreenChip"
        width: root.width
        height: visible ? Theme.scaled(46) : 0
        visible: root.screenShown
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
        visible: root.items.length > 0

        Repeater {
            model: root.items

            delegate: Rectangle {
                id: attachmentChip
                required property var modelData
                readonly property bool pending: attachmentChip.modelData.status === "pending"
                readonly property bool failed: attachmentChip.modelData.status === "failed"
                readonly property string detail: attachmentChip.pending ? I18n.tr("Attaching…")
                    : attachmentChip.failed ? I18n.tr("Could not be attached")
                    : attachmentChip.modelData.detail || ""
                // Its padding: the start's, and the end's beside Remove, whose
                // own round hit area pads the glyph.
                readonly property real startPad: Theme.scaled(8)
                readonly property real endPad: Theme.scaled(4)
                // Remove always has its room: the label and detail elide first.
                readonly property real widest: chips.width
                readonly property real fixed: startPad + glyphSlot.width + chipRow.spacing + chipRow.spacing
                    + removeButton.width + endPad
                readonly property real textRoom: Math.max(0, widest - fixed)
                objectName: "assistantAttachment_" + attachmentChip.modelData.id
                height: Theme.scaled(26)
                width: Math.min(widest, fixed + labelText.width
                    + (detailText.visible ? chipRow.spacing + detailText.width : 0))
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
                    anchors.leftMargin: attachmentChip.startPad
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Theme.scaled(5)

                    Item {
                        id: glyphSlot
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.iconSmall
                        height: Theme.iconSmall

                        // Its own glyph while copying: a stopped spinner
                        // would leave the kind's glyph tilted.
                        Sym {
                            anchors.fill: parent
                            visible: attachmentChip.pending
                            name: "progress_activity"
                            size: Theme.iconSmall
                            color: Theme.textLow

                            RotationAnimator on rotation {
                                running: attachmentChip.pending && root.visible && !Theme.reducedMotion
                                from: 0
                                to: 360
                                duration: Theme.turn
                                loops: Animation.Infinite
                            }
                        }
                        Sym {
                            anchors.fill: parent
                            visible: !attachmentChip.pending
                            name: attachmentChip.failed ? "error"
                                : AssistantHelpers.attachmentGlyph(attachmentChip.modelData.kind)
                            size: Theme.iconSmall
                            color: attachmentChip.failed ? Theme.redText : Theme.textLow
                        }
                    }
                    Text {
                        id: labelText
                        anchors.verticalCenter: parent.verticalCenter
                        // At least a few letters of the name; the detail gives
                        // way to it past half the room.
                        width: Math.min(implicitWidth, Math.max(Theme.scaled(28), attachmentChip.textRoom
                            - (detailText.visible ? chipRow.spacing + detailText.width : 0)))
                        text: attachmentChip.modelData.label
                        elide: Text.ElideMiddle
                        textFormat: Text.PlainText
                        color: Theme.textMid
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                    }
                    Text {
                        id: detailText
                        anchors.verticalCenter: parent.verticalCenter
                        visible: attachmentChip.detail !== ""
                        width: Math.min(implicitWidth, Math.max(0, (attachmentChip.textRoom - chipRow.spacing) / 2))
                        text: attachmentChip.detail
                        elide: Text.ElideRight
                        color: attachmentChip.failed ? Theme.redText : Theme.textFaint
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                    }
                }

                AssistantButton {
                    id: removeButton
                    anchors.right: parent.right
                    anchors.rightMargin: attachmentChip.endPad
                    anchors.verticalCenter: parent.verticalCenter
                    glyph: "close"
                    accessibleName: I18n.format("Remove %1", [attachmentChip.modelData.label])
                    controlHeight: Theme.scaled(18)
                    color: "transparent"
                    onTriggered: root.remove(attachmentChip.modelData.id)
                }
            }
        }
    }
}
