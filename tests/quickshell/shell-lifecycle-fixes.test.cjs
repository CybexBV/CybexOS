// Lifecycle and churn fixes across the launcher, notifications, notes,
// palette and clipboard providers. The pure halves are tested directly; the
// QML halves are pinned by source so a later edit cannot quietly restore the
// old shape.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir, load } = require("./shell.cjs");

const Notif = load("NotifHelpers.js");
const Providers = load("LauncherProviders.js");

function read(relative) {
    return fs.readFileSync(path.join(shellDir, relative), "utf8");
}

test("a minute countdown wakes when its label changes and at the deadline", () => {
    const until = 10 * 60000;
    // 9 min 30 s left reads "10 min"; it becomes "9 min" 30 s later.
    assert.equal(Notif.countdownTickMs(until, until - 9.5 * 60000), 30000);
    // Exactly on a boundary: a full minute until the next label.
    assert.equal(Notif.countdownTickMs(until, until - 5 * 60000), 60000);
    // The last minute waits for the deadline itself.
    assert.equal(Notif.countdownTickMs(until, until - 12000), 12000);
    assert.equal(Notif.countdownTickMs(until, until), 0);
    assert.equal(Notif.countdownTickMs(until, until + 5), 0);
    assert.equal(Notif.countdownTickMs(until, until - 60001), 50,
        "an early coarse-timer wake-up must not spin");
    assert.equal(Notif.countdownTickMs(until, until - 60001, 1), 1);
});

test("Do Not Disturb no longer ticks every second", () => {
    const notifs = read("Common/Notifs.qml");
    assert.doesNotMatch(notifs, /interval:\s*1000\b/);
    assert.match(notifs, /Helpers\.countdownTickMs\(Settings\.notifDndUntilMs, dndClockMs\)/);
    assert.match(notifs, /function onNotifDndUntilMsChanged\(\)[\s\S]*?root\.scheduleDndTick\(\)/);
});

test("a replaced notification updates its toast and history entry in place", () => {
    const notifs = read("Common/Notifs.qml");
    for (const name of ["summaryChanged", "bodyChanged", "appIconChanged",
        "imageChanged", "urgencyChanged", "actionsChanged", "hintsChanged"])
        assert.match(notifs, new RegExp(`"${name}"`));
    assert.match(notifs, /notif\[name\]\.connect\(changed\)/);
    assert.match(notifs, /notif\[name\]\.disconnect\(changed\)/,
        "a closed notification must drop its replacement handlers");
    assert.match(notifs, /const changes = Object\.assign\(\{ actions: notif\.actions,[\s\S]*?root\.describe\(root\.remoteSource\(notif\)\)\)/);
    assert.match(notifs, /root\.updateEntry\(entry\.key, changes\)/);
    assert.match(notifs, /Qt\.callLater\(refresh\)/,
        "one replacement changes many properties; rebuild once");
});

test("the drawer's hour boundary only re-slices when it moves", () => {
    const drawer = read("Popovers/Drawer/DrawerNotifications.qml");
    assert.match(drawer, /readonly property int recentCount:/);
    assert.match(drawer, /recent:\s*entries\.slice\(0, recentCount\)/);
    assert.match(drawer, /earlier:\s*entries\.slice\(recentCount\)/);
    assert.doesNotMatch(drawer, /entries\.filter\(/);
    assert.equal((drawer.match(/model:\s*ScriptModel\s*\{/g) || []).length, 2,
        "both card lists keep surviving delegates");
});

test("launcher commands run detached, with the text passed as an argument", () => {
    const launcher = read("Common/Launcher.qml");
    assert.doesNotMatch(launcher, /id:\s*commandProc|StdioCollector/);
    // AppEnvironment.run is Quickshell.execDetached with the session's
    // variables (app-environment.test.cjs).
    assert.match(launcher, /AppEnvironment\.run\(\["sh", "-c",[\s\S]*?'sh -c "\$1"[\s\S]*?"sh", command\]\)/);
    assert.match(launcher, /notify-send --app-name="Cybex OS" "Launcher command failed"/);
});

test("the cards of notes are kept while one is edited, and edits are debounced", () => {
    const columns = read("Popovers/Notes/NoteColumns.qml");
    assert.match(columns, /model: ScriptModel \{\s*values: root\.ids\.slice\(0, root\.made\)/,
        "cards are keyed by their note's id, so a save does not build them again");
    const editor = read("Popovers/Notes/NoteEditor.qml");
    assert.match(editor, /onTyped: \{\s*root\.touched = true;\s*saveTimer\.restart\(\);/);
    const leave = editor.slice(editor.indexOf("function leave("), editor.indexOf("function remove("));
    assert.match(leave, /save\(\);\s*writing = false;[\s\S]*Notes\.flush\(\);/,
        "what is inside the debounce window must be saved before closing");
});

test("the palette is gated on wallpaper mode, bounded, and keyed by file", () => {
    const palette = read("Common/Palette.qml");
    assert.match(palette, /Settings\.paletteMode !== "wallpaper"/);
    assert.match(palette, /function onPaletteModeChanged\(\)/);
    assert.match(palette, /\["timeout", "20s"\]\.concat\(\["matugen"/);
    assert.match(palette, /\["stat", "-L", "-c", "%Y %s", "--", activeIdentity\]/);
    assert.match(palette, /PaletteHelpers\.readCache\(cacheStore\.text\(\), identity, stamp\)/);
    assert.match(palette, /serializeCache\(completedIdentity,\s*palette, completedStamp, cacheStore\.text\(\)\)/);
});

test("clipboard watchers restart with a bounded backoff", () => {
    assert.equal(Providers.watcherRestartDelayMs(0), 1000);
    assert.equal(Providers.watcherRestartDelayMs(1), 2000);
    assert.equal(Providers.watcherRestartDelayMs(5), 32000);
    assert.equal(Providers.watcherRestartDelayMs(6), 60000);
    assert.equal(Providers.watcherRestartDelayMs(500), 60000);
    assert.equal(Providers.watcherRestartDelayMs(-3), 1000);
    assert.equal(Providers.watcherRestartDelayMs(undefined), 1000);

    const providers = read("Common/LauncherProviders.qml");
    assert.match(providers, /component ClipboardWatcher: Process/);
    assert.match(providers, /ProviderHelpers\.watcherRestartDelayMs\(failures\)/);
    assert.equal((providers.match(/ClipboardWatcher \{\s*watch: "wl-paste --type (text|image) --watch "/g) || []).length, 2);
});

test("emoji data is read only once the Emoji tab is used", () => {
    const providers = read("Common/LauncherProviders.qml");
    assert.match(providers,
        /path:\s*root\.emojiRequested \? Quickshell\.shellPath\("assets\/emoji\/emoji\.tsv"\) : ""/);
    assert.match(providers, /activeProviderId === "emoji"\)\s*root\.emojiRequested = true;/);
    assert.match(read("LauncherView.qml"), /id: emojiPage[\s\S]*?active: LauncherProviders\.emojiRequested/);
});
