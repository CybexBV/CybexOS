pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects

// The picture a message is about, across the card: a screenshot, or a still of
// the film that was just made.
Item {
    id: root

    property string source: ""
    property bool film: false
    // It is no longer there, or can't be read.
    signal failed()

    Item {
        anchors.fill: parent
        // Without a graphics card the corners stay square.
        layer.enabled: GraphicsInfo.api !== GraphicsInfo.Software && GraphicsInfo.api !== GraphicsInfo.Unknown
        layer.effect: MultiEffect {
            maskEnabled: true
            maskSource: corners
            // Blended along the corner instead of cut off at a pixel.
            maskThresholdMin: 0.5
            maskSpreadAtMin: 1
        }

        Rectangle {
            anchors.fill: parent
            color: Theme.controlWell
        }

        Image {
            anchors.fill: parent
            source: root.source
            fillMode: Image.PreserveAspectCrop
            // Sharp on a screen of twice the pixels.
            sourceSize.width: Math.round(root.width * 2)
            asynchronous: true
            onStatusChanged: if (status === Image.Error) root.failed()
        }
    }

    Rectangle {
        id: corners
        anchors.fill: parent
        radius: Theme.controlMarkRadius
        color: "white"
        visible: false
        layer.enabled: true
    }

    Rectangle {
        anchors.fill: parent
        radius: Theme.controlMarkRadius
        color: "transparent"
        border.width: 1
        border.color: Theme.hairline
    }

    Rectangle {
        visible: root.film
        anchors.centerIn: parent
        width: Theme.scaled(38)
        height: width
        radius: height / 2
        color: Theme.scrim

        Sym {
            anchors.centerIn: parent
            name: "play_arrow"
            size: Theme.iconLarge
            color: "#ffffff"
        }
    }
}
