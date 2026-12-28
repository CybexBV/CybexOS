// What Cybex OS itself sends (NotifIcon.qml, Notifs.qml): each sender's mark,
// a white glyph on its own colour as its Settings page wears it, and the
// sentences its tools send in English, which are translated where they show.
.pragma library
.import "PageColours.js" as PageColours

var RED = "#e5484d";

// By the name a tool gives itself. `icon`: its own icon comes first, and the
// mark stands in where the theme doesn't have it. `wide`: a flat glyph, drawn
// larger to weigh as much as the others.
var SENDERS = {
    "Screenshot": { glyph: "photo_camera", tint: PageColours.of("displays"),
        glyphs: { "Edit": "pencil" },
        says: ["Screenshot saved", "Screenshot copied", "Copied, and in Pictures", "Copied, and in another folder",
            "In Pictures", "In another folder", "Paste it anywhere",
            "The screenshot failed", "Edit", "Text copied"] },
    "Screen recording": { glyph: "videocam", tint: PageColours.of("notifications"),
        says: ["Recording the screen", "Recording a window", "Recording part of the screen",
            "Recording the screen, with you in it", "Recording a window, with you in it", "Recording part of the screen, with you in it",
            "Super+Shift+` or the menubar stops it", "Recording saved", "In Videos", "Recording stopped", "The recording didn't start",
            "The recording didn't stop", "Press the shortcut again", "There is no window to record", "No camera found",
            "Recording without you in it"] },
    "Text from screen": { glyph: "document_scanner", tint: PageColours.of("workspaces"),
        says: ["Text copied", "Link copied", "Wi-Fi details copied", "No text found there", "That part of the screen couldn't be read",
            "The text couldn't be read"] },
    "Colour picker": { glyph: "palette", tint: PageColours.of("workspaces"), says: ["Colour copied"] },
    "Battery": { glyph: "battery_1_bar", tint: PageColours.of("backup"), wide: true, says: [] },
    "Software Update": { glyph: "update", tint: PageColours.of("applications"), icon: true, says: [] },
    "Cybex OS": { glyph: "settings", tint: PageColours.of("home"), says: ["There is no picture to paste", "Copy one first"] },
    "Cybex OS Settings": { glyph: "settings", tint: PageColours.of("home"), says: [] },
    "Session": { glyph: "power_settings_new", tint: PageColours.of("security"), says: [] },
    "Ask Cybex": { glyph: "auto_awesome", tint: PageColours.of("assistant"), says: [] },
    "Dictation": { glyph: "mic", tint: PageColours.of("assistant"), says: [] },
    "Backups": { glyph: "database", tint: PageColours.of("backup"), says: [] },
    "Game mode": { glyph: "sports_esports", tint: PageColours.of("applications"), says: [] },
    "Reminders": { glyph: "alarm", tint: PageColours.of("backup"), says: [] }
};

function of(appName) {
    return Object.prototype.hasOwnProperty.call(SENDERS, appName) ? SENDERS[appName] : null;
}

// Whether a tool's text is one of its own sentences: only those are
// translated, never what it read, copied or was told.
function says(sender, text) {
    return !!sender && sender.says.indexOf(text) >= 0;
}

// The glyph for one of a tool's buttons, "" for none.
function buttonGlyph(sender, label) {
    return (sender && sender.glyphs && sender.glyphs[label]) || "";
}

// Every sentence and name, for the catalogs (tests/quickshell/i18n-keys.cjs).
function texts() {
    var all = Object.keys(SENDERS);
    for (var name in SENDERS)
        all = all.concat(SENDERS[name].says);
    return all;
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { RED: RED, SENDERS: SENDERS, of: of, says: says, buttonGlyph: buttonGlyph, texts: texts };
