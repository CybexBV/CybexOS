pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import "AudioHelpers.js" as AudioHelpers

// Which apps are listening or watching right now, for the marks beside the
// island's clock. The microphone is read from the sound server's own links: an
// app counts while sound from a microphone really goes to it, not while it
// only has one open, and one that records what the speakers play doesn't. The
// camera comes from scripts/camera-watch.py. Neither polls.
Singleton {
    id: root

    readonly property bool wanted: Island.active && Settings.islandInfo

    // A link's state is only known once it is bound, and binding answers at
    // once; as in Media.qml, what is bound follows a turn later.
    readonly property var routes: wanted ? AudioHelpers.values(Pipewire.linkGroups ? Pipewire.linkGroups.values : [])
        .filter(link => link.source && link.target && !link.source.isStream && !link.source.isSink && link.target.isStream) : []
    property var tracked: []
    onRoutesChanged: Qt.callLater(() => root.tracked = root.routes.slice())
    PwObjectTracker { objects: root.tracked.concat(root.tracked.map(link => link.target).filter(node => node)) }

    // The shell's own meters are not an app that listens, and dictation has a
    // mark of its own.
    readonly property var listeners: names(tracked.filter(link => link && link.target
        && link.state === PwLinkState.Active && !AudioHelpers.isQuickshellCapture(link.target))
        .map(link => AudioHelpers.friendlyStreamLabel(AudioHelpers.rawStreamLabel(link.target))))
    readonly property bool listening: listeners.length > 0 && !Dictation.sessionActive && !Assistant.listening

    property var watchers: []
    readonly property bool watching: watchers.length > 0

    function names(list) {
        return Array.from(new Set(list.filter(name => name !== ""))).slice(0, 3);
    }

    // As the app's own entry calls it: "chrome" is Google Chrome.
    function appName(process) {
        if (process === "pipewire")
            return "";
        const entry = DesktopEntries.heuristicLookup(process);
        return entry && entry.name ? entry.name : AudioHelpers.friendlyStreamLabel(process);
    }

    Process {
        running: root.wanted
        command: ["python3", "-I", "-S", Quickshell.shellDir + "/scripts/camera-watch.py"]
        stdout: SplitParser {
            onRead: line => {
                try {
                    root.watchers = root.names(JSON.parse(line).apps.map(name => root.appName(name) || I18n.tr("An app")));
                } catch (error) {
                    console.warn("camera watch:", error);
                }
            }
        }
        onRunningChanged: if (!running) root.watchers = []
    }
}
