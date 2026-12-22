pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import "OverviewHelpers.js" as OverviewHelpers

// The window overview's lifecycle (OverviewWindow.qml, Super+Tab, the
// `overview` IPC target and the touchpad's three-finger swipe up). The output
// is captured when it opens, so the overview never jumps to another screen
// while it is up.
//
// Hyprland fills HyprlandToplevel.lastIpcObject — the window geometry the
// overview scales into its tiles — only when the toplevel list is refreshed,
// and Quickshell refreshes it on its own only at start. Opening asks for a
// fresh read; the view asks again as windows open, close or move while it is
// up, and never otherwise.
//
// Choosing a window closes the overview at once — the keyboard and pointer
// go straight back to the desktop — while its preview glides onto the
// window's real place for Theme.overviewDuration. `gliding` keeps the
// surface mapped (and click-through) for that moment; the timer is a
// backstop so a lost view can never hold the surface up.
Singleton {
    id: root

    property bool open: false
    property var screen: null
    property bool gliding: false

    function beginGlide(duration) {
        gliding = duration > 0;
        if (gliding) {
            glideGuard.interval = duration + 150;
            glideGuard.restart();
        }
    }

    function endGlide() {
        gliding = false;
        glideGuard.stop();
    }

    Timer {
        id: glideGuard
        onTriggered: root.gliding = false
    }

    function show(targetScreen) {
        if (open)
            return;
        prepare(targetScreen);
        open = true;
    }

    function prepare(targetScreen) {
        Popouts.close();
        Launcher.close();
        Session.closeKeys();
        screen = targetScreen ?? Screens.focused;
        Hyprland.refreshToplevels();
        Hyprland.refreshWorkspaces();
        endGlide();
    }

    function close() {
        open = false;
    }

    function toggle(targetScreen) {
        if (open)
            close();
        else
            show(targetScreen);
    }

    // ---- three fingers on the touchpad ---------------------------------------
    // Up opens the overview and down closes it, and it goes with them: every
    // window is as far on its way as the fingers are. When they let go it
    // finishes what they began, with the speed they had, or goes back. Until
    // then it takes no key and no click. desktop/hypr/input.lua says what they
    // do. Reduce motion only opens or closes it, once they have let go.
    //
    // From the first movement until it has come to rest.
    property bool swiping: false
    // 0 closed, 1 open.
    readonly property alias reach: swipe.value
    property bool held: false
    property string swipeWay: ""
    property real swipeBase: 0
    property real swipeTravel: 0
    property real swipeSpeed: 0
    property double swipeTime: 0

    Spring {
        id: swipe
        length: Theme.calm
        near: 0.001
        onMovingChanged: if (!moving && !root.held) root.swiping = false
    }
    // Opened or closed by something else before it had come to rest.
    onOpenChanged: if (swiping && !held) swipe.to = open ? 1 : 0

    function swipeStart(way) {
        swipeWay = way;
        held = false;
        if (Theme.reducedMotion || gliding)
            return;
        if (swiping) {
            // Caught again before it had come to rest.
            swipeBase = swipe.value;
        } else if (way === "up" && !open) {
            prepare();
            swipeBase = 0;
        } else if (way === "down" && open) {
            swipeBase = 1;
        } else {
            return;
        }
        held = true;
        swiping = true;
        swipe.halt();
        swipe.value = swipeBase;
        swipeTravel = 0;
        swipeSpeed = 0;
        swipeTime = 0;
        swipeGuard.restart();
    }

    function swipeMove(up, time) {
        if (!held)
            return;
        swipeTravel += up;
        swipeSpeed = OverviewHelpers.swipeSpeed(swipeSpeed, up, swipeTime > 0 ? time - swipeTime : 0);
        swipeTime = time;
        swipe.value = OverviewHelpers.swipeReach(swipeBase, swipeTravel);
        swipeGuard.restart();
    }

    function swipeEnd(cancelled, time) {
        swipeGuard.stop();
        const way = swipeWay;
        swipeWay = "";
        if (!held) {
            // Nothing followed them: the swipe is a switch, as a key is.
            if (cancelled)
                return;
            if (way === "up")
                toggle();
            else if (way === "down")
                close();
            return;
        }
        held = false;
        // Fingers that rested before they let go have no speed left.
        const speed = cancelled || time - swipeTime > 80 ? 0 : swipeSpeed;
        const opens = cancelled ? open : OverviewHelpers.swipeOpens(swipe.value, speed, way === "down");
        swipe.to = opens ? 1 : 0;
        swipe.release(swipe.value, speed);
        open = opens;
        if (!swipe.moving)
            swiping = false;
    }

    // A touchpad that goes away never lets go.
    Timer {
        id: swipeGuard
        interval: 4000
        onTriggered: root.swipeEnd(true, 0)
    }

    Connections {
        target: Hyprland

        function onRawEvent(event) {
            if (event.name !== "custom" || !event.data.startsWith("cybexos-overview "))
                return;
            const [, what, moved, time] = event.data.split(" ");
            if (what === "up" || what === "down")
                root.swipeStart(what);
            else if (what === "move")
                root.swipeMove(-Number(moved) || 0, Number(time) || 0);
            else
                root.swipeEnd(what !== "end", Number(moved) || 0);
        }
    }
}
