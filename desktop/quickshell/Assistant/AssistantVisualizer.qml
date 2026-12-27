pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// Only the open panel moves. While listening, the same light as dictation
// follows speech. While thinking, it stays violet and slowly brightens.
Item {
    id: root

    property bool thinking: false
    property real peak: 0

    width: Theme.scaled(thinking ? 27 : 68)
    height: width

    VoiceOrb {
        id: orb
        anchors.centerIn: parent
        width: root.width * 2
        height: width
        sphereRatio: 0.5
        think: root.thinking ? 1 : 0

        FrameAnimation {
            running: orb.glassActive
            onRunningChanged: {
                if (running) {
                    // Start each turn in the colours of the still frames.
                    orb.time = root.thinking ? 5.5 : 1.3;
                    orb.flow = root.thinking ? 6.9 : 5.91;
                    orb.breathing = 0;
                    orb.resetVoice();
                }
            }
            onTriggered: {
                const seconds = Math.min(frameTime, 0.05);
                if (root.thinking)
                    orb.breathing += seconds;
                else
                    orb.advance(seconds, root.peak);
            }
        }
    }

    AssistantOrb {
        anchors.fill: parent
        visible: !orb.glassActive
        mode: root.thinking ? AssistantOrb.Thinking : AssistantOrb.Listening
    }
}
