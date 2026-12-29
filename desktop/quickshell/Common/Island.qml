pragma Singleton
import QtQuick
import Quickshell

// What the clock's island (Bar/ClockIsland.qml) takes over from windows of
// their own: messages, the volume and the brightness. It can only do that
// where it is in view. A fullscreen app and the welcome guide lie over it, and
// there the corner messages and the level at the screen's edge still show.
Singleton {
    id: root

    readonly property bool active: Settings.barStyle === "island"

    function inView(screenName) {
        return active && Screens.byName(screenName) !== null
            && Notifs.fullscreenOutputs.indexOf(screenName) < 0
            && !(Welcome.open && !Welcome.aside && Welcome.screenName === screenName);
    }

    // The screen to ask something on: the one in use, or else any with the
    // island in view. "" when there is none.
    function place() {
        const screens = [Screens.focused].concat(Quickshell.screens).filter(screen => screen && inView(screen.name));
        return screens.length ? screens[0].name : "";
    }

    function showsNotices(screenName) {
        return Settings.islandNotices && inView(screenName);
    }

    // With a page open the level shows where it did before: the page would
    // otherwise move down and up again under the pointer.
    function showsLevels(screenName) {
        return Settings.islandLevels && inView(screenName)
            && !(Popouts.open && Popouts.hostScreenName === screenName);
    }
}
