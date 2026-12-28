pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import "../Common"

// The wallpaper, out of focus and darkened (by day lightened), behind the
// overview. It is blurred once, small, and kept as a picture: the frames that
// live window pictures ask for draw that picture and blur nothing. The
// compositor could not do so: it would blur again under every one of them.
Item {
    id: root

    property url source: ""
    // As the wallpaper's other small pictures here, so they are read once.
    property int sourceWidth: 640
    readonly property bool gpu: GraphicsInfo.api !== GraphicsInfo.Software

    // What lies over it so that names stand out on any wallpaper.
    component Veil: Rectangle {
        color: Settings.highContrast ? Theme.background
            : Theme.dark ? Qt.rgba(Theme.background.r, Theme.background.g, Theme.background.b, 0.2)
            : Qt.rgba(0.95, 0.96, 0.985, 0.48)
    }
    component Picture: Image {
        source: root.source
        sourceSize.width: root.sourceWidth
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        smooth: true
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.background
    }

    Loader {
        anchors.fill: parent
        active: root.source.toString() !== "" && root.width > 0 && root.height > 0
        sourceComponent: root.gpu ? blurred : plain
    }

    Component {
        id: plain

        Item {
            Picture { anchors.fill: parent }
            Veil { anchors.fill: parent }
        }
    }

    Component {
        id: blurred

        Item {
            id: kept

            // Wider than what shows of it: a blur thins out at its edges.
            readonly property int margin: 40
            readonly property int smallWidth: 320
            readonly property int smallHeight: Math.max(1, Math.round(smallWidth * height / Math.max(1, width)))

            Item {
                id: small
                width: kept.smallWidth + kept.margin * 2
                height: kept.smallHeight + kept.margin * 2

                Picture {
                    id: picture
                    anchors.fill: parent
                    visible: false
                }

                MultiEffect {
                    anchors.fill: parent
                    source: picture
                    autoPaddingEnabled: false
                    blurEnabled: true
                    blur: 1
                    blurMax: 40
                    saturation: Theme.dark ? 0.2 : 0.3
                    // Together they make it so many times as bright, with
                    // black still black.
                    readonly property real light: Theme.dark ? 0.6 : 1.1
                    contrast: light - 1
                    brightness: (light - 1) / 2
                }

                Veil { anchors.fill: parent }
            }

            ShaderEffectSource {
                anchors.fill: parent
                sourceItem: small
                sourceRect: Qt.rect(kept.margin, kept.margin, kept.smallWidth, kept.smallHeight)
                textureSize: Qt.size(kept.smallWidth, kept.smallHeight)
                hideSource: true
                smooth: true
            }
        }
    }
}
