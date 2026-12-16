import QtQuick
import QtTest
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import "Common" as Common

// Exercise the real Common/Media.qml singleton against stubbed MPRIS and
// PipeWire services whose PwObjectTracker synchronously flips node `ready`,
// `properties` and `audio` on bind/unbind.
Item {
    id: fixture

    Component {
        id: audioComponent
        QtObject {
            property real volume: 0.7
            property bool muted: false
        }
    }

    Component {
        id: nodeComponent
        QtObject {
            id: node
            property int id: 1
            property bool isStream: true
            property bool isSink: true
            property string type: "Stream/Output/Audio"
            property string name: ""
            property string description: ""
            property string nickname: ""
            property bool ready: false
            property var properties: ({})
            property var audio: null
            property var boundProperties: ({})
            property real initialVolume: 0.7
            property bool initialMuted: false
            property bool notifyValuesOnBind: false
            property int refCount: 0
            property QtObject backingAudio: null

            function applyBound(active) {
                if (active) {
                    if (!backingAudio) {
                        backingAudio = audioComponent.createObject(node, {
                            volume: initialVolume,
                            muted: initialMuted
                        });
                    }
                    properties = boundProperties;
                    audio = backingAudio;
                    ready = true;
                } else {
                    ready = false;
                    properties = ({});
                    audio = null;
                }
                if (notifyValuesOnBind)
                    Pipewire.nodes.valuesChanged();
            }
        }
    }

    Component {
        id: playerComponent
        QtObject {
            property string dbusName: ""
            property string identity: ""
            property string desktopEntry: ""
            property bool isPlaying: false
            property bool canPlay: true
            property bool canControl: true
            property bool canSeek: false
            property bool canRaise: false
            property bool volumeSupported: false
            property real volume: 0.5
            property bool lengthSupported: false
            property real length: 0
            property bool positionSupported: false
            property real position: 0
            property string trackTitle: "Track"
            property string trackArtist: ""
            property string trackAlbum: ""
            property string trackArtUrl: ""
        }
    }

    TestCase {
        name: "MediaStreamTracking"
        property var created: []

        function track(obj) {
            verify(obj !== null);
            created.push(obj);
            return obj;
        }

        function makePlayer(props) {
            return track(playerComponent.createObject(fixture, props));
        }

        function makeNode(props) {
            return track(nodeComponent.createObject(fixture, props));
        }

        function init() {
            failOnWarning(/.*/);
            Mpris.players.values = [];
            Pipewire.nodes.values = [];
            Common.Media.pinnedKey = "";
            Common.Media.lastPlayingKeys = [];
            Common.Media.currentKey = "";
            wait(0);
            Pipewire.setObjectsCalls = 0;
        }

        function cleanup() {
            Mpris.players.values = [];
            Pipewire.nodes.values = [];
            Common.Media.pinnedKey = "";
            Common.Media.lastPlayingKeys = [];
            Common.Media.currentKey = "";
            wait(0);
            for (const obj of created)
                obj.destroy();
            created = [];
        }

        function test_volume_and_mute_work_without_binding_loop() {
            const spotify = makePlayer({
                dbusName: "org.mpris.MediaPlayer2.spotify",
                identity: "Spotify",
                desktopEntry: "spotify",
                isPlaying: true
            });
            const stream = makeNode({
                id: 10,
                name: "Spotify",
                boundProperties: { "application.name": "Spotify" },
                initialVolume: 0.65
            });
            const sink = makeNode({
                id: 11,
                isStream: false,
                isSink: true,
                type: "Audio/Sink",
                name: "alsa_output.speaker"
            });

            Mpris.players.values = [spotify];
            Pipewire.nodes.values = [sink, stream];
            tryVerify(() => Common.Media.streamAudio !== null);

            compare(Common.Media.trackedStreams.length, 1);
            compare(Common.Media.trackedStreams[0], stream);
            compare(sink.refCount, 0);
            compare(stream.ready, true);
            compare(Common.Media.playerStreams.length, 1);
            compare(Common.Media.volumeAvailable, true);
            fuzzyCompare(Common.Media.volume, 0.65, 0.001);
            compare(Common.Media.muted, false);

            Common.Media.setVolume(0.35);
            fuzzyCompare(stream.audio.volume, 0.35, 0.001);
            fuzzyCompare(Common.Media.volume, 0.35, 0.001);

            Common.Media.toggleMuted();
            compare(stream.audio.muted, true);
            compare(Common.Media.muted, true);

            Common.Media.setVolume(0.5);
            compare(stream.audio.muted, false);
            fuzzyCompare(stream.audio.volume, 0.5, 0.001);
        }

        function test_unbound_streams_match_by_pid_and_switch_cleanly() {
            const chromeA = makePlayer({
                dbusName: "org.mpris.MediaPlayer2.chromium.instance100",
                identity: "Google Chrome",
                desktopEntry: "google-chrome",
                isPlaying: true
            });
            const chromeB = makePlayer({
                dbusName: "org.mpris.MediaPlayer2.chromium.instance200",
                identity: "Google Chrome",
                desktopEntry: "google-chrome",
                isPlaying: false
            });
            const streamA = makeNode({
                id: 21,
                name: "audio-src",
                boundProperties: {
                    "application.name": "Google Chrome",
                    "application.process.id": "100"
                },
                initialVolume: 0.4
            });
            const streamB = makeNode({
                id: 22,
                name: "audio-src",
                boundProperties: {
                    "application.name": "Google Chrome",
                    "application.process.id": "200"
                },
                initialVolume: 0.8
            });

            Mpris.players.values = [chromeA, chromeB];
            Pipewire.nodes.values = [streamA, streamB];
            tryVerify(() => Common.Media.streamAudio === streamA.audio && streamA.audio !== null);
            compare(streamB.ready, true);
            fuzzyCompare(Common.Media.volume, 0.4, 0.001);

            const callsBeforeSwitch = Pipewire.setObjectsCalls;
            Common.Media.pin(chromeB);
            compare(Common.Media.player, chromeB);
            compare(Common.Media.streamAudio, streamB.audio);
            fuzzyCompare(Common.Media.volume, 0.8, 0.001);
            wait(0);
            compare(Pipewire.setObjectsCalls, callsBeforeSwitch);
        }

        function test_unmatched_and_tuning_streams_do_not_oscillate() {
            const spotify = makePlayer({
                dbusName: "org.mpris.MediaPlayer2.spotify",
                identity: "Spotify",
                isPlaying: true
            });
            // Generic while unbound (so it temporarily matches the lone playing
            // player), then reveals itself as an unrelated browser once bound.
            const firefox = makeNode({
                id: 31,
                name: "audio-src",
                boundProperties: { "application.name": "Firefox" }
            });
            const tuning = makeNode({
                id: 32,
                name: "playback-internal",
                boundProperties: { "factory.name": "support.filter-chain" }
            });

            Mpris.players.values = [spotify];
            Pipewire.nodes.values = [firefox, tuning];
            tryVerify(() => firefox.ready && tuning.ready);
            wait(20);
            const settledCalls = Pipewire.setObjectsCalls;
            wait(20);
            compare(Pipewire.setObjectsCalls, settledCalls);
            compare(Common.Media.playbackStreams.length, 1);
            compare(Common.Media.playerStreams.length, 0);
            compare(Common.Media.streamAudio, null);
        }

        function test_player_and_stream_churn_has_no_binding_loop_or_leaked_refs() {
            const spotify = makePlayer({
                dbusName: "org.mpris.MediaPlayer2.spotify",
                identity: "Spotify",
                isPlaying: true
            });
            const mpv = makePlayer({
                dbusName: "org.mpris.MediaPlayer2.mpv.instance777",
                identity: "mpv",
                isPlaying: false
            });
            const spotifyStream = makeNode({
                id: 41,
                name: "Spotify",
                boundProperties: { "application.name": "Spotify" },
                notifyValuesOnBind: true
            });
            const mpvStream = makeNode({
                id: 42,
                name: "mpv",
                boundProperties: {
                    "application.name": "mpv",
                    "application.process.id": "777"
                },
                notifyValuesOnBind: true
            });

            for (let i = 0; i < 20; i++) {
                spotify.isPlaying = true;
                mpv.isPlaying = false;
                Mpris.players.values = [spotify];
                Pipewire.nodes.values = [spotifyStream];
                wait(0);
                Mpris.players.values = [spotify, mpv];
                Pipewire.nodes.values = [spotifyStream, mpvStream];
                spotify.isPlaying = false;
                mpv.isPlaying = true;
                wait(0);
                Common.Media.pin(spotify);
                wait(0);
                Pipewire.nodes.values = [spotifyStream];
                Mpris.players.values = [spotify];
                wait(0);
                Mpris.players.values = [];
                Pipewire.nodes.values = [];
                wait(0);
            }

            compare(Common.Media.trackedStreams.length, 0);
            compare(spotifyStream.refCount, 0);
            compare(mpvStream.refCount, 0);
        }

        function test_transient_stream_removed_before_deferred_sync_is_not_tracked() {
            const spotify = makePlayer({
                dbusName: "org.mpris.MediaPlayer2.spotify",
                identity: "Spotify",
                isPlaying: true
            });
            const transient = makeNode({
                id: 51,
                name: "Spotify",
                boundProperties: { "application.name": "Spotify" }
            });

            Mpris.players.values = [spotify];
            Pipewire.nodes.values = [transient];
            Pipewire.nodes.values = [];
            wait(0);
            compare(Common.Media.trackedStreams.length, 0);
            compare(transient.refCount, 0);
        }
    }
}
