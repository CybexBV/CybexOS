pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import "ProcHelpers.js" as ProcHelpers
import "KeybindHelpers.js" as KeybindHelpers

// Session actions used by the Control Panel and the keyboard cheatsheet
// reachable from its footer or Super+K.
Singleton {
    id: root

    property bool keysOpen: false
    property var screen: null
    property string actionInFlight: ""
    property string actionError: ""
    property string actionOutput: ""

    // The cheatsheet's groups, read from Hyprland's live bindings at idle and
    // refreshed each time it opens (KeybindHelpers.js documents the description
    // convention). Showing already-read groups while the refresh runs keeps
    // Super+K instant while still picking up user.lua edits and reporting errors.
    property var shortcutGroups: []
    property string shortcutsError: ""
    readonly property bool shortcutsLoading: bindsQuery.running && shortcutGroups.length === 0

    function refreshShortcuts() {
        if (!bindsQuery.running)
            bindsQuery.running = true;
    }

    Connections {
        target: FirstFrame
        function onPassedChanged() {
            if (FirstFrame.passed && root.shortcutGroups.length === 0)
                Qt.callLater(root.refreshShortcuts);
        }
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event && event.name === "configreloaded")
                root.refreshShortcuts();
        }
    }

    Component.onCompleted: {
        if (FirstFrame.passed && root.shortcutGroups.length === 0)
            Qt.callLater(root.refreshShortcuts);
    }

    function openKeys(targetScreen) {
        const popoutScreen = Screens.byName(Popouts.hostScreenName);
        screen = targetScreen ?? popoutScreen ?? Screens.focused;
        Popouts.close();
        Launcher.close();
        refreshShortcuts();
        keysOpen = true;
    }

    function closeKeys() {
        keysOpen = false;
    }

    function toggleKeys(targetScreen) {
        if (keysOpen)
            closeKeys();
        else
            openKeys(targetScreen);
    }

    function closeAll() {
        keysOpen = false;
    }

    // One whole sentence per action, so each reads in the session's language.
    function failureText(action) {
        switch (action) {
        case "lock": return I18n.tr("The screen could not be locked.");
        case "suspend": return I18n.tr("The computer could not be put to sleep.");
        case "reboot": return I18n.tr("The computer could not be restarted.");
        case "shutdown": return I18n.tr("The computer could not be shut down.");
        case "logout": return I18n.tr("You could not be logged out.");
        default: return I18n.format("The %1 action could not be completed.", [action]);
        }
    }

    function run(action) {
        if (sessionAction.running)
            return false;
        closeAll();
        actionError = "";
        actionOutput = "";
        actionInFlight = action;
        sessionAction.command = ["cybexos-session-action", action];
        sessionAction.running = true;
        return true;
    }

    function lock() {
        return run("lock");
    }

    function suspend() {
        return run("suspend");
    }

    function reboot() {
        return run("reboot");
    }

    function shutdown() {
        return run("shutdown");
    }

    function logout() {
        return run("logout");
    }

    Process {
        id: sessionAction

        property bool exitSeen: false
        property int lastExit: ProcHelpers.NOT_STARTED

        stdout: StdioCollector {
            onStreamFinished: root.actionOutput = text.trim()
        }
        stderr: StdioCollector {
            onStreamFinished: root.actionError = text.trim()
        }
        onExited: exitCode => {
            exitSeen = true;
            lastExit = exitCode;
        }
        onRunningChanged: {
            if (running) {
                exitSeen = false;
                lastExit = ProcHelpers.NOT_STARTED;
                return;
            }
            if (root.actionInFlight === "")
                return;
            const finishedAction = root.actionInFlight;
            root.actionInFlight = "";
            const code = exitSeen ? lastExit : ProcHelpers.NOT_STARTED;
            if (code !== 0) {
                const detail = root.actionError !== "" ? root.actionError
                    : root.failureText(finishedAction);
                root.actionError = detail;
                Notifs.send({
                    appName: "Session",
                    appIcon: "system-lock-screen",
                    summary: I18n.tr("Session action failed"),
                    body: detail
                });
            }
        }
    }

    Process {
        id: bindsQuery

        property bool exitSeen: false
        property int lastExit: ProcHelpers.NOT_STARTED
        property string output: ""
        property string errorText: ""

        command: ["hyprctl", "binds", "-j"]
        stdout: StdioCollector {
            onStreamFinished: bindsQuery.output = text
        }
        stderr: StdioCollector {
            onStreamFinished: bindsQuery.errorText = text
        }
        onExited: exitCode => {
            exitSeen = true;
            lastExit = exitCode;
        }
        onRunningChanged: {
            if (running) {
                exitSeen = false;
                lastExit = ProcHelpers.NOT_STARTED;
                output = "";
                errorText = "";
                return;
            }
            const code = exitSeen ? lastExit : ProcHelpers.NOT_STARTED;
            if (code !== 0) {
                root.shortcutGroups = [];
                root.shortcutsError = ProcHelpers.commandError("hyprctl", code, errorText);
                return;
            }
            const result = KeybindHelpers.fromJson(output);
            root.shortcutGroups = result.groups;
            root.shortcutsError = result.error;
        }
    }
}
