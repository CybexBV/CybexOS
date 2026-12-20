pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/Format.js" as Format

// The ribbon means the microphone is open. No animation or frame timer
// survives release. A static trace also works on software-rendered desktops.
Item {
    id: root
    objectName: "assistantRibbon"
    required property real level
    required property bool running
    readonly property bool gpuReady: GraphicsInfo.api !== GraphicsInfo.Software
        && GraphicsInfo.api !== GraphicsInfo.Unknown
    readonly property bool live: running && visible && !Activity.idle
    readonly property bool animate: live && !Theme.reducedMotion
    readonly property bool silkActive: animate && gpuReady
    property real energy: animate ? 0.22 + 0.78 * Math.sqrt(Format.clamp01(level)) : 0.52
    Behavior on energy {
        enabled: root.animate
        NumberAnimation { duration: 85; easing.type: Easing.OutCubic }
    }

    Loader {
        anchors.fill: parent
        active: root.silkActive
        sourceComponent: ShaderEffect {
            id: wave
            readonly property vector2d u_size: Qt.vector2d(width, height)
            property real u_time: 0.0
            readonly property real u_level: root.energy
            readonly property real u_dark: Theme.dark ? 1.0 : 0.0
            readonly property real u_glow: Theme.opticalEffects ? 1.0 : 0.0
            fragmentShader: Qt.resolvedUrl("../Shaders/ask_wave.frag.qsb")

            UniformAnimator {
                target: wave
                uniform: "u_time"
                from: 0
                to: 6.2831853
                duration: 10000
                loops: Animation.Infinite
                running: root.silkActive
            }
        }
    }

    Loader {
        anchors.fill: parent
        active: root.live && !root.silkActive
        sourceComponent: Canvas {
            id: trace
            property real phase: 0.28
            readonly property color ink: Theme.dark ? "#71cdff" : "#1266d8"
            onInkChanged: requestPaint()
            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
            onPaint: {
                const ctx = getContext("2d");
                ctx.clearRect(0, 0, width, height);
                ctx.strokeStyle = ink;
                ctx.lineWidth = 1.2;
                for (let i = 0; i < 7; ++i) {
                    const t = i / 6;
                    ctx.globalAlpha = i % 3 === 0 ? 0.85 : 0.3;
                    ctx.beginPath();
                    for (let j = 0; j <= 128; ++j) {
                        const x = j / 128 - 0.5;
                        const a = Math.sin(27 * x - 4 * phase);
                        const b = Math.sin(34 * x + 3 * phase + 1.6) * 0.8;
                        const c = Math.sin(22 * x - 3 * phase + 3.5) * 0.68;
                        const y = a * (1-t) * (1-t) + 2 * b * (1-t) * t + c * t * t;
                        ctx.lineTo(j * width / 128, height * (0.5 + y * (0.035 + 0.37 * root.energy) * Math.exp(-40 * x * x)));
                    }
                    ctx.stroke();
                }
            }

            Timer {
                interval: 50
                running: root.animate && trace.visible
                repeat: true
                onTriggered: {
                    trace.phase = (trace.phase + Math.PI / 100) % (2 * Math.PI);
                    trace.requestPaint();
                }
            }
        }
    }
}
