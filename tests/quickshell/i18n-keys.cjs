// The English source strings the shell shows through I18n.tr(): every
// literal I18n.tr("…") / I18n.format("…") in the shell's QML, plus the
// labels JS data modules supply to views that translate at display time.
// i18n.test.cjs requires a catalog entry for each of them.
const fs = require("node:fs");
const path = require("node:path");
const { shellDir, load } = require("./shell.cjs");

function qmlFiles(dir = shellDir) {
    const out = [];
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
        const full = path.join(dir, entry.name);
        if (entry.isDirectory()) {
            if (!["tests", "scripts", "assets", "compat", "themes"].includes(entry.name))
                out.push(...qmlFiles(full));
        } else if (entry.name.endsWith(".qml")) {
            out.push(full);
        }
    }
    return out;
}

// A QML double-quoted literal as written, decoded the way the engine reads it.
function decode(literal) {
    return JSON.parse('"' + literal + '"');
}

function literalKeys() {
    const keys = new Map();
    const pattern = /I18n\.(?:tr|format)\("((?:[^"\\]|\\.)*)"/g;
    for (const file of qmlFiles()) {
        const source = fs.readFileSync(file, "utf8");
        for (const match of source.matchAll(pattern)) {
            const key = decode(match[1]);
            if (!keys.has(key))
                keys.set(key, path.relative(shellDir, file));
        }
    }
    return keys;
}

// Labels composed in JS data and translated where they are displayed.
function dataKeys() {
    const keys = new Set();
    const add = value => {
        if (typeof value === "string" && /[A-Za-z]{2}/.test(value))
            keys.add(value);
    };
    const wallhaven = load("WallhavenHelpers.js");
    for (const value of Object.values(wallhaven.DOWNLOAD_ERRORS))
        add(value);
    add(wallhaven.downloadError("unknown"));
    for (const status of [0, 429, 503])
        add(wallhaven.statusError(status));
    const search = load("SettingsSearchData.js");
    for (const row of search.ROWS) {
        add(row.label);
        add(row.pageLabel);
    }
    const updates = load("UpdatesHelpers.js");
    for (const label of Object.values(updates.PREPARATION_LABELS))
        add(label);
    for (const value of Object.values(updates.COMPONENTS)) {
        add(value.label);
        add(value.detail);
    }
    const launcher = load("LauncherProviders.js");
    for (const provider of launcher.PROVIDERS)
        add(provider.label);
    for (const entry of launcher.VERBS.concat(launcher.ACTION_GROUPS, launcher.PLACES))
        add(entry.label);
    for (const label of Object.values(launcher.TAB_LABELS).concat(Object.values(launcher.SECTIONS)))
        add(label);
    // The launcher's menu, in every form it takes (LauncherMenu.qml).
    for (const row of [{ kind: "app" }, { kind: "file" }, { kind: "clipboard", clip: "link" }, { kind: "clipboard", clip: "image" },
        { kind: "clipboard", pinned: true }, { kind: "emoji", toned: "%" }, { kind: "window" },
        { kind: "action", action: { shortcut: "x" } }, { kind: "action", action: { tab: "emoji" } }])
        for (const on of [false, true])
            for (const entry of launcher.menuEntries(row, { running: on, kept: on, docked: on, assistant: true }))
                add(entry.label);
    // The other ways to copy a sum, and what a clipboard entry is.
    for (const row of launcher.sumRows("1/3", "0.333").slice(1))
        add(row.title);
    for (const text of load("EmojiHelpers.js").texts())
        add(text);
    for (const label of ["Image", "Colour", "Link", "Text", "Control Center", "Settings", "Recent"])
        add(label);
    for (const action of launcher.BUILTIN_ACTIONS) {
        add(action.name);
        add(action.subtitle);
        // Argument mode's pill, placeholder and hint (LauncherView.qml,
        // LauncherProviders.qml's emptyText).
        if (action.argument) {
            add(action.argument.label);
            add(action.argument.placeholder);
            add(action.argument.hint);
            // The valid-address row's title, "Install web app from %1".
            keys.add(action.argument.submit);
        }
    }
    // What argument mode says about an address it refuses.
    for (const [kind, value] of [["url", "ftp://example.com"], ["url", "https://user:secret@example.com"],
        ["git", "not an address"]])
        add(launcher.validateArgument(kind, value).error);
    // Bar widget names: the overflow menu and the drag proxy (Bar.qml).
    for (const widget of Object.values(load("WidgetCatalog.js").WIDGETS))
        add(widget.name);
    // A note's colours (NoteEditor.qml).
    for (const color of load("NotesHelpers.js").COLORS)
        add(color.label);
    // What Cybex OS's own tools say, and the battery (Notifs.qml, BatteryWarning.qml).
    for (const text of load("NotifOwn.js").texts().concat(load("BatteryWarning.js").texts()))
        add(text);
    // The password box's titles, buttons and touch cues (PolkitPrompt.qml).
    for (const text of load("PolkitHelpers.js").texts())
        add(text);
    // What became of a password change (PasswordPage.qml).
    for (const text of load("PasswordHelpers.js").texts())
        add(text);
    // How well a Wi-Fi comes in (NetworkOverlayState.qml).
    for (const signal of [90, 60, 40, 10])
        add(load("NetworkHelpers.js").signalWords("", signal));
    // The names the shortcut sheet and Settings give the groups.
    for (const face of Object.values(load("KeybindHelpers.js").GROUP_FACES))
        add(face.name);
    // Tailscale.qml translates the helper's fixed error sentences.
    const tailscale = load("TailscaleHelpers.js");
    for (const [code, message, privileged] of [[126, "", true], [1, "connection refused", false],
        [124, "", false], [127, "", false], [1, "", false]])
        add(tailscale.errorMessage(code, message, privileged));
    // Battery.statusText, translated by the Battery singleton.
    const status = load("StatusHelpers.js");
    for (const [state, plugged, limited] of [["discharging", false, false], ["charging", true, false],
        ["full", true, false], ["pending-charge", true, true], ["pending-charge", true, false]])
        add(status.batteryStatus(state, plugged, limited));
    // Effort names, whole and short (AssistantModelPicker.qml, the logo
    // button's name in Assistant.qml).
    const agentModels = load("AgentModels.js");
    for (const effort of [agentModels.DEFAULT_EFFORT].concat(agentModels.EFFORTS)) {
        add(effort.label);
        add(effort.short);
    }
    for (const plugin of load("CybexPlugins.js").PLUGINS)
        add(plugin.description);
    // I18n.localeName() translates locale names and joins them itself.
    const locales = load("LocaleNames.js");
    for (const value of Object.values(locales.LANGUAGES).concat(Object.values(locales.TERRITORIES)))
        add(value);
    keys.add("%1 (%2)");
    const settings = fs.readFileSync(path.join(shellDir, "Common/Settings.qml"), "utf8");
    for (const match of settings.matchAll(/\{ id: "[a-z]+", group: "([^"]+)"/g))
        add(match[1]);
    for (const tile of Object.values(load("ControlTiles.js").TILES))
        add(tile.label);
    add("move");
    // Shortcut sheet rows come from bindings.lua descriptions, "Group: Label".
    const bindings = fs.readFileSync(path.join(shellDir, "../hypr/bindings.lua"), "utf8");
    for (const match of bindings.matchAll(/description = "([^":]+): ([^"]+)"/g)) {
        add(match[1]);
        // Numbered labels ("Switch to workspace " .. i) are composed, not shown
        // as is: I18n.actionLabel() translates them through "<stem> %1", and
        // the sheet shows a collapsed range under the stem alone.
        if (!/ \.\. /.test(match[2]) && !/[\d ]$/.test(match[2]))
            add(match[2]);
        else if (/ $/.test(match[2])) {
            add(match[2].trim());
            keys.add(match[2].trim() + " %1");
        }
    }
    // These errors are translated dynamically by Keybindings.reject() and
    // the service's error property, rather than literal QML tr() calls.
    for (const [file, pattern] of [
        ["Common/KeybindingsModel.js", /new Error\("([^"\n]+)"\)/g],
        ["Common/Keybindings.qml", /reject\("([^"\n]+)"\)/g],
        ["scripts/system_settings_keybindings.py", /raise ValueError\('([^'\n]+)'\)/g]
    ]) {
        const source = fs.readFileSync(path.join(shellDir, file), "utf8");
        for (const match of source.matchAll(pattern)) {
            // Lowercase reasons are internal assertions, replaced at the
            // backend boundary by a complete user-facing error.
            if (/^[A-Z]/.test(match[1])) add(match[1]);
        }
    }
    return keys;
}


function allKeys() {
    const keys = new Set(literalKeys().keys());
    for (const key of dataKeys())
        keys.add(key);
    return keys;
}

module.exports = { qmlFiles, literalKeys, dataKeys, allKeys };

if (require.main === module)
    process.stdout.write(JSON.stringify([...allKeys()].sort(), null, 1) + "\n");
