pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import Quickshell.Widgets
import "../Common"
import "../Common/CaptureHelpers.js" as CaptureHelpers
import "../Popovers/Drawer"

// One capture: its picture, for a film its length, and what to do with it
// once the pointer or the keyboard is there. A press opens it: a picture in
// the editor, a film in its player.
Item {
    id: root

    // null while the captures are still being looked for.
    property var item: null
    readonly property bool film: item !== null && item.kind === "video"
    readonly property string picture: item === null ? "" : film ? item.still || "" : item.url
    readonly property string length: film ? CaptureHelpers.filmLength(item.seconds) : ""
    readonly property string name: {
        if (item === null)
            return "";
        const made = new Date(item.mtime * 1000);
        const when = I18n.formatDate(made, "d MMMM") + ", " + Qt.formatTime(made, Settings.timeFormat);
        return [film ? I18n.tr("Film") : I18n.tr("Screenshot"), length, when].filter(Boolean).join(", ");
    }
    // The one the keyboard goes to.
    property bool current: false
    readonly property bool holdsFocus: activeFocus || copy.activeFocus || edit.activeFocus || bin.activeFocus
    readonly property bool reached: item !== null && (hover.hovered || holdsFocus && Theme.focusVisible)
    readonly property int ringWidth: Theme.focusWidth(activeFocus)
    signal opened()
    signal copied()
    signal discarded()
    signal stepped(int key)

    implicitHeight: Theme.scaled(67)
    activeFocusOnTab: item !== null && current
    Accessible.ignored: item === null
    Accessible.role: Accessible.Button
    Accessible.name: name
    Accessible.description: film ? I18n.tr("Play") : I18n.tr("Edit")
    Accessible.onPressAction: root.opened()

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space)
            root.opened();
        else if (event.key === Qt.Key_Delete)
            root.discarded();
        else if ([Qt.Key_Left, Qt.Key_Right, Qt.Key_Up].includes(event.key))
            root.stepped(event.key);
        else
            return;
        event.accepted = true;
    }

    HoverHandler {
        id: hover
    }

    MouseArea {
        anchors.fill: parent
        enabled: root.item !== null
        cursorShape: Qt.PointingHandCursor
        onClicked: root.opened()
    }

    ClippingRectangle {
        anchors.fill: parent
        radius: Theme.controlRowRadius
        color: Theme.controlWell

        Image {
            id: shown
            anchors.fill: parent
            source: root.picture
            asynchronous: true
            fillMode: Image.PreserveAspectCrop
            // The top of a long page says which page it is.
            verticalAlignment: implicitHeight > implicitWidth * 1.4 ? Image.AlignTop : Image.AlignVCenter
            sourceSize: Qt.size(Math.round(width * Screen.devicePixelRatio), Math.round(height * Screen.devicePixelRatio))
        }

        Sym {
            anchors.centerIn: parent
            visible: root.item !== null && (root.picture === "" || shown.status === Image.Error)
            name: root.film ? "videocam" : "image"
            size: Theme.iconLarge
            color: Theme.textMid
        }

        Rectangle {
            visible: root.length !== ""
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: Theme.scaled(5)
            width: long.implicitWidth + Theme.scaled(10)
            height: Theme.scaled(15.5)
            radius: Theme.scaled(5)
            color: Qt.rgba(0, 0, 0, 0.6)

            Text {
                id: long
                anchors.centerIn: parent
                text: root.length
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
                font.weight: Theme.weightSemibold
                font.features: Theme.tabularNumberFeatures
                color: "#ffffff"
            }
        }

        Rectangle {
            anchors.fill: parent
            color: Qt.rgba(5 / 255, 9 / 255, 18 / 255, 0.5)
            opacity: root.reached ? 1 : 0

            Behavior on opacity {
                NumberAnimation { duration: Theme.chipFadeDuration }
            }
        }
    }

    Row {
        anchors.centerIn: parent
        visible: root.item !== null
        opacity: root.reached ? 1 : 0
        spacing: Theme.scaled(4.5)

        Behavior on opacity {
            NumberAnimation { duration: Theme.chipFadeDuration }
        }

        Tool {
            id: copy
            objectName: root.objectName + "-copy"
            glyph: "copy"
            label: I18n.tr("Copy")
            onPressed: root.copied()
        }
        Tool {
            id: edit
            objectName: root.objectName + "-open"
            glyph: root.film ? "play_arrow" : "pencil"
            label: root.film ? I18n.tr("Play") : I18n.tr("Edit")
            onPressed: root.opened()
        }
        Tool {
            id: bin
            objectName: root.objectName + "-bin"
            glyph: "trash"
            label: I18n.tr("Move to the bin")
            onPressed: root.discarded()
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: Theme.controlRowRadius
        color: "transparent"
        border.width: root.ringWidth > 0 ? root.ringWidth : 1
        border.color: root.ringWidth > 0 ? Theme.focusRing : Theme.cardEdge
    }

    // White in either theme: it lies on a picture.
    component Tool: Rectangle {
        id: tool

        property string glyph: ""
        property string label: ""
        signal pressed()

        width: Math.min(Theme.scaled(27), (root.width - Theme.scaled(4.5) * 4) / 3)
        height: width
        radius: Theme.scaled(9)
        color: Qt.rgba(1, 1, 1, touch.containsMouse ? 1 : 0.9)
        border.width: Theme.focusWidth(activeFocus)
        border.color: "#2864c7"
        activeFocusOnTab: root.current && root.item !== null
        Accessible.role: Accessible.Button
        Accessible.name: label
        Accessible.description: root.name
        Accessible.onPressAction: tool.pressed()

        Keys.onPressed: event => {
            if (event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter && event.key !== Qt.Key_Space)
                return;
            tool.pressed();
            event.accepted = true;
        }

        Sym {
            anchors.centerIn: parent
            name: tool.glyph
            size: Theme.scaled(14.5, Theme.typeScale)
            color: "#141926"
        }

        ControlTip {
            text: tool.label
            wanted: touch.containsMouse || (tool.activeFocus && FocusModality.keyboard)
        }

        MouseArea {
            id: touch
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: tool.pressed()
        }
    }
}
