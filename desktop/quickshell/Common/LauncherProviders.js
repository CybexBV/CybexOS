// Pure command-palette routing and result helpers shared by QML and Node tests.
// Keep this file free of Qt APIs: LauncherProviders.qml owns processes and
// desktop objects, while this module keeps provider contracts deterministic.

var PROVIDERS = [
    { id: "files", prefix: "/", label: "FILES", glyph: "folder", enter: "open" },
    { id: "command", prefix: ">", label: "RUN", glyph: "terminal", enter: "run" },
    { id: "calculator", prefix: "=", label: "CALC", glyph: "calculate", enter: "copy" },
    { id: "web", prefix: "@", label: "WEB", glyph: "public", enter: "search" },
    { id: "windows", prefix: "$", label: "WINDOWS", glyph: "web_asset", enter: "focus" },
    { id: "clipboard", prefix: ";", label: "CLIPBOARD", glyph: "content_paste", enter: "copy" },
    { id: "emoji", prefix: ":", label: "EMOJI", glyph: "mood", enter: "paste" },
    { id: "actions", prefix: "!", label: "ACTIONS", glyph: "bolt", enter: "run" },
    // The Apps tab: the application directory alone, without actions.
    { id: "applications", prefix: "", label: "APPS", glyph: "apps", enter: "launch" },
    // The default "All" tab keeps the id "apps" that IPC, Super+Space and
    // the overview already ask for: apps and matching actions in one list.
    { id: "apps", prefix: "", label: "ALL", glyph: "search", enter: "launch" }
];

// These are the persistent, discoverable launcher tabs, in display order:
// All, Apps, Files, Actions, Emoji and History. The remaining providers stay
// available as explicit keyboard prefixes. A typed prefix lights the tab it
// belongs to ("/" Files, "!" Actions, ":" Emoji, ";" History).
var TAB_IDS = ["apps", "applications", "files", "actions", "emoji", "clipboard"];

// What Enter does on each provider's rows, for the launcher's key hint.
var ENTER_LABELS = {
    files: "Open", command: "Run", calculator: "Copy", web: "Search",
    windows: "Switch", clipboard: "Paste", emoji: "Paste", actions: "Run",
    applications: "Open", apps: "Open"
};

function enterLabel(providerId) {
    return ENTER_LABELS[String(providerId || "")] || "Open";
}

// The Actions provider is a curated command palette. Every entry belongs to
// one verb group; the groups keep the full list scannable and give the
// blended Apps results a short, honest label. Order here is display order.
var VERBS = [
    { id: "install", label: "Install" },
    { id: "remove", label: "Remove" },
    { id: "setup", label: "Set up" },
    { id: "toggle", label: "Toggle" },
    { id: "update", label: "Update" },
    { id: "capture", label: "Capture" },
    { id: "system", label: "System" }
];

// Commands resolve packaged helpers through the managed desktop's PATH.
// "{argument}" is replaced by
// the whole typed argument as one argv element, never spliced into a word.
//
// An entry is one of:
//   command:      argv run detached once the launcher has closed
//   settingsPage: a Cybex OS Settings page id (settingsKey scrolls to a row)
//   neither:      a built-in handled by id in LauncherProviders.qml
// `argument` asks for one text value first; `choices` picks one item from a
// list the shell loads (installed web apps); `requires` hides an entry while
// that installation feature is off; `settle` waits for the launcher to leave
// the screen so a capture never includes it.
//
// Factory reset is deliberately absent: it stays behind Settings' own
// confirmation and is never one mistyped Enter away.
var BUILTIN_ACTIONS = [
    { id: "software", verb: "install", name: "Open Software…", subtitle: "Discover and install prebuilt apps", keywords: ["install", "remove", "packages", "applications"], glyph: "apps", command: ["cybexos-software"] },
    {
        id: "webapp-install",
        verb: "install",
        name: "Install web app…",
        subtitle: "Add a website as an app with its own launcher entry",
        keywords: ["webapp", "pwa", "site", "url", "add", "web"],
        glyph: "world",
        argument: {
            kind: "url",
            label: "WEB APP",
            placeholder: "Web address, for example app.slack.com",
            hint: "Type a web address, then press Enter",
            submit: "Install web app from %1"
        },
        command: ["cybexos-webapp", "install", "--notify",
            "--url", "{argument}"]
    },
    {
        id: "theme-install",
        verb: "install",
        name: "Install theme from Git…",
        subtitle: "Add a desktop theme from a Git repository",
        keywords: ["theme", "appearance", "colors", "omarchy", "repository", "git"],
        glyph: "palette",
        argument: {
            kind: "git",
            label: "THEME",
            placeholder: "Repository, for example https://github.com/owner/theme",
            hint: "Type an https or SSH Git address, then press Enter",
            submit: "Install theme from %1"
        },
        command: ["cybex", "theme", "install", "{argument}"]
    },
    {
        id: "webapp-remove",
        verb: "remove",
        name: "Remove web app…",
        subtitle: "Remove a web app and its launcher entry",
        keywords: ["webapp", "uninstall", "delete", "pwa", "web"],
        glyph: "trash",
        choices: "webapps",
        command: ["cybexos-webapp", "remove", "--notify", "{argument}"]
    },
    { id: "welcome", verb: "setup", name: "Welcome to Cybex OS", subtitle: "Make yourself at home with the welcome guide", keywords: ["welcome", "setup", "tour", "getting started"], glyph: "sparkles", command: ["cybexos-runtime", "ipc", "welcome", "open", ""] },
    { id: "default-applications", verb: "setup", name: "Default applications", subtitle: "Choose your browser, terminal, editor and viewers", keywords: ["browser", "terminal", "editor", "defaults"], glyph: "apps", settingsPage: "applications" },
    { id: "storage-cleanup", verb: "setup", name: "Storage & cleanup", subtitle: "Review disk space and retained recovery points", keywords: ["disk", "space", "cleanup", "garbage", "retention"], glyph: "archive", settingsPage: "storage" },
    {
        id: "security-fingerprint",
        verb: "setup",
        name: "Set up fingerprint",
        subtitle: "Enroll a fingerprint for unlocking and sign-in",
        keywords: ["fingerprint", "biometric", "login", "security", "unlock"],
        glyph: "shield-lock",
        settingsPage: "security"
    },
    {
        id: "security-key",
        verb: "setup",
        name: "Set up security key",
        subtitle: "Register a FIDO2 security key",
        keywords: ["yubikey", "fido", "u2f", "passkey", "security", "key"],
        glyph: "key",
        settingsPage: "security"
    },
    {
        id: "backup-setup",
        verb: "setup",
        name: "Set up backups",
        subtitle: "Choose what to back up and where",
        keywords: ["backup", "restore", "copy"],
        glyph: "archive",
        settingsPage: "backup"
    },
    {
        id: "ai-agent-choose",
        verb: "setup",
        name: "Choose default AI agent",
        subtitle: "Select and launch OpenCode, Claude Code, or Codex",
        keywords: ["ai", "default", "provider", "model", "agent", "code"],
        glyph: "robot",
        requires: "developerTools",
        command: ["cybex", "agent", "--window", "--pick"]
    },
    {
        id: "game-mode",
        shortcut: "shell.game-mode",
        verb: "toggle",
        name: "Toggle game mode",
        subtitle: "Turn off effects and notifications while playing",
        keywords: ["gaming", "games", "steam", "performance", "fullscreen"],
        glyph: "device-gamepad-2",
        command: ["game-mode", "toggle"]
    },
    {
        id: "dnd-toggle",
        verb: "toggle",
        name: "Toggle Focus",
        subtitle: "Enable or disable notification toasts",
        keywords: ["notifications", "quiet", "dnd", "do not disturb"],
        glyph: "notifications_off"
    },
    {
        id: "updates-check",
        verb: "update",
        name: "Check for updates",
        subtitle: "Look for Cybex OS and system package updates",
        keywords: ["upgrade", "nix", "update"],
        glyph: "refresh",
        command: ["cybexos-runtime", "ipc", "updates", "check"]
    },
    {
        id: "updates-open",
        verb: "update",
        name: "Open Software Update…",
        subtitle: "Review and install system, app and device firmware updates",
        keywords: ["upgrade", "install", "update", "pending", "kernel", "security", "software update", "firmware", "bios", "uefi"],
        glyph: "circle-arrow-up",
        command: ["cybexos-software-update"]
    },
    {
        id: "screenshot-region",
        shortcut: "capture.region",
        verb: "capture",
        name: "Screenshot a region or window",
        subtitle: "Drag a region or click a window",
        keywords: ["screenshot", "capture", "screen", "print"],
        glyph: "camera",
        settle: true,
        command: ["screenshot", "region"]
    },
    {
        id: "screenshot-fullscreen",
        shortcut: "capture.screenshot-the-whole-screen",
        verb: "capture",
        name: "Screenshot the whole screen",
        subtitle: "Capture the focused monitor",
        keywords: ["screenshot", "capture", "screen", "print", "monitor"],
        glyph: "device-desktop",
        settle: true,
        command: ["screenshot", "fullscreen"]
    },
    {
        id: "screenshot-scroll",
        shortcut: "capture.scrolling-screenshot",
        verb: "capture",
        name: "Take a scrolling screenshot",
        subtitle: "Capture a long page while it scrolls",
        keywords: ["screenshot", "capture", "scroll", "long", "page"],
        glyph: "arrow-down",
        settle: true,
        command: ["screenshot", "scroll"]
    },
    {
        id: "screen-record",
        shortcut: "capture.start-or-stop-screen-recording",
        verb: "capture",
        name: "Start or stop screen recording",
        subtitle: "Record a region of the screen",
        keywords: ["record", "recording", "video", "screencast", "capture"],
        glyph: "video",
        settle: true,
        command: ["screen-record"]
    },
    {
        id: "screen-record-webcam",
        shortcut: "capture.record-with-webcam",
        verb: "capture",
        name: "Record with webcam",
        subtitle: "Record the screen with a webcam overlay",
        keywords: ["record", "recording", "video", "camera", "webcam", "capture"],
        glyph: "video",
        settle: true,
        command: ["screen-record", "--webcam"]
    },
    {
        id: "color-picker",
        shortcut: "capture.pick-a-colour",
        verb: "capture",
        name: "Pick a colour",
        subtitle: "Copy the hex value of any pixel",
        keywords: ["color", "colour", "picker", "eyedropper", "hex"],
        glyph: "droplet-half-2",
        settle: true,
        command: ["color-picker"]
    },
    {
        id: "screen-ocr",
        shortcut: "capture.copy-text-or-qr-code-from-a-region",
        verb: "capture",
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
        verb: "capture",
        name: "Open Capture Studio",
        subtitle: "Screenshot, record, scan text or pick a colour",
        keywords: ["capture", "studio", "screenshot", "record", "ocr", "qr", "colour", "color"],
        glyph: "camera",
        settle: true,
        command: ["cybexos-runtime", "ipc", "capture", "open"]
    },
    {
        id: "settings",
        shortcut: "shell.settings",
        verb: "system",
        name: "Open Cybex OS Settings",
        subtitle: "Appearance, bar, widgets and system",
        keywords: ["preferences", "configuration", "shell"],
        glyph: "settings"
    },
    {
        id: "security-open",
        verb: "system",
        name: "Open Security settings",
        subtitle: "Fingerprint, security keys and sign-in",
        keywords: ["security", "fingerprint", "yubikey", "passkey", "login"],
        glyph: "shield-lock",
        settingsPage: "security"
    },
    {
        id: "backup-now",
        verb: "system",
        name: "Back up now",
        subtitle: "Start a backup with the saved settings",
        keywords: ["backup", "copy", "save"],
        glyph: "archive",
        command: ["cybex", "backup", "now"]
    },
    {
        id: "overview",
        shortcut: "windows.overview",
        verb: "system",
        name: "Show overview",
        subtitle: "See every window and workspace",
        keywords: ["windows", "workspaces", "expose", "mission"],
        glyph: "layout-grid",
        command: ["cybexos-runtime", "ipc", "overview", "open"]
    },
    {
        id: "ai-agent-launch",
        shortcut: "apps.ai-agent",
        verb: "system",
        name: "Launch default AI agent",
        subtitle: "Open the selected coding agent in ~/Code",
        keywords: ["ai", "code", "assistant", "terminal", "agent"],
        glyph: "robot",
        requires: "developerTools",
        command: ["cybex", "agent", "--window"]
    },
    {
        id: "wallpaper-shuffle",
        verb: "system",
        name: "Shuffle wallpaper",
        subtitle: "Choose another wallpaper from the configured folder",
        keywords: ["background", "random"],
        glyph: "wallpaper"
    },
    {
        id: "lock",
        shortcut: "shell.lock",
        verb: "system",
        name: "Lock screen",
        subtitle: "Start Hyprlock",
        keywords: ["session", "security"],
        glyph: "lock"
    },
    {
        id: "power",
        shortcut: "shell.control-panel",
        verb: "system",
        name: "Open Control Center",
        subtitle: "Lock, suspend, log out, restart or shut down",
        keywords: ["session", "shutdown", "restart", "suspend"],
        glyph: "power_settings_new"
    },
    {
        id: "report",
        verb: "system",
        name: "Report a problem",
        subtitle: "Collect diagnostics to share with Cybex OS",
        keywords: ["bug", "issue", "feedback", "diagnostics", "support"],
        glyph: "message-circle-exclamation",
        command: ["cybex", "report"]
    },
    {
        id: "recovery",
        verb: "system",
        name: "Open recovery points",
        subtitle: "Restore the system from a recovery point",
        keywords: ["restore", "snapshot", "rollback", "recovery"],
        glyph: "history",
        settingsPage: "about",
        settingsKey: "recoveryPoints"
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

function appScore(app, query, usageBoost) {
    var q = String(query || "").toLowerCase();
    // Preserve the existing empty-directory contract: alphabetical first,
    // with history affecting relevance only once the user has typed.
    if (q === "")
        return 1;
    if (!app)
        return -1;
    var boost = Number(usageBoost) || 0;
    var name = app.name ? String(app.name).toLowerCase() : "";
    var generic = app.genericName ? String(app.genericName).toLowerCase() : "";
    var id = app.id ? stripDesktopSuffix(String(app.id).toLowerCase()) : "";
    if (name === q || generic === q || id === q)
        return 10000 + boost;
    var pName = name.indexOf(q);
    if (pName === 0)
        return 8000 + boost;
    var pGen = generic.indexOf(q);
    if (pGen === 0)
        return 8000 + boost;
    var pId = id.indexOf(q);
    if (pId === 0)
        return 8000 + boost;
    var keywords = "";
    var kwList = app.keywords;
    if (kwList && typeof kwList.join === "function") {
        if (typeof kwList.length === "number") {
            if (kwList.length === 1)
                keywords = (kwList[0] === null || kwList[0] === undefined ? "" : String(kwList[0])).toLowerCase();
            else if (kwList.length > 1)
                keywords = kwList.join(" ").toLowerCase();
        } else {
            keywords = kwList.join(" ").toLowerCase();
        }
    }
    var pKw = keywords === "" ? -1 : keywords.indexOf(q);
    if (pName === -1 && pGen === -1 && pId === -1 && pKw === -1)
        return -1;
    if (isAlnumNeedle(q) && (
        (pName !== -1 && hasWordPrefixFrom(name, q, pName)) ||
        (pGen !== -1 && hasWordPrefixFrom(generic, q, pGen)) ||
        (pId !== -1 && hasWordPrefixFrom(id, q, pId)) ||
        (pKw !== -1 && hasWordPrefixFrom(keywords, q, pKw))
    ))
        return 6000 + boost;
    return 4000 + boost;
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

var EMOJI_LINE_RE = /^\s*[0-9A-F ]+\s*;\s*fully-qualified\s*#\s*(\S+)\s+E[0-9.]+\s+(.+?)\s*$/;

function parseEmojiData(text) {
    var raw = String(text || "");
    var len = raw.length;
    var entries = [];
    var lowers = [];
    var lineStart = 0;
    while (lineStart <= len) {
        var lineEnd = raw.indexOf("\n", lineStart);
        if (lineEnd === -1)
            lineEnd = len;
        if (lineEnd > lineStart && raw.charCodeAt(lineStart) !== 35) {
            var fq = raw.indexOf("fully-qualified", lineStart);
            if (fq !== -1 && fq < lineEnd) {
                var match = EMOJI_LINE_RE.exec(raw.slice(lineStart, lineEnd));
                if (match) {
                    entries.push({ emoji: match[1], name: match[2] });
                    lowers.push(match[2].toLowerCase());
                }
            }
        }
        if (lineEnd === len)
            break;
        lineStart = lineEnd + 1;
    }
    Object.defineProperty(entries, "_lower", { value: lowers });
    return entries;
}

function emojiRows(entries, query, limit) {
    var max = Math.max(0, Math.floor(Number(limit) || 0));
    if (max === 0)
        return [];
    var source = (Array.isArray(entries) || entries instanceof Array) ? entries : [];
    var srcLen = source.length;
    var needle = String(query || "").trim().toLowerCase();
    var emojiGlyph = providerById("emoji").glyph;
    if (needle === "") {
        var count = srcLen < max ? srcLen : max;
        var emptyRows = new Array(count);
        for (var i = 0; i < count; i++) {
            var e0 = source[i];
            emptyRows[i] = {
                providerId: "emoji",
                kind: "emoji",
                title: String(e0 && e0.name || ""),
                subtitle: "Emoji · press Enter to paste",
                iconText: String(e0 && e0.emoji || ""),
                glyph: emojiGlyph,
                value: String(e0 && e0.emoji || ""),
                score: 1,
                sourceIndex: i
            };
        }
        return emptyRows;
    }
    var needleAlnum = isAlnumNeedle(needle);
    var needleLen = needle.length;
    var lowers = source._lower && source._lower.length === srcLen ? source._lower : null;
    var b0 = [];
    var b1 = [];
    var b2 = [];
    var b3 = [];
    var c0 = 0;
    var c1 = 0;
    var c2 = 0;
    var c3 = 0;
    for (var index = 0; index < srcLen; index++) {
        var target;
        if (lowers !== null) {
            target = lowers[index];
        } else {
            var entry = source[index];
            if (!entry)
                continue;
            target = String(entry.name || "").toLowerCase();
        }
        if (c0 + c1 >= max) {
            if (target.length === needleLen && target === needle) {
                b0.push(index);
                c0++;
                if (c0 === max)
                    break;
            }
            continue;
        }
        var pos = target.indexOf(needle);
        if (pos === -1)
            continue;
        if (pos === 0) {
            if (target.length === needleLen) {
                b0.push(index);
                c0++;
                if (c0 === max)
                    break;
            } else {
                b1.push(index);
                c1++;
            }
        } else if (needleAlnum && hasWordPrefixFrom(target, needle, pos)) {
            if (c0 + c1 + c2 < max) {
                b2.push(index);
                c2++;
            }
        } else if (c0 + c1 + c2 + c3 < max) {
            b3.push(index);
            c3++;
        }
    }
    var rows = [];
    var buckets = [b0, b1, b2, b3];
    var bucketScores = [10000, 8000, 6000, 4000];
    for (var bi = 0; bi < 4 && rows.length < max; bi++) {
        var bucket = buckets[bi];
        var bScore = bucketScores[bi];
        for (var j = 0; j < bucket.length && rows.length < max; j++) {
            var idx = bucket[j];
            var item = source[idx];
            rows.push({
                providerId: "emoji",
                kind: "emoji",
                title: String(item.name || ""),
                subtitle: "Emoji · press Enter to paste",
                iconText: String(item.emoji || ""),
                glyph: emojiGlyph,
                value: String(item.emoji || ""),
                score: bScore,
                sourceIndex: idx
            });
        }
    }
    return rows;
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

function verbRank(verb) {
    for (var i = 0; i < VERBS.length; i++) {
        if (VERBS[i].id === verb)
            return i;
    }
    return VERBS.length;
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
        tokenScore(keywords + " " + verbLabel(action.verb), query) - 1000,
        tokenScore(action.subtitle, query) - 2000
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

function actionRow(action, score, index, blended) {
    var tag = blended ? "Action" : (action.user ? "Custom" : verbLabel(action.verb));
    return {
        providerId: "actions",
        kind: "action",
        title: String(action.name || ""),
        subtitle: String(action.subtitle || ""),
        glyph: String(action.glyph || "bolt"),
        tag: tag,
        blended: !!blended,
        action: action,
        score: score,
        sourceIndex: index
    };
}

// The Actions list: an empty query shows every entry grouped by verb in
// catalogue order; a query ranks by match quality, then by group.
function actionRows(actions, query, limit) {
    var max = Math.max(0, Number(limit) || 0);
    return ((Array.isArray(actions) || actions instanceof Array) ? actions : []).map(function(action, index) {
        var score = actionScore(action, query);
        return score < 0 ? null : actionRow(action, score, index, false);
    }).filter(Boolean).sort(function(a, b) {
        return b.score - a.score
            || verbRank(a.action.verb) - verbRank(b.action.verb)
            || a.sourceIndex - b.sourceIndex;
    }).slice(0, max);
}

// Super+Space is the one palette: a typed Apps query also offers the few
// actions that clearly match, after every app. A match must start a word of
// the name or keywords; substrings and subtitles alone are too loose to put
// beside the apps. An empty query stays the plain application directory.
var BLEND_LIMIT = 3;
var BLEND_MIN_SCORE = 5000;

function blendedActionRows(actions, query, limit) {
    var term = String(query || "").trim();
    if (term.length < 2)
        return [];
    var max = Math.min(BLEND_LIMIT, Math.max(0, Number(limit === undefined ? BLEND_LIMIT : limit) || 0));
    return ((Array.isArray(actions) || actions instanceof Array) ? actions : []).map(function(action, index) {
        var score = actionScore(action, term);
        return score < BLEND_MIN_SCORE ? null : actionRow(action, score, index, true);
    }).filter(Boolean).sort(function(a, b) {
        return b.score - a.score || a.sourceIndex - b.sourceIndex;
    }).slice(0, max);
}

function blendRows(appRows, actions, query) {
    var apps = (Array.isArray(appRows) || appRows instanceof Array) ? appRows : [];
    return apps.concat(blendedActionRows(actions, query, BLEND_LIMIT));
}

// The All tab ranks apps and the few clearly matching actions together, so
// the best match is first and Enter takes it at once: "wall" puts "Shuffle
// wallpaper" above an app that merely mentions walls. Apps win ties, and
// each kind keeps its own order.
function rankedBlendRows(appRows, actions, query) {
    var apps = ((Array.isArray(appRows) || appRows instanceof Array) ? appRows : [])
        .map(function(row, index) { return { row: row, kind: 0, index: index }; });
    var blended = blendedActionRows(actions, query, BLEND_LIMIT)
        .map(function(row, index) { return { row: row, kind: 1, index: index }; });
    return apps.concat(blended).sort(function(a, b) {
        return (Number(b.row.score) || 0) - (Number(a.row.score) || 0)
            || a.kind - b.kind || a.index - b.index;
    }).map(function(entry) { return entry.row; });
}

// An empty All tab suggests what people open most: apps they launched
// before (by usage), then their default apps, then a few everyday actions.
// Every suggestion is a real, installed entry; nothing is invented to fill
// the list.
var SUGGESTED_APP_LIMIT = 4;
var SUGGESTED_ACTION_IDS = ["settings", "overview", "wallpaper-shuffle"];

function suggestedRows(appRows, actions, preferredIds, limits) {
    var options = limits || {};
    var appLimit = options.apps === undefined ? SUGGESTED_APP_LIMIT : Math.max(0, Number(options.apps) || 0);
    var apps = (Array.isArray(appRows) || appRows instanceof Array) ? appRows : [];
    var preferred = ((Array.isArray(preferredIds) || preferredIds instanceof Array) ? preferredIds : [])
        .map(function(id) { return String(id || "").replace(/\.desktop$/i, "").toLowerCase(); })
        .filter(Boolean);
    var chosen = [];
    var taken = {};
    var take = function(row) {
        var key = String(row.appId || row.title);
        if (chosen.length >= appLimit || taken[key])
            return;
        taken[key] = true;
        chosen.push(row);
    };
    apps.filter(function(row) { return (Number(row.usage) || 0) > 0; })
        .map(function(row, index) { return { row: row, index: index }; })
        .sort(function(a, b) { return b.row.usage - a.row.usage || a.index - b.index; })
        .forEach(function(entry) { take(entry.row); });
    preferred.forEach(function(id) {
        for (var i = 0; i < apps.length; i++) {
            if (String(apps[i].appId || "") === id) {
                take(apps[i]);
                return;
            }
        }
    });
    var list = (Array.isArray(actions) || actions instanceof Array) ? actions : [];
    var suggested = SUGGESTED_ACTION_IDS.map(function(id) {
        for (var i = 0; i < list.length; i++) {
            if (list[i].id === id)
                return actionRow(list[i], 1, i, true);
        }
        return null;
    }).filter(Boolean);
    return chosen.concat(suggested);
}

// A typed All query of two characters or more ends with one row that takes
// it to the Files tab. Files are searched only once that row is chosen (or
// "/" is typed); the launcher never reads people's folders unasked.
var FILE_SEARCH_MIN = 2;

function fileSearchRow(query) {
    var term = String(query || "").trim();
    if (term.length < FILE_SEARCH_MIN)
        return null;
    return {
        providerId: "file-search",
        kind: "file-search",
        titleFormat: "Search files for “%1”",
        titleArgs: [term],
        title: "Search files for “" + term + "”",
        subtitle: "Look by name in your home folder",
        glyph: "folder",
        tag: "Files",
        highlight: false,
        value: term
    };
}

// The group label each row starts, "" for none: "Apps" over the first app
// and "Actions" over the first blended action, only while one list holds
// both. A list of one kind is already named by its tab.
function groupLabels(rows) {
    var list = (Array.isArray(rows) || rows instanceof Array) ? rows : [];
    var group = function(row) {
        return !row ? "" : row.blended ? "Actions" : row.kind === "app" ? "Apps" : "";
    };
    var labels = list.map(function() { return ""; });
    var seen = {};
    list.forEach(function(row) { seen[group(row)] = true; });
    if (!seen.Apps || !seen.Actions)
        return labels;
    var previous = "";
    for (var i = 0; i < list.length; i++) {
        var current = group(list[i]);
        if (current !== "" && current !== previous)
            labels[i] = current;
        previous = current;
    }
    return labels;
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
    BLEND_LIMIT: BLEND_LIMIT,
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
    parseEmojiData: parseEmojiData,
    emojiRows: emojiRows,
    sanitizeActions: sanitizeActions,
    parseActions: parseActions,
    verbLabel: verbLabel,
    actionScore: actionScore,
    availableActions: availableActions,
    actionRows: actionRows,
    blendedActionRows: blendedActionRows,
    blendRows: blendRows,
    rankedBlendRows: rankedBlendRows,
    SUGGESTED_APP_LIMIT: SUGGESTED_APP_LIMIT,
    SUGGESTED_ACTION_IDS: SUGGESTED_ACTION_IDS,
    suggestedRows: suggestedRows,
    FILE_SEARCH_MIN: FILE_SEARCH_MIN,
    fileSearchRow: fileSearchRow,
    ENTER_LABELS: ENTER_LABELS,
    enterLabel: enterLabel,
    groupLabels: groupLabels,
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
    watcherRestartDelayMs: watcherRestartDelayMs
};

if (typeof module !== "undefined" && module.exports)
    module.exports = exported;
