import QtQuick
import "../Common"
import "../Popovers"

// One step of something that takes a while: its number, a tick once it is
// done, and while it is on, what is going on and how far it is.
Item {
    id: root

    property int number: 1
    property bool done: false
    property bool active: false
    property string title: ""
    // What is going on (`doing`, under a name of its own for the tests), and
    // the numbers.
    property string doing: ""
    property string numbers: ""
    // From 0 to 1, below zero where nobody can tell.
    property real progress: -1
    property string progressName: title
    readonly property real inset: Theme.scaled(10)

    width: parent ? parent.width : implicitWidth
    implicitHeight: Math.max(disc.height, words.implicitHeight) + inset * 2
    height: implicitHeight
    Accessible.role: Accessible.ListItem
    Accessible.name: title
    Accessible.description: done ? I18n.tr("Done") : active ? I18n.tr("In progress") : I18n.tr("Still to do")

    Rectangle {
        visible: root.number > 1
        width: parent.width
        height: 1
        color: Theme.hairlineSoft
    }

    Rectangle {
        id: disc
        x: root.inset
        y: root.inset
        width: Theme.scaled(21)
        height: width
        radius: width / 2
        color: root.done ? "#16864b" : root.active ? Theme.accent : Theme.controlTileHover

        Sym {
            anchors.centerIn: parent
            visible: root.done
            name: "check"
            size: Theme.iconSmall
            color: "#ffffff"
        }
        Text {
            anchors.centerIn: parent
            visible: !root.done
            text: root.number
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightMedium
            font.features: Theme.tabularNumberFeatures
            color: root.active ? Theme.textOnAccent : Theme.textMid
            Accessible.ignored: true
        }
    }

    Column {
        id: words
        x: disc.x + disc.width + root.inset
        y: root.inset + Math.max(0, Math.round((disc.height - name.implicitHeight) / 2))
        width: Math.max(0, root.width - x - root.inset)

        Text {
            id: name
            width: parent.width
            text: root.title
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightSemibold
            color: root.done || root.active ? Theme.textHi : Theme.textMid
            Accessible.ignored: true
        }
        Text {
            objectName: "updateActivity"
            width: parent.width
            visible: root.active && text !== ""
            text: root.doing
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textMid
            Accessible.role: Accessible.StaticText
            Accessible.name: text
        }
        Text {
            objectName: "updateNumbers"
            width: parent.width
            visible: text !== ""
            text: root.numbers
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.features: Theme.tabularNumberFeatures
            color: Theme.textMid
            Accessible.role: Accessible.StaticText
            Accessible.name: text
        }
        Item {
            width: parent.width
            height: Theme.scaled(13)
            visible: root.active
            ProgressLine {
                objectName: "updateProgress"
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                height: Theme.scaled(6)
                value: root.progress
                accessibleName: root.progressName
            }
        }
    }
}
