// The Control Center's tiles (Popovers/Drawer/ControlTiles.qml draws them,
// Settings.controlTiles says which are on it): each one's mark and name.
// `tool` does one thing and closes the Control Center, so it is never on.
// Labels are translated where they are shown (tests/quickshell/i18n-keys.cjs
// reads them from here). Keep this file free of Qt APIs.
var TILES = {
    dark: { glyph: "dark_mode", label: "Dark mode" },
    focus: { glyph: "notifications_off", label: "Focus" },
    night: { glyph: "sunset", label: "Night light" },
    awake: { glyph: "coffee", label: "Stay awake" },
    screenshot: { glyph: "photo_camera", label: "Screenshot", tool: true },
    record: { glyph: "videocam", label: "Record", tool: true },
    game: { glyph: "sports_esports", label: "Game mode" },
    dictate: { glyph: "mic", label: "Dictate", tool: true },
    colour: { glyph: "palette", label: "Pick colour", tool: true },
    ocr: { glyph: "document_scanner", label: "Copy text", tool: true },
    shortcuts: { glyph: "keyboard", label: "Shortcuts", tool: true }
};

function tile(id) {
    return TILES[id] || null;
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { TILES: TILES, tile: tile };
