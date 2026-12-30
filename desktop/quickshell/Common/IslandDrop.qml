pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import "IslandDropHelpers.js" as Drops

// Settings and Software drip out of the clock's island and are drawn back into
// it. A window that may (AppWindow.fromIsland) asks here as it opens and closes;
// "no" means it opens as any other, which is also what happens when anything
// fails. One window at a time.
//
// Out: Hyprland is told that the window comes bare (island_drop.lua), the shape
// starts to fall (IslandDropWindow.qml), and the real window maps under it, in
// its place, cut off to what the shape has room for (`cut`). When the shape has
// reached that place the window gets its border, shadow and glass back, and the
// shape fades from over it. Where a tile comes only Hyprland knows, so that maps
// first, with nothing of it to be seen, and the shape falls once it is there.
// Back: the shape closes over the window, the window goes, and the island draws
// the shape in. So the keyboard is with the next window before that is done.
//
// The shape and the window are two surfaces, and either may be late. So each
// goes by what the other has on the screen: the window shows only where the
// shape on the screen has room for it, and the shape is clear only where the
// window on the screen is.
//
// Turned round halfway, everything goes on from where it is.
Singleton {
    id: root

    property var window: null
    property string output: ""
    // "": nothing. "mapping": the window comes, and then says where it is.
    // "asking": Hyprland and the shape's surface get ready.
    // "going", "landing": the shape is there, and fades from over the window.
    // "resting": only the island still moves.
    property string stage: ""
    property bool shown: false
    property bool used: false
    readonly property bool drawing: shown && (stage === "asking" || stage === "going" || stage === "landing")
    // The window shows only through the shape. When that has reached its place,
    // the window is whole again.
    readonly property bool cutting: stage === "mapping" || picture !== null && (stage === "asking" || stage === "going")
    readonly property bool bottom: Settings.position === "bottom"
    readonly property real unit: Theme.px(100) / 100

    property var state: null
    property var place: null
    // What to draw (IslandDropHelpers.picture).
    property var picture: null
    readonly property rect cut: {
        if (!onScreen || !place)
            return Qt.rect(0, 0, 0, 0);
        const part = Drops.cut(onScreen, place, bottom);
        return Qt.rect(part.x, part.y, part.width, part.height);
    }
    // The picture that is on the screen by now, and what of the window is, in
    // the window's own coordinates. Both surfaces tell when they start on a
    // frame and when it has gone out. One that went out may still wait for the
    // graphics chip: it is there for certain when the next one goes.
    property var onScreen: null
    property rect drawn: Qt.rect(0, 0, 0, 0)
    property var shapes: []
    property var cuts: []
    property var shapeSent: null
    property var cutSent: null
    function shaping() {
        if (picture)
            shapes.push(picture);
    }
    function shaped() {
        if (shapes.length > 0) {
            if (shapeSent)
                onScreen = shapeSent;
            shapeSent = shapes.shift();
        }
        presented();
    }
    function painting() {
        if (cutting)
            cuts.push(cut);
    }
    function painted() {
        if (cuts.length > 0) {
            if (cutSent)
                drawn = cutSent;
            cutSent = cuts.shift();
        }
    }
    // How far the island gives, for the island itself.
    property real sway: 0
    // The part of the screen the shape needs, counted from the island's edge.
    property rect area: Qt.rect(0, 0, 1, 1)
    property real fade: 1

    // ---- the islands ----------------------------------------------------------
    property var islands: []
    readonly property var island: islands.find(item => item.host.outputName === output) ?? null
    function register(item) { islands = islands.filter(other => other !== item).concat([item]); }
    function forget(item) {
        if (item === island)
            stop();
        islands = islands.filter(other => other !== item);
    }

    // The island as the drop sees it, or null where there is none to come from.
    function seen(name) {
        const item = islands.find(candidate => candidate.host.outputName === name);
        if (!item || Theme.reducedMotion || GameMode.active || !item.drawable || item.host.hidden || item.host.entrance < 1
                || !Island.inView(name) || Island.authenticating(name))
            return null;
        return item;
    }
    function measure(item) {
        return { x: item.centre + item.originX, left: item.drawnLeft, right: item.drawnRight, depth: item.drawnHeight };
    }

    // ---- out and back ---------------------------------------------------------
    property int turn: 0

    // Returns whether the window opens by itself from here on.
    function out(item) {
        const mine = window === item;
        if (mine && state && (stage === "asking" || stage === "going")) {
            if (state.way === "in") {
                state.way = "out";
                watchdog.restart();
                if (!item.visible)
                    bring(item);
            }
            return true;
        }
        if (mine && stage === "mapping")
            return true;
        // Asked to close and open again before anything moved.
        if (mine && stage === "asking") {
            stop();
            return item.mapped;
        }
        const screen = item.openScreen;
        const from = screen ? seen(screen.name) : null;
        // Another one that opens goes on; one that closes makes way.
        if (!from || window && (stage === "mapping" || state && state.way === "out" && (stage === "asking" || stage === "going")))
            return false;
        // The island may still be rocking from the last one.
        const last = state;
        if (mine)
            clear();
        else
            stop();
        window = item;
        output = screen.name;
        if (item.centred) {
            // Hyprland centres it in what the bar leaves free; it says so
            // itself as soon as the window is there.
            const wide = item.implicitWidth, tall = item.implicitHeight, top = bottom ? 0 : Theme.barHeight;
            place = Drops.placeOf((screen.width - wide) / 2, top + (screen.height - Theme.barHeight - tall) / 2, wide, tall,
                screen.height, bottom);
            begin("out", from, screen);
        } else {
            stage = "mapping";
            watchdog.restart();
        }
        if (last && last.sway) {
            sway = last.sway;
            if (state) {
                state.sway = last.sway;
                state.pace = last.pace;
            }
        }
        bring(item);
        return true;
    }

    // Returns whether the window closes by itself from here on.
    function back(item) {
        if (window === item && state && (stage === "asking" || stage === "going")) {
            state.way = "in";
            state.done = false;
            watchdog.restart();
            return true;
        }
        // Nothing of it was to be seen yet.
        if (window === item && stage === "mapping") {
            stop();
            return true;
        }
        if (window && window !== item && stage !== "landing" && stage !== "resting")
            return false;
        const from = item.screen ? seen(item.screen.name) : null;
        if (!from || !item.visible)
            return false;
        clear();
        window = item;
        stage = "asking";
        watchdog.restart();
        ask("place", turn, text => {
            const found = Drops.parsePlace(text, Quickshell.screens, root.bottom);
            if (!found || !root.seen(found.output) || item.open) {
                root.stop();
                return;
            }
            root.output = found.output;
            root.place = found.place;
            root.begin("in", root.seen(found.output), Screens.byName(found.output));
        });
        return true;
    }

    function begin(way, from, screen) {
        state = Drops.start(way, measure(from), place, unit);
        picture = Drops.picture(state, measure(from), place);
        onScreen = picture;
        drawn = way === "in" ? Qt.rect(0, 0, place.half * 2, place.far - place.near) : Qt.rect(0, 0, 0, 0);
        const middle = screen.width / 2, room = 72;
        const left = Math.max(0, Math.floor(Math.min(place.x - place.half, middle - from.drawnLeft) - room));
        const right = Math.min(screen.width, Math.ceil(Math.max(place.x + place.half, middle + from.drawnRight) + room));
        area = Qt.rect(left, 0, right - left, Math.min(screen.height, Math.ceil(place.far + room)));
        fade = 1;
        stage = "asking";
        shown = true;
        used = true;
        watchdog.restart();
    }

    // The real window, bare. Hyprland says where it came, or nothing at all when
    // that isn't in sight.
    function bring(item) {
        ask("begin", turn, text => {
            if (text !== "ready")
                root.stop();
            else if (root.stage === "mapping" || root.state.way === "out" && !item.visible)
                item.remap();
        });
    }
    function came(text) {
        if (stage !== "mapping" && !(state && state.way === "out" && !state.mapped))
            return;
        const found = Drops.parsePlace(text, Quickshell.screens, bottom);
        const from = found && found.output === output ? seen(output) : null;
        if (!from) {
            stop();
            return;
        }
        place = found.place;
        if (stage === "mapping") {
            const last = sway;
            begin("out", from, Screens.byName(output));
            state.sway = last;
        }
        state.mapped = true;
    }

    // The shape has its first frame on the screen.
    function presented() {
        if (stage !== "asking" || !state || !shown)
            return;
        stage = "going";
        if (state.way === "in")
            ask("begin", turn, text => { if (text !== "ready") root.stop(); });
    }

    function step(seconds) {
        if (stage === "resting") {
            Drops.rock(state, seconds);
            sway = state.sway;
            if (sway === 0)
                stop();
            return;
        }
        if (stage !== "going" || !island)
            return;
        const from = measure(island);
        Drops.advance(state, from, place, seconds);
        picture = Drops.picture(state, from, place);
        sway = state.sway;
        if (state.way === "in" && onScreen.reveal <= 0 && (window.visible || state.mapped)) {
            window.visible = false;
            state.mapped = false;
            // Turned round from here, it has to be painted anew.
            nothingDrawn();
        }
        if (!state.done)
            return;
        if (state.way === "in") {
            window.visible = false;
            stage = "resting";
            tell("landed");
        } else {
            stage = "landing";
            ask("landed", turn, () => leave.start());
        }
    }

    NumberAnimation {
        id: leave
        target: root
        property: "fade"
        to: 0
        duration: Theme.brief
        onFinished: root.stop()
    }

    // Whatever is under way ends here, with the window as it should be.
    function stop() {
        const item = window;
        if (item && (stage === "mapping" || stage === "asking" || stage === "going"))
            tell("landed");
        clear();
        if (!item)
            return;
        if (item.open && !item.mapped)
            item.remap();
        else if (!item.open && item.visible)
            item.visible = false;
    }
    function clear() {
        turn++;
        leave.stop();
        watchdog.stop();
        stage = "";
        shown = false;
        window = null;
        state = null;
        picture = null;
        sway = 0;
        onScreen = null;
        shapes = [];
        shapeSent = null;
        nothingDrawn();
    }
    function nothingDrawn() {
        drawn = Qt.rect(0, 0, 0, 0);
        cuts = [];
        cutSent = null;
    }

    // Nothing here takes this long. A screen that is off draws no frame.
    Timer {
        id: watchdog
        interval: 2500
        onTriggered: root.stop()
    }
    FrameAnimation {
        running: root.stage === "going" || root.stage === "resting"
        // A late frame may not throw the drop across the screen.
        onTriggered: root.step(Math.min(frameTime, 1 / 30))
    }

    // Closed with the shortcut for the window in use (bindings.lua).
    signal closeAsked(string title)
    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event.name !== "custom")
                return;
            if (event.data.startsWith("cybexos-close "))
                root.closeAsked(event.data.slice(14));
            else if (root.window && event.data.startsWith("cybexos-place " + root.window.title + "|"))
                root.came(event.data.slice(root.window.title.length + 15));
        }
    }

    // ---- Hyprland ---------------------------------------------------------------
    property var asked: []
    property string said: ""
    // Always about the window under way.
    function ask(call, number, reply) {
        asked.push({ call: call + '("' + window.title + '")', turn: number, reply: reply });
        next();
    }
    function tell(call) { ask(call, -1, null); }
    function next() {
        if (caller.running || asked.length === 0)
            return;
        said = "";
        caller.command = ["hyprctl", "repl", 'return require("island_drop").' + asked[0].call];
        caller.running = true;
    }
    Process {
        id: caller
        stdout: StdioCollector { onStreamFinished: root.said = text.trim() }
        onRunningChanged: {
            if (running)
                return;
            const done = root.asked.shift();
            if (done && done.reply && done.turn === root.turn)
                done.reply(root.said);
            Qt.callLater(root.next);
        }
    }
}
