pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// Ask Cybex's orb, alive: dictation's light (Common/VoiceOrb.qml), which
// follows the voice while listening, draws in while thinking, turns green for
// a moment when an answer is there and red when there is none. It is one orb
// for the whole panel: it travels from the head to the middle of the panel
// when you talk, and back.
//
// It moves only while it says something. With nothing going on it comes to
// rest after a while, and stands still from the start with reduced motion.
// Without the effects it is the menubar's still picture (AssistantOrb.qml).
Item {
    id: root

    // "ready", "listening", "thinking", "waiting" or "failed".
    property string mood: "ready"
    property real peak: 0
    // On screen, and the panel in its place.
    property bool live: visible
    readonly property real thought: mood === "thinking" ? 1 : 0
    readonly property real failure: mood === "failed" ? 1 : 0
    // How fast its clock runs: it slows down before it stops.
    property real pace: 1
    property bool awake: true
    readonly property bool moving: orb.glassActive && live && awake && (!Theme.reducedMotion || mood === "listening")

    height: width

    // An answer has come.
    function glow() {
        if (moving)
            orb.done = 1;
        wake();
    }

    function wake() {
        awake = true;
        pace = 1;
        quiet.restart();
    }

    function settle() {
        orb.think = thought;
        orb.fail = failure;
        orb.done = 0;
    }

    onMoodChanged: {
        if (mood === "listening")
            orb.resetVoice();
        wake();
        if (!moving)
            settle();
    }
    onLiveChanged: if (live) start()
    Component.onCompleted: start()

    // It starts in the colours of the still pictures.
    function start() {
        orb.time = 1.3;
        orb.flow = 5.91;
        orb.breathing = 0;
        orb.resetVoice();
        settle();
        wake();
    }

    function advance(seconds) {
        const near = 1 - Math.exp(-seconds * 5);
        orb.think += (thought - orb.think) * near;
        orb.fail += (failure - orb.fail) * near;
        orb.done = orb.done < 0.01 ? 0 : orb.done * Math.exp(-seconds * 1.1);
        if (!quiet.running && mood !== "listening" && mood !== "thinking") {
            pace = Math.max(0, pace - seconds / 2);
            if (pace === 0)
                awake = false;
        }
        orb.advance(seconds * pace, mood === "listening" ? peak : 0);
    }

    Timer {
        id: quiet
        interval: Theme.seconds(12)
    }

    VoiceOrb {
        id: orb
        anchors.centerIn: parent
        width: root.width / sphereRatio
        height: width

        // Speech is followed on every frame; the rest is slow enough for
        // half as many, and the glass behind the panel is drawn again on each.
        FrameAnimation {
            running: root.moving && root.mood === "listening"
            onTriggered: root.advance(Math.min(frameTime, 0.05))
        }

        Timer {
            interval: 33
            repeat: true
            running: root.moving && root.mood !== "listening"
            onTriggered: root.advance(interval / 1000)
        }
    }

    AssistantOrb {
        anchors.centerIn: parent
        width: root.width
        height: root.height
        visible: !orb.glassActive
        mode: root.mood === "thinking" ? AssistantOrb.Thinking
            : root.mood === "listening" ? AssistantOrb.Listening : AssistantOrb.Ready
    }
}
