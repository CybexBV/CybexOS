pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Io
import "ShelfHelpers.js" as Helpers

// Files kept at hand in the clock's island: dropped on it, or a screenshot
// that was just made. Putting a file here remembers only its place. An action
// makes a new file, and what is gone from the disk leaves the shelf too.
Singleton {
    id: root

    property var items: []
    // Which of them are folders, by path.
    property var folders: ({})
    readonly property int count: items.length
    readonly property int placed: items.filter(item => item.from === "drop").length
    // Being dragged out of the shelf right now: it doesn't drop on itself.
    property bool dragging: false
    // Something from elsewhere hangs over the island.
    property bool offered: false
    // The screenshot of a moment ago, shown beside the clock for a while.
    property string fresh: ""
    // The same one on a card under the clock, with what one does with it, and
    // the screen it is on ("" once it has been put away).
    property string card: ""
    property string cardScreen: ""

    readonly property string home: String(Quickshell.env("HOME") ?? "")
    readonly property string file: home + "/.local/state/cybexos/shell/shelf.json"
    readonly property string shots: home + "/Pictures/Screenshots"

    function put(urls) {
        const found = Helpers.paths(urls);
        if (found.length) {
            keep(Helpers.add(items, found, "drop", Date.now()));
            choose(found.slice(0, Helpers.MOST));
            if (found.length > Helpers.MOST)
                problem = "limit";
        }
        return found.length;
    }
    // Programs hand files over by a key as well, which Qt trades for their
    // names in 10 ms or not at all. Then it is asked for here (the key is a
    // new one for each time it is read).
    function fetch(key) {
        if (!/^[\w-]{8,128}$/.test(key) || fetcher.running)
            return false;
        fetcher.command = ["busctl", "--user", "--json=short", "call", "org.freedesktop.portal.Documents",
            "/org/freedesktop/portal/documents", "org.freedesktop.portal.FileTransfer", "RetrieveFiles", "sa{sv}",
            "--", key, "0"];
        fetcher.running = true;
        return true;
    }
    Process {
        id: fetcher
        stdout: StdioCollector {
            onStreamFinished: root.put(Helpers.fetched(text))
        }
    }
    function remove(path) {
        keep(items.filter(item => item.path !== path));
    }
    function clear() {
        keep([]);
    }
    function keep(next) {
        items = next;
        const remaining = selected.filter(path => next.some(item => item.path === path));
        if (!items.length || remaining.length !== selected.length)
            choose(remaining);
        if (fresh !== "" && !next.some(item => item.path === fresh))
            fresh = "";
        if (card !== "" && !next.some(item => item.path === card))
            card = "";
        store.setText(Helpers.serialize(next));
        check();
    }
    function open(path) {
        AppEnvironment.openDefault(path);
    }

    // ---- file actions -----------------------------------------------------
    // The selection belongs to the shelf so it survives a page switch and
    // the portal can set it even when the page is still opening.
    property var selected: []
    readonly property var selection: selected.length ? selected : items.length ? [items[0].path] : []
    readonly property var actions: problem === "limit" ? [] : Helpers.actions(selection, folders)
    property string working: ""
    property string problem: ""
    property string saved: ""
    property bool cancelling: false

    function choose(paths) {
        selected = paths;
        saved = problem = "";
    }
    function select(path, multiple) {
        if (!multiple || selection.length === 1 && selection[0] === path)
            choose([path]);
        else
            choose(selection.includes(path) ? selection.filter(p => p !== path) : selection.concat([path]));
    }
    function run(action, label) {
        if (working || !actions.includes(action))
            return;
        saved = problem = "";
        cancelling = false;
        working = label;
        IslandJobs.start("shelf", label);
        job.command = ["python3", "-B", Quickshell.shellDir + "/scripts/shelf-actions.py", action].concat(selection);
        job.running = true;
    }
    function cancel() {
        cancelling = true;
        IslandJobs.remove("shelf");
        job.running = false;
    }
    CommandRequest {
        id: job
        timeoutMs: 1800000
        onCompleted: (code, body, error) => {
            root.working = "";
            let result;
            try { result = JSON.parse(body); } catch (_) {}
            if (code === 0 && result && typeof result.path === "string" && result.path.startsWith("/")) {
                root.keep(Helpers.add(root.items, [result.path], "drop", Date.now()));
                root.choose([result.path]);
                root.saved = result.path;
                IslandJobs.finish("shelf", true);
            } else if (!root.cancelling) {
                IslandJobs.finish("shelf", false);
                root.problem = result && result.error || "file";
                root.check();
            }
        }
    }

    FileView {
        id: store
        path: root.file
        printErrors: false
        atomicWrites: true
        blockWrites: false
        onLoaded: {
            if (!root.items.length) {
                root.items = Helpers.parse(text(), Date.now());
                root.check();
            }
        }
    }

    // ---- still there ------------------------------------------------------
    property var asked: []
    function check() {
        if (looker.running || !items.length)
            return;
        asked = items.map(item => item.path);
        looker.command = ["sh", "-c", 'n=0; for f do if [ -d "$f" ]; then echo "$n d"; '
            + 'elif [ -e "$f" ]; then echo "$n f"; fi; n=$((n+1)); done', "sh"].concat(asked);
        looker.running = true;
    }
    Process {
        id: looker
        stdout: StdioCollector {
            onStreamFinished: {
                const found = Helpers.present(text);
                const gone = root.asked.filter((path, index) => !found[index]);
                const kinds = {};
                root.asked.forEach((path, index) => { if (found[index] === "d") kinds[path] = true; });
                root.folders = kinds;
                if (gone.length)
                    root.keep(root.items.filter(item => !gone.includes(item.path)));
                else if (root.items.some(item => !root.asked.includes(item.path)))
                    Qt.callLater(root.check);
            }
        }
    }

    // ---- new screenshots --------------------------------------------------
    readonly property double started: Date.now()
    property double newest: started
    // On a fresh account Omasnap creates this folder with the first picture.
    // Qt can only watch a folder that already exists when we point it there.
    Process {
        id: prepareShots
        command: ["mkdir", "-p", "-m", "0700", "--", root.shots]
        running: Settings.islandShots && root.home !== ""
    }
    FolderListModel {
        id: folder
        property bool refreshing: false
        folder: Settings.islandShots && !prepareShots.running && !refreshing ? "file://" + root.shots : ""
        nameFilters: ["*.png", "*.jpg", "*.jpeg", "*.webp"]
        showDirs: false
        sortField: FolderListModel.Time
        onCountChanged: settle.restart()
        onStatusChanged: settle.restart()
    }
    // The file is there before it is finished.
    Timer {
        id: settle
        interval: 350
        onTriggered: root.collect()
    }
    function collect() {
        if (!Settings.islandShots || folder.status !== FolderListModel.Ready
                || String(folder.folder) !== "file://" + shots)
            return;
        const found = [];
        let last = newest;
        for (let i = 0; i < Math.min(folder.count, Helpers.MOST_SHOTS); i++) {
            const changed = folder.get(i, "fileModified").getTime();
            if (changed <= newest)
                break;
            last = Math.max(last, changed);
            found.push(folder.get(i, "filePath"));
        }
        newest = last;
        if (!found.length) {
            // One may have been deleted.
            check();
            return;
        }
        keep(Helpers.add(items, found, "shot", Date.now()));
        if (Privacy.masking)
            return;
        fresh = found[0];
        moment.restart();
        present(found[0]);
    }
    Timer {
        id: moment
        interval: 20000
        onTriggered: root.fresh = root.card = ""
    }

    // ---- what one does with it --------------------------------------------
    // "" | "reading" | "copied" | "none" | "failed" | "kept"
    property string answer: ""

    Connections {
        target: Privacy
        function onMaskingChanged() {
            if (Privacy.masking)
                root.fresh = root.card = "";
        }
    }
    function present(path) {
        answer = "";
        cardScreen = Screens.focused ? Screens.focused.name : "";
        card = path;
    }
    function putAway() {
        card = "";
    }
    function readText(path) {
        if (reader.running)
            return;
        answer = "reading";
        reader.command = ["screen-ocr", "--file", path];
        reader.running = true;
    }
    function edit(path) {
        Quickshell.execDetached(["omasnap", "--file", path]);
    }
    function pin(path) {
        Quickshell.execDetached(["omasnap", "--pin", path]);
    }
    // To the trash, where it can be found again.
    function discard(path) {
        if (bin.running)
            return;
        bin.path = path;
        bin.command = ["gio", "trash", "--", path];
        bin.running = true;
    }
    Process {
        id: reader
        property int code: -1
        onExited: exitCode => code = exitCode
        onRunningChanged: {
            if (running)
                code = -1;
            else if (root.answer === "reading")
                root.answer = code === 0 ? "copied" : code === 3 ? "none" : "failed";
        }
    }
    Process {
        id: bin
        property string path: ""
        property int code: -1
        onExited: exitCode => code = exitCode
        onRunningChanged: {
            if (running) {
                code = -1;
                return;
            }
            if (code !== 0) {
                root.answer = "kept";
                return;
            }
            // What said it was made has nothing left to open or edit.
            for (const entry of Notifs.entries.filter(item => item.appIcon === path || item.appIcon === Helpers.uri(path)))
                Notifs.dismiss(entry);
            root.remove(path);
        }
    }
    // Pick up a folder removed and recreated during the session.
    Timer {
        interval: 60000
        repeat: true
        running: Settings.islandShots && folder.count === 0
        onTriggered: {
            folder.refreshing = true;
            Qt.callLater(() => { folder.refreshing = false; });
        }
    }
}
