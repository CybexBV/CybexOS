pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/AssistantHelpers.js" as AssistantHelpers

// What goes with the next question, in the line that asks it: the screenshot
// with its thumbnail, then a chip per window, selection, file or image, each
// with its own remove button. A window wears its app's icon, an image itself.
// A dropped image is copied first: its chip says "Attaching…" until the copy
// is there, or "Could not be attached" in red; neither goes with the
// question. While the assistant works the line shows what goes with the
// question asked meanwhile the same way (`items`, `remove`), without the
// screenshot.
Flow {
    id: root

    property var items: Assistant.attachments
    property bool withScreen: true
    property var remove: id => Assistant.removeAttachment(id)
    readonly property bool screenShown: withScreen && Assistant.screenAttached
    readonly property bool hasAny: screenShown || items.length > 0

    visible: hasAny
    spacing: Theme.scaled(5)

    Chip {
        objectName: "assistantScreenChip"
        visible: root.screenShown
        picture: Assistant.screenAttached ? "file://" + Assistant.screenPath : ""
        wide: true
        glyph: "photo"
        label: I18n.format("Screen · %1", [Assistant.screenOutput])
        removeName: I18n.tr("Remove the screenshot")
        onRemoved: Assistant.detachScreen()
    }

    Repeater {
        model: root.items

        delegate: Chip {
            id: attachmentChip
            required property var modelData
            pending: modelData.status === "pending"
            failed: modelData.status === "failed"
            objectName: "assistantAttachment_" + modelData.id
            glyph: failed ? "error" : AssistantHelpers.attachmentGlyph(modelData.kind)
            icon: modelData.kind === "window" ? Dock.iconFor({ entryId: Dock.entryIdFor(modelData.appClass || ""),
                appId: modelData.appClass || "" }) : ""
            picture: modelData.kind === "image" && !pending && !failed && modelData.path ? "file://" + modelData.path : ""
            label: modelData.label
            detail: pending ? I18n.tr("Attaching…") : failed ? I18n.tr("Could not be attached") : modelData.detail || ""
            removeName: I18n.format("Remove %1", [modelData.label])
            onRemoved: root.remove(modelData.id)
        }
    }

    component Chip: Rectangle {
        id: chip

        property string glyph: ""
        // An app's icon, or the picture itself; the glyph stands in for both.
        property string icon: ""
        property string picture: ""
        property bool wide: false
        property bool pending: false
        property bool failed: false
        property string label: ""
        property string detail: ""
        property string removeName: ""
        signal removed()

        // The label and the detail give way first: Remove always has its room.
        readonly property real fixed: Theme.scaled(7) + mark.width + row.spacing + cross.width + Theme.scaled(8)
        readonly property real textRoom: Math.max(0, root.width - fixed)
        readonly property real drawn: Math.min(image.status === Image.Ready ? 1 : 0, image.visible ? 1 : 0)

        width: Math.min(root.width, fixed + words.width + (more.visible ? row.spacing + more.width : 0))
        height: Theme.scaled(25)
        radius: Theme.assistantRowRadius
        color: failed ? Theme.redBgSoft : Theme.controlTile
        Accessible.role: Accessible.StaticText
        Accessible.name: detail !== "" ? label + ", " + detail : label

        Row {
            id: row
            x: Theme.scaled(7)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.scaled(6)

            Item {
                id: mark
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.scaled(chip.wide ? 25 : 16)
                height: Theme.scaled(16)

                // Its own glyph while copying: a stopped spinner would leave
                // the kind's glyph tilted.
                Sym {
                    anchors.centerIn: parent
                    visible: chip.pending
                    name: "progress_activity"
                    size: Theme.iconSmall
                    color: Theme.textLow

                    RotationAnimator on rotation {
                        running: chip.pending && root.visible && !Theme.reducedMotion
                        from: 0
                        to: 360
                        duration: Theme.turn
                        loops: Animation.Infinite
                    }
                }

                Sym {
                    anchors.centerIn: parent
                    visible: !chip.pending && chip.drawn === 0
                    name: chip.glyph
                    size: Theme.iconSmall
                    color: chip.failed ? Theme.redText : Theme.textLow
                }

                Image {
                    id: image
                    anchors.fill: parent
                    visible: source.toString() !== ""
                    source: chip.picture !== "" ? chip.picture : chip.icon
                    sourceSize.width: Theme.scaled(chip.picture !== "" ? 64 : 32)
                    fillMode: chip.picture !== "" ? Image.PreserveAspectCrop : Image.PreserveAspectFit
                    asynchronous: true
                    cache: chip.picture === ""
                    clip: true
                }
            }

            Text {
                id: words
                anchors.verticalCenter: parent.verticalCenter
                // At least a few letters of the name; the detail gives way to
                // it past half the room.
                width: Math.min(implicitWidth, Math.max(Theme.scaled(28), chip.textRoom
                    - (more.visible ? row.spacing + more.width : 0)))
                text: chip.label
                textFormat: Text.PlainText
                elide: Text.ElideMiddle
                color: Theme.textHi
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.weight: Theme.weightMedium
            }

            Text {
                id: more
                anchors.verticalCenter: parent.verticalCenter
                visible: chip.detail !== ""
                width: Math.min(implicitWidth, Math.max(0, (chip.textRoom - row.spacing) / 2))
                text: chip.detail
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: chip.failed ? Theme.redText : Theme.textDim
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
            }
        }

        Rectangle {
            id: cross
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(3)
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.scaled(19)
            height: width
            radius: Theme.concentricRadius(chip.radius, Theme.scaled(3))
            color: crossMouse.containsMouse ? Theme.controlTileHover : "transparent"
            activeFocusOnTab: visible
            border.width: Theme.focusWidth(activeFocus)
            border.color: Theme.focusRing
            Accessible.role: Accessible.Button
            Accessible.name: chip.removeName
            Accessible.onPressAction: chip.removed()
            Keys.onPressed: event => {
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                    chip.removed();
                    event.accepted = true;
                }
            }

            Sym {
                anchors.centerIn: parent
                name: "close"
                size: Theme.scaled(12)
                color: crossMouse.containsMouse ? Theme.textHi : Theme.textDim
            }

            // Reaches over the chip's end and the gap after it.
            MouseArea {
                id: crossMouse
                anchors.fill: parent
                anchors.margins: -Theme.scaled(3)
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: chip.removed()
            }
        }
    }
}
