import QtQuick
import QtQuick.Shapes
import ".."
import "../../Common"

// Ask Cybex opens on this output. The clock reports background work.
// Drawn as a bespoke three-strand harmonic silk wave echoing ask_wave.frag:
// crisp vector curves at 0 fps when idle, gently breathing while the assistant
// is actively listening or working.
BarModule {
    id: root

    moduleId: "assistant"

    BarChip {
        id: button

        readonly property bool lit: Assistant.present || Assistant.unread
            || Assistant.busy || Assistant.waiting
        readonly property bool activeWave: (Assistant.busy || Assistant.listening)
            && visible && !Theme.reducedMotion

        host: root.host
        isle: root.isle
        anchorItem: root.groupAnchor ?? button
        hPadding: 5
        radius: height / 2
        tooltip: Assistant.waiting ? I18n.tr("The assistant needs your answer")
            : Assistant.busy ? I18n.tr("The assistant is working")
            : Assistant.unread ? I18n.tr("The assistant has replied")
            : Assistant.present ? I18n.tr("Hide the assistant")
            : I18n.tr("Ask Cybex")
        tooltipAlign: 1
        Accessible.role: Accessible.Button
        Accessible.name: I18n.tr("Ask Cybex")
        onClicked: Assistant.toggleShown(root.host ? root.host.outputName : "")

        Item {
            id: emblem

            readonly property real w: Theme.scaled(22, Theme.typeScale)
            readonly property real h: Theme.scaled(16, Theme.typeScale)
            readonly property color edgeInk: Theme.barAccent
            readonly property color coreInk: button.hovered || button.lit
                ? Theme.barTextHi
                : (Theme.barLightForeground ? "#b8ecff" : Theme.barAccent)
            property real breath: 1.0

            anchors.verticalCenter: parent.verticalCenter
            width: w
            height: h

            SequentialAnimation on breath {
                running: button.activeWave
                loops: Animation.Infinite
                onRunningChanged: if (!running) emblem.breath = 1.0
                NumberAnimation { to: 1.18; duration: Theme.turn; easing.type: Easing.InOutSine }
                NumberAnimation { to: 0.82; duration: Theme.turn; easing.type: Easing.InOutSine }
            }

            // Whisper-soft cyan aura right behind the silk crossover (no button
            // frame — pure optical glow from the filaments themselves).
            Rectangle {
                visible: Theme.opticalEffects
                anchors.centerIn: parent
                width: parent.width * 0.72
                height: parent.height * 0.56
                radius: height / 2
                color: Theme.barAccentGlow
                opacity: button.activeWave ? 0.34 * emblem.breath
                    : button.hovered || button.lit ? 0.28 : 0.14

                Behavior on opacity {
                    NumberAnimation { duration: Theme.chipFadeDuration }
                }
            }

            Shape {
                id: waveShape
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer

                // Scale coordinates from our 22x16 design grid to scaled emblem size.
                readonly property real sx: width / 22.0
                readonly property real sy: height / 16.0

                // Strand 3: gossamer inner filament bridging the interference core.
                ShapePath {
                    fillColor: "transparent"
                    strokeColor: Qt.rgba(emblem.edgeInk.r, emblem.edgeInk.g, emblem.edgeInk.b,
                        button.hovered || button.lit ? 0.55 : 0.38)
                    strokeWidth: 1.0
                    capStyle: ShapePath.RoundCap
                    startX: 1.2 * waveShape.sx; startY: 8.0 * waveShape.sy

                    PathCubic {
                        control1X: 5.2 * waveShape.sx; control1Y: 8.0 * waveShape.sy
                        control2X: 7.0 * waveShape.sx; control2Y: (8.0 - 2.6 * emblem.breath) * waveShape.sy
                        x: 11.0 * waveShape.sx; y: 8.0 * waveShape.sy
                    }
                    PathCubic {
                        control1X: 15.0 * waveShape.sx; control1Y: (8.0 + 2.6 * emblem.breath) * waveShape.sy
                        control2X: 16.8 * waveShape.sx; control2Y: 8.0 * waveShape.sy
                        x: 20.8 * waveShape.sx; y: 8.0 * waveShape.sy
                    }
                }

                // Strand 2: counter-phase harmonic ribbon crossing the center.
                ShapePath {
                    fillColor: "transparent"
                    strokeColor: Qt.rgba(emblem.edgeInk.r, emblem.edgeInk.g, emblem.edgeInk.b,
                        button.hovered || button.lit ? 0.85 : 0.68)
                    strokeWidth: 1.25
                    capStyle: ShapePath.RoundCap
                    startX: 1.2 * waveShape.sx; startY: 8.0 * waveShape.sy

                    PathCubic {
                        control1X: 4.4 * waveShape.sx; control1Y: 8.0 * waveShape.sy
                        control2X: 5.4 * waveShape.sx; control2Y: (8.0 + 4.4 * emblem.breath) * waveShape.sy
                        x: 8.2 * waveShape.sx; y: (8.0 + 4.4 * emblem.breath) * waveShape.sy
                    }
                    PathCubic {
                        control1X: 10.0 * waveShape.sx; control1Y: (8.0 + 4.4 * emblem.breath) * waveShape.sy
                        control2X: 10.4 * waveShape.sx; control2Y: (8.0 + 1.6 * emblem.breath) * waveShape.sy
                        x: 11.0 * waveShape.sx; y: 8.0 * waveShape.sy
                    }
                    PathCubic {
                        control1X: 11.6 * waveShape.sx; control1Y: (8.0 - 1.6 * emblem.breath) * waveShape.sy
                        control2X: 12.0 * waveShape.sx; control2Y: (8.0 - 4.4 * emblem.breath) * waveShape.sy
                        x: 13.8 * waveShape.sx; y: (8.0 - 4.4 * emblem.breath) * waveShape.sy
                    }
                    PathCubic {
                        control1X: 16.6 * waveShape.sx; control1Y: (8.0 - 4.4 * emblem.breath) * waveShape.sy
                        control2X: 17.6 * waveShape.sx; control2Y: 8.0 * waveShape.sy
                        x: 20.8 * waveShape.sx; y: 8.0 * waveShape.sy
                    }
                }

                // Strand 1: primary luminous silk wave peaking across the center.
                ShapePath {
                    fillColor: "transparent"
                    strokeColor: emblem.coreInk
                    strokeWidth: 1.75
                    capStyle: ShapePath.RoundCap
                    startX: 1.2 * waveShape.sx; startY: 8.0 * waveShape.sy

                    PathCubic {
                        control1X: 4.2 * waveShape.sx; control1Y: 8.0 * waveShape.sy
                        control2X: 5.0 * waveShape.sx; control2Y: (8.0 - 5.6 * emblem.breath) * waveShape.sy
                        x: 7.6 * waveShape.sx; y: (8.0 - 5.6 * emblem.breath) * waveShape.sy
                    }
                    PathCubic {
                        control1X: 9.6 * waveShape.sx; control1Y: (8.0 - 5.6 * emblem.breath) * waveShape.sy
                        control2X: 10.2 * waveShape.sx; control2Y: (8.0 - 2.4 * emblem.breath) * waveShape.sy
                        x: 11.0 * waveShape.sx; y: 8.0 * waveShape.sy
                    }
                    PathCubic {
                        control1X: 11.8 * waveShape.sx; control1Y: (8.0 + 2.4 * emblem.breath) * waveShape.sy
                        control2X: 12.4 * waveShape.sx; control2Y: (8.0 + 5.6 * emblem.breath) * waveShape.sy
                        x: 14.4 * waveShape.sx; y: (8.0 + 5.6 * emblem.breath) * waveShape.sy
                    }
                    PathCubic {
                        control1X: 17.0 * waveShape.sx; control1Y: (8.0 + 5.6 * emblem.breath) * waveShape.sy
                        control2X: 17.8 * waveShape.sx; control2Y: 8.0 * waveShape.sy
                        x: 20.8 * waveShape.sx; y: 8.0 * waveShape.sy
                    }
                }
            }
        }
    }
}
