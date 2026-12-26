const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { load, shellDir } = require("./shell.cjs");

const P = load("LauncherProviders.js");

test("provider registry preserves every launcher mode and adds palette providers", () => {
    assert.deepEqual(P.PROVIDERS.map(provider => provider.id), [
        "files", "command", "calculator", "web", "windows",
        "clipboard", "emoji", "actions", "applications", "apps"
    ]);
    assert.equal(P.providerFor("firefox").id, "apps");
    assert.equal(P.providerFor("/notes").id, "files");
    assert.equal(P.providerFor(";deploy token").id, "clipboard");
    assert.equal(P.providerFor(":rocket").id, "emoji");
    assert.equal(P.providerFor("!wallpaper").id, "actions");
    assert.equal(P.prefixedProviderFor("firefox"), null);
    assert.equal(P.prefixedProviderFor(":rocket").id, "emoji");
    assert.deepEqual(P.TAB_IDS, ["apps", "applications", "files", "actions", "emoji", "clipboard"]);
    assert.equal(P.providerById("apps").label, "ALL", "the default tab is All");
    assert.equal(P.providerById("bogus").id, "apps");
    assert.equal(P.providerById("emoji").enter, "paste");
    assert.equal(P.termFor(";  deploy token  "), "deploy token");
    const prefixed = P.PROVIDERS.filter(provider => provider.prefix !== "");
    assert.equal(new Set(prefixed.map(provider => provider.prefix)).size,
        prefixed.length, "prefixes must be unique");
    // Only the All and Apps tabs go without a prefix; neither can be typed.
    assert.deepEqual(P.PROVIDERS.filter(provider => provider.prefix === "")
        .map(provider => provider.id), ["applications", "apps"]);
});

test("app scoring keeps an empty directory alphabetical and adds usage later", () => {
    const app = {
        id: "org.mozilla.firefox.desktop",
        name: "Firefox",
        genericName: "Web Browser",
        keywords: ["internet", "browser"]
    };

    assert.equal(P.appScore(app, "", 9000), 1);
    assert.equal(P.appScore(app, "fire", 12), 8012);
    assert.equal(P.appScore(app, "browser", 12), 6012);
    assert.equal(P.appScore(app, "internet", 12), 6012);
    assert.equal(P.appScore(app, "terminal", 12), -1);
});

test("emoji parser accepts only fully-qualified entries and searches names", () => {
    const source = [
        "1F600 ; fully-qualified # 😀 E1.0 grinning face",
        "1F3F3 FE0F 200D 1F308 ; fully-qualified # 🏳️‍🌈 E4.0 rainbow flag",
        "263A ; unqualified # ☺ E0.6 smiling face"
    ].join("\n");
    const entries = P.parseEmojiData(source);

    assert.deepEqual(entries, [
        { emoji: "😀", name: "grinning face" },
        { emoji: "🏳️‍🌈", name: "rainbow flag" }
    ]);
    assert.deepEqual(P.emojiRows(entries, "rainbow", 8)
        .map(row => row.value), ["🏳️‍🌈"]);
    assert.match(P.emojiRows(entries, "rainbow", 8)[0].subtitle,
        /Enter to paste/);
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

test("bounded emoji search preserves score order, source ties and result limits", () => {
    const names = ["face", "face smiling", "grinning face", "typeface", "not a match"];
    const entries = Array.from({ length: 4000 }, (_, index) => ({
        name: names[index % names.length], emoji: `emoji-${index}`
    }));
    const score = (name, query) => {
        const target = name.toLowerCase(), needle = query.trim().toLowerCase();
        if (!needle) return 1;
        if (target === needle) return 10000;
        if (target.startsWith(needle)) return 8000;
        if (target.split(/[^a-z0-9]+/).some(word => word.startsWith(needle))) return 6000;
        return target.includes(needle) ? 4000 : -1;
    };
    for (const query of ["", " FaCe ", "smil", "missing"]) {
        const expected = entries.map((entry, index) => ({ index, score: score(entry.name, query) }))
            .filter(row => row.score >= 0).sort((a, b) => b.score - a.score || a.index - b.index);
        for (const limit of [-1, 0, 0.5, 1, 8, 18, 5000, Infinity]) {
            const rows = P.emojiRows(entries, query, limit);
            const selected = expected.slice(0, Math.max(0, Number(limit) || 0));
            assert.deepEqual(rows.map(row => [row.sourceIndex, row.score]),
                selected.map(row => [row.index, row.score]), `${query}, ${limit}`);
            for (const row of rows) {
                assert.equal(row.title, entries[row.sourceIndex].name);
                assert.equal(row.value, entries[row.sourceIndex].emoji);
            }
        }
    }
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

test("the catalogue groups every action under one known verb, in verb order", () => {
    const verbs = P.VERBS.map(verb => verb.id);
    assert.deepEqual(P.VERBS.map(verb => verb.label),
        ["Install", "Remove", "Set up", "Toggle", "Update", "Capture", "System"]);
    const ids = P.BUILTIN_ACTIONS.map(action => action.id);
    assert.equal(new Set(ids).size, ids.length, "action ids must be unique");
    let previous = 0;
    for (const action of P.BUILTIN_ACTIONS) {
        const rank = verbs.indexOf(action.verb);
        assert.ok(rank !== -1, `${action.id} has an unknown verb ${action.verb}`);
        assert.ok(rank >= previous, `${action.id} is out of verb order`);
        previous = rank;
        assert.ok(action.name && action.subtitle && action.glyph, action.id);
        // Exactly one way to run: a command, a Settings page, or a built-in.
        const ways = [Array.isArray(action.command), !!action.settingsPage,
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

test("the Actions list shows every entry grouped by verb and tagged", () => {
    const rows = P.actionRows(P.BUILTIN_ACTIONS, "", P.BUILTIN_ACTIONS.length);
    assert.equal(rows.length, P.BUILTIN_ACTIONS.length,
        "the catalogue scrolls instead of being cut at eight rows");
    assert.deepEqual(rows.map(row => row.action.id),
        P.BUILTIN_ACTIONS.map(action => action.id));
    assert.equal(rows[0].tag, "Install");
    assert.equal(rows.at(-1).tag, "System");
    const user = P.parseActions(JSON.stringify([{ name: "Notes", command: ["true"] }])).actions;
    assert.equal(P.actionRows(user, "", 8)[0].tag, "Custom");
    // A name match outranks one found only in another entry's keywords.
    assert.equal(P.actionRows(P.BUILTIN_ACTIONS, "lock", 8)[0].action.id, "lock");
    assert.equal(P.actionRows(P.BUILTIN_ACTIONS, "web install", 8)[0].action.id,
        "webapp-install", "every word of a query may match in any order");
});

test("a typed Apps query blends at most three marked actions after the apps", () => {
    const apps = [{ providerId: "apps", kind: "app", title: "Screenshot Tool" }];
    assert.deepEqual(P.blendRows(apps, P.BUILTIN_ACTIONS, ""), apps,
        "the empty query stays the plain application directory");
    assert.deepEqual(P.blendRows(apps, P.BUILTIN_ACTIONS, "s"), apps,
        "a single character is too loose to offer actions");
    const rows = P.blendRows(apps, P.BUILTIN_ACTIONS, "screenshot");
    assert.equal(rows[0], apps[0], "apps keep their place first");
    const blended = rows.slice(1);
    assert.ok(blended.length > 0 && blended.length <= P.BLEND_LIMIT);
    for (const row of blended) {
        assert.equal(row.blended, true);
        assert.equal(row.tag, "Action");
        assert.equal(row.kind, "action");
    }
    assert.equal(blended[0].action.verb, "capture");
    // Matches must start a word of the name or keywords: a subtitle-only or
    // mid-word substring does not join the app results.
    assert.deepEqual(P.blendedActionRows(P.BUILTIN_ACTIONS, "creensho"), []);
    assert.deepEqual(P.blendedActionRows(P.BUILTIN_ACTIONS, "pixel"), [],
        "a subtitle-only match stays in the Actions tab");
    assert.deepEqual(P.blendedActionRows(P.BUILTIN_ACTIONS, "monitor")
        .map(row => row.action.id), ["screenshot-fullscreen"], "keywords count");
    assert.ok(P.blendedActionRows(P.BUILTIN_ACTIONS, "game").some(row =>
        row.action.id === "game-mode"));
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
    assert.deepEqual(P.openTarget("applications"), { tab: "applications", query: "" });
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

test("the All tab ranks apps and clearly matching actions together", () => {
    const apps = [
        { providerId: "apps", kind: "app", title: "Wallpaper Studio", score: 6000 },
        { providerId: "apps", kind: "app", title: "Swallow", score: 4000 }
    ];
    const rows = P.rankedBlendRows(apps, P.BUILTIN_ACTIONS, "shuffle");
    assert.equal(rows[0].kind, "action", "the best match is first, whatever its kind");
    assert.equal(rows[0].action.id, "wallpaper-shuffle");
    assert.deepEqual(rows.filter(row => row.kind === "app"), apps, "apps keep their own order");
    assert.ok(rows.filter(row => row.kind === "action").length <= P.BLEND_LIMIT);
    // Ties go to apps; one character never offers actions.
    const tie = [{ providerId: "apps", kind: "app", title: "Lock", score: 10000 }];
    assert.equal(P.rankedBlendRows(tie, P.BUILTIN_ACTIONS, "lock")[0], tie[0]);
    assert.deepEqual(P.rankedBlendRows(apps, P.BUILTIN_ACTIONS, "w"), apps);
});

test("an empty All tab suggests used apps, then default apps, then everyday actions", () => {
    const apps = [
        { kind: "app", appId: "org.gnome.nautilus", title: "Files", usage: 0 },
        { kind: "app", appId: "com.mitchellh.ghostty", title: "Ghostty", usage: 0 },
        { kind: "app", appId: "spotify", title: "Spotify", usage: 900 },
        { kind: "app", appId: "gimp", title: "GIMP", usage: 1200 },
        { kind: "app", appId: "calc", title: "Calculator", usage: 0 }
    ];
    const rows = P.suggestedRows(apps, P.BUILTIN_ACTIONS,
        ["org.gnome.Nautilus.desktop", "com.mitchellh.ghostty", "missing-browser"]);
    assert.deepEqual(rows.filter(row => row.kind === "app").map(row => row.title),
        ["GIMP", "Spotify", "Files", "Ghostty"]);
    assert.deepEqual(rows.filter(row => row.kind === "action").map(row => row.action.id),
        P.SUGGESTED_ACTION_IDS);
    for (const id of P.SUGGESTED_ACTION_IDS)
        assert.ok(P.BUILTIN_ACTIONS.some(action => action.id === id), id);
    // A default app that is not installed is left out, never invented.
    assert.equal(P.suggestedRows([], [], ["missing"]).length, 0);
    assert.equal(P.suggestedRows(apps, [], [], { apps: 1 }).length, 1);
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
    const refAppScore = (app, query, usageBoost) => {
        const q = String(query || "").toLowerCase();
        if (q === "") return 1;
        const name = String(app && app.name || "").toLowerCase();
        const generic = String(app && app.genericName || "").toLowerCase();
        const id = String(app && app.id || "").replace(/\.desktop$/i, "").toLowerCase();
        const keywords = app && app.keywords && typeof app.keywords.join === "function"
            ? app.keywords.join(" ").toLowerCase() : "";
        const values = [name, generic, id, keywords];
        let match = -1;
        if (name === q || generic === q || id === q) match = 10000;
        else if (name.indexOf(q) === 0 || generic.indexOf(q) === 0 || id.indexOf(q) === 0) match = 8000;
        else if (values.some(v => refWords(v).some(w => w.indexOf(q) === 0))) match = 6000;
        else if (values.some(v => v.indexOf(q) !== -1)) match = 4000;
        return match < 0 ? match : match + (Number(usageBoost) || 0);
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
    const apps = [
        { id: "org.mozilla.firefox.desktop", name: "Firefox", genericName: "Web Browser", keywords: ["internet", "www", "browser"] },
        { id: "CODE.DESKTOP", name: "Visual Studio Code", genericName: "C++ IDE", keywords: ["editor git typescript"] },
        { id: "plain-app", name: "Plain", genericName: "Café Tool", keywords: [null, "naïve", "123"] },
        { id: "empty.desktop", name: "", genericName: "", keywords: [] },
        { id: "single.desktop", name: "Alpha", genericName: "Beta", keywords: ["gamma-delta"] }
    ];
    const emojiSource = [
        "# comment line",
        "",
        "1F600 ; fully-qualified # 😀 E1.0 grinning face",
        "1F603 ; fully-qualified # 😃 E0.6 grinning face with big eyes",
        "1F3F3 FE0F 200D 1F308 ; fully-qualified # 🏳️‍🌈 E4.0 rainbow flag",
        "1F1FA 1F1F8 ; fully-qualified # 🇺🇸 E2.0 flag: United States",
        "2764 ; unqualified # ❤ E0.6 red heart",
        "2764 FE0F ; fully-qualified # ❤️ E0.6 red heart",
        "1F525 ; fully-qualified # 🔥 E0.6 fire",
        "2B50 ; fully-qualified # ⭐ E0.6 star",
        "1F170 FE0F ; fully-qualified # 🅰️ E0.6 A button (blood type)",
        "1F60E ; fully-qualified # 😎 E1.0 smiling face with sunglasses"
    ].join("\n");
    const emojiEntries = P.parseEmojiData(emojiSource);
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
        for (const app of apps)
            assert.equal(P.appScore(app, q, 37), refAppScore(app, q, 37), `appScore(${app.id}, ${JSON.stringify(q)})`);
        assert.equal(P.windowScore("Firefox — C++ café", "org.mozilla.firefox", q, true),
            refWindowScore("Firefox — C++ café", "org.mozilla.firefox", q, true), `windowScore(${JSON.stringify(q)})`);
    }
    // Check full emojiRows and clipboardRows parity on all seed queries and a sample of generated ones.
    for (const q of queries.slice(0, 300)) {
        for (const limit of [0, 1, 4, 8, 50]) {
            const expectedEmoji = emojiEntries.map((entry, index) => ({ index, score: refTextScore(entry.name, q) }))
                .filter(item => item.score >= 0)
                .sort((a, b) => b.score - a.score || a.index - b.index)
                .slice(0, limit)
                .map(item => [item.index, item.score, emojiEntries[item.index].emoji]);
            const gotEmoji = P.emojiRows(emojiEntries, q, limit)
                .map(row => [row.sourceIndex, row.score, row.value]);
            assert.deepEqual(gotEmoji, expectedEmoji, `emojiRows(${JSON.stringify(q)}, ${limit})`);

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
