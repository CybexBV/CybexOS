// Pure command-palette routing and result helpers shared by QML and Node tests.
// Keep this file free of Qt APIs: LauncherProviders.qml owns processes and
// desktop objects, while this module keeps provider contracts deterministic.

var PROVIDERS = [
    { id: "files", prefix: "/", label: "Files", glyph: "folder", enter: "open" },
    { id: "command", prefix: ">", label: "Run", glyph: "terminal", enter: "run" },
    { id: "calculator", prefix: "=", label: "Calculator", glyph: "calculate", enter: "copy" },
    { id: "web", prefix: "@", label: "Web", glyph: "public", enter: "search" },
    { id: "windows", prefix: "$", label: "Windows", glyph: "web_asset", enter: "focus" },
    { id: "clipboard", prefix: ";", label: "Clipboard", glyph: "content_paste", enter: "copy" },
    { id: "emoji", prefix: ":", label: "Emoji", glyph: "mood", enter: "paste" },
    { id: "actions", prefix: "!", label: "Actions", glyph: "bolt", enter: "run" },
    // The first tab, and where the launcher opens. Empty it is the apps
    // themselves; whatever is typed there is looked for everywhere.
    { id: "apps", prefix: "", label: "Apps", glyph: "search", enter: "launch" }
];

// The tabs, in display order. The remaining providers stay available as
// explicit keyboard prefixes. A typed prefix lights the tab it belongs to
// ("/" Files, "!" Actions, ";" Clipboard, ":" Emoji).
var TAB_IDS = ["apps", "files", "actions", "clipboard", "emoji"];
var TAB_LABELS = { apps: "Apps", files: "Files", actions: "Actions", clipboard: "Clipboard", emoji: "Emoji" };

// What Enter does on each provider's rows, for the launcher's key hint.
var ENTER_LABELS = {
    files: "Open", command: "Run", calculator: "Copy", web: "Search",
    windows: "Switch", clipboard: "Paste", emoji: "Paste", actions: "Run",
    apps: "Open"
};

function enterLabel(providerId) {
    return ENTER_LABELS[String(providerId || "")] || "Open";
}

// The Actions tab is a curated command palette. `verb` is what an entry does,
// and is searched with it; `group` is the heading it stands under. What people
// reach for daily comes first and what is set up once comes late. Order here
// is display order.
var VERBS = [
    { id: "install", label: "Install" },
    { id: "remove", label: "Remove" },
    { id: "setup", label: "Set up" },
    { id: "toggle", label: "Toggle" },
    { id: "update", label: "Update" },
    { id: "capture", label: "Capture" },
    { id: "system", label: "System" }
];
var ACTION_GROUPS = [
    { id: "system", label: "System" },
    { id: "capture", label: "Capture" },
    { id: "toggle", label: "On or off" },
    { id: "setup", label: "Apps and setup" },
    { id: "more", label: "More" },
    { id: "own", label: "Your actions" }
];

// Commands resolve packaged helpers through the managed desktop's PATH.
// "{argument}" is replaced by
// the whole typed argument as one argv element, never spliced into a word.
//
// An entry is one of:
//   command:      argv run detached once the launcher has closed
//   settingsPage: a Cybex OS Settings page id (settingsKey scrolls to a row)
//   tab:          one of the launcher's own tabs
//   neither:      a built-in handled by id in LauncherProviders.qml
// `argument` asks for one text value first; `choices` picks one item from a
// list the shell loads (installed web apps); `requires` hides an entry while
// that installation feature is off; `settle` waits for the launcher to leave
// the screen so a capture never includes it.
//
// Factory reset is deliberately absent: it stays behind Settings' own
// confirmation and is never one mistyped Enter away.
var BUILTIN_ACTIONS = [
    {
        id: "settings",
        shortcut: "shell.settings",
        verb: "system", group: "system",
        name: "Settings",
        subtitle: "Appearance, bar, widgets and system",
        keywords: ["preferences", "configuration", "shell"],
        glyph: "settings"
    },
    {
        id: "updates-open",
        verb: "update", group: "system",
        name: "Software Update",
        subtitle: "Review and install system, app and device firmware updates",
        keywords: ["upgrade", "install", "update", "pending", "kernel", "security", "software update", "firmware", "bios", "uefi"],
        glyph: "circle-arrow-up"
    },
    {
        id: "lock",
        shortcut: "shell.lock",
        verb: "system", group: "system",
        name: "Lock screen",
        subtitle: "Your password opens it again",
        keywords: ["session", "security"],
        glyph: "lock"
    },
    {
        id: "overview",
        shortcut: "windows.overview",
        verb: "system", group: "system",
        name: "Show overview",
        subtitle: "See every window and workspace",
        keywords: ["windows", "workspaces", "expose", "mission"],
        glyph: "layout-grid"
    },
    {
        id: "screenshot-region",
        shortcut: "capture.region",
        verb: "capture", group: "capture",
        name: "Screenshot a region or window",
        subtitle: "Drag a region or click a window",
        keywords: ["screenshot", "capture", "screen", "print"],
        glyph: "camera",
        settle: true,
        command: ["screenshot", "region"]
    },
    {
        id: "color-picker",
        shortcut: "capture.pick-a-colour",
        verb: "capture", group: "capture",
        name: "Pick a colour",
        subtitle: "Copy the hex value of any pixel",
        keywords: ["color", "colour", "picker", "eyedropper", "hex"],
        glyph: "droplet-half-2",
        settle: true,
        command: ["color-picker"]
    },
    {
        id: "screenshot-fullscreen",
        shortcut: "capture.screenshot-the-whole-screen",
        verb: "capture", group: "capture",
        name: "Screenshot the whole screen",
        subtitle: "Capture the focused monitor",
        keywords: ["screenshot", "capture", "screen", "print", "monitor"],
        glyph: "device-desktop",
        settle: true,
        command: ["screenshot", "fullscreen"]
    },
    {
        id: "screen-record",
        shortcut: "capture.start-or-stop-screen-recording",
        verb: "capture", group: "capture",
        name: "Start or stop screen recording",
        subtitle: "Record a region of the screen",
        keywords: ["record", "recording", "video", "screencast", "capture"],
        glyph: "video",
        settle: true,
        command: ["screen-record"]
    },
    {
        id: "screenshot-scroll",
        shortcut: "capture.scrolling-screenshot",
        verb: "capture", group: "capture",
        name: "Take a scrolling screenshot",
        subtitle: "Capture a long page while it scrolls",
        keywords: ["screenshot", "capture", "scroll", "long", "page"],
        glyph: "arrow-down",
        settle: true,
        command: ["screenshot", "scroll"]
    },
    {
        id: "screen-record-webcam",
        shortcut: "capture.record-with-webcam",
        verb: "capture", group: "capture",
        name: "Record with webcam",
        subtitle: "Record the screen with a webcam overlay",
        keywords: ["record", "recording", "video", "camera", "webcam", "capture"],
        glyph: "video",
        settle: true,
        command: ["screen-record", "--webcam"]
    },
    {
        id: "screen-ocr",
        shortcut: "capture.copy-text-or-qr-code-from-a-region",
        verb: "capture", group: "capture",
        name: "Copy text or QR code from a region",
        subtitle: "Recognize text or decode a QR code on screen",
        keywords: ["ocr", "text", "qr", "scan", "capture"],
        glyph: "qrcode",
        settle: true,
        command: ["screen-ocr"]
    },
    {
        id: "capture-studio",
        shortcut: "capture.studio",
        verb: "capture", group: "capture",
        name: "Open Capture",
        subtitle: "Screenshot, record, scan text or pick a colour",
        keywords: ["capture", "studio", "screenshot", "record", "ocr", "qr", "colour", "color"],
        glyph: "camera",
        settle: true,
        command: ["cybexos-runtime", "ipc", "capture", "open"]
    },
    {
        id: "dnd-toggle",
        verb: "toggle", group: "toggle",
        name: "Toggle Focus",
        subtitle: "Enable or disable notification toasts",
        keywords: ["notifications", "quiet", "dnd", "do not disturb"],
        glyph: "notifications_off"
    },
    {
        id: "game-mode",
        shortcut: "shell.game-mode",
        verb: "toggle", group: "toggle",
        name: "Toggle game mode",
        subtitle: "Turn off effects and notifications while playing",
        keywords: ["gaming", "games", "steam", "performance", "fullscreen"],
        glyph: "device-gamepad-2",
        command: ["game-mode", "toggle"]
    },
    { id: "software", verb: "install", group: "setup", name: "Software", subtitle: "Discover and install prebuilt apps", keywords: ["install", "remove", "packages", "applications"], glyph: "apps" },
    {
        id: "webapp-install",
        verb: "install", group: "setup",
        name: "Install web app…",
        subtitle: "Add a website as an app with its own launcher entry",
        keywords: ["webapp", "pwa", "site", "url", "add", "web"],
        glyph: "world",
        argument: {
            kind: "url",
            label: "Web app",
            placeholder: "Web address, for example app.slack.com",
            hint: "Type a web address, then press Enter",
            submit: "Install web app from %1"
        },
        command: ["cybexos-webapp", "install", "--notify",
            "--url", "{argument}"]
    },
    {
        id: "webapp-remove",
        verb: "remove", group: "setup",
        name: "Remove web app…",
        subtitle: "Remove a web app and its launcher entry",
        keywords: ["webapp", "uninstall", "delete", "pwa", "web"],
        glyph: "trash",
        choices: "webapps",
        command: ["cybexos-webapp", "remove", "--notify", "{argument}"]
    },
    {
        id: "theme-install",
        verb: "install", group: "setup",
        name: "Install theme from Git…",
        subtitle: "Add a desktop theme from a Git repository",
        keywords: ["theme", "appearance", "colors", "omarchy", "repository", "git"],
        glyph: "palette",
        argument: {
            kind: "git",
            label: "Theme",
            placeholder: "Repository, for example https://github.com/owner/theme",
            hint: "Type an https or SSH Git address, then press Enter",
            submit: "Install theme from %1"
        },
        command: ["cybex", "theme", "install", "{argument}"]
    },
    { id: "default-applications", verb: "setup", group: "setup", name: "Default applications", subtitle: "Choose your browser, terminal, editor and viewers", keywords: ["browser", "terminal", "editor", "defaults"], glyph: "apps", settingsPage: "applications" },
    {
        id: "ai-agent-choose",
        verb: "setup", group: "setup",
        name: "Choose default AI agent",
        subtitle: "Select and launch OpenCode, Claude Code, or Codex",
        keywords: ["ai", "default", "provider", "model", "agent", "code"],
        glyph: "robot",
        requires: "developerTools",
        command: ["cybex", "agent", "--window", "--pick"]
    },
    { id: "storage-cleanup", verb: "setup", group: "setup", name: "Storage & cleanup", subtitle: "Review disk space and retained recovery points", keywords: ["disk", "space", "cleanup", "garbage", "retention"], glyph: "archive", settingsPage: "storage" },
    {
        id: "security-fingerprint",
        verb: "setup", group: "setup",
        name: "Set up fingerprint",
        subtitle: "Enroll a fingerprint for unlocking and sign-in",
        keywords: ["fingerprint", "biometric", "login", "security", "unlock"],
        glyph: "shield-lock",
        settingsPage: "security"
    },
    {
        id: "security-key",
        verb: "setup", group: "setup",
        name: "Set up security key",
        subtitle: "Register a FIDO2 security key",
        keywords: ["yubikey", "fido", "u2f", "passkey", "security", "key"],
        glyph: "key",
        settingsPage: "security"
    },
    {
        id: "backup-setup",
        verb: "setup", group: "setup",
        name: "Set up backups",
        subtitle: "Choose what to back up and where",
        keywords: ["backup", "restore", "copy"],
        glyph: "archive",
        settingsPage: "backup"
    },
    { id: "welcome", verb: "setup", group: "setup", name: "Welcome to Cybex OS", subtitle: "Make yourself at home with the welcome guide", keywords: ["welcome", "setup", "tour", "getting started"], glyph: "sparkles" },
    {
        id: "clipboard-history",
        shortcut: "clipboard.history",
        verb: "system", group: "more",
        name: "Clipboard history",
        subtitle: "Everything you copied",
        keywords: ["paste", "copied", "history"],
        glyph: "clipboard",
        tab: "clipboard"
    },
    {
        id: "emoji",
        verb: "system", group: "more",
        name: "Emoji",
        subtitle: "Find one and paste it",
        keywords: ["smiley", "symbol", "emoticon"],
        glyph: "mood-smile",
        tab: "emoji"
    },
    {
        id: "power",
        shortcut: "shell.control-panel",
        verb: "system", group: "more",
        name: "Open Control Center",
        subtitle: "Lock, suspend, log out, restart or shut down",
        keywords: ["session", "shutdown", "restart", "suspend"],
        glyph: "power_settings_new"
    },
    {
        id: "wallpaper-shuffle",
        verb: "system", group: "more",
        name: "Shuffle wallpaper",
        subtitle: "Choose another wallpaper from the configured folder",
        keywords: ["background", "random"],
        glyph: "wallpaper"
    },
    {
        id: "updates-check",
        verb: "update", group: "more",
        name: "Check for updates",
        subtitle: "Look for Cybex OS and system package updates",
        keywords: ["upgrade", "nix", "update"],
        glyph: "refresh"
    },
    {
        id: "backup-now",
        verb: "system", group: "more",
        name: "Back up now",
        subtitle: "Start a backup with the saved settings",
        keywords: ["backup", "copy", "save"],
        glyph: "archive",
        command: ["cybex", "backup", "now"]
    },
    {
        id: "ai-agent-launch",
        shortcut: "apps.ai-agent",
        verb: "system", group: "more",
        name: "Launch default AI agent",
        subtitle: "Open the selected coding agent in ~/Code",
        keywords: ["ai", "code", "assistant", "terminal", "agent"],
        glyph: "robot",
        requires: "developerTools",
        command: ["cybex", "agent", "--window"]
    },
    {
        id: "security-open",
        verb: "system", group: "more",
        name: "Open Security settings",
        subtitle: "Fingerprint, security keys and sign-in",
        keywords: ["security", "fingerprint", "yubikey", "passkey", "login"],
        glyph: "shield-lock",
        settingsPage: "security"
    },
    {
        id: "recovery",
        verb: "system", group: "more",
        name: "Open recovery points",
        subtitle: "Restore the system from a recovery point",
        keywords: ["restore", "snapshot", "rollback", "recovery"],
        glyph: "history",
        settingsPage: "about",
        settingsKey: "recoveryPoints"
    },
    {
        id: "report",
        verb: "system", group: "more",
        name: "Report a problem",
        subtitle: "Collect diagnostics to share with Cybex OS",
        keywords: ["bug", "issue", "feedback", "diagnostics", "support"],
        glyph: "message-circle-exclamation",
        command: ["cybex", "report"]
    }
];

// `shortcut` names the binding id in desktop/hypr/bindings.lua that runs the
// same thing; the launcher shows that binding's current keys beside the row.

// Features an entry can require, keyed by the flags Settings.qml derives
// from the installer's choices (quickshell.service sets them).
var FEATURE_FLAGS = ["developerTools"];

var GLYPHS = PROVIDERS.map(function(provider) { return provider.glyph; })
    .concat(BUILTIN_ACTIONS.map(function(action) { return action.glyph; }))
    .concat(["image", "photo", "pin"])
    .filter(function(glyph, index, values) { return values.indexOf(glyph) === index; });

function prefixedProviderFor(query) {
    var value = String(query || "");
    for (var i = 0; i < PROVIDERS.length; i++) {
        if (PROVIDERS[i].prefix !== "" && value.indexOf(PROVIDERS[i].prefix) === 0)
            return PROVIDERS[i];
    }
    return null;
}

function providerFor(query) {
    var prefixed = prefixedProviderFor(query);
    if (prefixed)
        return prefixed;
    return PROVIDERS[PROVIDERS.length - 1];
}

function providerById(id) {
    for (var i = 0; i < PROVIDERS.length; i++) {
        if (PROVIDERS[i].id === id)
            return PROVIDERS[i];
    }
    return PROVIDERS[PROVIDERS.length - 1];
}

function termFor(query, provider) {
    var value = String(query || "");
    var selected = provider || providerFor(value);
    return (selected.prefix === "" ? value : value.slice(selected.prefix.length)).trim();
}

function words(value) {
    return String(value || "").toLowerCase().split(/[^a-z0-9]+/).filter(Boolean);
}

function isAlnumNeedle(needle) {
    var len = needle.length;
    if (len === 0)
        return false;
    for (var i = 0; i < len; i++) {
        var c = needle.charCodeAt(i);
        if (!((c >= 97 && c <= 122) || (c >= 48 && c <= 57)))
            return false;
    }
    return true;
}

function hasWordPrefixFrom(target, needle, pos) {
    while (pos !== -1) {
        if (pos === 0)
            return true;
        var prev = target.charCodeAt(pos - 1);
        if (!((prev >= 97 && prev <= 122) || (prev >= 48 && prev <= 57)))
            return true;
        pos = target.indexOf(needle, pos + 1);
    }
    return false;
}

function scoreLower(target, needle, needleAlnum) {
    if (needle === "")
        return 1;
    var pos = target.indexOf(needle);
    if (pos === -1)
        return -1;
    if (pos === 0)
        return target.length === needle.length ? 10000 : 8000;
    if (needleAlnum && hasWordPrefixFrom(target, needle, pos))
        return 6000;
    return 4000;
}

function stripDesktopSuffix(value) {
    var len = value.length;
    if (len >= 8 && value.indexOf(".desktop", len - 8) === len - 8)
        return value.slice(0, len - 8);
    return value;
}

function textScore(value, query) {
    return textScoreForNeedle(value, String(query || "").trim().toLowerCase());
}

function textScoreForNeedle(value, needle) {
    if (needle === "")
        return 1;
    var target = String(value || "").toLowerCase();
    var pos = target.indexOf(needle);
    if (pos === -1)
        return -1;
    if (pos === 0)
        return target.length === needle.length ? 10000 : 8000;
    if (isAlnumNeedle(needle) && hasWordPrefixFrom(target, needle, pos))
        return 6000;
    return 4000;
}

// How well an app matches, in the same steps as an action's score: 10000 its
// name, 8000 the start of it, 6000 the start of a word in it, 5800 its first
// letters ("vsc"), 5000 what else describes it, and less where the letters
// only turn up inside a word. What an app is called counts for more than what
// it says about itself: "s" is Signal before it is "Streaming and recording".
// The fields come lowered (LauncherProviders.qml's index does it once).
function appScore(app, query) {
    var q = String(query || "").trim().toLowerCase();
    if (q === "")
        return 1;
    if (!app)
        return -1;
    var name = String(app.name || "");
    if (name === q)
        return 10000;
    var at = name.indexOf(q);
    if (at === 0)
        return 8000;
    var alnum = isAlnumNeedle(q);
    if (at !== -1 && (!alnum || hasWordPrefixFrom(name, q, at)))
        return 6000;
    if (q.length > 1 && String(app.initials || "").indexOf(q) === 0)
        return 5800;
    if (!alnum && everyWordStarts(name, q))
        return 5700;
    var rest = String(app.rest || "");
    var other = rest.indexOf(q);
    if (other !== -1 && hasWordPrefixFrom(rest, q, other))
        return 5000;
    if (!alnum && everyWordStarts(name + " " + rest, q))
        return 5000;
    // Letters in the middle of a word say little on their own.
    if (q.length < 2)
        return -1;
    return at !== -1 ? 4000 : other !== -1 && q.length > 2 ? 3000 : -1;
}

// "web install" fits "Install web app…": every word typed starts one there.
function everyWordStarts(text, query) {
    var typed = query.split(/\s+/).filter(Boolean);
    return typed.length > 1 && typed.every(function(word) {
        return hasWordPrefixFrom(text, word, text.indexOf(word));
    });
}

// What appScore reads of a desktop entry.
function appSearch(app) {
    var name = String(app.name || "").toLowerCase();
    var keywords = app.keywords && typeof app.keywords.join === "function" ? app.keywords.join(" ") : "";
    return {
        name: name,
        initials: name.split(/[^a-z0-9]+/).filter(Boolean).map(function(word) { return word.charAt(0); }).join(""),
        rest: [app.genericName, stripDesktopSuffix(String(app.id || "").toLowerCase()).replace(/[._]/g, " "), keywords]
            .join(" ").toLowerCase()
    };
}

// How many letters are wrong, missing, extra or swapped; more than `most`
// counts as most + 1.
function typingErrors(a, b, most) {
    if (Math.abs(a.length - b.length) > most)
        return most + 1;
    var before = [], previous = [], current = [];
    for (var j = 0; j <= b.length; j++)
        previous[j] = j;
    for (var i = 1; i <= a.length; i++) {
        current = [i];
        for (j = 1; j <= b.length; j++) {
            var same = a.charAt(i - 1) === b.charAt(j - 1);
            current[j] = Math.min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (same ? 0 : 1));
            if (i > 1 && j > 1 && a.charAt(i - 1) === b.charAt(j - 2) && a.charAt(i - 2) === b.charAt(j - 1))
                current[j] = Math.min(current[j], before[j - 2] + 1);
        }
        before = previous;
        previous = current;
    }
    return Math.min(previous[b.length], most + 1);
}

// Apps whose name is a typing error away ("crome", "frefox"), for a query
// nothing matches. Only app names: guessing at an action would run it.
var GUESS_MIN = 4;
var GUESS_LIMIT = 2;

function guessedApps(appRows, query) {
    var q = String(query || "").trim().toLowerCase();
    if (q.length < GUESS_MIN || !isAlnumNeedle(q))
        return [];
    var most = q.length < 7 ? 1 : 2;
    return appRows.map(function(row) {
        var errors = String(row.title || "").toLowerCase().split(/[^a-z0-9]+/).reduce(function(least, word) {
            // The first letter is rarely the wrong one.
            return word.length < GUESS_MIN || word.charAt(0) !== q.charAt(0) ? least
                : Math.min(least, typingErrors(q, word, most));
        }, most + 1);
        return { row: row, errors: errors };
    }).filter(function(entry) { return entry.errors <= most; }).sort(function(a, b) {
        return a.errors - b.errors || (Number(b.row.usage) || 0) - (Number(a.row.usage) || 0)
            || a.row.title.localeCompare(b.row.title);
    }).slice(0, GUESS_LIMIT).map(function(entry) {
        return Object.assign({}, entry.row, { section: "closest", highlight: false });
    });
}

function windowScore(title, windowClass, query, active) {
    var q = String(query || "").toLowerCase();
    if (q === "")
        return active ? 100 : 1;
    var titleValue = String(title || "").toLowerCase();
    var classValue = String(windowClass || "").toLowerCase();
    if (titleValue === q || classValue === q)
        return 10000;
    var pTitle = titleValue.indexOf(q);
    if (pTitle === 0)
        return 8000;
    var pClass = classValue.indexOf(q);
    if (pClass === 0)
        return 8000;
    if (pTitle === -1 && pClass === -1)
        return -1;
    if (isAlnumNeedle(q) && (
        (pTitle !== -1 && hasWordPrefixFrom(titleValue, q, pTitle)) ||
        (pClass !== -1 && hasWordPrefixFrom(classValue, q, pClass))
    ))
        return 6000;
    return 4000;
}

function oneLine(value) {
    var s = String(value || "");
    var len = s.length;
    if (len === 0)
        return "";
    var prevSpace = true;
    for (var i = 0; i < len; i++) {
        var c = s.charCodeAt(i);
        if (c <= 32) {
            if (c === 32) {
                if (prevSpace)
                    return s.replace(/\s+/g, " ").trim();
                prevSpace = true;
            } else if (c >= 9 && c <= 13) {
                return s.replace(/\s+/g, " ").trim();
            } else {
                prevSpace = false;
            }
        } else if (c === 160 || c >= 0x1680) {
            return s.replace(/\s+/g, " ").trim();
        } else {
            prevSpace = false;
        }
    }
    return prevSpace ? s.slice(0, len - 1) : s;
}

// The cliphist line is "<id>\t<preview>"; the preview of an image entry reads
// "[[ binary data 1.2 MiB png 1920x1080 ]]".
function clipboardDisplay(raw) {
    var value = String(raw || "");
    var tab = value.indexOf("\t");
    return oneLine(tab === -1 ? value : value.slice(tab + 1));
}

function isClipboardImage(display) {
    return String(display || "").toLowerCase().indexOf("binary data") !== -1;
}

// A file URL Qt's Image accepts for an absolute path. The characters a URL
// would read as a query or fragment are escaped as well.
function fileUrl(path) {
    var value = String(path || "");
    if (value.charAt(0) !== "/")
        return "";
    return "file://" + encodeURI(value).replace(/\?/g, "%3F").replace(/#/g, "%23");
}

// Pins are kept by clipboard-tool.py in a user-owned index; anything this
// cannot vouch for is dropped instead of being drawn from a crafted file.
var PIN_LIMIT = 50;

function parsePins(text) {
    var value;
    try {
        value = JSON.parse(String(text || ""));
    } catch (error) {
        return [];
    }
    var list = value && (Array.isArray(value.pins) || value.pins instanceof Array) ? value.pins : [];
    var seen = {};
    return list.slice(0, PIN_LIMIT).map(function(pin) {
        if (!pin || typeof pin !== "object")
            return null;
        var id = cleanString(pin.id, 32);
        if (!/^[0-9a-f]{16}$/.test(id) || seen[id])
            return null;
        if (pin.kind !== "text" && pin.kind !== "image")
            return null;
        var file = cleanString(pin.file, 64);
        var thumb = cleanString(pin.thumb, 64);
        var safeName = /^[0-9a-f]{16}(?:-thumb)?\.(?:txt|png|jpg|gif|webp|bmp)$/;
        if (!safeName.test(file) || (thumb !== "" && !safeName.test(thumb)))
            return null;
        seen[id] = true;
        return {
            id: id,
            kind: pin.kind,
            file: file,
            thumb: thumb,
            preview: oneLine(cleanString(pin.preview, 400)).slice(0, 200),
            source: typeof pin.source === "string" ? pin.source.slice(0, 400) : ""
        };
    }).filter(Boolean);
}

// The image entries worth a preview: the newest first, bounded, because each
// costs a decode and a thumbnail on the helper's side.
function clipboardPreviewTargets(lines, limit) {
    var max = Math.max(0, Number(limit) || 0);
    return ((Array.isArray(lines) || lines instanceof Array) ? lines : []).filter(function(raw) {
        return isClipboardImage(clipboardDisplay(raw));
    }).slice(0, max).map(String);
}

// Pinned entries come first and survive cliphist pruning; history follows,
// minus the entries a pin already shows. `options.previews` maps a cliphist
// line to its decoded thumbnail; `options.pinDir` is the pins' directory.
function clipboardRows(lines, query, limit, options) {
    var max = Math.max(0, Math.floor(Number(limit) || 0));
    var opts = options || {};
    var pins = (Array.isArray(opts.pins) || opts.pins instanceof Array) ? opts.pins : [];
    var previews = opts.previews && typeof opts.previews === "object" ? opts.previews : {};
    var pinDir = String(opts.pinDir || "");
    var needle = String(query || "").trim().toLowerCase();
    var needleAlnum = needle !== "" && isAlnumNeedle(needle);
    var needleLen = needle.length;
    var needleNoSpace = needle !== "" && !/\s/.test(needle);
    var clipGlyph = providerById("clipboard").glyph;
    var pinnedText = {};
    var pinnedImage = {};
    var hasPinnedText = false;
    var hasPinnedImage = false;
    var pinned = [];
    for (var pi = 0; pi < pins.length; pi++) {
        var pin = pins[pi];
        var isImg = pin.kind === "image";
        if (isImg) {
            pinnedImage[pin.source] = true;
            hasPinnedImage = true;
        } else {
            pinnedText[clipboardDisplay(pin.source)] = true;
            hasPinnedText = true;
        }
        var pinTitle = isImg ? "Pinned image" : pin.preview;
        var pinTarget = isImg ? "pinned image" : String(pin.preview || "").toLowerCase();
        var pinScore = scoreLower(pinTarget, needle, needleAlnum);
        if (pinScore < 0)
            continue;
        var picture = isImg && pinDir !== ""
            ? fileUrl(pinDir + "/" + (pin.thumb || pin.file)) : "";
        pinned.push({
            providerId: "clipboard",
            kind: "clipboard",
            title: pinTitle,
            subtitle: "Pinned",
            glyph: isImg ? "photo" : clipGlyph,
            raw: "",
            pinId: pin.id,
            pinned: true,
            image: isImg,
            thumbnail: picture,
            score: pinScore,
            sourceIndex: pi
        });
    }
    if (pinned.length > 1 && needle !== "") {
        pinned.sort(function(a, b) {
            return b.score - a.score || a.sourceIndex - b.sourceIndex;
        });
    }
    if (max === 0)
        return pinned;
    var source = (Array.isArray(lines) || lines instanceof Array) ? lines : [];
    var srcLen = source.length;
    var makeHistoryRow = function(value, tab, display, image, score, index) {
        var identifier = tab === -1 ? "" : value.slice(0, tab).trim();
        return {
            providerId: "clipboard",
            kind: "clipboard",
            title: image ? "Clipboard image" : display,
            subtitle: image ? display : "Clipboard" + (identifier ? " · #" + identifier : ""),
            glyph: image ? "image" : clipGlyph,
            raw: value,
            pinned: false,
            image: image,
            thumbnail: image && typeof previews[value] === "string" ? previews[value] : "",
            score: score,
            sourceIndex: index
        };
    };
    if (needle === "") {
        for (var k = 0; k < srcLen && max > 0; k++) {
            var rawEmpty = String(source[k]);
            var tabEmpty = rawEmpty.indexOf("\t");
            var dispEmpty = oneLine(tabEmpty === -1 ? rawEmpty : rawEmpty.slice(tabEmpty + 1));
            var imgEmpty = dispEmpty.toLowerCase().indexOf("binary data") !== -1;
            if (imgEmpty ? (hasPinnedImage && pinnedImage[rawEmpty]) : (hasPinnedText && pinnedText[dispEmpty]))
                continue;
            pinned.push(makeHistoryRow(rawEmpty, tabEmpty, dispEmpty, imgEmpty, 1, k));
            max--;
        }
        return pinned;
    }
    var b0 = [];
    var b1 = [];
    var b2 = [];
    var b3 = [];
    var c0 = 0;
    var c1 = 0;
    var c2 = 0;
    var c3 = 0;
    for (var index = 0; index < srcLen; index++) {
        var value = String(source[index]);
        var tab = value.indexOf("\t");
        if (c0 + c1 >= max && needleNoSpace) {
            var rStart = tab === -1 ? 0 : tab + 1;
            var rLen = value.length - rStart;
            if (rLen > needleLen) {
                var cFirst = value.charCodeAt(rStart);
                var cLast = value.charCodeAt(value.length - 1);
                if (cFirst > 32 && cFirst < 127 && cLast > 32 && cLast < 127)
                    continue;
            }
        }
        var rawDisplay = tab === -1 ? value : value.slice(tab + 1);
        var display;
        var displayLower;
        var pos;
        if (needleNoSpace) {
            var rawLower = rawDisplay.toLowerCase();
            if (rawLower.indexOf(needle) === -1)
                continue;
            display = oneLine(rawDisplay);
            displayLower = display === rawDisplay ? rawLower : display.toLowerCase();
            pos = displayLower.indexOf(needle);
            if (pos === -1)
                continue;
        } else {
            display = oneLine(rawDisplay);
            displayLower = display.toLowerCase();
            pos = displayLower.indexOf(needle);
            if (pos === -1)
                continue;
        }
        var image = displayLower.indexOf("binary data") !== -1;
        if (image ? (hasPinnedImage && pinnedImage[value]) : (hasPinnedText && pinnedText[display]))
            continue;
        if (pos === 0) {
            if (displayLower.length === needleLen) {
                b0.push([value, tab, display, image, index]);
                c0++;
                if (c0 === max)
                    break;
            } else if (c0 + c1 < max) {
                b1.push([value, tab, display, image, index]);
                c1++;
            }
        } else if (c0 + c1 < max) {
            if (needleAlnum && hasWordPrefixFrom(displayLower, needle, pos)) {
                if (c0 + c1 + c2 < max) {
                    b2.push([value, tab, display, image, index]);
                    c2++;
                }
            } else if (c0 + c1 + c2 + c3 < max) {
                b3.push([value, tab, display, image, index]);
                c3++;
            }
        }
    }
    var buckets = [b0, b1, b2, b3];
    var bucketScores = [10000, 8000, 6000, 4000];
    var added = 0;
    for (var bi = 0; bi < 4 && added < max; bi++) {
        var bucket = buckets[bi];
        var bScore = bucketScores[bi];
        for (var j = 0; j < bucket.length && added < max; j++) {
            var rec = bucket[j];
            pinned.push(makeHistoryRow(rec[0], rec[1], rec[2], rec[3], bScore, rec[4]));
            added++;
        }
    }
    return pinned;
}

function cleanString(value, maxLength) {
    return typeof value === "string" ? value.trim().slice(0, maxLength) : "";
}

function sanitizeActions(value) {
    if (!(Array.isArray(value) || value instanceof Array))
        return [];
    var seen = {};
    return value.map(function(action, index) {
        if (!action || typeof action !== "object")
            return null;
        var name = cleanString(action.name, 100);
        var command = (Array.isArray(action.command) || action.command instanceof Array)
            ? action.command.slice(0, 32).map(function(part) {
                return cleanString(part, 1000);
            }).filter(Boolean)
            : [];
        if (name === "" || command.length === 0)
            return null;
        var rawId = cleanString(action.id, 80).toLowerCase().replace(/[^a-z0-9_-]+/g, "-");
        var id = "user-" + (rawId || "action-" + index);
        if (seen[id])
            return null;
        seen[id] = true;
        var keywordValues = (Array.isArray(action.keywords) || action.keywords instanceof Array) ? action.keywords : [action.keywords];
        return {
            id: id,
            name: name,
            subtitle: cleanString(action.subtitle, 180) || "User command",
            keywords: keywordValues.map(function(keyword) {
                return cleanString(keyword, 80);
            }).filter(Boolean),
            glyph: "bolt",
            command: command,
            user: true
        };
    }).filter(Boolean);
}

function parseActions(text) {
    try {
        var value = JSON.parse(String(text || "[]"));
        if (!(Array.isArray(value) || value instanceof Array))
            return { actions: [], error: "launcher-actions.json must contain an array" };
        return { actions: sanitizeActions(value), error: "" };
    } catch (error) {
        return { actions: [], error: "launcher-actions.json is invalid JSON" };
    }
}

function verbLabel(verb) {
    for (var i = 0; i < VERBS.length; i++) {
        if (VERBS[i].id === verb)
            return VERBS[i].label;
    }
    return "";
}

// Every word of a multi-word query starts a word of the text, in any order:
// "web install" finds "Install web app…".
function tokenScore(value, query) {
    var score = textScore(value, query);
    if (score >= 6000)
        return score;
    var tokens = words(query);
    if (tokens.length < 2)
        return score;
    var targets = words(value);
    var all = tokens.every(function(token) {
        return targets.some(function(word) { return word.indexOf(token) === 0; });
    });
    return all ? 6000 : score;
}

// Name matches outrank keyword, verb and subtitle matches, so "lock" puts
// "Lock screen" above an entry that merely mentions locking.
function actionScore(action, query) {
    if (String(query || "").trim() === "")
        return 1;
    var keywords = (Array.isArray(action.keywords) || action.keywords instanceof Array) ? action.keywords.join(" ") : "";
    var scores = [
        tokenScore(action.name, query),
        Math.min(6000, tokenScore(keywords + " " + verbLabel(action.verb), query)) - 1000,
        Math.min(6000, tokenScore(action.subtitle, query)) - 2000
    ];
    var best = Math.max.apply(null, scores);
    return best < 0 ? -1 : best;
}

// Entries whose installation feature is off stay out of every list.
function availableActions(actions, flags) {
    var features = flags || {};
    return ((Array.isArray(actions) || actions instanceof Array) ? actions : []).filter(function(action) {
        return !action.requires || features[action.requires] === true;
    });
}

function actionRow(action, score, index) {
    return {
        providerId: "actions",
        kind: "action",
        section: action.user ? "own" : String(action.group || "more"),
        title: String(action.name || ""),
        subtitle: String(action.subtitle || ""),
        glyph: String(action.glyph || "bolt"),
        action: action,
        match: score,
        score: score,
        sourceIndex: index
    };
}

function list(value) {
    return Array.isArray(value) || value instanceof Array ? value : [];
}

// The Actions tab: everything under its headings while nothing is typed, and
// the best match first once something is.
function actionRows(actions, query, limit) {
    var searching = String(query || "").trim() !== "";
    return list(actions).map(function(action, index) {
        var score = actionScore(action, query);
        return score < 0 ? null : actionRow(action, score, index);
    }).filter(Boolean).sort(function(a, b) {
        return b.score - a.score || a.sourceIndex - b.sourceIndex;
    }).slice(0, Math.max(0, Number(limit) || 0)).map(function(row) {
        return searching ? Object.assign(row, { section: "actions" }) : row;
    });
}

// ---- What typing in Apps finds ----------------------------------------------
// Apps, settings and actions, each under its heading. The group with the best
// match comes first, so Enter takes it: "lock" locks the screen and doesn't
// open Clocks. A weak match (letters inside a word, a mere description) of an
// action or a setting stays out; those belong to their own places.
var GROUP_MIN_MATCH = 5000;
var APP_LIMIT = 8;
var OTHER_LIMIT = 3;
// One letter fits half the computer. It offers the likeliest few of each.
var ONE_LETTER_LIMIT = 3;

function foundRows(appRows, settingRows, actions, query) {
    var term = String(query || "").trim();
    if (term === "")
        return [];
    var one = term.length === 1;
    var best = one ? 8000 : GROUP_MIN_MATCH;
    var groups = [
        list(appRows).slice(0, one ? ONE_LETTER_LIMIT : APP_LIMIT).map(function(row) {
            return Object.assign({}, row, { section: "apps" });
        }),
        actionRows(actions, term, list(actions).length).filter(function(row) { return row.match >= best; })
            .slice(0, OTHER_LIMIT),
        one ? [] : list(settingRows).slice(0, OTHER_LIMIT)
    ];
    var top = function(rows) {
        return Math.max.apply(null, rows.map(function(row) { return Number(row.match) || 0; }));
    };
    // Beside something that is called just that, a setting that only has the
    // word somewhere in its description is noise ("lock" and Caps Lock).
    if (groups.some(function(rows) { return rows.length > 0 && top(rows) >= 8000; }))
        groups[2] = groups[2].filter(function(row) { return row.match >= 6000; });
    return groups.map(function(rows, index) { return { rows: rows, index: index }; })
        .filter(function(group) { return group.rows.length > 0; })
        .sort(function(a, b) { return top(b.rows) - top(a.rows) || a.index - b.index; })
        .reduce(function(all, group) { return all.concat(group.rows); }, []);
}

// ---- Settings ----------------------------------------------------------------
// The places people look for by a word of their own ("wifi", "battery"), above
// the rows of Settings' own search index. `page` is a Settings page, `panel` a
// Control Center tab.
var PLACES = [
    { label: "Wi-Fi and network", page: "network", glyph: "wifi", terms: "wifi wi-fi wireless internet ethernet vpn connection" },
    { label: "Bluetooth", panel: "bluetooth", glyph: "bluetooth", terms: "headphones headset pair devices" },
    { label: "Sound and volume", page: "sound", glyph: "volume", terms: "audio speaker headphones microphone mute output input" },
    { label: "Displays", page: "displays", glyph: "device-desktop", terms: "monitor screen resolution scale refresh hdr" },
    { label: "Night light", page: "displays", key: "nightLight", glyph: "sunset", terms: "blue light warm evening" },
    { label: "Dark mode", page: "appearance", key: "themeMode", glyph: "moon", terms: "light theme appearance black" },
    { label: "Appearance", page: "appearance", glyph: "palette", terms: "theme colours colors accent glass fonts" },
    { label: "Wallpaper", page: "wallpaper", glyph: "wallpaper", terms: "background picture desktop" },
    { label: "Keyboard shortcuts", page: "keyboard", tab: "shortcuts", glyph: "keyboard", terms: "keys hotkeys keybindings" },
    { label: "Notifications", page: "notifications", glyph: "bell", terms: "alerts toasts quiet hours" },
    { label: "Power and battery", page: "power", glyph: "battery-2", terms: "charge saver sleep suspend idle" },
    { label: "Touchpad", page: "touchpad", glyph: "mouse", terms: "mouse scroll gestures tap" },
    { label: "Region and language", page: "region", glyph: "language", terms: "timezone clock formats dutch english locale" },
    { label: "Online accounts", page: "accounts", glyph: "user-circle", terms: "google microsoft calendar mail" },
    { label: "Menubar", page: "bar", glyph: "layout-dashboard", terms: "bar widgets clock tray" },
    { label: "Workspaces and dock", page: "workspaces", glyph: "layout-grid", terms: "dock tiling scrolling floating desktop" }
];

// `rows` is SettingsSearchData.ROWS; `tr` translates, and a word in either
// language finds a row. `glyphOf` gives a page's own glyph.
function settingRows(rows, query, tr, glyphOf) {
    var term = String(query || "").trim();
    if (term.length < 2)
        return [];
    var seen = {};
    return PLACES.map(function(place) { return { target: place, sub: place.panel ? "Control Center" : "", lift: 200 }; })
        .concat(list(rows).map(function(row) { return { target: row, sub: row.pageLabel, lift: 0 }; }))
        .map(function(entry, index) {
            var row = entry.target;
            var label = tr(row.label);
            var match = Math.max(tokenScore(label, term), tokenScore(row.label, term),
                Math.min(5400, tokenScore(row.terms, term)) - 400);
            if (match < GROUP_MIN_MATCH)
                return null;
            return {
                providerId: "settings",
                kind: "setting",
                section: "settings",
                title: label,
                subtitle: entry.sub === "Control Center" ? tr("Control Center")
                    : tr("Settings") + (entry.sub ? " · " + tr(entry.sub) : ""),
                glyph: row.glyph || glyphOf(row.page),
                target: row,
                match: match,
                score: match + entry.lift,
                sourceIndex: index
            };
        }).filter(Boolean).sort(function(a, b) {
            return b.score - a.score || a.sourceIndex - b.sourceIndex;
        }).filter(function(row) {
            // One row a place: the index has the same key under other words,
            // and rows that only open their page.
            var key = [row.target.page, row.target.panel, row.target.tab, row.target.widget,
                row.target.key || row.target.anchor || ""].join(" ");
            if (seen[key])
                return false;
            return seen[key] = true;
        });
}

// ---- Apps with nothing typed ------------------------------------------------
// The top row: apps the person keeps there, then the ones they open most,
// then their default apps, so a new account has something in it too. All of
// them are installed; nothing is made up to fill the row.
var FREQUENT_LIMIT = 6;

function frequentRows(appRows, preferredIds, limit) {
    var max = limit === undefined ? FREQUENT_LIMIT : Math.max(0, Number(limit) || 0);
    var apps = list(appRows);
    var chosen = [];
    var take = function(row) {
        if (row && chosen.length < max && chosen.indexOf(row) === -1)
            chosen.push(row);
    };
    var most = apps.slice().sort(function(a, b) {
        return (Number(b.usage) || 0) - (Number(a.usage) || 0) || a.title.localeCompare(b.title);
    });
    most.filter(function(row) { return row.kept; }).forEach(take);
    most.filter(function(row) { return (Number(row.usage) || 0) > 0; }).forEach(take);
    list(preferredIds).forEach(function(id) {
        var wanted = stripDesktopSuffix(String(id || "").toLowerCase());
        take(apps.filter(function(row) { return row.appId === wanted; })[0]);
    });
    return chosen.map(function(row) { return Object.assign({}, row, { section: "frequent" }); });
}

function homeRows(appRows, preferredIds) {
    return frequentRows(appRows, preferredIds).concat(list(appRows).slice().sort(function(a, b) {
        return a.title.localeCompare(b.title);
    }).map(function(row) { return Object.assign({}, row, { section: "all" }); }));
}

// ---- Files --------------------------------------------------------------------
// Something typed in Apps ends with one row that takes it to the Files tab.
// Files are searched only once that row is chosen (or "/" is typed); the
// launcher never reads people's folders unasked.
var FILE_SEARCH_MIN = 2;

function fileSearchRow(query) {
    var term = String(query || "").trim();
    if (term.length < FILE_SEARCH_MIN)
        return null;
    return {
        providerId: "file-search",
        kind: "file-search",
        section: "files",
        titleFormat: "Search files for “%1”",
        titleArgs: [term],
        title: "Search files for “" + term + "”",
        subtitle: "Look by name in your home folder",
        glyph: "folder",
        highlight: false,
        value: term
    };
}

var FILE_GLYPHS = {
    photo: "png jpg jpeg webp gif bmp svg avif heic tif tiff",
    movie: "mp4 mkv webm mov avi m4v",
    music: "mp3 flac ogg opus wav m4a aac",
    archive: "zip tar gz xz zst bz2 7z rar iso",
    "list-details": "csv ods xlsx xls tsv",
    code: "js ts tsx jsx py nix rs go c h cpp qml lua sh html css json toml yaml yml xml java rb php"
};

function fileGlyph(path) {
    var value = String(path || "");
    if (value.charAt(value.length - 1) === "/")
        return "folder";
    var name = value.split("/").pop();
    var dot = name.lastIndexOf(".");
    var extension = dot > 0 ? name.slice(dot + 1).toLowerCase() : "";
    for (var glyph in FILE_GLYPHS) {
        if (extension !== "" && FILE_GLYPHS[glyph].split(" ").indexOf(extension) !== -1)
            return glyph;
    }
    return "file-text";
}

// The folder a file is in, from the home folder: "~/Documents".
function shownFolder(path, home) {
    var folder = String(path || "").replace(/\/$/, "").split("/").slice(0, -1).join("/") || "/";
    var base = String(home || "").replace(/\/$/, "");
    return base !== "" && (folder === base || folder.indexOf(base + "/") === 0) ? "~" + folder.slice(base.length) : folder;
}

// ---- Sums ----------------------------------------------------------------------
// A sum needs no "=": numbers with something to do between them. A date
// (27-12-2026, 27/12/2026), a phone number (06-12345678) or a version is not
// one.
function isSum(query) {
    var text = String(query || "").trim();
    if (/^-?\d+(?:[.,]\d+)?\s*%\s*(?:of|van)\s*-?\d+(?:[.,]\d+)?$/i.test(text))
        return true;
    if (text.length > 80 || !/^[-+(]?[\d.,(][-\d\s.,+*\/^()%×÷]*$/.test(text) || !/\d\s*[-+*\/^×÷]\s*[-(]*\s*[\d.,]/.test(text))
        return false;
    return !/^\d+([-\/.])\d+\1\d+$/.test(text) && !/^0\d+-\d+$/.test(text) && !/^\d{4}-\d{1,2}$/.test(text);
}

// What qalc is asked: "van" is its "of", and people write × and ÷.
function sumCommand(query) {
    return ["qalc", "-t", "-m", "2000", String(query || "").trim().replace(/\bvan\b/i, "of").replace(/×/g, "*").replace(/÷/g, "/")];
}

function shownSum(query) {
    return String(query || "").trim().replace(/\s*\*\s*/g, " × ").replace(/\s*[\/÷]\s*/g, " ÷ ").replace(/\s+/g, " ");
}

// The answer, and the other ways to copy it.
function sumRows(query, result) {
    var value = String(result || "").trim();
    if (value === "")
        return [];
    var shown = shownSum(query);
    var rows = [{ providerId: "calculator", kind: "sum", title: value, subtitle: shown, glyph: "calculate",
        value: value, highlight: false },
        { providerId: "calculator", kind: "sum-copy", section: "formats", title: "Copy with the sum",
            subtitle: shown + " = " + value, glyph: "copy", value: shown + " = " + value, highlight: false }];
    var number = /^[-−]?\d+[.]\d+$/.test(value) ? Number(value.replace("−", "-")) : NaN;
    if (isFinite(number))
        rows.push({ providerId: "calculator", kind: "sum-copy", section: "formats", title: "Copy rounded",
            subtitle: String(Math.round(number)), glyph: "calculate", value: String(Math.round(number)), highlight: false });
    return rows;
}

// ---- Clipboard --------------------------------------------------------------
// What an entry is, for its icon and second line.
function clipboardKind(row) {
    if (row.image)
        return "image";
    var text = String(row.title || "").trim();
    if (/^#(?:[0-9a-f]{3}|[0-9a-f]{6})$/i.test(text) || /^rgb\(\s*\d{1,3}\s*,\s*\d{1,3}\s*,\s*\d{1,3}\s*\)$/i.test(text))
        return "colour";
    return /^https?:\/\/[^\s]+$/i.test(text) ? "link" : "text";
}

// "[[ binary data 412 KiB png 1600x1000 ]]"
function imageFacts(text) {
    var match = /binary data\s+(.+?)\s+(\w+)\s+(\d+)x(\d+)/i.exec(String(text || ""));
    return match ? { size: match[1], type: match[2].toUpperCase(), width: match[3], height: match[4] } : null;
}

var CLIPBOARD_GLYPHS = { image: "photo", colour: "palette", link: "link", text: "file-text" };

// The rows as the Clipboard tab shows them, `tr` translating.
function shownClipboard(rows, tr) {
    return rows.map(function(row) {
        var kind = clipboardKind(row);
        var facts = kind === "image" ? imageFacts(row.subtitle) : null;
        return Object.assign({}, row, {
            section: row.pinned ? "pinned" : "recent",
            clip: kind,
            glyph: CLIPBOARD_GLYPHS[kind],
            title: kind === "image" ? tr("Image") + (facts ? " · " + facts.width + " × " + facts.height : "")
                : kind === "link" ? row.title.replace(/^https?:\/\/(?:www\.)?/i, "").replace(/\/$/, "") : row.title,
            text: row.title,
            subtitle: kind === "image" ? (facts ? facts.type + " · " + facts.size : "")
                : kind === "colour" ? tr("Colour") : kind === "link" ? tr("Link") : tr("Text")
        });
    });
}

// ---- Marks ------------------------------------------------------------------
// The colour of a row's mark: a setting's page has its own (PageColours.js),
// an action its group's, and a file the kind it is. White glyphs read on all.
var GROUP_TINTS = { system: "#627389", capture: "#286dd7", toggle: "#7851bd", setup: "#3169d7", more: "#525c72", own: "#874fc5" };
var FILE_TINTS = { folder: "#d98a1f", photo: "#7846d9", movie: "#d33953", music: "#d84b27", archive: "#67788e",
    "list-details": "#16864b", code: "#0c876e" };
var KIND_TINTS = { "file-search": "#d98a1f", web: "#1178ce", command: "#525c72", "sum-copy": "#525c72", window: "#525c72" };
var CLIP_TINTS = { image: "#7846d9", link: "#0d8185", text: "#286dd7" };

function markTint(row, pageColour) {
    var value = row || {};
    if (value.kind === "setting")
        return pageColour(value.target.page || (value.target.panel === "bluetooth" ? "network" : ""));
    if (value.kind === "action")
        return value.action && value.action.settingsPage ? pageColour(value.action.settingsPage)
            : GROUP_TINTS[value.section] || GROUP_TINTS[(value.action || {}).group] || GROUP_TINTS.more;
    if (value.kind === "file")
        return FILE_TINTS[value.glyph] || "#286dd7";
    if (value.kind === "clipboard")
        return CLIP_TINTS[value.clip] || CLIP_TINTS.text;
    return KIND_TINTS[value.kind] || "#525c72";
}

// ---- Headings --------------------------------------------------------------
var SECTIONS = {
    frequent: "Most used", all: "All apps", apps: "Apps", settings: "Settings", actions: "Actions", files: "Files",
    closest: "Closest match", also: "Also try", formats: "Other formats", pinned: "Pinned", recent: "Recent"
};

function sectionLabel(section) {
    if (SECTIONS[section])
        return SECTIONS[section];
    for (var i = 0; i < ACTION_GROUPS.length; i++) {
        if (ACTION_GROUPS[i].id === section)
            return ACTION_GROUPS[i].label;
    }
    return "";
}

// ---- The menu -----------------------------------------------------------------
// What else can be done with a row: Ctrl+K, a right click or the footer's
// button. The first entry is what Enter does. LauncherProviders.runMenu acts.
function menuEntries(row, state) {
    var facts = state || {};
    var line = { separator: true };
    if (!row)
        return [];
    switch (row.kind) {
    case "app": {
        var entries = [facts.running ? { id: "enter", label: "Switch to it", glyph: "app-window", keys: ["Enter"] }
            : { id: "enter", label: "Open", glyph: "external-link", keys: ["Enter"] }];
        if (facts.running)
            entries.push({ id: "new-window", label: "New window", glyph: "plus", keys: ["Shift", "Enter"] });
        list(facts.actions).forEach(function(action, index) {
            entries.push({ id: "app-action", index: index, label: action.name, plain: true, glyph: "bolt" });
        });
        entries.push(line, facts.kept ? { id: "keep", label: "Remove from Most used", glyph: "star", keys: ["Ctrl", "P"] }
            : { id: "keep", label: "Keep in Most used", glyph: "star", keys: ["Ctrl", "P"] });
        entries.push(facts.docked ? { id: "dock", label: "Unpin from dock", glyph: "pin" }
            : { id: "dock", label: "Pin to dock", glyph: "pin" });
        return entries;
    }
    case "file": {
        var file = [{ id: "enter", label: "Open", glyph: "external-link", keys: ["Enter"] },
            { id: "show-in-files", label: "Show in Files", glyph: "folder-open", keys: ["Ctrl", "O"] },
            { id: "copy-path", label: "Copy path", glyph: "copy", keys: ["Ctrl", "Shift", "C"] }];
        return facts.assistant ? file.concat([line, { id: "ask-file", label: "Ask Cybex about this file", glyph: "sparkles" }]) : file;
    }
    case "clipboard": {
        var clip = [{ id: "enter", label: "Paste", glyph: "clipboard", keys: ["Enter"] },
            { id: "copy", label: "Copy only", glyph: "copy", keys: ["Shift", "Enter"] },
            row.pinned ? { id: "pin", label: "Unpin", glyph: "pin", keys: ["Ctrl", "P"] }
                : { id: "pin", label: "Pin to top", glyph: "pin", keys: ["Ctrl", "P"] }];
        if (row.clip === "link")
            clip.push({ id: "open-link", label: "Open link", glyph: "external-link", keys: ["Ctrl", "O"] });
        if (row.clip === "image")
            clip.push({ id: "read-text", label: "Copy text from image", glyph: "scan", keys: ["Ctrl", "O"] });
        // A pin goes back into the history first; only history is removed.
        return row.pinned ? clip : clip.concat([line, { id: "remove", label: "Remove", glyph: "trash", keys: ["Shift", "Delete"], danger: true }]);
    }
    case "emoji": {
        var emoji = [{ id: "enter", label: "Paste", glyph: "clipboard", keys: ["Enter"] },
            { id: "copy", label: "Copy only", glyph: "copy", keys: ["Shift", "Enter"] }];
        return row.toned ? emoji.concat([{ id: "tone", label: "Next skin tone", glyph: "palette", keys: ["Ctrl", "T"] }]) : emoji;
    }
    case "window":
        return [{ id: "enter", label: "Switch to it", glyph: "app-window", keys: ["Enter"] }, line,
            { id: "close-window", label: "Close window", glyph: "x", danger: true }];
    case "action": {
        var run = [{ id: "enter", label: actionOpens(row.action) ? "Open" : "Run", glyph: "bolt", keys: ["Enter"] }];
        return row.action && row.action.shortcut
            ? run.concat([{ id: "shortcut", label: "Change keyboard shortcut…", glyph: "keyboard" }]) : run;
    }
    }
    return [];
}

// Actions that show a place rather than do a thing: Enter "opens" them.
var OPENING_IDS = ["settings", "software", "updates-open", "power", "welcome", "overview"];

function actionOpens(action) {
    return !!action && (!!action.settingsPage || !!action.tab || OPENING_IDS.indexOf(action.id) !== -1);
}

// ---- Ask Cybex -----------------------------------------------------------
// A plain Apps query that matches nothing is offered to the assistant as a
// question: one row, never under a prefix or in a prompt, which keep their
// own empty states. It is offered only while the assistant can take a
// question now: installed, its service connected, no turn running, and not
// put away for game mode. Signed out still counts; the question then waits in
// the assistant's box behind its sign-in prompt.
var ASK_PREVIEW_LIMIT = 200;

function askRows(query, assistant) {
    var question = String(query || "").trim();
    var state = assistant || {};
    if (question === "" || !state.available || !state.connected || state.busy || state.away)
        return [];
    return [{
        providerId: "assistant",
        kind: "ask",
        title: "Ask Cybex",
        glyph: "assistant",
        // The question on one line; the launcher shows why it is offered
        // instead (LauncherProviders.qml). The question goes as typed.
        subtitle: oneLine(question).slice(0, ASK_PREVIEW_LIMIT),
        question: question,
        highlight: false
    }];
}

// How the launcher's question reaches the assistant once the launcher has
// closed. "send" asks it as Super+I, typing and Enter would; without a
// signed-in agent the assistant itself keeps it in its box behind the
// sign-in prompt. "draft" leaves it in the box to send by hand: a screenshot
// attached there would otherwise go along unasked, and a service that
// stopped, or a turn that started, in the meantime cannot take it now.
function askHandoff(question, assistant) {
    var text = String(question || "").trim();
    var state = assistant || {};
    if (text === "" || !state.available)
        return { mode: "none", text: "" };
    if (!state.connected || state.busy || state.screenAttached || state.capturing)
        return { mode: "draft", text: text };
    return { mode: "send", text: text };
}

// ---- Argument mode -----------------------------------------------------
// A web address for a web app: http or https, a host, no credentials and no
// whitespace or control characters. A bare host gets https://. The helper
// validates again; this keeps Enter from offering what it would refuse.
function webUrlArgument(value) {
    var text = String(value || "").trim();
    if (text === "")
        return { ok: false, value: "", error: "" };
    if (!/^[a-z][a-z0-9+.-]*:\/\//i.test(text))
        text = "https://" + text;
    var invalid = { ok: false, value: "", error: "Enter an http or https address" };
    if (text.length > 2048 || /[\s\u0000-\u001f\u007f]/.test(text))
        return invalid;
    var match = text.match(/^(https?):\/\/([^\/?#]*)([\/?#].*)?$/i);
    if (!match)
        return invalid;
    var authority = match[2];
    if (authority.indexOf("@") !== -1)
        return { ok: false, value: "", error: "Addresses with a user name or password are not allowed" };
    var host = authority;
    var port = "";
    var ipv6 = authority.match(/^\[([0-9a-f:.]+)\](?::(\d+))?$/i);
    if (ipv6) {
        host = ipv6[1];
        port = ipv6[2] || "";
    } else {
        var colon = authority.lastIndexOf(":");
        if (colon !== -1) {
            host = authority.slice(0, colon);
            port = authority.slice(colon + 1);
            if (!/^\d+$/.test(port))
                return invalid;
        }
        if (!/^[^\s\/?#@:\[\]\\]+$/.test(host) || /^\.|\.\.|^-/.test(host))
            return invalid;
    }
    if (port !== "" && (Number(port) < 1 || Number(port) > 65535))
        return invalid;
    return {
        ok: true,
        value: match[1].toLowerCase() + "://" + authority + (match[3] || "/"),
        error: ""
    };
}

// A theme repository: https without credentials, or SSH (ssh://, or the
// scp-like git@host:owner/repo). Nothing that could read as an option, a
// local path or a transport helper (ext::, file://).
function gitUrlArgument(value) {
    var text = String(value || "").trim();
    if (text === "")
        return { ok: false, value: "", error: "" };
    var invalid = { ok: false, value: "", error: "Enter an https or SSH Git address" };
    if (text.length > 2048 || /[\s\u0000-\u001f\u007f]/.test(text) || text.charAt(0) === "-")
        return invalid;
    if (/^https:\/\//i.test(text)) {
        var web = webUrlArgument(text);
        if (!web.ok)
            return /password/.test(web.error) ? web : invalid;
        // A repository needs a path: https://host/owner/theme.
        return /^https:\/\/[^\/?#]+\/[^\/?#]+/i.test(web.value)
            ? { ok: true, value: text, error: "" } : invalid;
    }
    if (/^ssh:\/\/([a-z0-9._-]+@)?[a-z0-9.-]+(:\d+)?\/[^\s]+$/i.test(text))
        return { ok: true, value: text, error: "" };
    if (/^[a-z0-9._-]+@[a-z0-9.-]+:[^\s\/-][^\s]*$/i.test(text))
        return { ok: true, value: text, error: "" };
    return invalid;
}

function validateArgument(kind, value) {
    if (kind === "url")
        return webUrlArgument(value);
    if (kind === "git")
        return gitUrlArgument(value);
    var text = String(value || "").trim();
    return text === "" ? { ok: false, value: "", error: "" }
        : { ok: true, value: text, error: "" };
}

function displayAddress(value) {
    return String(value || "").replace(/^[a-z][a-z0-9+.-]*:\/\//i, "").replace(/\/$/, "");
}

// The single row argument mode offers once the typed value is valid.
function argumentRows(action, value) {
    var spec = action && action.argument;
    if (!spec)
        return [];
    var checked = validateArgument(spec.kind, value);
    if (!checked.ok)
        return [];
    return [{
        providerId: "actions",
        kind: "argument",
        // `submit` is a whole sentence with %1 for the address, so the view
        // can translate it (I18n.format(titleFormat, titleArgs)).
        title: String(spec.submit).replace("%1", function () { return displayAddress(checked.value); }),
        titleFormat: String(spec.submit),
        titleArgs: [displayAddress(checked.value)],
        glyph: String(action.glyph || "bolt"),
        highlight: false,
        action: action,
        value: checked.value
    }];
}

function argumentEmptyText(action, value) {
    var spec = action && action.argument;
    if (!spec)
        return "";
    var checked = validateArgument(spec.kind, value);
    return checked.error !== "" ? checked.error : String(spec.hint || "");
}

// `cybexos-webapp list --json`, read defensively: it is the shell's view of
// files the user (or anything running as the user) can edit.
function parseWebApps(text) {
    var value;
    try {
        value = JSON.parse(String(text || ""));
    } catch (error) {
        return [];
    }
    if (!(Array.isArray(value) || value instanceof Array))
        return [];
    var seen = {};
    return value.map(function(app) {
        if (!app || typeof app !== "object")
            return null;
        var id = cleanString(app.id, 40);
        if (!/^[a-z0-9][a-z0-9-]*$/.test(id) || seen[id])
            return null;
        seen[id] = true;
        var icon = cleanString(app.icon, 1000);
        return {
            id: id,
            name: oneLine(cleanString(app.name, 100)) || id,
            url: cleanString(app.url, 2048),
            icon: icon.charAt(0) === "/" ? icon : ""
        };
    }).filter(Boolean);
}

// Removing takes a second press, as restoring a recovery point does in
// Settings: the chosen row turns into its own confirmation.
function webAppChoiceRows(apps, query, limit, confirmId) {
    var max = Math.max(0, Number(limit) || 0);
    return ((Array.isArray(apps) || apps instanceof Array) ? apps : []).map(function(app, index) {
        var score = Math.max(textScore(app.name, query), textScore(app.url, query) - 2000);
        if (String(query || "").trim() !== "" && score < 0)
            return null;
        var confirming = confirmId !== undefined && confirmId !== "" && confirmId === app.id;
        return {
            providerId: "actions",
            kind: "choice",
            title: confirming ? "Press Enter again to remove " + app.name : "Remove " + app.name,
            highlight: !confirming,
            confirm: confirming,
            glyph: "trash",
            icon: app.icon,
            value: app.id,
            score: score,
            sourceIndex: index
        };
    }).filter(Boolean).sort(function(a, b) {
        return b.score - a.score || a.title.localeCompare(b.title);
    }).slice(0, max);
}

// argv for an action: "~/" at the start of the program becomes the home
// directory, and an element that is exactly "{argument}" becomes the
// argument, whole. The argument is never expanded or split itself.
function expandCommand(command, home, argument) {
    if (!(Array.isArray(command) || command instanceof Array) || command.length === 0)
        return [];
    var base = String(home || "");
    var hasArgument = command.indexOf("{argument}") !== -1;
    if (hasArgument && (argument === undefined || String(argument) === ""))
        return [];
    return command.map(function(part, index) {
        var value = String(part);
        if (value === "{argument}")
            return String(argument);
        if (index === 0 && value.indexOf("~/") === 0)
            return base.replace(/\/$/, "") + value.slice(1);
        return value;
    });
}

// What `cybexos-runtime ipc launcher open <id>` shows: a tab opens as that
// tab; a prefix provider opens Apps with its prefix typed, the way a user
// would reach it. Anything else opens the plain launcher.
function openTarget(providerId) {
    var id = String(providerId || "");
    // The Apps tab's own name while there was an All tab beside it.
    if (id === "applications")
        id = "apps";
    if (TAB_IDS.indexOf(id) !== -1)
        return { tab: id, query: "" };
    for (var i = 0; i < PROVIDERS.length; i++) {
        if (PROVIDERS[i].id === id && PROVIDERS[i].prefix !== "")
            return { tab: "apps", query: PROVIDERS[i].prefix };
    }
    return { tab: "apps", query: "" };
}

// An icon a desktop entry names by absolute path (web apps do) loads as a
// file; a theme icon name returns "" so the caller asks the icon theme.
function directIconUrl(icon) {
    var value = String(icon || "");
    if (/^(?:file|image):/i.test(value))
        return value;
    return fileUrl(value);
}

// Delay before restarting a clipboard watcher that has exited, doubling from
// one second per consecutive failure up to a minute, so a watcher that
// cannot start retries slowly instead of spinning.
function watcherRestartDelayMs(failures) {
    var count = Math.max(0, Math.floor(Number(failures) || 0));
    return Math.min(60000, 1000 * Math.pow(2, Math.min(count, 6)));
}

var exported = {
    PROVIDERS: PROVIDERS,
    TAB_IDS: TAB_IDS,
    VERBS: VERBS,
    BUILTIN_ACTIONS: BUILTIN_ACTIONS,
    FEATURE_FLAGS: FEATURE_FLAGS,
    GLYPHS: GLYPHS,
    PIN_LIMIT: PIN_LIMIT,
    providerFor: providerFor,
    prefixedProviderFor: prefixedProviderFor,
    providerById: providerById,
    termFor: termFor,
    words: words,
    textScore: textScore,
    appScore: appScore,
    windowScore: windowScore,
    clipboardDisplay: clipboardDisplay,
    isClipboardImage: isClipboardImage,
    fileUrl: fileUrl,
    parsePins: parsePins,
    clipboardPreviewTargets: clipboardPreviewTargets,
    clipboardRows: clipboardRows,
    sanitizeActions: sanitizeActions,
    parseActions: parseActions,
    verbLabel: verbLabel,
    actionScore: actionScore,
    availableActions: availableActions,
    actionRows: actionRows,
    FILE_SEARCH_MIN: FILE_SEARCH_MIN,
    fileSearchRow: fileSearchRow,
    ENTER_LABELS: ENTER_LABELS,
    enterLabel: enterLabel,
    ASK_PREVIEW_LIMIT: ASK_PREVIEW_LIMIT,
    askRows: askRows,
    askHandoff: askHandoff,
    webUrlArgument: webUrlArgument,
    gitUrlArgument: gitUrlArgument,
    validateArgument: validateArgument,
    argumentRows: argumentRows,
    argumentEmptyText: argumentEmptyText,
    parseWebApps: parseWebApps,
    webAppChoiceRows: webAppChoiceRows,
    expandCommand: expandCommand,
    openTarget: openTarget,
    directIconUrl: directIconUrl,
    watcherRestartDelayMs: watcherRestartDelayMs,
    TAB_LABELS: TAB_LABELS,
    ACTION_GROUPS: ACTION_GROUPS,
    PLACES: PLACES,
    FREQUENT_LIMIT: FREQUENT_LIMIT,
    APP_LIMIT: APP_LIMIT,
    OTHER_LIMIT: OTHER_LIMIT,
    ONE_LETTER_LIMIT: ONE_LETTER_LIMIT,
    appSearch: appSearch,
    typingErrors: typingErrors,
    guessedApps: guessedApps,
    foundRows: foundRows,
    settingRows: settingRows,
    frequentRows: frequentRows,
    homeRows: homeRows,
    fileGlyph: fileGlyph,
    shownFolder: shownFolder,
    isSum: isSum,
    sumCommand: sumCommand,
    shownSum: shownSum,
    sumRows: sumRows,
    clipboardKind: clipboardKind,
    imageFacts: imageFacts,
    shownClipboard: shownClipboard,
    SECTIONS: SECTIONS,
    sectionLabel: sectionLabel,
    markTint: markTint,
    menuEntries: menuEntries,
    actionOpens: actionOpens
};

if (typeof module !== "undefined" && module.exports)
    module.exports = exported;
