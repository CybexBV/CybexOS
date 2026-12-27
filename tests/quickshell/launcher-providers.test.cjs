const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { load, shellDir } = require("./shell.cjs");

const P = load("LauncherProviders.js");

test("provider registry preserves every launcher mode and adds palette providers", () => {
    assert.deepEqual(P.PROVIDERS.map(provider => provider.id), [
        "files", "command", "calculator", "web", "windows",
        "clipboard", "emoji", "actions", "apps"
    ]);
    assert.equal(P.providerFor("firefox").id, "apps");
    assert.equal(P.providerFor("/notes").id, "files");
    assert.equal(P.providerFor(";deploy token").id, "clipboard");
    assert.equal(P.providerFor(":rocket").id, "emoji");
    assert.equal(P.providerFor("!wallpaper").id, "actions");
    assert.equal(P.prefixedProviderFor("firefox"), null);
    assert.equal(P.prefixedProviderFor(":rocket").id, "emoji");
    assert.deepEqual(P.TAB_IDS, ["apps", "files", "actions", "clipboard", "emoji"]);
    assert.deepEqual(Object.keys(P.TAB_LABELS), P.TAB_IDS);
    assert.equal(P.providerById("bogus").id, "apps");
    assert.equal(P.providerById("emoji").enter, "paste");
    assert.equal(P.termFor(";  deploy token  "), "deploy token");
    const prefixed = P.PROVIDERS.filter(provider => provider.prefix !== "");
    assert.equal(new Set(prefixed.map(provider => provider.prefix)).size,
        prefixed.length, "prefixes must be unique");
    // Only Apps goes without a prefix.
    assert.deepEqual(P.PROVIDERS.filter(provider => provider.prefix === "")
        .map(provider => provider.id), ["apps"]);
});

test("an app's name counts for more than what it says about itself", () => {
    const found = (app, query) => P.appScore(P.appSearch(app), query);
    const firefox = { id: "org.mozilla.firefox.desktop", name: "Firefox", genericName: "Web Browser", keywords: ["internet", "browser"] };
    assert.equal(found(firefox, ""), 1);
    assert.equal(found(firefox, "Firefox"), 10000);
    assert.equal(found(firefox, "fire"), 8000);
    assert.equal(found(firefox, "browser"), 5000);
    assert.equal(found(firefox, "internet"), 5000);
    assert.equal(found(firefox, "mozilla"), 5000, "the parts of its id are words");
    assert.equal(found(firefox, "terminal"), -1);
    const code = { id: "code.desktop", name: "Visual Studio Code", genericName: "Text Editor", keywords: ["vscode"] };
    assert.equal(found(code, "stud"), 6000);
    assert.equal(found(code, "vsc"), 5800, "its first letters");
    assert.equal(found(code, "visual code"), 5700);
    assert.equal(found(code, "code editor"), 5000, "words from its name and its description");
    assert.equal(found(code, "isual"), 4000);
    // "s" is Signal before it is "Streaming and recording".
    const obs = { id: "obs", name: "OBS Studio", genericName: "Streaming and recording" };
    const signal = { id: "signal", name: "Signal", genericName: "Private messenger" };
    assert.ok(found(signal, "s") > found(obs, "s"));
    assert.equal(found({ id: "x", name: "Files" }, "l"), -1, "one letter in the middle of a word says nothing");
});

test("a typing error still finds the app, and only an app", () => {
    assert.equal(P.typingErrors("crome", "chrome", 1), 1);
    assert.equal(P.typingErrors("frefox", "firefox", 1), 1);
    assert.equal(P.typingErrors("singal", "signal", 1), 1, "two letters swapped are one error");
    assert.equal(P.typingErrors("crome", "code", 1), 2);
    const rows = ["Google Chrome", "Chromium", "Visual Studio Code", "Firefox", "Signal"].map(title => ({ kind: "app", title, usage: 0 }));
    const guess = query => P.guessedApps(rows, query).map(row => row.title);
    assert.deepEqual(guess("crome"), ["Google Chrome"]);
    assert.deepEqual(guess("Frefox"), ["Firefox"]);
    assert.deepEqual(guess("singal"), ["Signal"]);
    assert.deepEqual(guess("cde"), [], "three letters are too few to guess by");
    assert.deepEqual(guess("connect my printer"), []);
    assert.ok(P.guessedApps(rows, "crome").every(row => row.section === "closest" && row.highlight === false));
});


test("user actions require a name and argv command and cannot inject glyphs", () => {
    const parsed = P.parseActions(JSON.stringify([
        {
            id: "project",
            name: "Open project",
            subtitle: "Launch an editor",
            keywords: ["code", "work"],
            glyph: "untrusted_icon",
            command: ["code", "/tmp/project"]
        },
        { name: "Missing command" },
        { name: "String command", command: "rm -rf /" },
        { id: "project", name: "Duplicate", command: ["true"] }
    ]));

    assert.equal(parsed.error, "");
    assert.equal(parsed.actions.length, 1);
    assert.equal(parsed.actions[0].id, "user-project");
    assert.deepEqual(parsed.actions[0].command, ["code", "/tmp/project"]);
    assert.equal(parsed.actions[0].glyph, "bolt");
    assert.deepEqual(P.actionRows(parsed.actions, "work", 8)
        .map(row => row.title), ["Open project"]);
    assert.deepEqual(P.actionRows(parsed.actions, "editor", 8)
        .map(row => row.title), ["Open project"],
        "subtitles remain searchable even though the view does not draw them");
    assert.notEqual(P.parseActions("{").error, "");
    assert.notEqual(P.parseActions("{}").error, "");
});


function qmlFiles(dir) {
    return fs.readdirSync(dir, { withFileTypes: true }).flatMap(entry => {
        const full = path.join(dir, entry.name);
        if (entry.isDirectory())
            return qmlFiles(full);
        return entry.name.endsWith(".qml") ? [full] : [];
    });
}

// Hyprland here reads every dispatch as Lua (`hl.dispatch(<request>)`), so a
// plain dispatcher word such as `focuswindow address:…` is a syntax error
// that fails silently from the shell's side.
test("window activation restores through the checked workspace API", () => {
    const providers = fs.readFileSync(
        path.join(shellDir, "Common/LauncherProviders.qml"), "utf8");
    assert.match(providers, /case "windows":[\s\S]*?row\.win && DesktopWorkspaces\.activate\(row\.win\.address\)/);
    const owner = fs.readFileSync(path.join(shellDir, "Common/DesktopWorkspaces.qml"), "utf8");
    assert.match(owner, /return !isLive\(address\) \? "" : ready/);
    assert.match(owner, /WindowCommands\.desktopActivate\(address\) : WindowCommands\.focusWindow\(address\)/);
    assert.match(owner, /commandProc\.command = \["hyprctl", "eval", next\.expression\]/);

    for (const file of qmlFiles(shellDir)) {
        const source = fs.readFileSync(file, "utf8");
        for (const match of source.matchAll(/Hyprland\.dispatch\(\s*(['"`])(.*)/g))
            assert.ok(match[2].startsWith("hl.dsp."),
                `${path.relative(shellDir, file)} dispatches a non-Lua request: ${match[0]}`);
    }
});

// Quickshell emits no `exited` when a binary cannot be launched, only the
// falling edge of `running`; a provider waiting for `exited` would stay
// "Searching…" forever when fd, qalc or sh is missing.
test("launcher searches settle even when their binary never starts", () => {
    const providers = fs.readFileSync(
        path.join(shellDir, "Common/LauncherProviders.qml"), "utf8");
    for (const [id, loading] of [["fileProc", "fileLoading"],
            ["calcProc", "calcLoading"], ["clipboardListProc", "clipboardLoading"]]) {
        const start = providers.indexOf(`id: ${id}`);
        assert.notEqual(start, -1, `${id} is missing`);
        const next = providers.indexOf("\n    Process {", start);
        const next2 = providers.indexOf("\n    Timer {", start);
        const end = Math.min(...[next, next2].filter(i => i !== -1), providers.length);
        const block = providers.slice(start, end);
        const falling = block.slice(block.indexOf("onRunningChanged"));
        assert.match(falling, /exitSeen \? lastExit : ProcHelpers\.NOT_STARTED/,
            `${id} must settle on the falling edge of running`);
        assert.match(falling, new RegExp(`root\\.${loading} = false`),
            `${id} must clear its loading state on the falling edge`);
        const exited = block.slice(block.indexOf("onExited"),
            block.indexOf("}", block.indexOf("onExited")));
        assert.doesNotMatch(exited, new RegExp(loading),
            `${id} must not wait for an exited signal that may never come`);
    }
});

// ---- Command palette: the curated verb catalogue ---------------------------

const SHELL_ACTIONS = {
    "software": "Software.show()",
    "updates-open": "Updates.show()",
    "updates-check": "Updates.check(true)",
    "welcome": 'Welcome.show("")',
    "overview": "Overview.show()"
};
const BUILTIN_IDS = [...Object.keys(SHELL_ACTIONS), "settings", "wallpaper-shuffle", "dnd-toggle", "lock", "power"];

test("the catalogue puts every action under one known heading, daily things first", () => {
    const verbs = P.VERBS.map(verb => verb.id);
    assert.deepEqual(P.VERBS.map(verb => verb.label),
        ["Install", "Remove", "Set up", "Toggle", "Update", "Capture", "System"]);
    const ids = P.BUILTIN_ACTIONS.map(action => action.id);
    assert.equal(new Set(ids).size, ids.length, "action ids must be unique");
    const groups = P.ACTION_GROUPS.map(group => group.id);
    assert.deepEqual(ids.slice(0, 5), ["settings", "updates-open", "lock", "overview", "screenshot-region"]);
    let previous = 0;
    for (const action of P.BUILTIN_ACTIONS) {
        const rank = groups.indexOf(action.group);
        assert.ok(verbs.includes(action.verb), `${action.id} has an unknown verb ${action.verb}`);
        assert.ok(rank !== -1, `${action.id} has an unknown group ${action.group}`);
        assert.ok(rank >= previous, `${action.id} is out of group order`);
        previous = rank;
        assert.ok(action.name && action.subtitle && action.glyph, action.id);
        // Exactly one way to run: a command, a Settings page, a tab, or a built-in.
        if (action.tab)
            assert.ok(P.TAB_IDS.includes(action.tab), action.id);
        const ways = [Array.isArray(action.command), !!action.settingsPage, !!action.tab,
            BUILTIN_IDS.includes(action.id)].filter(Boolean).length;
        assert.equal(ways, 1, `${action.id} must have exactly one effect`);
        if (action.requires)
            assert.ok(P.FEATURE_FLAGS.includes(action.requires), action.id);
    }
    for (const id of BUILTIN_IDS)
        assert.ok(ids.includes(id), `${id} kept its id`);
});

test("built-in windows take focus in the shell without a command or a fade timer", () => {
    const source = fs.readFileSync(path.join(shellDir, "Common/LauncherProviders.qml"), "utf8");
    const run = source.slice(source.indexOf("function runAction("), source.indexOf("function beginArgument("));
    for (const [id, call] of Object.entries(SHELL_ACTIONS)) {
        const start = run.indexOf(`case "${id}":`);
        assert.ok(start > run.indexOf("Launcher.close();"), id);
        assert.equal(run.slice(start, run.indexOf("break;", start)).split(":")[1].trim(), `Qt.callLater(() => ${call});`, id);
    }
});

test("the catalogue wires every cross-package command exactly as named", () => {
    const byId = Object.fromEntries(P.BUILTIN_ACTIONS.map(action => [action.id, action]));
    const commands = {
        "webapp-install": ["cybexos-webapp", "install", "--notify", "--url", "{argument}"],
        "webapp-remove": ["cybexos-webapp", "remove", "--notify", "{argument}"],
        "theme-install": ["cybex", "theme", "install", "{argument}"],
        "ai-agent-choose": ["cybex", "agent", "--window", "--pick"],
        "ai-agent-launch": ["cybex", "agent", "--window"],
        "game-mode": ["game-mode", "toggle"],
        "screenshot-region": ["screenshot", "region"],
        "screenshot-fullscreen": ["screenshot", "fullscreen"],
        "screenshot-scroll": ["screenshot", "scroll"],
        "screen-record": ["screen-record"],
        "screen-record-webcam": ["screen-record", "--webcam"],
        "color-picker": ["color-picker"],
        "screen-ocr": ["screen-ocr"],
        "backup-now": ["cybex", "backup", "now"],
        "report": ["cybex", "report"]
    };
    for (const [id, command] of Object.entries(commands))
        assert.deepEqual(byId[id] && byId[id].command, command, id);
    const pages = {
        "security-fingerprint": ["security", undefined],
        "security-key": ["security", undefined],
        "security-open": ["security", undefined],
        "backup-setup": ["backup", undefined],
        "recovery": ["about", "recoveryPoints"]
    };
    for (const [id, [page, key]] of Object.entries(pages)) {
        assert.equal(byId[id].settingsPage, page, id);
        assert.equal(byId[id].settingsKey, key, id);
    }
    // Every capture waits for the launcher to leave the screen.
    for (const action of P.BUILTIN_ACTIONS.filter(action => action.verb === "capture"))
        assert.equal(action.settle, true, action.id);
    // Commands resolve from the system PATH, where NixOS installs
    // the immutable wrappers; personal actions can use explicit personal paths.
    for (const action of P.BUILTIN_ACTIONS.filter(action => action.command))
        assert.match(action.command[0], /^[a-z][a-z-]+$/, action.id);
});

test("factory reset is never one launcher Enter away", () => {
    const text = JSON.stringify(P.BUILTIN_ACTIONS).toLowerCase();
    assert.doesNotMatch(text, /factory|reset|wipe|erase/);
});

test("actions for a feature the installation left out are hidden", () => {
    const ids = flags => P.availableActions(P.BUILTIN_ACTIONS, flags).map(action => action.id);
    assert.ok(ids({ developerTools: true }).includes("ai-agent-launch"));
    assert.ok(ids({ developerTools: true }).includes("ai-agent-choose"));
    assert.ok(!ids({ developerTools: false }).includes("ai-agent-launch"));
    assert.ok(!ids({}).includes("ai-agent-choose"));
    assert.ok(ids({}).includes("game-mode"), "ungated actions always show");
    const connected = [{ id: "c", requires: "connectedWidgets" }, { id: "plain" }];
    assert.deepEqual(P.availableActions(connected, { connectedWidgets: false })
        .map(action => action.id), ["plain"]);
    assert.deepEqual(P.availableActions(connected, { connectedWidgets: true })
        .map(action => action.id), ["c", "plain"]);
});

test("the Actions tab shows every entry under its heading, and the best match once something is typed", () => {
    const rows = P.actionRows(P.BUILTIN_ACTIONS, "", P.BUILTIN_ACTIONS.length);
    assert.deepEqual(rows.map(row => row.action.id),
        P.BUILTIN_ACTIONS.map(action => action.id), "the catalogue scrolls instead of being cut");
    assert.equal(P.sectionLabel(rows[0].section), "System");
    assert.equal(P.sectionLabel(rows.at(-1).section), "More");
    const user = P.parseActions(JSON.stringify([{ name: "Notes", command: ["true"] }])).actions;
    assert.equal(P.sectionLabel(P.actionRows(user, "", 8)[0].section), "Your actions");
    // A name match outranks one found only in another entry's keywords.
    assert.equal(P.actionRows(P.BUILTIN_ACTIONS, "lock", 8)[0].action.id, "lock");
    assert.equal(P.actionRows(P.BUILTIN_ACTIONS, "web install", 8)[0].action.id,
        "webapp-install", "every word of a query may match in any order");
    assert.ok(P.actionRows(P.BUILTIN_ACTIONS, "lock", 8).every(row => row.section === "actions"));
});

// ---- What typing in Apps finds ----------------------------------------------
const SEARCH_ROWS = load("SettingsSearchData.js").ROWS;
function typed(names, query) {
    const apps = names.map(name => {
        const match = P.appScore(P.appSearch({ id: name, name }), query);
        return { kind: "app", title: name, match, score: match };
    }).filter(row => row.match >= 0).sort((a, b) => b.score - a.score || a.title.localeCompare(b.title));
    return P.foundRows(apps, P.settingRows(SEARCH_ROWS, query, text => text, () => "settings"), P.BUILTIN_ACTIONS, query);
}

test("the group with the best match comes first, so Enter takes it", () => {
    const first = (names, query) => typed(names, query)[0].title;
    const names = ["Clocks", "Signal", "Slack", "Settings Sync", "Google Chrome", "Steam", "Spotify"];
    assert.equal(first(names, "lock"), "Lock screen", "not Clocks");
    assert.equal(first(names, "settings"), "Settings");
    assert.equal(first(names, "chrome"), "Google Chrome");
    assert.equal(first(["Lock"], "lock"), "Lock", "an app wins a tie");
    assert.equal(first(names, "clipboard"), "Clipboard history");
    assert.equal(first(names, "emoji"), "Emoji");
    // Groups never mix, and each stays short.
    for (const query of ["s", "se", "screen", "power", "wall"]) {
        const sections = typed(names, query).map(row => row.section);
        assert.equal(new Set(sections).size, sections.filter((section, index) => section !== sections[index - 1]).length, query);
        for (const section of ["actions", "settings"])
            assert.ok(sections.filter(one => one === section).length <= P.OTHER_LIMIT, query);
    }
    // One letter offers a few of each, by the start of their names.
    assert.deepEqual(typed(names, "s").filter(row => row.section === "apps").length, P.ONE_LETTER_LIMIT);
    assert.ok(typed(names, "s").every(row => row.title.startsWith("S")));
    assert.deepEqual(typed(names, "connect my printer"), []);
    assert.deepEqual(typed(names, "  "), []);
    // A letter run inside a word, or a mere description, brings no action.
    assert.ok(!typed([], "creensho").length);
    assert.ok(!typed([], "pixel").some(row => row.kind === "action"));
});

test("the words people use find the settings they mean", () => {
    for (const [query, title] of [["wifi", "Wi-Fi and network"], ["wi-fi", "Wi-Fi and network"], ["bluetooth", "Bluetooth"],
        ["volume", "Sound and volume"], ["dark mode", "Dark mode"], ["battery", "Power and battery"], ["monitor", "Displays"],
        ["night", "Night light"], ["timezone", "Timezone"], ["dutch", "Region and language"]]) {
        const rows = P.settingRows(SEARCH_ROWS, query, text => text, () => "settings");
        assert.equal(rows[0]?.title, title, query);
        assert.ok(rows.every(row => row.kind === "setting" && row.section === "settings"));
    }
    // A translated name finds its row, and so does the English one.
    const dutch = text => ({ "Displays": "Beeldschermen", "Settings": "Instellingen" })[text] || text;
    for (const query of ["beeld", "displays"])
        assert.equal(P.settingRows(SEARCH_ROWS, query, dutch, () => "x")[0].title, "Beeldschermen", query);
    // One row a place: "wifi" doesn't list the Network page twice.
    const places = P.settingRows(SEARCH_ROWS, "network", text => text, () => "x")
        .filter(row => row.target.page === "network" && !row.target.key && !row.target.anchor && !row.target.tab);
    assert.equal(places.length, 1);
    assert.deepEqual(P.settingRows(SEARCH_ROWS, "w", text => text, () => "x"), []);
    // The places name real pages.
    const pages = new Set(SEARCH_ROWS.map(row => row.page));
    for (const place of P.PLACES)
        assert.ok(place.panel || pages.has(place.page), place.label);
});

test("a sum needs no =, and a date or a phone number is not one", () => {
    for (const sum of ["23*8.25", "2+2", "(19 + 5) * 3.5", "15% of 240", "15% van 240", "1/3", "-4 + 9", "2^10", "12 × 7", "10,5 + 2", "100-37"])
        assert.equal(P.isSum(sum), true, sum);
    for (const other of ["27-12-2026", "27/12/2026", "2026-12-27", "06-12345678", "1.2.3", "23", "23*", "firefox", "c++", "7zip", "-", "", "24/7 support", "2026-12"])
        assert.equal(P.isSum(other), false, other);
    assert.deepEqual(P.sumCommand("15% van 12 × 2"), ["qalc", "-t", "-m", "2000", "15% of 12 * 2"]);
    const rows = P.sumRows("23*8.25", "189.75");
    assert.deepEqual(rows.map(row => row.value), ["189.75", "23 × 8.25 = 189.75", "190"]);
    assert.deepEqual(P.sumRows("2+2", "4").map(row => row.kind), ["sum", "sum-copy"], "a whole number isn't rounded");
    assert.deepEqual(P.sumRows("2+2", ""), []);
});

test("a row's menu starts with what Enter does and never repeats a key", () => {
    const row = { kind: "clipboard", clip: "link" };
    const ids = (one, state) => P.menuEntries(one, state).filter(entry => !entry.separator).map(entry => entry.id);
    assert.deepEqual(ids({ kind: "app" }), ["enter", "keep", "dock"]);
    assert.deepEqual(ids({ kind: "app" }, { running: true, actions: [{ name: "New private window" }] }),
        ["enter", "new-window", "app-action", "keep", "dock"]);
    assert.deepEqual(ids(row), ["enter", "copy", "pin", "open-link", "remove"]);
    assert.deepEqual(ids({ kind: "clipboard", clip: "image" }), ["enter", "copy", "pin", "read-text", "remove"]);
    assert.ok(!ids({ kind: "clipboard", pinned: true }).includes("remove"), "a pin is unpinned, never removed at once");
    assert.ok(!ids({ kind: "file" }).includes("ask-file"));
    assert.ok(ids({ kind: "file" }, { assistant: true }).includes("ask-file"));
    assert.deepEqual(P.menuEntries({ kind: "ask" }), []);
    assert.deepEqual(P.menuEntries(null), []);
    for (const one of [{ kind: "app" }, { kind: "file" }, row, { kind: "emoji", toned: "x" }]) {
        const keys = P.menuEntries(one, { running: true, assistant: true }).filter(entry => entry.keys).map(entry => entry.keys.join("+"));
        assert.equal(new Set(keys).size, keys.length, one.kind);
        assert.equal(keys[0], "Enter");
    }
});

test("files show their kind and their folder from home", () => {
    for (const [path, glyph] of [["/h/a.txt", "file-text"], ["/h/A.PNG", "photo"], ["/h/x.tar.gz", "archive"], ["/h/list.csv", "list-details"],
        ["/h/flake.nix", "code"], ["/h/dir.png/", "folder"], ["/h/.bashrc", "file-text"], ["/h/song.flac", "music"]])
        assert.equal(P.fileGlyph(path), glyph, path);
    assert.equal(P.shownFolder("/home/a/Documents/x.txt", "/home/a"), "~/Documents");
    assert.equal(P.shownFolder("/home/a/x/", "/home/a/"), "~");
    assert.equal(P.shownFolder("/home/ab/x", "/home/a"), "/home/ab");
    assert.equal(P.shownFolder("/etc", "/home/a"), "/");
});

test("clipboard entries say what they are", () => {
    const lines = ["5\thttps://www.example.com/a/", "4\t#4aa8ff", "3\t[[ binary data 412 KiB png 1600x1000 ]]", "2\tHello", "1\trgb(1, 2, 3)"];
    const rows = P.shownClipboard(P.clipboardRows(lines, "", 50, {}), text => text);
    assert.deepEqual(rows.map(row => row.clip), ["link", "colour", "image", "text", "colour"]);
    assert.deepEqual(rows.map(row => row.title), ["example.com/a", "#4aa8ff", "Image · 1600 × 1000", "Hello", "rgb(1, 2, 3)"]);
    assert.equal(rows[0].text, "https://www.example.com/a/", "the link that opens is the whole one");
    assert.equal(rows[2].subtitle, "PNG · 412 KiB");
    assert.ok(rows.every((row, index) => row.raw === lines[index] && row.section === "recent"));
    for (const text of ["#12345", "http://", "javascript:alert(1)", "https://a b"])
        assert.equal(P.clipboardKind({ title: text }), "text", text);
});

test("a query nothing matches is offered to Ask Cybex while the assistant can take it", () => {
    const ready = { available: true, connected: true, busy: false, away: false };
    const [row, ...rest] = P.askRows("  connect my printer ", ready);
    assert.deepEqual(rest, [], "exactly one row");
    assert.equal(row.providerId, "assistant");
    assert.equal(row.kind, "ask");
    assert.equal(row.title, "Ask Cybex");
    assert.equal(row.glyph, "assistant");
    assert.equal(row.question, "connect my printer", "the question is the trimmed query");
    assert.equal(row.subtitle, "connect my printer");
    assert.equal(row.highlight, false);
    assert.equal(P.askRows("<b>printer</b>", ready)[0].highlight, false);

    // Whitespace alone is no question.
    for (const query of ["", "   ", "\t \n", undefined, null])
        assert.deepEqual(P.askRows(query, ready), [], JSON.stringify(query));
    // Only while the assistant can take a question now. Signed out still
    // counts: the question then waits behind the assistant's sign-in.
    for (const [reason, state] of Object.entries({
        "not installed": { ...ready, available: false },
        "service not running": { ...ready, connected: false },
        "a turn running": { ...ready, busy: true },
        "put away for game mode": { ...ready, away: true },
        "no state": undefined
    }))
        assert.deepEqual(P.askRows("connect my printer", state), [], reason);

    // A long or pasted multi-line query is quoted on one bounded line; the
    // question itself is sent whole, as typed.
    const long = "why does " + "the printer ".repeat(100) + "\n\tstop?";
    const [longRow] = P.askRows(long, ready);
    assert.equal(longRow.question, long.trim());
    assert.equal(longRow.subtitle.length, P.ASK_PREVIEW_LIMIT);
    assert.doesNotMatch(longRow.subtitle, /\s{2}|[\n\t]/);
    assert.equal(P.askRows("printer\n\tsetup", ready)[0].subtitle, "printer setup");
});

test("the launcher's question is sent as asked, or kept in the box to send by hand", () => {
    const ready = { available: true, connected: true, busy: false,
        screenAttached: false, capturing: false };
    assert.deepEqual(P.askHandoff(" connect my printer ", ready),
        { mode: "send", text: "connect my printer" });
    // Never with a screenshot it was not asked with: one attached in the box,
    // or one being taken for another question, keeps it a draft.
    assert.deepEqual(P.askHandoff("connect my printer", { ...ready, screenAttached: true }),
        { mode: "draft", text: "connect my printer" });
    assert.deepEqual(P.askHandoff("connect my printer", { ...ready, capturing: true }),
        { mode: "draft", text: "connect my printer" });
    // The service stopped or a turn started after the row was offered: the
    // question is kept rather than lost.
    assert.equal(P.askHandoff("connect my printer", { ...ready, connected: false }).mode, "draft");
    assert.equal(P.askHandoff("connect my printer", { ...ready, busy: true }).mode, "draft");
    // Nothing to ask, or no assistant to ask.
    assert.deepEqual(P.askHandoff("   ", ready), { mode: "none", text: "" });
    assert.deepEqual(P.askHandoff("connect my printer", { ...ready, available: false }),
        { mode: "none", text: "" });
    assert.deepEqual(P.askHandoff("connect my printer"), { mode: "none", text: "" });
});

test("argument actions validate their one value before Enter can run them", () => {
    const install = P.BUILTIN_ACTIONS.find(action => action.id === "webapp-install");
    const theme = P.BUILTIN_ACTIONS.find(action => action.id === "theme-install");
    for (const action of P.BUILTIN_ACTIONS.filter(action => action.argument || action.choices)) {
        assert.equal(action.command.filter(part => part === "{argument}").length, 1, action.id);
        assert.ok(action.name.endsWith("…"), `${action.id} reads as a prompt`);
        if (action.argument)
            for (const key of ["kind", "label", "placeholder", "hint", "submit"])
                assert.ok(action.argument[key], `${action.id}.argument.${key}`);
        if (action.argument)
            assert.match(action.argument.submit, /^[^%]*%1[^%]*$/, `${action.id} submits one whole sentence`);
    }

    assert.deepEqual(P.argumentRows(install, ""), []);
    assert.equal(P.argumentEmptyText(install, ""), install.argument.hint);
    const rows = P.argumentRows(install, "app.slack.com");
    assert.equal(rows.length, 1);
    assert.equal(rows[0].kind, "argument");
    assert.equal(rows[0].value, "https://app.slack.com/", "a bare host gets https");
    assert.equal(rows[0].title, "Install web app from app.slack.com");
    // A whole sentence the view translates: I18n.format(titleFormat, titleArgs).
    assert.equal(rows[0].titleFormat, "Install web app from %1");
    assert.deepEqual(rows[0].titleArgs, ["app.slack.com"]);
    for (const bad of ["ftp://example.com", "javascript:alert(1)", "https://user:pw@example.com",
        "https://exa mple.com", "https://example.com:99999", "file:///etc/passwd",
        "https://-bad.example", "https://x.com/\u0007"]) {
        assert.deepEqual(P.argumentRows(install, bad), [], bad);
        assert.notEqual(P.argumentEmptyText(install, bad), "", bad);
    }
    assert.equal(P.webUrlArgument("http://192.168.1.20:8123/lovelace").ok, true,
        "local http services are web apps too");

    for (const good of ["https://github.com/owner/theme", "git@github.com:owner/theme.git",
        "ssh://git@example.com/owner/theme"])
        assert.equal(P.argumentRows(theme, good).length, 1, good);
    for (const bad of ["https://github.com", "http://github.com/owner/theme", "--upload-pack=x",
        "ext::sh -c id", "/home/user/theme", "file:///tmp/theme",
        "https://token@github.com/owner/theme"])
        assert.deepEqual(P.argumentRows(theme, bad), [], bad);
});

test("the argument reaches the command as one argv element, never spliced", () => {
    const install = P.BUILTIN_ACTIONS.find(action => action.id === "webapp-install");
    const hostile = "https://example.com/a b;$(id)`x`";
    assert.deepEqual(P.expandCommand(install.command, "/home/alex", hostile), [
        "cybexos-webapp", "install", "--notify", "--url", hostile
    ]);
    assert.deepEqual(P.expandCommand(install.command, "/home/alex", ""), [],
        "a missing argument runs nothing");
    assert.deepEqual(P.expandCommand(["~/.local/bin/x", "~/literal", "{argument}"],
        "/home/alex/", "~/arg"), ["/home/alex/.local/bin/x", "~/literal", "~/arg"],
        "only the program is expanded; the argument is passed as typed");
    assert.deepEqual(P.expandCommand(["true", "{argument}x"], "/h", "y"),
        ["true", "{argument}x"], "only a whole element is a placeholder");
});

test("Remove web app… lists installed web apps to choose from", () => {
    const apps = P.parseWebApps(JSON.stringify([
        { id: "slack", name: "Slack", url: "https://app.slack.com/",
            icon: "/home/a/.local/share/cybexos/webapps/slack/icon.png" },
        { id: "../evil", name: "Evil", url: "https://x" },
        { id: "slack", name: "Duplicate" },
        { id: "notes", name: "Notes\nline", url: "https://n.example/", icon: "relative.png" },
        "junk"
    ]));
    assert.deepEqual(apps.map(app => app.id), ["slack", "notes"]);
    assert.equal(apps[1].name, "Notes line");
    assert.equal(apps[1].icon, "", "only absolute icon paths are drawn");
    assert.deepEqual(P.parseWebApps("not json"), []);
    const rows = P.webAppChoiceRows(apps, "", 8);
    assert.deepEqual(rows.map(row => row.title), ["Remove Notes line", "Remove Slack"]);
    assert.ok(rows.every(row => row.kind === "choice"));
    assert.deepEqual(P.webAppChoiceRows(apps, "sla", 8).map(row => row.value), ["slack"]);
    // Removing takes a second press on the same row.
    const confirming = P.webAppChoiceRows(apps, "", 8, "slack");
    const slack = confirming.find(row => row.value === "slack");
    assert.equal(slack.confirm, true);
    assert.equal(slack.title, "Press Enter again to remove Slack");
    assert.ok(rows.every(row => row.confirm === false));
});

test("one shared web-app list feeds the dock, the launcher and the shortcut editor", () => {
    const fs = require("node:fs");
    const path = require("node:path");
    const { shellDir, untranslated } = require("./shell.cjs");
    const read = relative => untranslated(fs.readFileSync(path.join(shellDir, relative), "utf8"));
    const listing = [];
    const walk = dir => {
        for (const entry of fs.readdirSync(path.join(shellDir, dir), { withFileTypes: true })) {
            const relative = path.join(dir, entry.name);
            if (entry.isDirectory()) walk(relative);
            else if (/\.(qml|js)$/.test(entry.name) && /"cybexos-webapp",\s*"list"/.test(read(relative)))
                listing.push(relative);
        }
    };
    walk("");
    assert.deepEqual(listing, ["Common/WebApps.qml"], "only WebApps.qml runs cybexos-webapp list");
    assert.match(read("Common/qmldir"), /^singleton WebApps WebApps\.qml$/m);
    const list = read("Common/WebApps.qml");
    // Read on construction and when desktop entries change, coalesced.
    assert.match(list, /onDesktopAppsChanged: soon\.restart\(\)/);
    assert.match(list, /Component\.onCompleted: soon\.restart\(\)/);
    // A refresh asked during a read starts one more after it; loading stays
    // on until the last read ends, and a failure leaves no stale list.
    assert.match(list, /if \(list\.running\)\s+again = true;\s+else\s+list\.running = true;/);
    assert.match(list, /if \(root\.again\) \{\s+root\.again = false;\s+Qt\.callLater\(root\.refresh\);\s+return;\s+\}\s+root\.loading = false;/);
    assert.match(list, /if \(code !== 0\) \{\s+root\.apps = \[\];\s+root\.error = ProcHelpers\.commandError\("Web apps", code, ""\);/);
    const providers = read("Common/LauncherProviders.qml");
    assert.match(providers, /readonly property var webApps: WebApps\.apps/);
    assert.match(providers, /readonly property bool webAppsLoading: WebApps\.loading/);
    assert.match(providers, /readonly property string webAppsError: WebApps\.error/);
    assert.match(providers, /function refreshWebApps\(\): void \{\s+WebApps\.refresh\(\);/);
    const form = read("Settings/ShortcutCustomForm.qml");
    assert.match(form, /Helpers\.webappChoices\(WebApps\.apps\)/);
    assert.equal(form.match(/WebApps\.refresh\(\);/g).length, 2, "opening the web-app choice reads again");
    assert.doesNotMatch(read("Common/Welcome.qml"), /webapp/i);
});

test("launcher open targets a tab, or a prefix provider through its prefix", () => {
    assert.deepEqual(P.openTarget("clipboard"), { tab: "clipboard", query: "" });
    assert.deepEqual(P.openTarget("actions"), { tab: "actions", query: "" });
    assert.deepEqual(P.openTarget("files"), { tab: "files", query: "" });
    assert.deepEqual(P.openTarget("applications"), { tab: "apps", query: "" }, "its name beside the All tab");
    assert.deepEqual(P.openTarget("windows"), { tab: "apps", query: "$" });
    assert.deepEqual(P.openTarget("bogus"), { tab: "apps", query: "" });
    assert.deepEqual(P.openTarget(""), { tab: "apps", query: "" });
});

// ---- Clipboard: pins and image previews ------------------------------------

test("pinned entries come first, survive pruning and hide their history twin", () => {
    const pins = P.parsePins(JSON.stringify({ version: 1, pins: [
        { id: "0123456789abcdef", kind: "text", file: "0123456789abcdef.txt",
            preview: "deploy token", source: "43\tdeploy token" },
        { id: "fedcba9876543210", kind: "image", file: "fedcba9876543210.png",
            thumb: "fedcba9876543210-thumb.png", source: "40\t[[ binary data 2 KiB png 10x10 ]]" },
        { id: "../../etc/passwd", kind: "text", file: "x.txt" },
        { id: "aaaaaaaaaaaaaaaa", kind: "text", file: "../../etc/passwd" },
        { id: "bbbbbbbbbbbbbbbb", kind: "script", file: "bbbbbbbbbbbbbbbb.txt" }
    ] }));
    assert.deepEqual(pins.map(pin => pin.id), ["0123456789abcdef", "fedcba9876543210"]);
    assert.deepEqual(P.parsePins("{"), []);

    const lines = [
        "44\tnewest text",
        "43\tdeploy token",
        "42\t[[ binary data 1920x1080 png ]]",
        "40\t[[ binary data 2 KiB png 10x10 ]]"
    ];
    const rows = P.clipboardRows(lines, "", 8, {
        pins,
        previews: { "42\t[[ binary data 1920x1080 png ]]": "file:///run/p/abc.png" },
        pinDir: "/home/a/.local/share/cybexos/clipboard/pins"
    });
    assert.deepEqual(rows.map(row => row.title), [
        "deploy token", "Pinned image", "newest text", "Clipboard image"
    ]);
    assert.equal(rows[0].pinned, true);
    assert.equal(rows[0].pinId, "0123456789abcdef");
    assert.equal(rows[1].thumbnail,
        "file:///home/a/.local/share/cybexos/clipboard/pins/fedcba9876543210-thumb.png");
    assert.equal(rows[2].pinned, false);
    assert.equal(rows[3].thumbnail, "file:///run/p/abc.png");
    assert.equal(rows[3].raw, "42\t[[ binary data 1920x1080 png ]]");

    // A wiped history keeps the pins.
    assert.deepEqual(P.clipboardRows([], "", 8, { pins }).map(row => row.pinId),
        ["0123456789abcdef", "fedcba9876543210"]);
    // Search applies to pins as well.
    assert.deepEqual(P.clipboardRows(lines, "deploy", 8, { pins }).map(row => row.title),
        ["deploy token"]);
});

test("image previews are requested for the newest image entries only", () => {
    const lines = ["5\ttext", "4\t[[ binary data 1 KiB png 2x2 ]]", "3\tmore",
        "2\t[[ binary data 9 KiB jpeg 30x30 ]]", "1\t[[ binary data 9 KiB gif 3x3 ]]"];
    assert.deepEqual(P.clipboardPreviewTargets(lines, 2), [
        "4\t[[ binary data 1 KiB png 2x2 ]]", "2\t[[ binary data 9 KiB jpeg 30x30 ]]"
    ]);
    assert.deepEqual(P.clipboardPreviewTargets(["1\tplain"], 24), []);
});


test("Apps opens on what is kept and used most, then the default apps, over all of them", () => {
    const apps = [
        { kind: "app", appId: "org.gnome.nautilus", title: "Files", usage: 0 },
        { kind: "app", appId: "com.mitchellh.ghostty", title: "Ghostty", usage: 0 },
        { kind: "app", appId: "spotify", title: "Spotify", usage: 900 },
        { kind: "app", appId: "gimp", title: "GIMP", usage: 1200 },
        { kind: "app", appId: "calc", title: "Calculator", usage: 0, kept: true }
    ];
    const defaults = ["org.gnome.Nautilus.desktop", "com.mitchellh.ghostty", "missing-browser"];
    const rows = P.homeRows(apps, defaults);
    assert.deepEqual(rows.filter(row => row.section === "frequent").map(row => row.title),
        ["Calculator", "GIMP", "Spotify", "Files", "Ghostty"]);
    assert.deepEqual(rows.filter(row => row.section === "all").map(row => row.title),
        ["Calculator", "Files", "Ghostty", "GIMP", "Spotify"]);
    // A default app that is not installed is left out, never invented.
    assert.deepEqual(P.homeRows([], ["missing"]), []);
    assert.equal(P.frequentRows(apps, defaults, 2).length, 2);
    assert.equal(P.frequentRows(Array.from({ length: 9 }, (_, index) => ({ title: "App " + index, usage: 1 })), []).length, P.FREQUENT_LIMIT);
});

test("the file search row needs two characters and carries the words", () => {
    assert.equal(P.fileSearchRow("a"), null);
    assert.equal(P.fileSearchRow("  "), null);
    const row = P.fileSearchRow(" budget ");
    assert.equal(row.kind, "file-search");
    assert.equal(row.value, "budget");
    assert.deepEqual(row.titleArgs, ["budget"]);
    assert.equal(row.highlight, false);
});

test("built-in action shortcuts name real Hyprland bindings", () => {
    const bindings = fs.readFileSync(path.resolve(shellDir, "../hypr/bindings.lua"), "utf8");
    const ids = new Set([...bindings.matchAll(/\}, "([a-z0-9.-]+)"\)/g)].map(match => match[1]));
    const withShortcut = P.BUILTIN_ACTIONS.filter(action => action.shortcut);
    assert.ok(withShortcut.length >= 10);
    for (const action of withShortcut)
        assert.ok(ids.has(action.shortcut), `${action.id}: ${action.shortcut}`);
    assert.equal(P.enterLabel("clipboard"), "Paste");
    assert.equal(P.enterLabel("actions"), "Run");
    assert.equal(P.enterLabel("bogus"), "Open");
});

test("zero-regex scoring matches reference regex semantics across 2,000+ queries", () => {
    const refWords = value => String(value || "").toLowerCase().split(/[^a-z0-9]+/).filter(Boolean);
    const refTextScore = (value, query) => {
        const target = String(value || "").toLowerCase();
        const needle = String(query || "").trim().toLowerCase();
        if (needle === "") return 1;
        if (target === needle) return 10000;
        if (target.indexOf(needle) === 0) return 8000;
        if (refWords(target).some(word => word.indexOf(needle) === 0)) return 6000;
        if (target.indexOf(needle) !== -1) return 4000;
        return -1;
    };
    const refWindowScore = (title, windowClass, query, active) => {
        const q = String(query || "").toLowerCase();
        const titleValue = String(title || "").toLowerCase();
        const classValue = String(windowClass || "").toLowerCase();
        if (q === "") return active ? 100 : 1;
        if (titleValue === q || classValue === q) return 10000;
        if (titleValue.indexOf(q) === 0 || classValue.indexOf(q) === 0) return 8000;
        if (refWords(titleValue + " " + classValue).some(w => w.indexOf(q) === 0)) return 6000;
        if (titleValue.indexOf(q) !== -1 || classValue.indexOf(q) !== -1) return 4000;
        return -1;
    };
    const refOneLine = v => String(v || "").replace(/\s+/g, " ").trim();
    const refClipboardRows = (lines, query, limit, options) => {
        const max = Math.max(0, Number(limit) || 0);
        const opts = options || {};
        const pins = Array.isArray(opts.pins) ? opts.pins : [];
        const previews = opts.previews || {};
        const pinDir = String(opts.pinDir || "");
        const pinnedText = {};
        const pinnedImage = {};
        const pinned = pins.map((pin, index) => {
            const image = pin.kind === "image";
            if (image) pinnedImage[pin.source] = true;
            else pinnedText[refOneLine(pin.source.includes("\t") ? pin.source.slice(pin.source.indexOf("\t") + 1) : pin.source)] = true;
            const title = image ? "Pinned image" : pin.preview;
            const score = refTextScore(image ? title : pin.preview, query);
            if (score < 0) return null;
            return {
                providerId: "clipboard", kind: "clipboard", title, subtitle: "Pinned",
                glyph: image ? "photo" : "content_paste", raw: "", pinId: pin.id, pinned: true,
                image, thumbnail: image && pinDir ? P.fileUrl(pinDir + "/" + (pin.thumb || pin.file)) : "",
                score, sourceIndex: index
            };
        }).filter(Boolean).sort((a, b) => b.score - a.score || a.sourceIndex - b.sourceIndex);
        const history = lines.map((raw, index) => {
            const value = String(raw);
            const tab = value.indexOf("\t");
            const identifier = tab === -1 ? "" : value.slice(0, tab).trim();
            const display = refOneLine(tab === -1 ? value : value.slice(tab + 1));
            const image = /binary data/i.test(display);
            if (image ? pinnedImage[value] : pinnedText[display]) return null;
            const score = refTextScore(display, query);
            if (score < 0) return null;
            return {
                providerId: "clipboard", kind: "clipboard",
                title: image ? "Clipboard image" : display,
                subtitle: image ? display : "Clipboard" + (identifier ? " · #" + identifier : ""),
                glyph: image ? "image" : "content_paste", raw: value, pinned: false, image,
                thumbnail: image && typeof previews[value] === "string" ? previews[value] : "",
                score, sourceIndex: index
            };
        }).filter(Boolean).sort((a, b) => b.score - a.score || a.sourceIndex - b.sourceIndex).slice(0, max);
        return pinned.concat(history);
    };

    const corpus = [
        "", "face", "Face", "grinning face", "face-with-tears", "typeface", "sub_face_01",
        "Web Browser", "Firefox.DESKTOP", "org.mozilla.firefox.desktop", "C++ IDE (v2.0)",
        "café naïve", "日本語 テスト", "emoji 😀 flag: United States",
        "  leading   and\tmultiple\nspaces  ", "a\u00a0b\u2003c", "123-456_789",
        "[[ binary data 1.2 MiB png 1920x1080 ]]", "git commit -m \"fix: bug\""
    ];
    const clipLines = [
        "10\t  git   commit\t-m \"hello\"  ",
        "9\tgit",
        "8\thttps://example.com/a?b=1#c",
        "7\t[[ binary data 200 KiB png 800x600 ]]",
        "6\tfoo\nbar\tbaz",
        "5\tcafé\u00a0latte",
        "4\tBINARY DATA raw uppercase",
        "3\tpinned duplicate",
        "2\tface",
        "1\tsubface face-end"
    ];
    const clipPins = [
        { id: "0123456789abcdef", kind: "text", file: "0123456789abcdef.txt", thumb: "",
            preview: "pinned duplicate", source: "3\tpinned duplicate" },
        { id: "fedcba9876543210", kind: "image", file: "fedcba9876543210.png", thumb: "fedcba9876543210-thumb.png",
            preview: "Pinned screenshot", source: "7\t[[ binary data 200 KiB png 800x600 ]]" }
    ];

    // Generate 2,100+ deterministic queries covering empty, 1-char, multi-char,
    // punctuation, whitespace, mixed case, Unicode, and substrings.
    const seeds = [
        "", " ", "  \t\n ", "a", "A", "f", "F", "1", "9", "-", "_", ".", "+", ":", "/", "?",
        "face", "FACE", " face ", "Face ", "fa", "ce", "type", "sub", "01", "web", "browser",
        "web browser", "fire", "firefox", "code", "c++", "ide", "v2.0", "café", "CAFÉ", "naïve",
        "日本", "😀", "flag:", "united", "states", "a button", "blood", "heart", "star", "grin",
        "git", "git commit", "binary", "binary data", "BINARY DATA", "https://", "example.com",
        "foo bar", "foo\tbar", "pinned", "image", "duplicate", "missing-xyz", "desktop", ".desktop",
        "alpha", "gamma", "delta", "gamma-delta", "leading and", "a b", "123-456"
    ];
    const queries = [...seeds];
    const alphabet = "abcdefgihjklmnoprstuwxy0129 -_.:+é";
    for (let i = 0; i < alphabet.length; i++) {
        for (let j = 0; j < alphabet.length; j++) {
            queries.push(alphabet[i] + alphabet[j]);
            if (queries.length < 2150)
                queries.push(" " + alphabet[i].toUpperCase() + alphabet[j] + alphabet[(i + j) % alphabet.length] + " ");
        }
    }
    assert.ok(queries.length >= 2000, `expected >= 2000 queries, got ${queries.length}`);

    for (const q of queries) {
        for (const text of corpus)
            assert.equal(P.textScore(text, q), refTextScore(text, q), `textScore(${JSON.stringify(text)}, ${JSON.stringify(q)})`);
        assert.equal(P.windowScore("Firefox — C++ café", "org.mozilla.firefox", q, true),
            refWindowScore("Firefox — C++ café", "org.mozilla.firefox", q, true), `windowScore(${JSON.stringify(q)})`);
    }
    // Check full clipboardRows parity on all seed queries and a sample of generated ones.
    for (const q of queries.slice(0, 300)) {
        for (const limit of [0, 1, 4, 8, 50]) {
            const expectedClip = refClipboardRows(clipLines, q, limit, {
                pins: clipPins, previews: { "7\t[[ binary data 200 KiB png 800x600 ]]": "file:///tmp/x.png" },
                pinDir: "/tmp/pins"
            });
            const gotClip = P.clipboardRows(clipLines, q, limit, {
                pins: clipPins, previews: { "7\t[[ binary data 200 KiB png 800x600 ]]": "file:///tmp/x.png" },
                pinDir: "/tmp/pins"
            });
            assert.deepEqual(gotClip, expectedClip, `clipboardRows(${JSON.stringify(q)}, ${limit})`);
        }
    }
});
