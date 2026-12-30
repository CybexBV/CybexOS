pragma ComponentBehavior: Bound
import QtQuick
import "VoiceLevel.js" as VoiceLevel

// The glass and the light inside it, shared by dictation and Ask Cybex.
// Ask Cybex supplies raw peaks. Dictation shares its calibrated level with
// the Island and its silence timer, even when the light is off.
Item {
    id: orb

    readonly property bool gpuReady: GraphicsInfo.api !== GraphicsInfo.Software
        && GraphicsInfo.api !== GraphicsInfo.Unknown && !Theme.softwareRenderer
    readonly property bool animate: !Theme.reducedMotion
    readonly property bool glassActive: Theme.opticalEffects && gpuReady && visible
    // The sphere at rest, as a part of the item: the rest is room for its glow.
    property real sphereRatio: 0.46

    // Each effect advances only its own clock.
    property real time: 0
    property real flow: 0
    property real level: 0
    property real swell: 0
    // Seconds of thinking so far: each time, the light starts drawn in.
    property real breathing: 0
    property var hearing: VoiceLevel.QUIET
    property real appear: 1
    property real think: 0
    property real warm: 0
    property real done: 0
    property real fail: 0

    function resetVoice() {
        level = 0;
        swell = 0;
        hearing = VoiceLevel.QUIET;
    }

    function advance(seconds, peak) {
        hearing = VoiceLevel.step(hearing, peak, seconds);
        advanceLevel(seconds, hearing.voice);
    }

    function advanceLevel(seconds, voice) {
        // Quick to rise, slower to fall: speech reads as movement, not flicker.
        level += (voice - level) * (1 - Math.exp(-seconds * (voice > level ? 28 : 9)));
        swell += (level - swell) * (1 - Math.exp(-seconds * 4));
        if (!animate)
            return;
        time += seconds;
        // Thinking is calmer than listening, not busier.
        flow += seconds * (0.5 + 2.4 * level - 0.12 * think);
        breathing = think > 0.001 ? breathing + seconds * think : 0;
    }

    Loader {
        anchors.fill: parent
        active: orb.glassActive
        sourceComponent: ShaderEffect {
            readonly property real u_time: orb.time
            readonly property real u_flow: orb.flow
            readonly property real u_level: orb.level
            readonly property real u_swell: orb.swell
            readonly property real u_surge: orb.animate ? orb.swell : 0
            readonly property real u_appear: orb.animate ? orb.appear : 1
            readonly property real u_think: orb.think
            // One breath takes 3.4 seconds.
            readonly property real u_breath: 0.5 - 0.5 * Math.cos(orb.breathing / 3.4 * 2 * Math.PI)
            readonly property real u_warm: orb.warm
            readonly property real u_done: orb.done
            readonly property real u_fail: orb.fail
            readonly property real u_radius: orb.sphereRatio
            readonly property real u_pixel: 2 / Math.max(1, width * Screen.devicePixelRatio)
            // A colourful accent tints the light; a grey one would drain it.
            readonly property vector4d u_accent: Qt.vector4d(Theme.accent.r, Theme.accent.g, Theme.accent.b,
                Theme.accent.hslSaturation > 0.3 ? 0.28 : 0)
            fragmentShader: Qt.resolvedUrl("../Shaders/voice_orb.frag.qsb")
        }
    }
}
