pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Widgets
import "../Common"
import "../Common/ShelfHelpers.js" as ShelfHelpers

// A screenshot that was just made, under the clock: it is saved and copied
// already, and this is what one still does with it. The picture can be dragged
// into a window; a click on it opens it. Put away, it lies on the shelf.
Item {
    id: root

    required property Bar host
    required property string path
    readonly property alias mark: picture
    readonly property real contentHeight: Math.max(picture.height, words.height) + 2 * pad
    readonly property real pad: Theme.px(10)
    readonly property bool busy: Shelf.answer === "reading"

    Component.onDestruction: Shelf.dragging = false

    ClippingRectangle {
        id: picture
        objectName: "shotPicture"
        x: root.pad
        y: root.pad
        width: Theme.px(108)
        height: Theme.px(68)
        radius: Theme.px(8)
        color: Theme.tile
        border.width: 1
        border.color: Theme.hairline
        Accessible.role: Accessible.Button
        Accessible.name: I18n.tr("Open the screenshot, or drag it to another window")
        Accessible.onPressAction: Shelf.open(root.path)

        Image {
            anchors.fill: parent
            source: root.path !== "" ? ShelfHelpers.uri(root.path) : ""
            sourceSize: Qt.size(Theme.px(260), 0)
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: false
            mipmap: true
        }
        Drag.onDragFinished: action => {
            picture.Drag.active = false;
            Shelf.dragging = false;
            if (action !== Qt.IgnoreAction)
                Shelf.putAway();
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                Shelf.open(root.path);
                Shelf.putAway();
            }
        }
        FileCarry {
            piece: picture
            paths: [root.path]
        }
    }

    Column {
        id: words
        anchors.left: picture.right
        anchors.leftMargin: Theme.px(14)
        anchors.right: parent.right
        anchors.rightMargin: root.pad
        anchors.verticalCenter: picture.verticalCenter
        spacing: Theme.px(9)

        Item {
            width: parent.width
            height: Math.max(title.height, pin.height)
            Column {
                id: title
                anchors.left: parent.left
                anchors.right: pin.left
                anchors.verticalCenter: parent.verticalCenter
                Text {
                    width: parent.width
                    text: I18n.tr("Screenshot")
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.notification
                    font.weight: Theme.weightSemibold
                    color: Theme.textHi
                }
                Text {
                    objectName: "shotAnswer"
                    width: parent.width
                    text: Shelf.answer === "reading" ? I18n.tr("Reading the text…")
                        : Shelf.answer === "copied" ? I18n.tr("Text copied")
                        : Shelf.answer === "none" ? I18n.tr("No text found")
                        : Shelf.answer === "failed" ? I18n.tr("Could not read the text")
                        : Shelf.answer === "kept" ? I18n.tr("Could not delete it")
                        : I18n.tr("Saved and copied")
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    color: Theme.textMid
                }
            }
            Pill {
                id: pin
                objectName: "shotPin"
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                glyph: "keep"
                name: I18n.tr("Pin to the screen")
                onTriggered: {
                    Shelf.pin(root.path);
                    Shelf.putAway();
                }
            }
        }

        Row {
            spacing: Theme.iconTextSpacing
            Pill {
                objectName: "shotText"
                name: I18n.tr("Copy text")
                enabled: !root.busy
                onTriggered: Shelf.readText(root.path)
            }
            Pill {
                objectName: "shotEdit"
                name: I18n.tr("Edit")
                onTriggered: {
                    Shelf.edit(root.path);
                    Shelf.putAway();
                }
            }
            Pill {
                objectName: "shotDelete"
                name: I18n.tr("Delete")
                onTriggered: Shelf.discard(root.path)
            }
        }
    }

    // The same button as on a message (NotifActions.qml).
    component Pill: Rectangle {
        id: pill
        required property string name
        property string glyph: ""
        signal triggered()

        width: glyph !== "" ? height : label.implicitWidth + Theme.controlSpacing * 2 + 2
        height: Math.max(Theme.chipHeight, Theme.typography.secondary + Theme.iconTextSpacing * 2)
        radius: Theme.chipRadius
        color: pointer.over ? Theme.chipHover : Theme.chip
        opacity: enabled ? 1 : 0.5
        border.width: 1
        border.color: Theme.hairline
        Accessible.role: Accessible.Button
        Accessible.name: name
        Accessible.onPressAction: triggered()
        Behavior on color {
            ColorAnimation { duration: Theme.chipFadeDuration }
        }

        Text {
            id: label
            anchors.centerIn: parent
            visible: pill.glyph === ""
            text: pill.name
            textFormat: Text.PlainText
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightMedium
            color: Theme.textHi
        }
        Sym {
            anchors.centerIn: parent
            visible: pill.glyph !== ""
            name: pill.glyph
            size: Theme.iconSmall
            color: Theme.textHi
        }
        PointerCheck {
            id: pointer
            host: root.host
            target: pill
            hovered: true
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: pill.triggered()
        }
    }
}
