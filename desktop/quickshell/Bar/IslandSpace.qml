pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import "../Common"
import "../Common/IslandSpaceHelpers.js" as Helpers
import "../Common/WindowCommands.js" as WindowCommands

// Decides, for one screen, whether windows may have the strip beside the
// island. They may where nothing would lie under it: the pixels of each tiled
// window at that place are looked at, and only an even patch counts as empty.
// Browser tabs, titles and buttons take the strip back at once, and a terminal
// always keeps it. The pixels are read here and go nowhere.
Item {
    id: root

    required property Bar host
    // How far the slim island reaches to both sides of the screen's middle,
    // and from its edge.
    required property real reachLeft
    required property real reachRight
    required property real depth
    // Words right under its edge are too close to read, and a tab too low to hit.
    readonly property real air: Theme.px(12)

    readonly property string output: host.outputName
    readonly property real strip: host.strip
    readonly property bool wanted: Settings.islandSpace && host.islandMode && host.visible && strip > 0
        && Settings.position === "top"
    readonly property var monitor: Hyprland.monitors.values.find(item => item && item.name === output) ?? null
    readonly property int workspace: DesktopWorkspaces.activeWorkspaceId(output)
    // What is known of each workspace, by its number (Helpers.look).
    property var memory: ({})
    readonly property bool free: wanted && WindowSpace.keeps(output) && (memory[workspace]?.free ?? false)

    readonly property var plan: wanted ? { strip: strip, edge: "top",
        free: Object.keys(memory).filter(id => memory[id].free).map(Number) } : null
    onPlanChanged: WindowSpace.set(output, plan)
    Component.onDestruction: WindowSpace.set(output, null)

    function judge(id, clear) {
        const next = Helpers.look(memory[id], clear, Date.now());
        const old = memory[id];
        if (!old || JSON.stringify(old) !== JSON.stringify(next))
            memory = Object.assign({}, memory, { [id]: next });
        if (next.again > 0)
            later.after(next.again);
    }

    // ---- when to look -----------------------------------------------------
    // Where Hyprland says something changed, and now and then while windows
    // have the strip: a page that scrolls says nothing.
    readonly property bool away: Popouts.open || Overview.open || WindowSwitcher.open || GameMode.active
        || !wanted || workspace <= 0
    onWorkspaceChanged: soon()
    onWantedChanged: soon()
    onAwayChanged: if (!away) soon()
    onReachLeftChanged: soon()
    onReachRightChanged: soon()

    Connections {
        target: Hyprland
        enabled: root.wanted
        function onRawEvent(event) {
            if (event.name === "openwindow") {
                // A terminal never opens under the island first.
                const parts = String(event.data || "").split(",");
                if (Helpers.terminal(parts[2]) && Number(parts[1]) > 0 && root.memory[parts[1]]?.free)
                    root.judge(Number(parts[1]), false);
            }
            if (["openwindow", "closewindow", "movewindowv2", "changefloatingmode", "fullscreen", "activewindowv2",
                    "windowtitlev2", "minimized", "togglegroup", "monitoraddedv2"].includes(event.name))
                root.soon();
        }
    }
    function soon() {
        if (!away)
            settle.restart();
    }
    // Windows have to be where they are going first.
    Timer {
        id: settle
        interval: Theme.calm
        onTriggered: root.start()
    }
    Timer {
        id: later
        function after(ms) {
            interval = Math.max(50, ms);
            restart();
        }
        onTriggered: root.start()
    }
    Timer {
        interval: 4000
        repeat: true
        running: root.free && !root.away
        onTriggered: root.start()
    }

    // ---- one look ---------------------------------------------------------
    property int looking: 0
    property var todo: []
    property var subject: null

    function start() {
        if (away || lister.running || subject)
            return;
        looking = workspace;
        lister.running = true;
    }

    // Hyprland's own list: where each window is now, not a moment ago.
    Process {
        id: lister
        command: ["hyprctl", "-j", "clients"]
        stdout: StdioCollector {
            onStreamFinished: {
                let windows;
                try {
                    windows = JSON.parse(text);
                } catch (error) {
                    return;
                }
                root.list(windows);
            }
        }
    }

    function list(windows) {
        if (!monitor || looking !== workspace)
            return;
        const middle = monitor.x + host.width / 2;
        const found = Helpers.under(windows, { workspace: looking, top: monitor.y, strip: free ? 0 : strip,
            island: { left: middle - reachLeft - 6, right: middle + reachRight + 6, depth: depth + air } });
        // Nothing there at all: the next window has to be looked at first.
        const tiled = windows.some(item => item.workspace && item.workspace.id === looking && !item.floating);
        if (!tiled || found.some(item => Helpers.terminal(item.appClass))) {
            judge(looking, false);
            return;
        }
        todo = found;
        next();
    }

    function next() {
        if (looking !== workspace || away) {
            stop();
            return;
        }
        if (!todo.length) {
            stop();
            judge(looking, true);
            return;
        }
        const item = todo[0];
        todo = todo.slice(1);
        const window = Hyprland.toplevels.values.find(entry => entry
            && WindowCommands.bareAddress(entry.address) === WindowCommands.bareAddress(item.address));
        if (!window || !window.wayland) {
            stop();
            return;
        }
        subject = Object.assign({ source: window.wayland }, item);
        patience.restart();
    }
    function stop() {
        subject = null;
        todo = [];
        patience.stop();
    }
    function seen(clear) {
        const none = subject === null;
        subject = null;
        patience.stop();
        if (none)
            return;
        if (clear)
            Qt.callLater(root.next);
        else {
            todo = [];
            judge(looking, false);
        }
    }
    // A window that gives no picture is not looked at now.
    Timer {
        id: patience
        interval: 1500
        onTriggered: root.stop()
    }

    // Drawn for nobody: only the picture of the patch is taken.
    Item {
        opacity: 0
        Item {
            id: patch
            width: root.subject ? root.subject.width : 1
            height: root.subject ? root.subject.height : 1
            clip: true
            ScreencopyView {
                x: root.subject ? -root.subject.x : 0
                width: root.subject ? root.subject.windowWidth : 1
                height: root.subject ? root.subject.windowHeight : 1
                captureSource: root.subject ? root.subject.source : null
                live: false
                paintCursor: false
                onHasContentChanged: if (hasContent) drawn.restart()
            }
        }
        // The frame has to be in the scene before it can be read back.
        Timer {
            id: drawn
            interval: 40
            onTriggered: {
                if (!root.subject || !patch.grabToImage(result => reader.read(result), Qt.size(patch.width, patch.height)))
                    root.stop();
            }
        }
        Canvas {
            id: reader
            // What it can hold is its own size, whatever canvasSize says.
            width: patch.width
            height: patch.height
            property var picture: null
            property string url: ""
            function read(result) {
                if (url !== "")
                    unloadImage(url);
                picture = result;
                url = String(result.url);
                loadImage(url);
                if (isImageLoaded(url))
                    look();
            }
            onImageLoaded: look()
            function look() {
                const paper = root.subject ? getContext("2d") : null;
                if (!paper) {
                    root.stop();
                    return;
                }
                const width = patch.width, height = patch.height;
                paper.clearRect(0, 0, width, height);
                // The picture is as sharp as the screen: on a 2x one it is twice as large.
                paper.drawImage(url, 0, 0, width, height);
                const clear = Helpers.empty(paper.getImageData(0, 0, width, height).data, width, height);
                picture = null;
                root.seen(clear);
            }
        }
    }
}
