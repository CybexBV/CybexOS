pragma ComponentBehavior: Bound
import QtQuick

// Optional 700 ms organic mist dissolve when the wallpaper changes and a
// 550 ms optical reveal wave when toggling Dark/Light mode. Unloads completely
// back to the plain wallpaper Image (0 fps) once the transition settles.
Item {
    id: root

    required property Image wallpaperImage
    required property bool presented

    readonly property bool gpuReady: GraphicsInfo.api !== GraphicsInfo.Software
        && GraphicsInfo.api !== GraphicsInfo.Unknown
    property url trackedUrl: wallpaperImage.source
    property url outgoingUrl: ""
    property bool pendingMorph: false
    property bool morphing: false
    property bool themeWave: false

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
            themeWave = false;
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

    Connections {
        target: Theme

        function onDarkChanged() {
            if (!root.presented || !Theme.opticalEffects || !root.gpuReady || root.morphing)
                return;
            root.themeWave = false;
            root.themeWave = true;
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
        active: (root.morphing || root.themeWave) && Theme.opticalEffects && root.gpuReady
        sourceComponent: Item {
            anchors.fill: parent

            ShaderEffectSource {
                id: fromSource
                visible: false
                sourceItem: root.morphing ? outgoingWallpaper : root.wallpaperImage
                live: root.morphing
                hideSource: false
            }

            ShaderEffectSource {
                id: toSource
                visible: false
                sourceItem: root.wallpaperImage
                live: root.morphing
                hideSource: false
            }

            ShaderEffect {
                id: morphShader
                anchors.fill: parent
                readonly property var u_fromTex: fromSource
                readonly property var u_toTex: toSource
                readonly property color u_tint: Theme.dark ? Theme.accent : Qt.rgba(1, 0.98, 0.94, 1)
                readonly property vector2d u_origin: root.themeWave
                    ? Qt.vector2d(0.5, Settings.position === "bottom" ? 1.0 : 0.0)
                    : Qt.vector2d(0.5, 0.5)
                property real u_progress: 0.0
                readonly property real u_aspect: width / Math.max(1, height)
                readonly property real u_tintOnly: root.themeWave ? 1.0 : 0.0

                fragmentShader: Qt.resolvedUrl("../Shaders/wallpaper_morph.frag.qsb")

                UniformAnimator {
                    target: morphShader
                    uniform: "u_progress"
                    from: 0.0
                    to: 1.0
                    duration: root.themeWave ? 550 : 700
                    easing.type: Easing.InOutCubic
                    running: true
                    onFinished: {
                        root.morphing = false;
                        root.themeWave = false;
                        root.outgoingUrl = "";
                    }
                }
            }
        }
    }
}
