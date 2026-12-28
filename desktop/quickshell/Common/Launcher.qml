pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import "Format.js" as Format
import "LauncherProviders.js" as ProviderHelpers

// Launcher lifecycle and persistent application-use ranking. The selected
// screen is captured when opening so the overlay does not jump mid-search.
Singleton {
    id: root

    property bool open: false
    property var screen: null
    property var usage: ({})
    // The window it opened over. The launcher's surface takes the keyboard,
    // and Hyprland then names no window as the active one.
    property string openedOver: ""
    // Where the next open lands: a tab and the text typed into it. Super+Space
    // always opens Apps; `open(providerId)` asks for another tab.
    property var openRequest: ({ tab: "apps", query: "" })

    readonly property string usageFile: Quickshell.statePath("launcher-usage.json")

    // An open launcher switches to the requested tab in place.
    signal targetRequested()

    function toggle(targetScreen) {
        if (open) {
            close();
            return;
        }
        openRequest = { tab: "apps", query: "" };
        show(targetScreen);
    }

    // Super+Ctrl+V (global shortcut) or `cybexos-runtime ipc launcher open clipboard`.
    // Opening never toggles closed: the key always shows the requested tab.
    function openProvider(providerId, targetScreen) {
        openRequest = ProviderHelpers.openTarget(providerId);
        if (open) {
            targetRequested();
            return;
        }
        show(targetScreen);
    }

    function show(targetScreen) {
        Popouts.close();
        screen = targetScreen ?? Screens.focused;
        openedOver = Hyprland.activeToplevel ? Hyprland.activeToplevel.address : "";
        open = true;
    }

    function close() {
        open = false;
    }

    function recordLaunch(app) {
        const key = app.id || app.name;
        const previous = usage[key] || { count: 0, last: 0 };
        const next = Object.assign({}, usage);
        next[key] = Object.assign({}, previous, { count: previous.count + 1, last: Date.now() });
        usage = next;
        // The ranking is live in memory already. The file is written once a
        // burst of launches settles, so no write lands on the frame an app
        // starts.
        usageSaveTimer.restart();
    }

    // An app the person keeps in the launcher's top row, however little it is
    // used (Ctrl+P). The mark stands with the app's use, in the same file.
    function isKept(app) {
        const item = usage[app.id || app.name];
        return !!item && item.kept === true;
    }

    function toggleKept(app) {
        const key = app.id || app.name;
        const next = Object.assign({}, usage);
        next[key] = Object.assign({ count: 0, last: 0 }, usage[key], { kept: !isKept(app) });
        usage = next;
        usageSaveTimer.restart();
    }

    function saveUsage() {
        usageSaveTimer.stop();
        usageView.setText(JSON.stringify(usage));
    }

    function usageBoost(app) {
        const item = usage[app.id || app.name];
        if (!item || !(item.count > 0))
            return 0;
        const ageDays = Math.max(0, Date.now() - item.last) / Format.MS_DAY;
        return Math.log(1 + item.count) * 180 + 700 / (1 + ageDays);
    }

    // A `>` command is started detached, like every other launcher row: a
    // tracked Process would be SIGTERMed by the next command and by a shell
    // reload, and a stderr collector would buffer a long-lived app's output
    // for its whole lifetime. The typed text is handed to the wrapper as a
    // positional argument, never spliced into it, so the only shell that
    // parses it is the inner `sh -c "$1"` the user asked for. Its stderr goes
    // to the journal with the shell's own; a failure still raises a
    // notification carrying the exit status.
    function executeCommand(command) {
        AppEnvironment.run(["sh", "-c",
            'sh -c "$1"; rc=$?; [ "$rc" -eq 0 ] || '
            + 'notify-send --app-name="Cybex OS" "Launcher command failed" "$1 exited with status $rc"',
            "sh", command]);
        close();
    }

    Timer {
        id: usageSaveTimer
        interval: 2000
        onTriggered: root.saveUsage()
    }

    // A reload or exit inside the debounce still records the launch. The
    // view goes with this singleton, so that last write blocks rather than
    // outliving it.
    Component.onDestruction: {
        if (!usageSaveTimer.running)
            return;
        usageView.blockWrites = true;
        saveUsage();
    }

    FileView {
        id: usageView
        path: root.usageFile
        printErrors: false
        atomicWrites: true
        blockWrites: false
        onLoaded: {
            try {
                const parsed = JSON.parse(text());
                if (parsed && typeof parsed === "object")
                    root.usage = parsed;
            } catch (e) {
                console.warn("launcher usage state is invalid:", e);
            }
        }
    }
}
