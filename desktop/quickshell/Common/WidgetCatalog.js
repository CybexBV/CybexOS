// What each bar widget is called on screen.
//
// The ids stay where they were: SettingsHelpers.MODULE_IDS is the schema the
// settings file is written in terms of, and renaming those would need a
// migration for no gain the user can see. This file owns only the words, so
// `wifi` can present itself as "Network" without touching a stored key.
//
// It exists as its own file because two surfaces now name a widget: the
// settings list, and the proxy that follows the pointer when a widget is
// dragged along the bar itself. Reading both from one table is what keeps
// them from drifting apart.
//
//   name    the full label — settings rows, drag proxies, announcements
//   short   the miniature label for the settings page's bar preview
//   tag     when the widget shows itself, when that is not "always"
//   detail  whether it has detail text the bar may compact away

var WIDGETS = {
    ws: { name: "Workspaces", short: "Workspaces", glyph: "view_quilt", description: "Switch between your workspaces." },
    media: { name: "Media", short: "Media", tag: "while playing", detail: true, glyph: "music_note", description: "See the current track and control playback." },
    indicators: { name: "Indicators", short: "Indicators", tag: "clock-side", glyph: "tune", description: "Quick actions and recording indicators beside the clock." },
    clock: { name: "Clock", short: "Clock", detail: true, glyph: "schedule", description: "Time, date, and calendar." },
    weather: { name: "Weather", short: "Weather", detail: true, glyph: "cloud", description: "Local conditions and forecast." },
    notes: { name: "Notes", short: "Notes", glyph: "edit_note", description: "Capture and revisit your notes." },
    updates: { name: "Updates", short: "Updates", tag: "when pending", detail: true, glyph: "update", description: "Check software updates and installation progress." },
    tray: { name: "System tray", short: "System tray", tag: "when populated", glyph: "apps", description: "Access background applications." },
    assistant: { name: "Assistant", short: "Assistant", glyph: "assistant", description: "Open Ask Cybex to ask a question or change a setting." },
    notifications: { name: "Notifications", short: "Notifications", detail: true, glyph: "notifications", description: "Open notification history and unread messages." },
    vol: { name: "Volume", short: "Volume", detail: true, glyph: "volume_up", description: "Adjust volume and audio devices." },
    wifi: { name: "Network", short: "Network", glyph: "wifi", description: "Manage network connections." },
    bt: { name: "Bluetooth", short: "Bluetooth", tag: "when connected", glyph: "bluetooth", description: "Manage connected Bluetooth devices." },
    batt: { name: "Battery", short: "Battery", tag: "on laptops", detail: true, glyph: "battery_full", description: "Monitor battery charge and power status." },
    control: { name: "Control Center", short: "Control Center", glyph: "tune", description: "Open Control Center from the Cybex OS button. Configure its tabs, overview, and behaviour." }
};

// What the island can keep beside its clock (SettingsHelpers.ISLAND_ITEMS):
// its name, and when "when needed" shows it. Those that are widgets on the
// full bar too have their name from there.
var ISLAND = {
    media: { needed: "While music plays" },
    reminders: { name: "Reminders", glyph: "alarm", needed: "In a reminder's last hour" },
    assistant: { name: "Ask Cybex", needed: "While it works or waits for you" },
    shelf: { name: "Shelf", glyph: "inbox", needed: "While something lies on it" },
    notifications: { needed: "While some are unread" },
    updates: { needed: "When one waits or runs" },
    clock: {},
    date: { name: "Date", glyph: "event" },
    weather: {},
    vol: { needed: "While muted" },
    wifi: { needed: "Without an internet connection" },
    bt: { needed: "While a device is connected" },
    batt: { needed: "When it is low" },
    modes: { name: "Modes", glyph: "coffee", needed: "Stay awake, Focus, night light and game mode, while on" }
};

function islandItem(id) {
    var item = ISLAND[id] || {}, known = WIDGETS[id] || {};
    return { name: item.name || known.name || id, glyph: item.glyph || known.glyph || "widgets",
        needed: item.needed || "" };
}

// Never null: a widget id that outlived its catalog entry still has to draw a
// settings row and a drag proxy, and the raw id reads better there than a
// blank label would.
function widget(id) {
    return WIDGETS[id] || { name: id, short: id };
}

function widgetName(id) {
    return widget(id).name;
}

var exported = {
    WIDGETS: WIDGETS,
    islandItem: islandItem,
    widget: widget,
    widgetName: widgetName
};

if (typeof module !== "undefined" && module.exports)
    module.exports = exported;
