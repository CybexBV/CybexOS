pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Widgets
import "../Common"

// The image stays on the right. Keep a dark backing behind copy in both
// modes, including when a long title or translated action wraps.
Item {
    id: root
    property string title: ""
    property string label: ""
    property string glyph: ""
    property string tone: ""
    property bool review: false
    default property alias content: body.data

    implicitHeight: Math.max(Theme.scaled(Island.styled ? 190 : 178), body.implicitHeight + Theme.scaled(38))

    // Rounded clipping needs a GPU scene graph. Use the same square
    // fallback as Software's media frames on a software renderer.
    Loader {
        anchors.fill: parent
        sourceComponent: GraphicsInfo.api === GraphicsInfo.Software || Theme.softwareRenderer ? square : rounded
    }
    Component {
        id: rounded
        ClippingRectangle {
            radius: Island.styled ? Theme.scaled(18) : Theme.chipRadius + 6
            color: "#131824"
            Landscape { anchors.fill: parent }
        }
    }
    Component {
        id: square
        Rectangle {
            color: "#131824"
            Landscape { anchors.fill: parent }
        }
    }
    component Landscape: Item {
        Image {
            anchors.right: parent.right
            width: parent.width * 0.66
            height: parent.height
            fillMode: Image.PreserveAspectCrop
            sourceSize.width: 1200
            source: Theme.dark ? "../assets/alpine/aurora.jpg" : "../assets/alpine/lake.jpg"
            asynchronous: true
            clip: true
        }
        Rectangle {
            anchors.fill: parent
            id: shade
            readonly property real edge: Math.min(0.85, Math.max(0.34, (body.x + body.width) / width))
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.34; color: "#131824" }
                GradientStop { position: shade.edge; color: "#bd131824" }
                GradientStop { position: Math.min(1, shade.edge + 0.18); color: "#00131824" }
            }
        }
    }

    Column {
        id: body
        x: Theme.scaled(parent.width < Theme.scaled(480) ? 16 : 26)
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(parent.width - 2 * x, Math.max(parent.width * (root.review ? 0.42 : 0.36), Theme.scaled(root.review ? 355 : 470)))
        spacing: Theme.scaled(8)
        Row {
            id: statusIcon
            objectName: root.review ? "updateReadyStatus" : "updateStatusIcon"
            readonly property string glyph: root.glyph
            readonly property string tone: root.tone
            spacing: Theme.scaled(7)
            Sym {
                name: root.glyph
                anchors.verticalCenter: parent.verticalCenter
                size: Theme.iconMedium
                color: root.tone === "ok" ? "#8debc4"
                    : ["warn", "error"].includes(root.tone) ? "#ffd179" : "#f3f2ec"
            }
            Text {
                text: root.label
                color: "#f3f2ec"
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightMedium
                textFormat: Text.PlainText
            }
        }
        Text {
            objectName: "updateTitle"
            width: parent.width
            text: root.title
            color: "#f3f2ec"
            font.family: Theme.fontMenu
            font.pixelSize: root.review ? Theme.typography.displayLarge : Theme.typography.display
            font.weight: Theme.weightBold
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            Accessible.role: Accessible.Heading
            Accessible.name: text
        }
    }
}
