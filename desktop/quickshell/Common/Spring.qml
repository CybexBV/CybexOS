import QtQuick
import "SpringHelpers.js" as SpringHelpers

// A number that goes to its place as a mark on a spring does. It keeps the
// speed it has when that place changes halfway, so going on quickly or turning
// back never jolts, which an animation with a fixed curve does each time it
// starts again:
//
//     Spring { id: left; to: root.markLeft }
//     Rectangle { x: left.value }
//
// Qt's own SpringAnimation moves at most 62 times a second; this one moves
// with every frame the screen shows. At rest it does nothing.
QtObject {
    id: root

    property real to: 0
    // How long it takes to arrive: one of the shell's lengths (Theme.qml).
    property int length: Theme.steady
    // False: the value is simply where it belongs.
    property bool live: true
    // Nearer than this it has arrived.
    property real near: 0.1

    property real value: 0
    // What it moves in a second.
    property real speed: 0
    readonly property bool moving: clock.running
    property bool made: false

    function jump() {
        clock.stop();
        speed = 0;
        value = to;
    }

    // Stays where it is: something else has taken hold of what it moves.
    function halt() {
        clock.stop();
        speed = 0;
    }

    // Goes on from here at this speed, as when a finger lets go of it.
    function release(from, atSpeed) {
        value = from;
        speed = atSpeed;
        follow();
    }

    function follow() {
        if (!made || !live || Theme.reducedMotion)
            jump();
        else if (value !== to || speed !== 0)
            clock.start();
    }

    onToChanged: follow()
    onLiveChanged: if (!live) jump()
    Component.onCompleted: {
        made = true;
        jump();
    }

    property FrameAnimation clock: FrameAnimation {
        onTriggered: {
            const next = SpringHelpers.step(root.value - root.to, root.speed, root.length, frameTime);
            if (Math.abs(next.gap) < root.near && Math.abs(next.speed) < root.near * 30) {
                root.jump();
            } else {
                root.speed = next.speed;
                root.value = root.to + next.gap;
            }
        }
    }
}
