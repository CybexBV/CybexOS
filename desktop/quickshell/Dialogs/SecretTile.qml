import QtQuick
import Quickshell.Io
import "../Common"
import "../Popovers/Drawer"

// A password to read out or paste for a device that can't scan: hidden until
// asked for. Its dots do not say how long it is.
Rectangle {
    id: root

    property string label: ""
    property string secret: ""
    property bool revealed: false
    property bool copied: false

    onSecretChanged: {
        revealed = false;
        copied = false;
    }

    width: parent ? parent.width : implicitWidth
    implicitHeight: Math.max(tools.height, words.implicitHeight) + Theme.scaled(13)
    height: implicitHeight
    radius: Theme.controlTileRadius
    color: Theme.controlTile

    Column {
        id: words
        x: Theme.scaled(12)
        anchors.verticalCenter: parent.verticalCenter
        width: tools.x - x - Theme.controlSpacing

        Text {
            width: parent.width
            text: root.label
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textDim
            Accessible.ignored: true
        }

        TextEdit {
            objectName: "secretText"
            width: parent.width
            text: root.revealed ? root.secret : "•".repeat(12)
            textFormat: TextEdit.PlainText
            readOnly: true
            selectByMouse: root.revealed
            wrapMode: TextEdit.WrapAnywhere
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightSemibold
            color: Theme.textHi
            selectionColor: Theme.accentBg
            selectedTextColor: Theme.textHi
            Accessible.role: Accessible.StaticText
            Accessible.name: root.label
            Accessible.description: root.revealed ? root.secret : I18n.tr("Hidden")
        }
    }

    Row {
        id: tools
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(6)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.scaled(5)

        HeadButton {
            objectName: "secretReveal"
            glyph: root.revealed ? "visibility_off" : "visibility"
            accessibleName: root.revealed ? I18n.tr("Hide the password") : I18n.tr("Show the password")
            onClicked: root.revealed = !root.revealed
        }
        HeadButton {
            objectName: "secretCopy"
            glyph: root.copied ? "check" : "content_copy"
            accessibleName: root.copied ? I18n.tr("Copied") : I18n.tr("Copy")
            onClicked: copier.running = true
        }
    }

    Timer {
        running: root.copied
        interval: Theme.seconds(2)
        onTriggered: root.copied = false
    }

    // Over stdin, never on a command line that other accounts can read, and
    // marked as a secret so the clipboard's history leaves it out (Backup.qml).
    Process {
        id: copier
        command: ["sh", "-c", "IFS= read -r key && printf '%s' \"$key\" | wl-copy --sensitive >/dev/null 2>&1"]
        stdinEnabled: true
        onStarted: write(root.secret + "\n")
        onExited: exitCode => root.copied = exitCode === 0
    }
}
