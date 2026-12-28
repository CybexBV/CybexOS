pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Capture's state (CaptureStudioWindow.qml), and what outlives its window: the
// newest captures, so that they are there at once when it opens again, and
// how this computer films. The capture tools themselves (screenshot,
// screen-record, screen-ocr, color-picker) are started once the window has
// left the screen, so it is never in the picture.
Singleton {
    id: root

    property bool open: false
    // Fading out. What the window makes way for doesn't wait for that.
    property bool leaving: false
    property ShellScreen screen: null
    property var pending: null

    readonly property string folder: Quickshell.env("HOME") + "/Pictures/Screenshots"
    // [{ path, url, name, kind, mtime, still?, seconds? }], newest first
    // (scripts/recent-captures.py).
    property var found: []
    property bool searched: false
    // The one being recorded is no film yet.
    readonly property var recent: found.filter(item => !Recorder.active || item.path !== Recorder.outputFile).slice(0, 5)
    // No graphics card here can film, so the processor does.
    property bool filmsInSoftware: false
    property bool stopping: false
    property var discarded: []
    // What just happened, in the place of where captures are kept.
    property string said: ""

    function show() {
        Popouts.close();
        Launcher.close();
        Overview.close();
        WindowSwitcher.cancel();
        screen = Screens.focused ?? (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null);
        if (screen === null)
            return;
        said = "";
        leaving = false;
        open = true;
        refresh();
        if (!encoder.running)
            encoder.running = true;
    }

    function close() {
        if (!open)
            return;
        leaving = true;
        open = false;
    }

    function toggle() {
        if (open)
            close();
        else
            show();
    }

    function runCapture(argv) {
        if (argv && argv.length > 0)
            makeWay(() => Quickshell.execDetached(argv));
    }

    function makeWay(then) {
        pending = then;
        open = false;
        leaving = false;
        launchTimer.restart();
    }

    // ---- a recording --------------------------------------------------------
    // The window stays: the film appears in it.
    function stopRecording() {
        if (!Recorder.active || stopping)
            return;
        stopping = true;
        stopped.restart();
        Quickshell.execDetached([Recorder.script]);
    }

    // ---- what was captured lately ---------------------------------------------
    function refresh() {
        films.running = false;
        if (!list.running)
            list.running = true;
    }

    function take(text) {
        try {
            found = JSON.parse(text).items;
        } catch (error) {
            console.warn("the newest captures could not be read:", error);
        }
        searched = true;
    }

    // To look at again: a picture in Omasnap's editor, a film in its player.
    function revisit(item) {
        if (item.kind === "video")
            makeWay(() => AppEnvironment.openDefault(item.path));
        else
            runCapture(["omasnap", item.path]);
    }

    function openFolder() {
        Quickshell.execDetached(["mkdir", "-p", "--", folder]);
        makeWay(() => AppEnvironment.openDefault(folder));
    }

    // A film goes along as a file.
    function copy(item) {
        const type = item.name.slice(item.name.lastIndexOf(".") + 1).toLowerCase();
        Quickshell.execDetached(item.kind === "video"
            ? ["wl-copy", "--type", "text/uri-list", "--", item.url]
            : ["sh", "-c", 'exec wl-copy --type "$1" < "$2"', "sh", "image/" + (type === "jpg" ? "jpeg" : type), item.path]);
        say(I18n.tr("Copied"));
    }

    function discard(item) {
        found = found.filter(other => other.path !== item.path);
        discarded = discarded.concat(item.path);
        empty();
        say(I18n.tr("In the bin"));
    }

    function empty() {
        if (bin.running || discarded.length === 0)
            return;
        bin.command = ["gio", "trash", "--"].concat(discarded);
        discarded = [];
        bin.running = true;
    }

    function say(text) {
        said = text;
        silence.restart();
    }

    Connections {
        target: Recorder

        function onActiveChanged() {
            root.stopping = false;
            if (root.open)
                root.refresh();
        }
    }

    Process {
        id: list
        command: ["python3", "-B", Quickshell.shellPath("scripts/recent-captures.py")]
        stdout: StdioCollector {
            onStreamFinished: {
                root.take(text);
                // Making a film's still takes longer than anybody waits for a list.
                if (root.recent.some(item => item.kind === "video" && !item.still))
                    films.running = true;
            }
        }
    }

    Process {
        id: films
        command: ["python3", "-B", Quickshell.shellPath("scripts/recent-captures.py"), "--films"]
        stdout: StdioCollector {
            onStreamFinished: if (text !== "") root.take(text)
        }
    }

    Process {
        id: encoder
        command: ["python3", "-B", Quickshell.shellPath("scripts/recent-captures.py"), "--encoder"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.filmsInSoftware = JSON.parse(text).software === true;
                } catch (error) {
                    root.filmsInSoftware = false;
                }
            }
        }
    }

    Process {
        id: bin
        // The one that moves up may not have been asked for yet, and one that
        // could not go comes back.
        onExited: code => {
            if (code !== 0)
                root.say(I18n.tr("That could not go in the bin"));
            root.refresh();
            root.empty();
        }
    }

    // Until the compositor has drawn the screen without the window.
    Timer {
        id: launchTimer
        interval: Theme.popoutFadeOutDuration + 60
        onTriggered: {
            const then = root.pending;
            root.pending = null;
            then();
        }
    }

    // The recorder gets five seconds to end its film (screen-record).
    Timer {
        id: stopped
        interval: 6000
        onTriggered: root.stopping = false
    }

    Timer {
        id: silence
        interval: 2200
        onTriggered: root.said = ""
    }
}
