import QtQuick

// A page arriving: it slides its last few pixels in from the side the person
// is heading for, under a short fade. PageLeave is the page it replaces.
// Reduced motion shows the page at once.
//
// It runs on the render thread, so a page that still fetches what it shows
// slides in smoothly; `page` must have no binding on its x or opacity.
SequentialAnimation {
    id: root

    required property Item page
    // 1 comes in from the right (further, deeper), -1 from the left (back).
    property int direction: 1
    // How long the page before it gets to itself.
    property int wait: 60

    function play(way) {
        stop();
        if (Theme.reducedMotion || !way) {
            page.x = 0;
            page.opacity = 1;
            return;
        }
        direction = way;
        page.opacity = 0;
        page.x = Theme.pageEnterTravel * way;
        start();
    }

    PauseAnimation { duration: root.wait }
    ParallelAnimation {
        XAnimator {
            target: root.page
            from: Theme.pageEnterTravel * root.direction
            to: 0
            duration: Theme.pageEnterDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.easeOutCurve
        }
        OpacityAnimator {
            target: root.page
            from: 0
            to: 1
            duration: Theme.popoutContentFadeDuration
            easing.type: Easing.OutCubic
        }
    }
}
