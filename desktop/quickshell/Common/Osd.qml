pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Services.Pipewire
import "AudioHelpers.js" as AudioHelpers
import "OsdHelpers.js" as OsdHelpers
import "PanelRegistryData.js" as PanelRegistry
import "StatusHelpers.js" as StatusHelpers

// The on-screen indicators (OsdWindow.qml): what a key just did. There is one
// at a time; the next key's takes its place where it is, and every change
// keeps it a little longer.
//
// Levels: "volume", "brightness", "keyboard" (the light behind the keys) and
// "player", one app's own volume. Words: "microphone", "caps", "layout" and
// "track".
Singleton {
    id: root

    property string kind: "volume"
    // Held by the pointer, it stays until it is let go.
    property bool held: false
    onHeldChanged: linger.restart()
    readonly property bool active: linger.running || held
    readonly property bool level: kind === "volume" || kind === "brightness" || kind === "keyboard"
        || kind === "player"

    // A local handle rather than reading Audio.sink at each site: the
    // onSinkChanged handler below is what re-arms the settle grace, and a
    // change handler needs a property on this object to hang off.
    readonly property var sink: Audio.sink
    readonly property var source: Audio.source

    // Pipewire replays volume and mute while a device binds at session
    // start, and again whenever the default one changes; neither is a
    // key press, so changes only count once it has settled.
    property bool settled: false
    property bool sourceSettled: false

    Timer {
        id: grace
        interval: 1500
        running: true
        onTriggered: root.settled = true
    }

    Timer {
        id: sourceGrace
        interval: 1500
        running: true
        onTriggered: root.sourceSettled = true
    }

    onSinkChanged: {
        settled = false;
        grace.restart();
    }

    onSourceChanged: {
        sourceSettled = false;
        sourceGrace.restart();
    }

    Connections {
        target: root.sink && root.sink.audio ? root.sink.audio : null

        function onVolumeChanged() {
            root.show("volume");
        }

        function onMutedChanged() {
            root.show("volume");
        }
    }

    Connections {
        target: root.source && root.source.audio ? root.source.audio : null

        function onMutedChanged() {
            if (root.sourceSettled)
                root.show("microphone");
        }
    }

    Connections {
        target: KeyboardLight

        function onChangedByKeys() {
            root.show("keyboard");
        }
    }

    // The Control Center carries the same faders and says what plays; the
    // indicator would only double them underneath while it is on screen.
    readonly property bool suppressed: Popouts.open
        && (PanelRegistry.byName(Popouts.currentName) || {}).source === PanelRegistry.DRAWER_SOURCE
    readonly property bool playerSuppressed: suppressed || (Popouts.open && Popouts.currentName === "media")

    // The media panel carries the player's own fader.
    function showPlayer() {
        if (!(Popouts.open && Popouts.currentName === "media"))
            present("player");
    }

    function show(k) {
        if (!settled || suppressed)
            return;
        present(k);
    }

    function present(k) {
        kind = k;
        // Words take longer to read than a level takes to see.
        linger.interval = level ? 1400 : 2000;
        linger.restart();
    }

    // The level is at one end of its range and was pushed further: +1 at the
    // top, -1 at the bottom. The indicator shows and gives a little.
    signal atLimit(int direction)

    function pushVolume(direction) {
        const audio = sink && sink.audio ? sink.audio : null;
        if (!audio || (direction > 0 ? audio.volume < 0.995 : audio.volume > 0.005))
            return;
        show("volume");
        if (active)
            atLimit(direction);
    }

    // The keys, from desktop/hypr/bindings.lua, and the layout, from Hyprland.
    Connections {
        target: Hyprland

        function onRawEvent(event) {
            if (event.name === "activelayout") {
                root.layoutAsked = true;
                boardRead.ask();
                return;
            }
            if (event.name !== "custom")
                return;
            if (event.data === "cybexos-volume-up")
                root.pushVolume(1);
            else if (event.data === "cybexos-volume-down")
                root.pushVolume(-1);
            else if (event.data === "cybexos-media-key")
                root.mediaKey();
            else if (event.data === "cybexos-caps-lock") {
                root.capsAsked = true;
                boardRead.ask();
            }
        }
    }

    // brightness-control pings this over IPC after brightnessctl runs:
    // sysfs backlight writes emit nothing watchable, and the % label
    // needs a fresh read anyway.
    function brightnessChanged() {
        SysInfo.refreshBrightness();
        show("brightness");
    }

    function keyboardLightChanged() {
        KeyboardLight.refresh();
        show("keyboard");
    }

    // ---- who can hear the microphone ------------------------------------------
    // Asked only while that indicator is up: a stream says whose it is once it
    // is tracked.
    readonly property var listeners: active && kind === "microphone" && !Audio.sourceMuted
        ? AudioHelpers.listeningStreams(Pipewire.nodes ? Pipewire.nodes.values : []) : []
    readonly property string listener: AudioHelpers.listenerLabel(listeners[0])

    PwObjectTracker {
        objects: root.listeners
    }

    // ---- Caps Lock and the layout ----------------------------------------------
    property bool capsOn: false
    property var board: null
    // Each keyboard's layout as it was last seen.
    property var lastLayouts: ({})
    property var layoutNames: ({})
    readonly property var layoutChoices: OsdHelpers.layoutChoices(board, layoutNames)
    property bool capsAsked: false
    property bool layoutAsked: false

    function boardSeen(seen) {
        const next = OsdHelpers.keyboard(seen);
        const caps = capsAsked, layout = layoutAsked;
        capsAsked = false;
        layoutAsked = false;
        if (!next)
            return;
        const switched = layout && OsdHelpers.layoutSwitched(next, lastLayouts);
        lastLayouts = Object.assign({}, lastLayouts, { [next.name]: next.index });
        board = next;
        if (caps) {
            capsOn = next.caps;
            show("caps");
        }
        if (!switched)
            return;
        const missing = next.layouts.map(OsdHelpers.layoutKey).filter(key => !layoutNames[key]);
        if (missing.length > 0 && !namesRead.running) {
            namesRead.command = ["python3", Quickshell.shellDir + "/scripts/keyboard-names.py"].concat(missing);
            namesRead.running = true;
        } else {
            show("layout");
        }
    }

    CommandRequest {
        id: boardRead
        // Several keyboards change layout together, one event each.
        property bool again: false

        function ask() {
            if (running) {
                again = true;
                return;
            }
            running = true;
        }

        command: ["hyprctl", "devices", "-j"]
        timeoutMs: 2000
        onCompleted: (code, body) => {
            if (again) {
                again = false;
                Qt.callLater(ask);
                return;
            }
            let seen = null;
            try {
                seen = code === 0 ? JSON.parse(body) : null;
            } catch (error) {
            }
            root.boardSeen(seen);
        }
    }

    CommandRequest {
        id: namesRead
        timeoutMs: 4000
        onCompleted: (code, body) => {
            try {
                if (code === 0)
                    root.layoutNames = Object.assign({}, root.layoutNames, JSON.parse(body));
            } catch (error) {
            }
            root.show("layout");
        }
    }

    // ---- the media keys -------------------------------------------------------
    // playerctl answers the key; the player says what came of it a moment
    // later. What it was playing is shown if nothing does.
    property var track: null
    property bool watching: false
    property var playersBefore: null
    readonly property var playersNow: watching ? StatusHelpers.listedPlayers(Media.players)
        .map(player => ({ key: StatusHelpers.playerKey(player), playing: player.isPlaying === true,
            state: [player.trackTitle, player.trackArtist, player.isPlaying].join("\n") })) : []

    function mediaKey() {
        playersBefore = null;
        watching = true;
        playersBefore = playersNow;
        watch.restart();
        answer.restart();
    }

    onPlayersNowChanged: {
        const changed = watching && playersBefore ? OsdHelpers.changedPlayer(playersBefore, playersNow) : null;
        if (changed)
            showTrack(Media.players.find(player => StatusHelpers.playerKey(player) === changed.key) ?? null);
    }

    function showTrack(player) {
        answer.stop();
        track = player;
        if (track && track.trackTitle && !playerSuppressed)
            present("track");
    }

    Timer {
        id: answer
        interval: 500
        onTriggered: root.showTrack(Media.player)
    }

    // A slow player may still change its song after its state.
    Timer {
        id: watch
        interval: 3000
        onTriggered: root.watching = false
    }

    Timer {
        id: linger
        interval: 1400
    }
}
