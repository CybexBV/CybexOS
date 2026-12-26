pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import "DictationTargetHelpers.js" as Helpers
import "DockHelpers.js" as DockHelpers
import "WindowCommands.js" as WindowCommands

// Where dictated words would go right now: the window in use, or a box of the
// shell's own that has the keyboard. The orb shows it while you speak, and a
// dictation is typed only when it is still the same (docs/dictation.md).
//
// Hyprland's focus follows the mouse, so this can change without a click. Its
// events name the window at once, where Hyprland.activeToplevel lags behind and
// is empty after a restart of the shell; until the first event, it is asked.
Singleton {
    id: root

    property bool heard: false
    property string address: ""
    property string appClass: ""
    property string title: ""

    // The shell's own surfaces are no windows to Hyprland.
    readonly property string box: Launcher.open ? I18n.tr("Launcher")
        : Assistant.present && Assistant.focusRequested ? "Ask Cybex"
        : Popouts.open ? "Cybex OS" : ""
    // These hold the keyboard for something else: a password, a choice.
    readonly property bool blocked: NetworkOverlayState.authenticationActive || Overview.open
        || WindowSwitcher.open || CaptureStudio.open || Dictation.historyOpen
        || NetworkOverlayState.open || Session.keysOpen
    readonly property bool present: !blocked && (box !== "" || address !== "")

    // As the dock calls it. One of several windows of an app says which it is.
    readonly property var app: ({entryId: Dock.entryIdFor(appClass), appId: appClass})
    readonly property bool shellWindow: DockHelpers.isShellWindow(appClass)
    readonly property string name: !present ? "" : box !== "" ? box
        : shellWindow || appClass === "" ? title || "Cybex OS" : Dock.titleFor(app)
    readonly property string detail: {
        if (!present || box !== "" || shellWindow || title === name)
            return "";
        const alike = Hyprland.toplevels.values.filter(window => window && window.wayland
            && window.wayland.appId === appClass);
        return alike.length > 1 ? title : "";
    }
    readonly property string icon: !present || box !== "" || shellWindow || appClass === "" ? "" : Dock.iconFor(app)

    function snapshot() {
        return {address: address, box: box, blocked: blocked, appClass: box !== "" ? "" : appClass,
            name: name, detail: detail, icon: icon};
    }

    // `window` is the address Hyprland gave just now, which these events may
    // not have reported yet.
    function allows(target, window) {
        return Helpers.allows(target, {address: WindowCommands.bareAddress(window), box: box, blocked: blocked});
    }

    Connections {
        target: Hyprland

        function onRawEvent(event) {
            if (event.name === "activewindow") {
                const data = String(event.data || "");
                const comma = data.indexOf(",");
                root.appClass = comma < 0 ? data : data.slice(0, comma);
                root.title = comma < 0 ? "" : data.slice(comma + 1);
            } else if (event.name === "activewindowv2") {
                root.address = WindowCommands.bareAddress(event.data);
                root.heard = true;
            }
        }
    }

    Process {
        running: true
        command: ["hyprctl", "-j", "activewindow"]
        stdout: StdioCollector {
            onStreamFinished: {
                if (root.heard)
                    return;
                try {
                    const window = JSON.parse(text);
                    root.appClass = String(window.class || "");
                    root.title = String(window.title || "");
                    root.address = WindowCommands.bareAddress(window.address);
                } catch (error) {
                    console.warn("could not read the window in use:", error);
                }
            }
        }
    }
}
