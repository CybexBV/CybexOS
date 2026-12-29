// Every popout panel the shell can open, described once.
//
// Four hand-maintained key spaces used to disagree: Popouts' island map, the
// popout host's source map, the `registerPanel()` calls scattered through the
// bar modules, and the module ids in SettingsHelpers. Adding a panel meant
// remembering all four, and the Tailscale popout closing on any settings
// change was exactly what happens when you don't — it is in the first three
// but owned by no module, so the bar's "did my module go away" sweep closed
// it. panel-registry.test.cjs now fails when the maps drift apart.
//
// Keep this file free of Qt APIs so the test can run under Node.
//
// Fields:
//   name       the popout name, as passed to Popouts.openPanel() and
//              `cybexos-runtime ipc popouts toggle <name>` (the shell runs
//              by path, so a bare `qs ipc call` finds no config)
//   island     which bar section it hangs under when no caller says otherwise
//   source     the view, relative to the shell root (the popout host makes it
//              absolute against Quickshell.shellDir)
//   moduleId   the bar module that owns it, or "" for panels no module can
//              open. An owner-less panel must be left alone by the bar's
//              module sweep — that is the Tailscale bug above.
//
// Flags, all defaulting false/empty, each replacing a hardcoded name check:
//   centerAnchored       ignores its opener's anchor and stays centred on the
//                        bar, re-centring when the bar's geometry changes
//   fillsBody            its view owns the whole popout body rather than
//                        being laid out inside the standard padding
//   attached             the surface sits flush against the bar with no gap,
//                        retaining shared rounded corners (the edge drawer,
//                        the Day sheet)
//   edge                 "right" pins the surface to a screen edge instead
//                        of centring it on its trigger (the edge drawer):
//                        the right edge, or the left one when it opens from
//                        the bar's left section (edgeSide)
//   tab                  what the Control Center or a status icon's panel
//                        shows under this name: "overview" is the Control
//                        Center itself, the rest are the pages of
//                        Popovers/Drawer/StatusPopover.qml. The notifications'
//                        routing reads it too (Notifs.drawerTab)

var DRAWER_SOURCE = "Popovers/Drawer/DrawerPopover.qml";
var STATUS_SOURCE = "Popovers/Drawer/StatusPopover.qml";
var DAY_SHEET_SOURCE = "Popovers/DaySheetPopover.qml";
var WEATHER_SOURCE = "Popovers/WeatherPopover.qml";

var PANELS = [
    // The Control Center, which only its own button opens, and the small panel
    // of each other status icon, under that icon (owner's decision, 2026-12-29).
    { name: "control", island: "right", moduleId: "control", source: DRAWER_SOURCE, attached: true, edge: "right", tab: "overview" },
    { name: "audio", island: "right", moduleId: "vol", source: STATUS_SOURCE, attached: true, tab: "sound" },
    { name: "wifi", island: "right", moduleId: "wifi", source: STATUS_SOURCE, attached: true, tab: "network" },
    { name: "bluetooth", island: "right", moduleId: "bt", source: STATUS_SOURCE, attached: true, tab: "bluetooth" },
    { name: "tailscale", island: "right", moduleId: "", source: STATUS_SOURCE, attached: true, tab: "network" },
    { name: "battery", island: "right", moduleId: "batt", source: STATUS_SOURCE, attached: true, tab: "power" },
    { name: "notifications", island: "right", moduleId: "notifications", source: STATUS_SOURCE, attached: true, tab: "notifications" },

    // The clock opens the calendar sheet; the optional weather pill opens its
    // own compact weather sheet. Both stay centred under the bar.
    { name: "calendar", island: "center", moduleId: "clock", source: DAY_SHEET_SOURCE, attached: true, centerAnchored: true },
    { name: "weather", island: "center", moduleId: "weather", source: WEATHER_SOURCE, attached: true, centerAnchored: true },

    { name: "notes", island: "center", moduleId: "notes", source: "Popovers/NotesPopover.qml" },

    { name: "reminders", island: "center", moduleId: "indicators", source: "Popovers/ReminderPopover.qml" },
    { name: "media", island: "left", moduleId: "media", source: "Popovers/MediaPopover.qml" },
    // The island's compact transport leads to the full media panel. Its
    // workspace page also carries the tools that live off the clock.
    { name: "nowplaying", island: "center", moduleId: "", source: "Popovers/IslandPlayer.qml" },
    { name: "workspaces", island: "center", moduleId: "", source: "Popovers/IslandTools.qml" },
    // Everything that is going on, the person's Claude Code and Codex
    // sessions first.
    { name: "activity", island: "center", moduleId: "", source: "Popovers/IslandActivity.qml" },
    // Files at hand, dropped on the island and dragged out of it again.
    { name: "shelf", island: "center", moduleId: "", source: "Popovers/IslandShelf.qml" },
    { name: "overflow", island: "right", moduleId: "", source: "Popovers/OverflowPopover.qml" },
    // The menu of a tray icon, whichever was asked for (Common/TrayMenu.qml).
    { name: "traymenu", island: "right", moduleId: "", source: "Popovers/TrayMenuPopover.qml" },

    // Compatibility route for bar actions and `popouts open settings` IPC.
    // Popouts forwards it to the independent window before mapping a popout.
    {
        name: "settings",
        island: "center",
        moduleId: "",
        source: "Settings/SettingsView.qml"
    }
];

// Bar modules that own no panel of their own. `ws` has no detail view,
// `tray` opens each item's own menu ("traymenu"). `assistant`
// shows and hides the assistant's own overlay; "updates" opens the Software
// Update window. Listed so the
// test can insist the module id and panel spaces account for each other
// completely rather than silently tolerating a typo'd moduleId.
var PANEL_LESS_MODULES = ["ws", "tray", "assistant", "updates"];

var SETTINGS = "settings";
var NOTES = "notes";

function byName(name) {
    for (var i = 0; i < PANELS.length; i++) {
        if (PANELS[i].name === name)
            return PANELS[i];
    }
    return null;
}

function names() {
    return PANELS.map(function (p) { return p.name; });
}

function island(name) {
    var panel = byName(name);
    return panel ? panel.island : "right";
}

function moduleFor(name) {
    var panel = byName(name);
    return panel ? panel.moduleId : "";
}

function panelForModule(moduleId) {
    for (var i = 0; i < PANELS.length; i++) {
        if (PANELS[i].moduleId === moduleId && moduleId !== "")
            return PANELS[i].name;
    }
    return "";
}

// True when no bar module can own this panel, so the bar's sweep for
// "the module behind the open popout went away" must skip it.
function ownerless(name) {
    return moduleFor(name) === "";
}

function centerAnchored(name) {
    var panel = byName(name);
    return !!(panel && panel.centerAnchored);
}

function attached(name) {
    var panel = byName(name);
    return !!(panel && panel.attached);
}

function edge(name) {
    var panel = byName(name);
    return panel && panel.edge ? panel.edge : "";
}

// The screen edge an edge drawer pins to: the side of the bar section it
// opened from, so a Control Center button moved to the left section opens its
// drawer on the left. Anything but the left section keeps the right edge; a panel
// without an edge returns "".
function edgeSide(name, island) {
    if (edge(name) === "")
        return "";
    return island === "left" ? "left" : "right";
}

function drawerTab(name) {
    var panel = byName(name);
    return panel && panel.tab ? panel.tab : "";
}

// The page a status icon's panel shows under this name, "" for any other panel.
function statusPage(name) {
    var panel = byName(name);
    return panel && panel.source === STATUS_SOURCE ? panel.tab : "";
}

// The panel name that presents a page. First declaration wins, which keeps the
// canonical names (audio/wifi/battery/notifications).
function nameForTab(tab) {
    for (var i = 0; i < PANELS.length; i++) {
        if (PANELS[i].tab === tab)
            return PANELS[i].name;
    }
    return "";
}

function fillsBody(name) {
    var panel = byName(name);
    return !!(panel && panel.fillsBody);
}

// { name: island } and { name: source }, for the QML properties that want a
// plain map to index rather than a call per lookup.
function islandMap() {
    var out = {};
    PANELS.forEach(function (p) { out[p.name] = p.island; });
    return out;
}

function sourceMap(prefix) {
    var base = prefix === undefined ? "" : prefix;
    var out = {};
    PANELS.forEach(function (p) { out[p.name] = base + p.source; });
    return out;
}

var exported = {
    PANELS: PANELS,
    PANEL_LESS_MODULES: PANEL_LESS_MODULES,
    SETTINGS: SETTINGS,
    NOTES: NOTES,
    byName: byName,
    names: names,
    island: island,
    moduleFor: moduleFor,
    panelForModule: panelForModule,
    ownerless: ownerless,
    centerAnchored: centerAnchored,
    attached: attached,
    edge: edge,
    edgeSide: edgeSide,
    drawerTab: drawerTab,
    statusPage: statusPage,
    nameForTab: nameForTab,
    fillsBody: fillsBody,
    islandMap: islandMap,
    sourceMap: sourceMap
};

if (typeof module !== "undefined" && module.exports)
    module.exports = exported;
