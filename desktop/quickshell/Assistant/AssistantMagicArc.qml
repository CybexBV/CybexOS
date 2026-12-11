pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// GPU-accelerated luminous magic arc from Whiz's wand or hat star to a target
// card (reply, approval, working pill stream, send spark, or Settings guide
// row). Default-on whenever motion is allowed (!Theme.reducedMotion &&
// !Activity.idle), guarded against software rendering, and completely unloaded
// (0 fps, 0 GPU surfaces) at rest.
Item {
    id: root

    // Reactive geometry for live streaming (or live-tracking a cast target).
    property var streamSpec: null
    // Snapshot geometry used when a cast does not track live layout (e.g. send).
    property var castSpec: null
    // When true during a cast, use `streamSpec` live so a newly opened card's
    // final layout height updates before the comet strikes.
    property bool castTracksLive: false

    property bool streaming: false
    property color streamColor: Theme.accent
    property real streamRadius: Theme.panelRadius
    property real streamIntensity: 1.0

    property bool casting: false
    property int castSerial: 0
    property int castMode: 0
    property var castDark: null
    property color castColor: Theme.accent
    property real castRadius: Theme.panelRadius
    property int castDuration: 1150

    signal castFinished()

    readonly property bool gpuReady: GraphicsInfo.api !== GraphicsInfo.Software
        && GraphicsInfo.api !== GraphicsInfo.Unknown
    readonly property bool live: !Theme.reducedMotion && !Activity.idle
    readonly property bool streamActive: streaming && !casting && live
    readonly property var activeSpec: casting ? (castTracksLive && streamSpec ? streamSpec : castSpec) : streamSpec
    readonly property bool active: (casting || streamActive) && live && visible
        && gpuReady && activeSpec !== null && width > 2 && height > 2

    x: activeSpec ? activeSpec.x : 0
    y: activeSpec ? activeSpec.y : 0
    width: activeSpec ? activeSpec.width : 0
    height: activeSpec ? activeSpec.height : 0

    property real smoothIntensity: streamIntensity
    Behavior on smoothIntensity {
        enabled: root.live
        NumberAnimation { duration: 240; easing.type: Easing.OutCubic }
    }

    function cast(spec, opts) {
        opts = opts || {};
        if (!live || !gpuReady || (!spec && !opts.trackLive)) {
            casting = false;
            return false;
        }
        castTracksLive = opts.trackLive === true;
        castSpec = spec || null;
        castMode = opts.mode !== undefined ? opts.mode : 0;
        castDark = opts.dark !== undefined ? opts.dark : null;
        castColor = opts.color !== undefined ? opts.color : Theme.accent;
        castRadius = opts.radius !== undefined ? opts.radius : Theme.panelRadius;
        castDuration = opts.duration !== undefined ? opts.duration : 1150;
        casting = true;
        castSerial++;
        return true;
    }

    function stopCast() {
        if (!casting)
            return;
        casting = false;
        castSpec = null;
        castMode = 0;
        castDark = null;
        castTracksLive = false;
    }

    function finishCast() {
        if (!casting)
            return;
        casting = false;
        castSpec = null;
        castMode = 0;
        castDark = null;
        castTracksLive = false;
        castFinished();
    }

    onLiveChanged: {
        if (!live)
            stopCast();
    }

    onVisibleChanged: {
        if (!visible)
            stopCast();
    }

    Loader {
        id: shaderLoader
        anchors.fill: parent
        active: root.active
        sourceComponent: ShaderEffect {
            id: shader

            property int activeSerial: 0
            readonly property var spec: root.activeSpec
            readonly property color u_color: root.casting ? root.castColor : root.streamColor
            readonly property vector4d u_card: spec
                ? Qt.vector4d(spec.card.x, spec.card.y, spec.card.width, spec.card.height)
                : Qt.vector4d(0, 0, 0, 0)
            readonly property vector2d u_size: Qt.vector2d(width, height)
            readonly property vector2d u_p0: spec ? Qt.vector2d(spec.p0.x, spec.p0.y) : Qt.vector2d(0, 0)
            readonly property vector2d u_p1: spec ? Qt.vector2d(spec.p1.x, spec.p1.y) : Qt.vector2d(0, 0)
            readonly property vector2d u_p2: spec ? Qt.vector2d(spec.p2.x, spec.p2.y) : Qt.vector2d(0, 0)
            readonly property vector2d u_p3: spec ? Qt.vector2d(spec.p3.x, spec.p3.y) : Qt.vector2d(0, 0)
            readonly property real u_radius: root.casting ? root.castRadius : root.streamRadius
            property real u_progress: 0.0
            readonly property real u_mode: root.casting ? root.castMode : 1.0
            readonly property real u_intensity: root.casting ? 1.0 : root.smoothIntensity
            readonly property real u_sweepDir: spec ? spec.sweepDir : 0.0
            readonly property real u_dark: (root.casting && root.castDark !== null)
                ? (root.castDark ? 1.0 : 0.0) : (Theme.dark ? 1.0 : 0.0)

            fragmentShader: Qt.resolvedUrl("../Shaders/magic_arc.frag.qsb")

            function runCast() {
                castAnim.stop();
                activeSerial = root.castSerial;
                u_progress = 0.0;
                castAnim.start();
            }

            Component.onCompleted: {
                if (root.casting)
                    runCast();
            }

            Connections {
                target: root
                function onCastSerialChanged() {
                    if (root.casting)
                        shader.runCast();
                }
            }

            UniformAnimator {
                id: castAnim
                target: shader
                uniform: "u_progress"
                from: 0.0
                to: 1.0
                duration: root.castDuration
                onFinished: {
                    if (root.casting && shader.activeSerial === root.castSerial)
                        root.finishCast();
                }
            }

            UniformAnimator {
                id: streamAnim
                target: shader
                uniform: "u_progress"
                from: 0.0
                to: 1.0
                duration: 1850
                loops: Animation.Infinite
                running: root.streamActive
            }
        }
    }
}
