import QtQuick
import "../Common"
import "../Popovers/Drawer"

// An app's pictures at the size of the window, in place of the page. Left
// and Right go through them; Escape or a press beside one closes it.
Rectangle {
    id: root

    readonly property var viewer: Software.viewer
    readonly property var urls: viewer ? viewer.urls : []
    readonly property int index: viewer ? viewer.index : 0

    visible: viewer !== null
    color: Theme.background
    radius: Theme.appWindowRadius
    focus: visible
    Accessible.role: Accessible.Dialog
    Accessible.name: I18n.tr("Pictures")
    // The keyboard goes back to where it was when this opened.
    property Item before: null
    onVisibleChanged: {
        if (visible) {
            before = Window.activeFocusItem;
            forceActiveFocus();
        } else if (before && before.visible) {
            before.forceActiveFocus();
        }
    }
    Keys.onLeftPressed: Software.stepViewer(-1)
    Keys.onRightPressed: Software.stepViewer(1)
    Keys.onEscapePressed: Software.closeViewer()

    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        onClicked: Software.closeViewer()
    }
    Text {
        id: place
        x: Theme.scaled(16)
        anchors.verticalCenter: close.verticalCenter
        visible: root.urls.length > 1
        text: I18n.format("%1 of %2", [root.index + 1, root.urls.length])
        textFormat: Text.PlainText
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.primary
        font.weight: Theme.weightSemibold
        font.features: Theme.tabularNumberFeatures
        color: Theme.textMid
    }
    HeadButton {
        id: close
        anchors.verticalCenter: undefined
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(10)
        y: Theme.scaled(10)
        width: Theme.scaled(31)
        glyph: "close"
        accessibleName: I18n.tr("Close")
        onClicked: Software.closeViewer()
    }
    Item {
        id: stage
        anchors.top: close.bottom
        anchors.topMargin: Theme.scaled(9)
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.scaled(14)
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: Theme.scaled(root.urls.length > 1 ? 52 : 14)
        anchors.rightMargin: anchors.leftMargin

        Image {
            id: picture
            anchors.fill: parent
            source: root.urls[root.index] || ""
            asynchronous: true
            cache: true
            fillMode: Image.PreserveAspectFit
            sourceSize.width: 1600
        }
        // A press on the picture itself keeps it.
        MouseArea {
            anchors.centerIn: parent
            width: picture.paintedWidth
            height: picture.paintedHeight
        }
        Spinner {
            anchors.centerIn: parent
            visible: picture.status === Image.Loading
            size: Theme.iconHero
            color: Theme.textDim
        }
        Quiet {
            anchors.centerIn: parent
            visible: picture.status === Image.Error
            horizontalAlignment: Text.AlignHCenter
            text: I18n.tr("This picture couldn't be loaded from Flathub right now.")
        }
    }
    HeadButton {
        anchors.verticalCenter: stage.verticalCenter
        x: Theme.scaled(10)
        width: Theme.scaled(34)
        visible: root.urls.length > 1
        glyph: "chevron-left"
        accessibleName: I18n.tr("Previous picture")
        onClicked: Software.stepViewer(-1)
    }
    HeadButton {
        anchors.verticalCenter: stage.verticalCenter
        x: root.width - width - Theme.scaled(10)
        width: Theme.scaled(34)
        visible: root.urls.length > 1
        glyph: "chevron-right"
        accessibleName: I18n.tr("Next picture")
        onClicked: Software.stepViewer(1)
    }
}
