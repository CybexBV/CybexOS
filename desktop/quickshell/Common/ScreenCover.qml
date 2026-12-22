pragma Singleton
import QtQuick
import Quickshell

// What covers the whole screen for a moment, on every output at once
// (ScreenCoverWindow.qml draws it):
//
//   still  a picture of the screen, which melts away once everything behind
//          it has changed between dark and light: the shell, the windows'
//          borders and the apps, which each repaint in their own time
//   dim    the last seconds before an idle lock (hypridle.conf calls it)
//   black  before the apps close at log out, restart and shut down
//          (cybexos-session-action calls it)
//
// The windows are mapped only while one of them shows, so at rest it costs
// nothing. None of them can stay: each has a time limit of its own, and
// black also makes way for a password prompt.
Singleton {
    id: root

    readonly property bool needed: stillPhase !== "" || dimLevel > 0 || blackLevel > 0

    // ---- dark and light ----------------------------------------------------
    // "" | "taking" | "held" | "fading"
    property string stillPhase: ""
    property real stillLevel: 0
    property int stillsWanted: 0
    property int stillsShown: 0
    // Changes in a row whose picture never came. Twice means this renderer or
    // compositor has none to give, and waiting for it would only delay them.
    property int stillsMissed: 0
    property var pendingChange: null

    Binding {
        target: Theme
        property: "covered"
        value: root.stillPhase === "held"
    }

    // Runs `change`, behind a picture of the screen where that is possible.
    function through(change) {
        if (stillPhase !== "" || stillsMissed >= 2 || !Theme.opticalEffects || GameMode.active
                || Quickshell.screens.length === 0) {
            change();
            return;
        }
        pendingChange = change;
        stillsShown = 0;
        stillsWanted = Quickshell.screens.length;
        stillLevel = 1;
        stillPhase = "taking";
        stillLimit.restart();
    }

    // One output's picture has reached the screen.
    function stillShown() {
        if (stillPhase !== "taking")
            return;
        stillsShown++;
        if (stillsShown >= stillsWanted)
            changeBehind();
    }

    function changeBehind() {
        const change = pendingChange;
        const covered = stillsShown > 0;
        stillsMissed = covered ? 0 : stillsMissed + 1;
        pendingChange = null;
        stillLimit.stop();
        stillPhase = covered ? "held" : "";
        if (!covered)
            stillLevel = 0;
        if (change)
            change();
        if (covered) {
            SystemTheme.applySoon();
            holdLimit.restart();
        }
    }

    function melt() {
        if (stillPhase !== "held")
            return;
        holdLimit.stop();
        repaint.stop();
        stillPhase = "fading";
        stillFade.restart();
    }

    // A picture that does not come within this never does; the change then
    // simply happens.
    Timer { id: stillLimit; interval: 800; onTriggered: root.changeBehind() }
    // The apps have been told; this is their time to repaint.
    Timer { id: repaint; interval: 90; onTriggered: root.melt() }
    Timer { id: holdLimit; interval: 800; onTriggered: root.melt() }

    Connections {
        target: SystemTheme
        function onApplied() {
            if (root.stillPhase === "held")
                repaint.restart();
        }
    }

    NumberAnimation {
        id: stillFade
        target: root
        property: "stillLevel"
        to: 0
        duration: Theme.calm
        easing.type: Easing.InOutQuad
        onFinished: root.stillPhase = ""
    }

    // ---- before the idle lock ----------------------------------------------
    // A plain fade that warns, so it stays under Reduce motion.
    property real dimLevel: 0

    function dim(seconds) {
        const length = Math.max(1, Math.min(60, Number(seconds) || 10));
        wakeFade.stop();
        dimFade.duration = length * 1000;
        dimFade.restart();
        dimLimit.interval = (length + 20) * 1000;
        dimLimit.restart();
    }

    function wake() {
        dimLimit.stop();
        dimFade.stop();
        if (dimLevel > 0)
            wakeFade.restart();
    }

    NumberAnimation { id: dimFade; target: root; property: "dimLevel"; to: 1; easing.type: Easing.InOutQuad }
    NumberAnimation { id: wakeFade; target: root; property: "dimLevel"; to: 0; duration: Theme.brief; easing.type: Easing.OutCubic }
    // The lock comes when the dimming ends, and the first input after that
    // lifts it. Should neither happen, the screen comes back by itself.
    Timer { id: dimLimit; onTriggered: root.wake() }

    // ---- before the session ends -------------------------------------------
    property bool black: false
    property real blackLevel: 0

    // Whether the screen now goes black: the caller waits for it only then.
    function goBlack(): bool {
        if (Theme.reducedMotion || GameMode.active)
            return false;
        black = true;
        clearFade.stop();
        blackFade.restart();
        blackLimit.restart();
        return true;
    }

    function clear() {
        black = false;
        blackLimit.stop();
        blackFade.stop();
        if (blackLevel > 0)
            clearFade.restart();
    }

    NumberAnimation { id: blackFade; target: root; property: "blackLevel"; to: 1; duration: Theme.slow; easing.type: Easing.InOutQuad }
    NumberAnimation { id: clearFade; target: root; property: "blackLevel"; to: 0; duration: Theme.steady; easing.type: Easing.OutCubic }
    // Still here: the computer did not restart after all.
    Timer { id: blackLimit; interval: 25000; onTriggered: root.clear() }

    Connections {
        target: NetworkOverlayState
        function onAuthenticationActiveChanged() {
            if (NetworkOverlayState.authenticationActive)
                root.clear();
        }
    }
}
