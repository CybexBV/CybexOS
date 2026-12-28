// The Control Center's switches (Popovers/Drawer/ControlSwitches.qml draws
// them, Settings.controlTiles says which are on it): each one's mark, name
// and colour. The colours are the family of the Settings sidebar's marks
// (Settings/PageIcon.qml); a white glyph reads on every one of them. `options`
// is a switch with a tray of its own; `tool` does one thing and closes the
// Control Center, so it is never on. Labels are translated where they are
// shown (tests/quickshell/i18n-keys.cjs reads them from here).
// Keep this file free of Qt APIs.
var TILES = {
    dark: { glyph: "dark_mode", label: "Dark mode", colour: "#6a57e2" },
    focus: { glyph: "notifications_off", label: "Focus", colour: "#a44bc9", options: true },
    night: { glyph: "sunset", label: "Night light", colour: "#c9730f", options: true },
    awake: { glyph: "coffee", label: "Stay awake", colour: "#178a55", options: true },
    screenshot: { glyph: "photo_camera", label: "Screenshot", colour: "#0d8185", tool: true },
    record: { glyph: "videocam", label: "Record", colour: "#c23446", tool: true },
    game: { glyph: "sports_esports", label: "Game mode", colour: "#7846d9" },
    dictate: { glyph: "mic", label: "Dictate", colour: "#306cbd", tool: true },
    colour: { glyph: "palette", label: "Pick colour", colour: "#b0561b", tool: true },
    ocr: { glyph: "document_scanner", label: "Copy text", colour: "#5a6b86", tool: true },
    shortcuts: { glyph: "keyboard", label: "Shortcuts", colour: "#625dc1", tool: true }
};

// The two connections' colours, beside the switches'.
var CONNECTIONS = { wifi: "#1f86ea", bluetooth: "#4d63e6" };

function tile(id) {
    return TILES[id] || null;
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { TILES: TILES, CONNECTIONS: CONNECTIONS, tile: tile };
