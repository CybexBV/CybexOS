pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import "AgentHelpers.js" as Helpers
import "WindowCommands.js" as WindowCommands

// The person's own Claude Code and Codex sessions: what each is doing, what
// it asks, and which window it is in. They tell it themselves, through hooks
// that call scripts/agent-hook.py once the person has connected them
// (scripts/agent-connect.py); nothing is read from their conversations.
//
// A question for permission waits on its line until it is answered here, in
// its own window, or let go. Letting go is always safe: the program then asks
// in its window, as it does without the island.
Singleton {
    id: root

    property var sessions: []
    // Oldest first: { id, key, agent, tool, ask, about, folded }.
    property var asks: []
    readonly property var ordered: Helpers.sorted(sessions, asks)
    readonly property int count: sessions.length

    // { claude: { installed, connected, error }, codex: … }
    property var programs: ({})
    property bool programsKnown: false
    property string busyWith: ""
    readonly property bool connected: Object.keys(programs).some(agent => programs[agent].connected)
    function program(agent) {
        return programs[agent] ?? { installed: false, connected: false, error: "" };
    }

    // ---- windows ----------------------------------------------------------
    readonly property var windows: Hyprland.toplevels.values.filter(item => item && item.address).map(item => ({
        address: WindowCommands.bareAddress(item.address), title: item.title,
        pid: Number(item.lastIpcObject && item.lastIpcObject.pid) || 0 }))
    readonly property var places: {
        const found = {};
        for (const session of sessions)
            found[session.key] = Helpers.windowOf(session, windows);
        return found;
    }
    // The session whose window is in use: that window says it all already.
    readonly property string focusedKey: {
        const address = DictationTarget.address;
        const session = address === "" ? null : ordered.find(item => places[item.key] === address);
        return session ? session.key : "";
    }
    onFocusedKeyChanged: Qt.callLater(look)
    onWindowsChanged: if (windows.some(item => item.pid === 0)) learn.restart()
    Timer {
        id: learn
        interval: 60
        onTriggered: Hyprland.refreshToplevels()
    }

    // Seen in its own window: what was done is known, and a question that was
    // left there shows as a mark from now on.
    function look() {
        if (focusedKey === "")
            return;
        settle(focusedKey);
        for (const ask of asks.filter(item => item.key === focusedKey)) {
            fold(ask.id);
            // Codex keeps its own question back for as long as this one waits.
            if (ask.agent === "codex")
                release(ask.id);
        }
    }
    function settle(key) {
        change(key, item => ["finished", "failed"].includes(item.state) ? { state: "idle" } : {});
    }
    function change(key, changes) {
        sessions = sessions.map(item => item.key === key ? Object.assign({}, item, changes(item)) : item);
    }

    readonly property var summary: Helpers.summary(sessions, asks, focusedKey)

    // ---- what the island asks ---------------------------------------------
    // The oldest question that isn't in view already and wasn't put aside.
    readonly property var current: asks.find(item => !item.folded && item.key !== focusedKey) ?? null
    readonly property var pending: asks.filter(item => item.key !== focusedKey)

    function session(key) {
        return sessions.find(item => item.key === key) ?? null;
    }
    function fold(id) {
        if (asks.some(item => item.id === id && !item.folded))
            asks = asks.map(item => item.id === id ? Object.assign({}, item, { folded: true }) : item);
    }
    function unfold(screen, key) {
        asks = asks.map(item => key === undefined || item.key === key
            ? Object.assign({}, item, { folded: false, screen: screen }) : item);
    }

    // `reply` as agent-hook.py reads it: allow, deny with a message, or the
    // chosen answers. Without one the question stays in the window.
    function answer(id, reply) {
        const ask = asks.find(item => item.id === id);
        if (!ask)
            return;
        drop(id, reply);
        if (reply.answer === "leave")
            change(ask.key, () => ({ state: "waiting", since: Date.now() }));
    }
    function release(id) { answer(id, { answer: "leave" }); }

    function canOpen(key) {
        return (places[key] ?? "") !== "";
    }
    function open(key) {
        settle(key);
        if (canOpen(key))
            DesktopWorkspaces.activate(places[key]);
    }

    // ---- the line ---------------------------------------------------------
    property var lines: ({})
    property int serial: 0
    // Which of the two has told anything yet: Codex runs hooks only once the
    // person has trusted them there.
    property var heard: ({})

    // The shell hangs up, so the hook knows it was heard and nothing is logged.
    function drop(id, reply) {
        const line = lines[id];
        asks = asks.filter(item => item.id !== id);
        delete lines[id];
        if (!line || !line.connected)
            return;
        if (reply) {
            line.write(JSON.stringify(reply) + "\n");
            line.flush();
        }
        line.connected = false;
    }

    function gone(line) {
        for (const id of Object.keys(lines)) {
            if (lines[id] === line)
                drop(Number(id));
        }
    }

    function hear(line, text) {
        let message;
        try {
            message = JSON.parse(text);
        } catch (error) {
            return;
        }
        if (!message || !Helpers.NAMES[message.agent] || !(message.pids && message.pids.length >= 0))
            return;
        // It was connected outside this shell.
        if (programsKnown && !program(message.agent).connected)
            run(["status"]);
        const key = Helpers.sessionKey(message);
        if (!heard[message.agent])
            heard = Object.assign({}, heard, { [message.agent]: true });
        // The person types where the keyboard is.
        const focused = windows.find(item => item.address === DictationTarget.address);
        const here = ["UserPromptSubmit", "SessionStart"].includes(message.event) && focused && message.pids.includes(focused.pid)
            ? focused.address : "";
        // Once the tool ran, or the turn went on without it, it was answered.
        if (message.event === "PostToolUse")
            asks.filter(item => item.key === key && item.about === message.about).forEach(item => drop(item.id));
        else if (!message.inner && ["UserPromptSubmit", "Stop", "StopFailure", "Interrupt", "SessionEnd"].includes(message.event))
            asks.filter(item => item.key === key).forEach(item => drop(item.id));
        const result = Helpers.receive(sessions, message, Date.now());
        sessions = result.sessions;
        if (here !== "")
            change(key, () => ({ window: here }));
        if (message.event === "PermissionRequest")
            hold(line, key, message);
        if (key === focusedKey)
            Qt.callLater(look);
        else if (result.notice !== "")
            tell(key, result.notice);
    }

    function hold(line, key, message) {
        const id = ++serial;
        const screen = Island.place();
        // Kept folded where it would only be in the way: its own window is in
        // use, or Focus is on. The mark beside the clock still shows.
        const full = asks.length >= Helpers.MOST_ASKS;
        lines[id] = line;
        asks = asks.concat([{ id: id, key: key, agent: message.agent, tool: message.tool || "", ask: message.ask || {},
            about: message.about || "", screen: screen, folded: key === focusedKey || Notifs.dnd }]);
        // Codex keeps its own question back meanwhile, so without an island to
        // answer in it has to ask in its window at once.
        if (full || message.agent === "codex" && (key === focusedKey || screen === ""))
            release(id);
    }

    function tell(key, what) {
        const session = root.session(key);
        const name = Helpers.SHORT[session.agent];
        Notifs.send({
            appName: Helpers.NAMES[session.agent],
            brandIcon: Helpers.BRANDS[session.agent],
            summary: what === "failed" ? I18n.format("%1 stopped: %2", [name, Helpers.title(session)])
                : I18n.format("%1 is done: %2", [name, Helpers.title(session)]),
            body: session.last,
            run: () => root.open(key),
            uncounted: Island.active && Settings.islandInfo
        });
    }

    // Its own terminal message about the same thing (AgentHelpers.doubled).
    function covers(message) {
        return Island.place() !== "" && program("claude").connected && Helpers.doubled(message);
    }

    readonly property string runtime: String(Quickshell.env("XDG_RUNTIME_DIR") ?? "")
    SocketServer {
        active: root.runtime !== ""
        path: root.runtime + "/cybexos-agents.sock"
        handler: Socket {
            id: line
            parser: SplitParser {
                onRead: text => {
                    root.hear(line, text);
                    if (!Object.values(root.lines).includes(line))
                        line.connected = false;
                }
            }
            onConnectedChanged: if (!connected) root.gone(line)
        }
    }

    // ---- connecting -------------------------------------------------------
    readonly property string script: Quickshell.shellPath("scripts/agent-connect.py")

    function connectTo(agent) { run(["connect", agent], agent); }
    function disconnectFrom(agent) { run(["disconnect", agent], agent); }
    function run(words, agent) {
        if (setup.running)
            return;
        busyWith = agent ?? "";
        setup.command = ["python3", script].concat(words);
        setup.running = true;
    }
    Process {
        id: setup
        command: ["python3", root.script, "refresh"]
        running: true
        stdout: StdioCollector {
            onStreamFinished: {
                root.busyWith = "";
                try {
                    root.programs = JSON.parse(text);
                    root.programsKnown = true;
                } catch (error) {
                    console.warn("could not read which agents are connected:", error);
                }
            }
        }
    }
    onConnectedChanged: if (connected) check()
        else sessions = []

    // Which are still there. Asked when the list opens, and now and then while
    // one is at work: a program that was killed says nothing.
    function check() {
        if (!connected)
            run(["status"]);
        else if (!survey.running)
            survey.running = true;
    }
    Process {
        id: survey
        command: ["python3", root.script, "sessions"].concat(root.sessions.map(item => String(item.pid)))
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.sessions = Helpers.reconcile(root.sessions, JSON.parse(text), Date.now());
                } catch (error) {
                    console.warn("could not read the open sessions:", error);
                }
            }
        }
    }
    Timer {
        interval: 120000
        repeat: true
        running: root.connected && root.sessions.some(item => ["working", "waiting"].includes(item.state))
        onTriggered: root.check()
    }
}
