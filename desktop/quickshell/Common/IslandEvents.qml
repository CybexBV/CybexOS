pragma Singleton
import QtQuick
import Quickshell
import "StatusHelpers.js" as StatusHelpers
import "AudioHelpers.js" as AudioHelpers
import "IslandHelpers.js" as Helpers

// The small news that nothing else tells: headphones that connect, sound that
// goes somewhere else and a charger that goes in. Each is one line in the
// clock's island for a moment (Bar/IslandLine.qml), one after the other.
//
// It says what changed, never what is: whatever is there after logging in is
// how things stand, and so is whatever comes back within a second or so.
Singleton {
    id: root

    // { kind, glyph, text, note }, or null.
    property var line: null
    property var waiting: []

    readonly property bool wanted: Settings.islandEvents && Island.active
    // Devices, the sound server and the battery all arrive after the shell.
    property bool settled: false
    Timer {
        interval: 8000
        running: true
        onTriggered: {
            root.heard = root.hearing;
            root.plugged = Battery.pluggedIn;
            root.settled = true;
        }
    }

    function tell(line) {
        waiting = Helpers.queued(waiting, line);
        next();
    }
    function next() {
        if (line !== null || pause.running || waiting.length === 0)
            return;
        line = waiting[0];
        waiting = waiting.slice(1);
    }

    // A level that shows in the same place goes first; the line keeps its time.
    Timer {
        id: life
        interval: root.line ? Helpers.lasts(root.line.kind) : 0
        running: root.line !== null && !Osd.active
        onTriggered: {
            pause.start();
            root.line = null;
        }
    }
    // The time is back for a moment between two of them.
    Timer {
        id: pause
        interval: Theme.slow
        onTriggered: root.next()
    }

    // A skip replaces the last song immediately, even in a burst. Take a
    // baseline on player selection, and keep it through a pause between
    // tracks. Resuming the same song, seeking and late artwork are silent.
    readonly property var spotify: Island.active && Settings.islandTracks
        && StatusHelpers.spotify(Media.player) ? Media.player : null
    readonly property string song: spotify && Media.playing && spotify.trackTitle
        ? JSON.stringify([spotify.trackTitle, spotify.trackArtist]) : ""
    property var track: null
    property string previousSong: ""
    property string trackScreen: ""
    readonly property bool showingTrack: holdTrack.running && !!spotify && song !== ""

    onSongChanged: {
        if (song)
            tune.restart();
        else
            holdTrack.stop();
    }
    onSpotifyChanged: {
        holdTrack.stop();
        previousSong = "";
        tune.restart();
    }
    Timer {
        id: tune
        // Some players publish artist and title in separate changes.
        interval: 80
        onTriggered: {
            if (!root.spotify || !root.song)
                return;
            const change = root.previousSong !== "" && root.previousSong !== root.song;
            root.previousSong = root.song;
            const output = Screens.focused ? Screens.focused.name : "";
            if (change && Island.inView(output) && !(Popouts.open && Popouts.hostScreenName === output)) {
                root.track = { title: root.spotify.trackTitle, artist: root.spotify.trackArtist };
                root.trackScreen = output;
                holdTrack.restart();
            }
        }
    }
    Timer {
        id: holdTrack
        interval: Helpers.lasts("track")
        onTriggered: root.trackScreen = ""
    }

    // ---- what one hears with ----------------------------------------------
    readonly property var hearing: ({
        phones: BluetoothState.devices.filter(device => device.connected && Helpers.playsSound(device.icon))
            .map(device => ({ id: device.address, name: device.deviceName || device.name || "",
                battery: device.batteryAvailable ? Math.round(device.battery * 100) : -1 })),
        output: Audio.outputSink ? Audio.outputSink.name || "" : "",
        label: Audio.outputName,
        glyph: AudioHelpers.sinkGlyph(Audio.outputSink)
    })
    property var heard: hearing
    property string greeted: ""
    property double greetedAt: 0
    readonly property string hearingKey: hearing.phones.map(phone => phone.id).join(" ") + "\n" + hearing.output

    onHearingKeyChanged: sound.restart()
    Timer {
        id: sound
        interval: 1200
        onTriggered: {
            if (!root.settled)
                return;
            const now = Date.now(), had = root.heard;
            const line = Helpers.soundLine(had, root.hearing, now - root.greetedAt < 15000 ? root.greeted : "");
            // No output at all is the sound server that starts again.
            root.heard = Object.assign({}, root.hearing, { output: root.hearing.output || had.output });
            if (line && line.kind === "headphones") {
                root.greeted = line.id;
                root.greetedAt = now;
            }
            // The panel in which it was chosen shows it already.
            if (line && root.wanted && !Popouts.levelsInView)
                root.tell(line);
        }
    }

    // ---- the charger ------------------------------------------------------
    property bool plugged: false
    readonly property bool plugging: Battery.pluggedIn

    onPluggingChanged: charger.restart()
    Timer {
        id: charger
        interval: 900
        onTriggered: {
            if (!root.settled || root.plugged === Battery.pluggedIn)
                return;
            root.plugged = Battery.pluggedIn;
            if (root.plugged && Battery.isLaptop && root.wanted)
                root.tell(root.chargerLine());
        }
    }
    function chargerLine() {
        return { kind: "charger", glyph: "battery_charging_full",
            text: Battery.state === "full" ? I18n.tr("Fully charged")
                : Battery.state === "charging" ? I18n.tr("Charging") : I18n.tr("Plugged in"),
            note: Math.round(Battery.percent) + "%" };
    }
}
