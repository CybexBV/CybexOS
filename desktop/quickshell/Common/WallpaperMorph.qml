pragma ComponentBehavior: Bound
import QtQuick

// Optional organic mist dissolve when the wallpaper changes. Unloads
// completely back to the plain wallpaper Image (0 fps) once it settles.
// Dark and light melt into each other with the rest of the screen
// (ScreenCover.qml).
Item {
    id: root

    required property Image wallpaperImage
    required property bool presented

    readonly property bool gpuReady: GraphicsInfo.api !== GraphicsInfo.Software
        && GraphicsInfo.api !== GraphicsInfo.Unknown && !Theme.softwareRenderer
    property url trackedUrl: wallpaperImage.source
    property url outgoingUrl: ""
    property bool pendingMorph: false
    property bool morphing: false

    function beginMorphIfReady() {
        if (!pendingMorph)
            return;
        if (!Theme.opticalEffects || !gpuReady || outgoingUrl.toString() === "") {
            pendingMorph = false;
            outgoingUrl = "";
            return;
        }
        if (wallpaperImage.status === Image.Ready) {
            pendingMorph = false;
            morphing = true;
        } else if (wallpaperImage.status === Image.Error || wallpaperImage.status === Image.Null) {
            pendingMorph = false;
            outgoingUrl = "";
        }
    }

    Connections {
        target: root.wallpaperImage

        function onSourceChanged() {
            const prev = root.trackedUrl;
            const next = root.wallpaperImage.source;
            root.trackedUrl = next;
            if (!root.presented || !Theme.opticalEffects || !root.gpuReady
                    || prev.toString() === "" || next.toString() === ""
                    || prev === next) {
                root.pendingMorph = false;
                root.morphing = false;
                root.outgoingUrl = "";
                return;
            }
            root.morphing = false;
            root.outgoingUrl = prev;
            root.pendingMorph = true;
            root.beginMorphIfReady();
        }

        function onStatusChanged() {
            root.beginMorphIfReady();
        }
    }

    Image {
        id: outgoingWallpaper
        anchors.fill: parent
        visible: false
        source: (root.pendingMorph || root.morphing) ? root.outgoingUrl : ""
        fillMode: Image.PreserveAspectCrop
        cache: true
        sourceSize: root.wallpaperImage.sourceSize
    }

    Loader {
        anchors.fill: parent
        active: root.morphing && Theme.opticalEffects && root.gpuReady
        sourceComponent: Item {
            anchors.fill: parent

            ShaderEffectSource {
                id: fromSource
                visible: false
                sourceItem: outgoingWallpaper
                live: true
                hideSource: false
            }

            ShaderEffectSource {
                id: toSource
                visible: false
                sourceItem: root.wallpaperImage
                live: true
                hideSource: false
            }

            ShaderEffect {
                id: morphShader
                anchors.fill: parent
                readonly property var u_fromTex: fromSource
                readonly property var u_toTex: toSource
                readonly property color u_tint: Theme.dark ? Theme.accent : Qt.rgba(1, 0.98, 0.94, 1)
                readonly property vector2d u_origin: Qt.vector2d(0.5, 0.5)
                property real u_progress: 0.0
                readonly property real u_aspect: width / Math.max(1, height)
                readonly property real u_tintOnly: 0.0

                fragmentShader: Qt.resolvedUrl("../Shaders/wallpaper_morph.frag.qsb")

                UniformAnimator {
                    target: morphShader
                    uniform: "u_progress"
                    from: 0.0
                    to: 1.0
                    duration: Theme.grand
                    easing.type: Easing.InOutCubic
                    running: true
                    onFinished: {
                        root.morphing = false;
                        root.outgoingUrl = "";
                    }
                }
            }
        }
    }
}
