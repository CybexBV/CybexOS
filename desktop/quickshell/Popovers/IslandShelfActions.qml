pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/ShelfHelpers.js" as Helpers

// Keep the full name beside the actions. Several names can look the same
// when shortened to fit a tile, and a ZIP can contain more than one file.
Column {
    id: root

    readonly property bool busy: Shelf.working !== ""
    readonly property string path: Shelf.selection[0] ?? ""
    readonly property string title: Shelf.selection.length > 1
        ? I18n.format("%1 selected", [Shelf.selection.length]) : Helpers.name(path)

    spacing: Theme.px(10)
    visible: busy || Shelf.count > 0 || Shelf.problem !== ""

    function failure(reason) {
        switch (reason) {
        case "limit": return I18n.format("The shelf holds %1 items. Drop a smaller group or a folder.", [Helpers.MOST])
        case "size": return I18n.tr("This file is already smaller. No copy was saved.")
        case "space": return I18n.tr("There isn’t enough space in Downloads.")
        case "special": return I18n.tr("Choose regular files and folders without links or special files.")
        case "name": return I18n.tr("Rename the file or folder and try again.")
        case "large": return I18n.tr("This image is too large to process here.")
        case "animated": return I18n.tr("Choose a still image to keep all its content.")
        case "audio": return I18n.tr("Couldn’t read an audio track in this file.")
        case "video": return I18n.tr("Couldn’t convert this video.")
        default: return I18n.tr("Couldn’t make the copy. Check the files and your Downloads folder.")
        }
    }

    Rectangle { width: parent.width; height: 1; color: Theme.stroke }

    Item {
        width: parent.width
        height: Theme.inlineActionHeight
        Sym {
            id: sign
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            name: root.busy ? "schedule" : Shelf.saved ? "check_circle"
                : Shelf.selection.length > 1 ? "files" : Helpers.glyph(root.path, Shelf.folders[root.path])
            size: Theme.iconMedium
            color: Shelf.saved ? Theme.accentText : Theme.textMid
        }
        Text {
            objectName: "shelfTarget"
            anchors.left: sign.right
            anchors.leftMargin: Theme.iconTextSpacing
            anchors.right: tools.left
            anchors.rightMargin: Theme.controlSpacing
            anchors.verticalCenter: parent.verticalCenter
            text: root.busy ? Shelf.working : Shelf.saved
                ? I18n.format("Saved %1 in Downloads", [Helpers.name(Shelf.saved)]) : root.title
            textFormat: Text.PlainText
            elide: Text.ElideMiddle
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightSemibold
            color: Theme.textHi
        }
        Row {
            id: tools
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.controlSpacing
            ActionButton {
                visible: root.busy
                objectName: "shelfCancel"
                label: I18n.tr("Cancel")
                enabled: !Shelf.cancelling
                onTriggered: Shelf.cancel()
            }
            IconButton {
                visible: Shelf.saved !== ""
                symbol: "folder_open"
                accessibleName: I18n.tr("Open Downloads")
                onTriggered: {
                    Shelf.open(Shelf.saved.slice(0, Shelf.saved.lastIndexOf("/")));
                    Popouts.close();
                }
            }
            ActionButton {
                objectName: "shelfAction-zip"
                visible: !root.busy && Shelf.actions.includes("zip")
                glyph: "archive"
                label: I18n.tr("Create ZIP")
                onTriggered: Shelf.run("zip", I18n.tr("Creating ZIP…"))
            }
        }
    }

    Flow {
        width: parent.width
        spacing: Theme.px(7)
        visible: !root.busy && Shelf.actions.length > 1
        ActionButton {
            objectName: "shelfAction-smaller"
            visible: Shelf.actions.includes("smaller")
            label: I18n.tr("Compress")
            glyph: "compress"
            onTriggered: Shelf.run("smaller", I18n.tr("Compressing…"))
        }
        ActionButton {
            objectName: "shelfAction-strip"
            visible: Shelf.actions.includes("strip")
            label: I18n.tr("Remove metadata")
            glyph: "security"
            onTriggered: Shelf.run("strip", I18n.tr("Removing metadata…"))
        }
        ActionButton {
            objectName: "shelfAction-mp3"
            visible: Shelf.actions.includes("mp3")
            label: Helpers.glyph(root.path, false) === "movie" ? I18n.tr("Extract audio") : I18n.tr("To MP3")
            glyph: "music_note"
            onTriggered: Shelf.run("mp3", I18n.tr("Saving audio as MP3…"))
        }
        Repeater {
            model: Shelf.actions.filter(key => ["jpg", "png", "webp", "mp4"].includes(key))
            delegate: ActionButton {
                required property string modelData
                objectName: "shelfAction-" + modelData
                label: I18n.format("To %1", [modelData === "webp" ? "WebP" : modelData.toUpperCase()])
                onTriggered: Shelf.run(modelData, I18n.tr("Converting…"))
            }
        }
    }
    Text {
        objectName: "shelfProblem"
        visible: Shelf.problem !== ""
        width: parent.width
        text: visible ? root.failure(Shelf.problem) : ""
        wrapMode: Text.Wrap
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        color: Theme.textMid
    }
}
