import QtQuick
import "../../Common"
import ".."

// The last line of a tray, under a hairline: what belongs to it on the left
// (its children), and the way to the rest in Settings on the right.
Item {
    id: root

    default property alias content: holder.data
    property string linkText: ""
    // A second link before it, for what stays in the tray.
    property string moreText: ""
    signal linkClicked()
    signal moreClicked()

    width: parent ? parent.width : 0
    // From what its children ask for: they sit in the middle of this height.
    readonly property real needs: {
        let most = 0;
        for (let i = 0; i < holder.children.length; i++) {
            const child = holder.children[i];
            if (child.visible)
                most = Math.max(most, child.implicitHeight || 0);
        }
        return most;
    }
    height: Math.max(Theme.scaled(34), needs + Theme.scaled(6)) + Theme.scaled(6)

    Rectangle {
        x: Theme.scaled(4)
        y: Theme.scaled(4)
        width: parent.width - Theme.scaled(8)
        height: 1
        color: Theme.hairlineSoft
    }

    Item {
        id: holder
        anchors.left: parent.left
        anchors.leftMargin: Theme.scaled(9)
        anchors.right: links.width > 0 ? links.left : parent.right
        anchors.rightMargin: links.width > 0 ? Theme.controlSpacing : Theme.scaled(6)
        y: Theme.scaled(6)
        height: parent.height - y
    }

    Row {
        id: links
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(9)
        anchors.verticalCenter: holder.verticalCenter
        spacing: Theme.scaled(14)

        LinkText {
            objectName: "trayMore"
            visible: root.moreText !== ""
            text: root.moreText
            font.weight: Theme.weightSemibold
            onClicked: root.moreClicked()
        }

        LinkText {
            objectName: "trayLink"
            visible: root.linkText !== ""
            text: root.linkText
            font.weight: Theme.weightSemibold
            onClicked: root.linkClicked()
        }
    }
}
