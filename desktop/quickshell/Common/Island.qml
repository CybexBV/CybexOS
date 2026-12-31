pragma Singleton
import QtQuick
import Quickshell
import "SettingsHelpers.js" as SettingsHelpers

// What the clock's island (Bar/ClockIsland.qml) takes over from windows of
// their own: messages, the volume and the brightness; and what it says that
// nothing else does (IslandEvents.qml). It can only do that
// where it is in view. A fullscreen app and the welcome guide lie over it, and
// there the corner messages and the level at the screen's edge still show.
Singleton {
    id: root

    readonly property bool active: Settings.barStyle === "island"

    // The Polkit overlay draws the island itself on this output. No part of
    // the conversation or its input belongs to the bar.
    property string authenticationScreen: ""
    function authenticating(screenName) {
        return authenticationScreen !== "" && authenticationScreen === screenName;
    }

    // Use the workspace blue throughout the island. A custom bar can be
    // light while the page is dark, so resolve the two inks independently.
    function blue(background: color): color {
        return SettingsHelpers.ensureContrast(SettingsHelpers.foregroundFor(background.toString()) === "#ffffff"
            ? "#9bccff" : "#14568a", background.toString(), 4.5);
    }
    readonly property color barInk: Settings.highContrast ? Theme.barAccent : blue(Theme.barBg)
    readonly property color ink: Settings.highContrast ? Theme.accentText : blue(Theme.popoutBg)
    readonly property color inkForeground: SettingsHelpers.foregroundFor(ink.toString())

    // A window can have a different ground from the bar. Keep an explicit
    // accent or wallpaper palette, and resolve the Island blue on the app
    // ground for the default black-and-white theme.
    readonly property bool styled: active && !Settings.highContrast
    readonly property bool useBlue: styled && !Theme.paletteActive && Settings.accent === Settings.defaults.accent
    readonly property color appInk: useBlue ? blue(Theme.copyReferenceBg) : Theme.accentText
    readonly property color appAccent: useBlue ? appInk : Theme.accent
    readonly property color onAccent: useBlue ? SettingsHelpers.foregroundFor(appAccent.toString()) : Theme.accentFg
    readonly property color appTint: styled ? Qt.alpha(appInk, 0.15) : Theme.selectedFill
    readonly property color appSurface: Theme.glassActive
        ? Qt.alpha(Theme.background, Theme.dark ? 0.89 : 0.92) : Theme.background

    // The track line and full player share the most recent cover sample.
    readonly property string coverUrl: active && Media.player && !Settings.highContrast
        ? Media.player.trackArtUrl || "" : ""
    property string sampledUrl: ""
    property color sample: "transparent"
    readonly property color coverColor: coverUrl !== "" && coverUrl === sampledUrl ? sample : "transparent"

    function musicInk(background: color): color {
        if (!coverColor.a)
            return blue(background);
        const light = SettingsHelpers.foregroundFor(background.toString()) === "#ffffff";
        return SettingsHelpers.ensureContrast(Qt.hsla(coverColor.hslHue, coverColor.hslSaturation,
            light ? 0.8 : 0.28, 1).toString(), background.toString(), 4.5);
    }
    readonly property color trackInk: Settings.highContrast ? barInk : musicInk(Theme.barBg)
    readonly property color playerInk: Settings.highContrast ? ink : musicInk(Theme.popoutBg)

    function inView(screenName) {
        return active && Screens.byName(screenName) !== null
            && Notifs.fullscreenOutputs.indexOf(screenName) < 0
            && !(Welcome.open && !Welcome.aside && Welcome.screenName === screenName);
    }

    // Keep an editor, swipe or file drag in place. The normal floating
    // feedback remains available while the card has the pointer or keyboard.
    property string busyCardScreen: ""

    // Only the focused screen can show private words. An open page keeps
    // its header and the floating orb remains available over fullscreen apps.
    readonly property string dictationScreen: {
        if (!Dictation.phase || !Screens.focused)
            return "";
        const name = Screens.focused.name;
        return inView(name) && busyCardScreen !== name && !(Popouts.open && Popouts.hostScreenName === name) ? name : "";
    }

    function showsNotices(screenName) {
        return Settings.islandNotices && inView(screenName);
    }

    // The full island when closed, the clock's own space over an open page.
    function showsLevels(screenName) {
        return Settings.islandLevels && inView(screenName) && dictationScreen !== screenName && busyCardScreen !== screenName;
    }

    function showsShots(screenName) {
        return Settings.islandShots && inView(screenName);
    }

    function showsEvents(screenName) {
        return Settings.islandEvents && inView(screenName);
    }

    signal keyboardRequested(string output)
    function keyboard() {
        const name = Screens.focused?.name ?? Quickshell.screens[0]?.name ?? "";
        if (!active)
            Popouts.toggle("notifications", undefined, undefined, name);
        else if (!authenticating(name))
            keyboardRequested(name);
    }

    // Plays one of the things that can happen, without the key, the device or
    // the sender: `cybexos-runtime ipc island play headphones`. For trying out
    // the island and for tests; nothing on the machine changes.
    readonly property var acts: ({
        volume: () => Osd.show("volume"),
        brightness: () => Osd.show("brightness"),
        headphones: () => IslandEvents.tell({ kind: "headphones", glyph: "headphones", text: "WH-1000XM6", note: "74%" }),
        output: () => IslandEvents.tell({ kind: "output", glyph: "speaker", text: Audio.outputName, note: "" }),
        charger: () => IslandEvents.tell(IslandEvents.chargerLine()),
        message: () => Notifs.send({ appName: "Signal", summary: "Sam", body: "Still on for lunch at 12:30?" }),
        // One that takes an answer, which goes nowhere.
        question: () => Notifs.publish({ appName: "Signal", summary: "Sam", body: "Still on for lunch at 12:30?" },
            { hasInlineReply: true, inlineReplyPlaceholder: "", actions: [], transient: false, lastGeneration: false,
                sendInlineReply: () => {}, dismiss: () => {}, expire: () => {} }),
        messages: () => [["Signal", "Sam", "Still on for lunch at 12:30?"], ["Mail", "Invoice 2041", "It is due on Friday."],
            ["Calendar", "Stand-up in 10 minutes", "Room 2"]].forEach(item =>
                Notifs.send({ appName: item[0], summary: item[1], body: item[2] })),
        critical: () => Notifs.send({ appName: "Power", summary: "Battery at 5%", body: "Plug in the charger.", urgency: 2 }),
        reminder: () => Notifs.send({ appName: I18n.tr("Reminder"), summary: "Call the garage", reminder: "demo" }),
        screenshot: () => {
            const last = Shelf.items.find(item => item.from === "shot");
            if (last)
                Shelf.present(last.path);
        }
    })
    function play(what) {
        if (!Object.prototype.hasOwnProperty.call(acts, what))
            return "one of: " + Object.keys(acts).join(", ");
        acts[what]();
        return "ok";
    }
}
