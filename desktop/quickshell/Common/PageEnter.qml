import QtQuick

// A page arriving: it slides its last few pixels in from the side the person
// is heading for, under a short fade. PageLeave is the page it replaces.
// Reduced motion shows the page at once.
SequentialAnimation {
    id: root

    required property Item page
    // The page's own Translate.
    required property Translate shift
    // 1 comes in from the right (further, deeper), -1 from the left (back).
    property int direction: 1
    // How long the page before it gets to itself.
    property int wait: 60

    function play(way) {
        stop();
        if (Theme.reducedMotion || !way) {
            shift.x = 0;
            page.opacity = 1;
            return;
        }
        direction = way;
        page.opacity = 0;
        shift.x = Theme.pageEnterTravel * way;
        start();
    }

    PauseAnimation { duration: root.wait }
    ParallelAnimation {
        NumberAnimation {
            target: root.shift
            property: "x"
            from: Theme.pageEnterTravel * root.direction
            to: 0
            duration: Theme.pageEnterDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.easeOutCurve
        }
        NumberAnimation {
            target: root.page
            property: "opacity"
            from: 0
            to: 1
            duration: Theme.popoutContentFadeDuration
            easing.type: Easing.OutCubic
        }
    }
}
