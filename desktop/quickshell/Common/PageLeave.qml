import QtQuick

// The page PageEnter replaces: gone in a moment, a few pixels the other way.
// `left` tells its owner it can hide it; the page is then back at rest.
ParallelAnimation {
    id: root

    required property Item page
    required property Translate shift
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
        shift.x = 0;
        page.opacity = 1;
        left();
    }

    onFinished: settle()

    NumberAnimation {
        target: root.shift
        property: "x"
        to: -Theme.pageLeaveTravel * root.direction
        duration: Theme.pageLeaveDuration
        easing.type: Easing.InQuad
    }
    NumberAnimation {
        target: root.page
        property: "opacity"
        to: 0
        duration: Theme.pageLeaveDuration
        easing.type: Easing.InQuad
    }
}
