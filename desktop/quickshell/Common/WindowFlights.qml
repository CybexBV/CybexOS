pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "DockHelpers.js" as DockHelpers
import "WindowCommands.js" as WindowCommands

// Where windows come from and go to: the first window of an app grows out of
// the icon it was started from, and a minimized one goes into its icon in the
// dock, or, where there is none, into the number of its workspace on the bar,
// and comes back out of it. Hyprland draws that
// (desktop/hypr/window_flight.lua, with the titlebars plugin); this only tells
// it where the icons are, and whose window to expect. Without the plugin
// nothing listens, and windows open and go as they always did.
Singleton {
    id: root

    // The dock's icons on each output that shows one (DockWindow.qml):
    // { size, icons: { app key: { x, y } } }, counted from the middle of the
    // dock's lower edge, which holds still while the dock grows and shrinks.
    property var docks: ({})

    // The workspaces on each output's bar (Bar/Workspaces.qml): { size,
    // places: [{ id, x, y }] }, counted from the bar's top left corner.
    property var bars: ({})

    function setBar(output, bar) {
        const next = Object.assign({}, bars);
        if (bar)
            next[output] = bar;
        else
            delete next[output];
        if (JSON.stringify(next) !== JSON.stringify(bars))
            bars = next;
    }

    // Whether the bar keeps what is minimized on that output: only while there
    // is no dock, which shows it better.
    function barKeeps(output) { return output !== "" && docks[output] === undefined; }

    // Whether Hyprland has the plugin that draws them: the dock's icon, or the
    // number on the bar, then catches a minimized window only as it gets there.
    readonly property bool drawn: DesktopWorkspaces.titlebarsAvailable

    function setDock(output, dock) {
        const next = Object.assign({}, docks);
        if (dock)
            next[output] = dock;
        else
            delete next[output];
        docks = next;
    }

    // What Hyprland was last told of each output's dock and bar, and what it is
    // to be told.
    property var told: ({})
    readonly property var wanted: {
        const lines = {};
        for (const output of Object.keys(docks))
            lines["dock " + output] = WindowCommands.flightDock(output, docks[output].size,
                DockHelpers.windowPlaces(Dock.apps, docks[output].icons));
        for (const output of Object.keys(bars))
            lines["bar " + output] = WindowCommands.flightBar(output, bars[output].size, bars[output].places);
        return lines;
    }
    onWantedChanged: settle.restart()

    // Icons come one by one as the desktop starts, and a dock that makes room
    // changes a few times.
    Timer {
        id: settle
        interval: Theme.brief
        onTriggered: root.tell()
    }

    function tell() {
        if (teller.running)
            return;
        for (const whose of new Set([...Object.keys(wanted), ...Object.keys(told)])) {
            const output = whose.slice(whose.indexOf(" ") + 1);
            const line = wanted[whose] ?? (whose.startsWith("bar ") ? WindowCommands.flightBar(output, 1, [])
                : WindowCommands.flightDock(output, 0, []));
            if (line === "" || line === (told[whose] ?? ""))
                continue;
            told[whose] = line;
            if (wanted[whose] === undefined)
                delete told[whose];
            teller.command = ["hyprctl", "eval", line];
            teller.running = true;
            return;
        }
    }

    Process {
        id: teller
        onRunningChanged: if (!running) Qt.callLater(root.tell)
    }

    // Hyprland starts afresh with each configuration it reads (shell.qml).
    function compositorReloaded() {
        told = {};
        settle.restart();
    }

    // An app was started. `origin` is the icon that was clicked, if any:
    // { layer, output, x, y, size }, in its surface. Its icon in the dock,
    // which breathes until the window is there, goes before that.
    function started(entry, origin) {
        if (!entry || Theme.reducedMotion || GameMode.active)
            return;
        const output = origin && origin.output ? origin.output : Screens.focused ? Screens.focused.name : "";
        const dock = docks[output];
        const icon = dock ? dock.icons[DockHelpers.appKey(entry.id, "", "")] : undefined;
        const from = icon ? { layer: "qs-dock", output: output, x: icon.x, y: icon.y, size: dock.size, edge: true }
            : origin;
        if (!from)
            return;
        // The dock knows the default terminal; asking it would start it where
        // no dock is.
        const line = WindowCommands.flightStarted(DockHelpers.windowNames(entry, WebApps.apps,
            dock ? Dock.terminalId : "kitty"), from);
        if (line !== "")
            Quickshell.execDetached(["hyprctl", "eval", line]);
    }
}
