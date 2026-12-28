import QtQuick

// A panel, the launcher or another surface coming in and going away: it fades
// while it settles over its last few pixels, from a hair smaller than it is.
//
// All of it runs on the render thread, in step with the screen, so it stays
// smooth while the surface's own content is still being put together. In
// return `mover` and `grower` hold their new values only once a movement has
// ended: bind nothing to them that has to follow it.
Item {
    id: root

    // Moved and faded, and inside it the item that grows about its own
    // transform origin. Neither may have a binding on what is moved here.
    required property Item mover
    required property Item grower
    // Where it comes from, in pixels from its place, and how large it starts.
    property real travel: 0
    property real smallest: 1

    property int openLength: Theme.popoutOpenDuration
    property int closeLength: Theme.popoutCloseDuration
    property int fadeInLength: Theme.popoutFadeInDuration
    property int fadeOutLength: Theme.popoutFadeOutDuration
    property var enterCurve: Theme.popoutEnterCurve
    property var exitCurve: Theme.popoutExitCurve

    // In its place, or on its way there.
    property bool inward: false
    // Anything of it still to be seen.
    readonly property bool present: inward || leaving.running || mover.opacity > 0.001

    // Away, ready to come in.
    function rest() {
        entering.stop();
        leaving.stop();
        inward = false;
        mover.y = travel;
        mover.opacity = 0;
        grower.scale = smallest;
    }

    // In its place at once, as when it was there all along.
    function place() {
        entering.stop();
        leaving.stop();
        inward = true;
        mover.y = 0;
        mover.opacity = 1;
        grower.scale = 1;
    }

    function open() {
        if (inward)
            return;
        inward = true;
        turn(leaving, entering);
    }

    function close() {
        if (!inward)
            return;
        // Under way first: `present` must not be false in between, or whoever
        // shows this lets go of it in the middle of here.
        turn(entering, leaving);
        inward = false;
    }

    // The next movement goes on from where the last one was on screen. One
    // that is stopped before its first frame hands back zeroes, which no
    // surface is ever scaled to.
    property var start: ({ y: 0, opacity: 0, scale: 1 })

    function turn(from, to) {
        from.stop();
        if (grower.scale < smallest / 2) {
            mover.y = start.y;
            mover.opacity = start.opacity;
            grower.scale = start.scale;
        }
        start = { y: mover.y, opacity: mover.opacity, scale: grower.scale };
        to.start();
    }

    // A window that isn't drawn, behind the lock screen or on a display that
    // is off, moves nothing: it still has to go.
    Timer {
        interval: Math.max(root.closeLength, root.fadeOutLength) + Theme.steady
        running: leaving.running
        onTriggered: root.rest()
    }

    ParallelAnimation {
        id: entering

        YAnimator {
            target: root.mover
            to: 0
            duration: root.openLength
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.enterCurve
        }
        ScaleAnimator {
            target: root.grower
            to: 1
            duration: root.openLength
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.enterCurve
        }
        OpacityAnimator {
            target: root.mover
            to: 1
            duration: root.fadeInLength
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.easeOutCurve
        }
    }

    ParallelAnimation {
        id: leaving

        YAnimator {
            target: root.mover
            to: root.travel
            duration: root.closeLength
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.exitCurve
        }
        ScaleAnimator {
            target: root.grower
            to: root.smallest
            duration: root.closeLength
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.exitCurve
        }
        OpacityAnimator {
            target: root.mover
            to: 0
            duration: root.fadeOutLength
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.easeInCurve
        }
    }
}
