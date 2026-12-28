// Each Settings page's own colour, as the sidebar's marks wear it
// (Settings/PageIcon.qml) and as Ask Cybex shows a setting it changed or
// points at (Assistant/AssistantFact.qml). White glyphs stay readable on all
// of them, in either theme.
.pragma library

var COLOURS = {
    home: "#627389", appearance: "#7846d9", wallpaper: "#0c876e",
    bar: "#3764cb", workspaces: "#7851bd", notifications: "#d33953",
    plugins: "#67788e", displays: "#286dd7", sound: "#d84b27", network: "#1178ce",
    touchpad: "#687a93", keyboard: "#625dc1", power: "#16864b",
    security: "#0d8185", accounts: "#306cbd", assistant: "#874fc5",
    applications: "#3169d7", region: "#08848f", backup: "#b86b12"
};

function of(pageId) {
    return COLOURS[pageId] || COLOURS.home;
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { COLOURS: COLOURS, of: of };
