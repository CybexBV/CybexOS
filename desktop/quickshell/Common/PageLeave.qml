import QtQuick

// The page PageEnter replaces: gone in a moment, a few pixels the other way.
// `left` tells its owner it can hide it; the page is then back at rest.
ParallelAnimation {
    id: root

    required property Item page
    property int direction: 1

    signal left()

    function play(way) {
        stop();
        if (Theme.reducedMotion || !way) {
            settle();
            return;
        }
        direction = way;
        start();
    }

    // Also what a page that is wanted back before it has gone needs.
    function settle() {
        stop();
        page.x = 0;
        page.opacity = 1;
        left();
    }

    onFinished: settle()

    XAnimator {
        target: root.page
        to: -Theme.pageLeaveTravel * root.direction
        duration: Theme.pageLeaveDuration
        easing.type: Easing.InQuad
    }
    OpacityAnimator {
        target: root.page
        to: 0
        duration: Theme.pageLeaveDuration
        easing.type: Easing.InQuad
    }
}
