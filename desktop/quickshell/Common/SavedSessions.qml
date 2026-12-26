pragma Singleton
import QtQuick
import Quickshell

// Keep an in-flight restore alive if Settings closes or the person leaves
// the page. Only the helper reads terminal paths and the saved arrangements.
Singleton {
    id: root

    property var sessions: []
    property string startup: ""
    property string action: ""
    property string target: ""
    property string message: ""
    property string detail: ""
    property string tone: "info"
    readonly property bool busy: request.running
    signal saved(string name)

    function run(operation, name) {
        if (busy)
            return;
        action = operation;
        target = name ?? "";
        detail = "";
        tone = "info";
        message = action === "restore" ? I18n.format("Opening “%1”…", [target]) : "";
        request.command = ["cybexos-sessions", action].concat(action === "list" ? [] : ["--", target]);
        request.running = true;
    }

    function finish(code, body) {
        let reply;
        try { reply = JSON.parse(body); } catch (_) { reply = null; }
        if (code !== 0 || !reply || !reply.ok || !(Array.isArray(reply.sessions) || reply.sessions instanceof Array)) {
            tone = "error";
            message = action === "list" ? I18n.tr("Could not load saved desktops.")
                : action === "restore" ? I18n.tr("Could not open this desktop.")
                : action === "save" || action === "replace" ? I18n.tr("Could not save this desktop.")
                : I18n.tr("Could not change saved desktops.");
            detail = reply?.error ?? "";
            return;
        }
        sessions = reply.sessions;
        startup = reply.startup;
        if (action === "save" || action === "replace") {
            message = I18n.format("Saved “%1”.", [target]);
            if (action === "save")
                saved(target);
        } else if (action === "restore") {
            message = I18n.format("Opened “%1”.", [target]);
        } else if (action === "remove") {
            message = I18n.format("Removed “%1”. Your windows are still open.", [target]);
        }
        if (reply.skipped > 0) {
            tone = "warning";
            message = action === "restore" && !reply.placed
                ? I18n.tr("No windows could be opened.")
                : message + " " + (reply.skipped === 1 ? I18n.tr("Skipped one window.")
                    : I18n.format("Skipped %1 windows.", [reply.skipped]));
            detail = (reply.reasons || []).join(" ");
        }
    }

    CommandRequest {
        id: request
        timeoutMs: 40000
        onCompleted: (code, body) => root.finish(code, body)
    }
}
