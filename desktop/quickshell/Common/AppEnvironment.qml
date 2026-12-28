pragma Singleton
import QtQuick
import Quickshell
import "AppEnvironmentHelpers.js" as AppEnvironmentHelpers

// Programs the shell starts get the session's QT_QPA_PLATFORMTHEME, not the
// shell's empty one (AppEnvironmentHelpers.js says why). The session's value
// is the user manager's environment, read once when the shell starts; that
// also holds for a shell run from a checkout on an older installation. Until
// it is read, or if it cannot be, apps get the shell's environment as before.
Singleton {
    id: root

    property bool loaded: false
    // Variables to set (a string) or remove (null) in every program started.
    property var overrides: ({})

    // Quickshell.execDetached()'s context for `command`, with `extra` over
    // the session's variables.
    function context(command, extra) {
        return AppEnvironmentHelpers.context(command, overrides, extra);
    }

    // An app's command (a list), started in a scope of its own in app.slice
    // rather than in the shell's memory group (cybexos-launch).
    function scoped(command) {
        return AppEnvironmentHelpers.scoped(command);
    }

    // Starts a program (a command list) as the session would.
    function run(command) {
        Quickshell.execDetached(context(scoped(command)));
    }

    // Keep the address/path as one argument. Use the same MIME associations
    // as the desktop and retain xdg-open for handlers GIO cannot start.
    function openDefault(target) {
        run(["sh", "-c", 'gio open -- "$1" || exec xdg-open "$1"', "open", target]);
    }

    // The file manager marks the file; one that can't opens its folder.
    function showInFiles(path) {
        const url = "file://" + encodeURI(path).replace(/\?/g, "%3F").replace(/#/g, "%23").replace(/'/g, "%27");
        run(["sh", "-c",
            'gdbus call --session --dest org.freedesktop.FileManager1 --object-path /org/freedesktop/FileManager1'
            + ' --method org.freedesktop.FileManager1.ShowItems "[\'$1\']" "" >/dev/null 2>&1 || gio open -- "$2"',
            "show", url, path.replace(/\/$/, "").split("/").slice(0, -1).join("/") || "/"]);
    }

    CommandRequest {
        id: request
        command: ["systemctl", "--user", "show-environment"]
        timeoutMs: 10000
        onCompleted: (code, body, stderr) => {
            if (code === 0)
                root.overrides = AppEnvironmentHelpers.overridesFrom(body);
            else
                console.warn("app environment: could not read the session's environment:",
                    String(stderr || "").trim() || "exit " + code);
            root.loaded = true;
        }
    }

    Component.onCompleted: request.running = true
}
