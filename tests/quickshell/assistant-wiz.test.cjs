// Wiz's newer shell rules (docs/assistant.md): how a reply reads (its blocks,
// headline and inline formatting), what changed and how it reads, the
// suggestion that fits the moment, snapping and tucking, notifications,
// attachments, and the wiring that connects them to the service, the settings
// and the compositor.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir, load } = require("./shell.cjs");

const A = load("AssistantHelpers.js");
const root = path.resolve(shellDir, "../..");
const read = relative => fs.readFileSync(path.join(shellDir, relative), "utf8");
const repo = relative => fs.readFileSync(path.join(root, relative), "utf8");

test("a reply splits into prose and code blocks, each code block copyable on its own", () => {
    assert.deepEqual(A.markdownBlocks("Run this:\n```fish\ncybex update stage local\n```\nThen review."), [
        { kind: "text", text: "Run this:" },
        { kind: "code", lang: "fish", text: "cybex update stage local" },
        { kind: "text", text: "Then review." }
    ]);
    assert.deepEqual(A.markdownBlocks("````\na```b\n````"), [{ kind: "code", lang: "", text: "a```b" }],
        "a longer fence holds a shorter one");
    assert.deepEqual(A.markdownBlocks("Streaming\n```\npartial"), [
        { kind: "text", text: "Streaming" }, { kind: "code", lang: "", text: "partial" }]);
    assert.deepEqual(A.markdownBlocks(""), []);
    const markdown = read("Assistant/AssistantMarkdown.qml");
    assert.match(markdown, /Quickshell\.clipboardText = block\.modelData\.text;/);
    assert.match(markdown, /if \(\/\^\(https\?\|mailto\):\/i\.test\(link\)\)/, "only web and mail links open");
});

test("a reply reads as blocks: paragraphs apart, a label before its list, titled items grouped", () => {
    const reply = [
        "Good news — every check passed. No problems found.",
        "",
        "**The details:**",
        "",
        "- **Drivers & graphics:** Every device has a driver.",
        "- **Everything else is healthy** — no failed services.",
        "",
        "Two notes for context:",
        "- Secure Boot is off",
        "- a restart is pending",
        "",
        "One small thing.",
        "Nothing else."
    ].join("\n");
    assert.deepEqual(A.markdownBlocks(reply), [
        { kind: "text", text: "Good news — every check passed. No problems found." },
        { kind: "label", text: "The details" },
        { kind: "group", items: [
            { title: "Drivers & graphics", text: "Every device has a driver." },
            { title: "Everything else is healthy", text: "no failed services." }] },
        { kind: "label", text: "Two notes for context" },
        { kind: "list", ordered: false, items: [
            { marker: "", text: "Secure Boot is off" }, { marker: "", text: "a restart is pending" }] },
        { kind: "text", text: "One small thing.\nNothing else." }
    ]);
    assert.deepEqual(A.markdownBlocks("Para one.\n\nPara two."),
        [{ kind: "text", text: "Para one." }, { kind: "text", text: "Para two." }], "each paragraph is its own block");
    // Only a short line of its own, right before a list, becomes its label.
    assert.equal(A.markdownBlocks("A long sentence that happens to end in a colon and goes on for quite a while:\n- x")[0].kind,
        "text");
    assert.equal(A.markdownBlocks("First line\nThe details:\n- x")[0].kind, "text");
    assert.equal(A.markdownBlocks("The details:\n\nMore text\n- x")[0].kind, "text");
    // A bold word that only starts a sentence is no title.
    assert.equal(A.markdownBlocks("- **Don't** unplug it\n- **Wait** — then go")[0].kind, "list");
    assert.deepEqual(A.markdownBlocks("- **Keyless releases.** A release.")[0],
        { kind: "group", items: [{ title: "Keyless releases", text: "A release." }] });
    // Numbered lists keep their numbers; nested items stay inside their parent.
    assert.deepEqual(A.markdownBlocks("1. Open Settings\n2) Pick **Display**\n   - the screen\n3. Done"), [
        { kind: "list", ordered: true, items: [
            { marker: "1.", text: "Open Settings" },
            { marker: "2.", text: "Pick **Display**\n◦ the screen" },
            { marker: "3.", text: "Done" }] }]);
    assert.deepEqual(A.markdownBlocks("## Summary\n> quoted\n> more\n\n---\n| a | b |\n|---|---|"), [
        { kind: "heading", level: 2, text: "Summary" },
        { kind: "quote", text: "quoted\nmore" },
        { kind: "rule" },
        { kind: "table", text: "| a | b |\n|---|---|" }]);
    assert.deepEqual(A.markdownBlocks("Title\n==\nText"),
        [{ kind: "heading", level: 1, text: "Title" }, { kind: "text", text: "Text" }]);
    // While a reply streams: an item still writing its bold title keeps the group.
    assert.deepEqual(A.markdownBlocks("- **One:** a\n- **Tw"),
        [{ kind: "group", items: [{ title: "One", text: "a" }, { title: "Tw", text: "" }] }]);
    assert.deepEqual(A.markdownBlocks("Text\n-"), [
        { kind: "text", text: "Text" }, { kind: "list", ordered: false, items: [{ marker: "", text: "" }] }],
        "a lone dash is a list item being written, not a heading underline");
});

test("inline Markdown draws as safe rich text, code on a chip", () => {
    const style = { link: "#7cb6fb", code: "#29ffffff", mono: "JetBrainsMono Nerd Font" };
    assert.equal(A.inlineHtml("runs `amdgpu` now", style),
        "runs <span style=\"white-space:pre-wrap;font-family:'JetBrainsMono Nerd Font';background-color:#29ffffff;\">"
        + " amdgpu </span> now");
    assert.equal(A.inlineHtml("`a*b <c>`"), "<span style=\"white-space:pre-wrap;\"> a*b &lt;c&gt; </span>",
        "nothing inside code is Markdown or HTML");
    assert.equal(A.inlineHtml("**bold** _it_ *em* ~~gone~~"), "<b>bold</b> <i>it</i> <i>em</i> <s>gone</s>");
    assert.equal(A.inlineHtml("snake_case_name and 2 * 3 and x\\*y"), "snake_case_name and 2 * 3 and x*y");
    assert.equal(A.inlineHtml("<b>raw</b> & \"quoted\""), "&lt;b&gt;raw&lt;/b&gt; &amp; &quot;quoted&quot;",
        "raw HTML shows as written");
    assert.equal(A.inlineHtml("[the guide](https://example.com/a_b)", style),
        "<a href=\"https://example.com/a_b\"><font color=\"#7cb6fb\">the guide</font></a>");
    assert.equal(A.inlineHtml("see https://example.com/x_y."),
        "see <a href=\"https://example.com/x_y\">https://example.com/x_y</a>.", "a bare URL links, without its full stop");
    assert.equal(A.inlineHtml("<mailto:me@example.com>"), "<a href=\"mailto:me@example.com\">mailto:me@example.com</a>");
    assert.equal(A.inlineHtml("![a picture](https://example.com/p.png)"), "a picture");
    assert.equal(A.inlineHtml("one\ntwo"), "one<br>two", "a newline breaks the line");
    assert.equal(A.inlineHtml("unfinished **bold"), "unfinished **bold", "an open marker shows while it streams");
});

test("the first paragraph leads with its first sentence", () => {
    assert.deepEqual(A.leadParts("Good news — every check passed. No problems found."),
        { first: "Good news — every check passed.", rest: "No problems found." });
    assert.deepEqual(A.leadParts("Still streaming the first sentence"),
        { first: "Still streaming the first sentence", rest: "" });
    assert.deepEqual(A.leadParts("Use e.g. this one. Then that."), { first: "Use e.g. this one.", rest: "Then that." });
    assert.deepEqual(A.leadParts("**Done. All good** now. Next."), { first: "**Done. All good** now.", rest: "Next." },
        "a sentence never ends inside bold");
    assert.deepEqual(A.leadParts("Version 96.6 is out! Update now."), { first: "Version 96.6 is out!", rest: "Update now." });
    assert.equal(A.leadParts("x".repeat(A.LEAD_SENTENCE_MAX + 1) + ". More."), null, "a long sentence is no headline");
    assert.equal(A.leadParts(""), null);
    assert.equal(A.leadHtml("Passed `x`. The rest.", { rest: "#c3c0b7" }),
        "<span style=\"font-weight:600;\">Passed <span style=\"white-space:pre-wrap;\"> x </span>.</span> "
        + "<span style=\"color:#c3c0b7;\">The rest.</span>");
    const markdown = read("Assistant/AssistantMarkdown.qml");
    assert.match(markdown, /property bool lead: false/);
    assert.match(markdown, /root\.lead && block\.index === 0/);
    assert.match(markdown, /font\.pixelSize: headline !== "" \? Theme\.typography\.title/);
});

test("a change reads as what it is, with its old and new value", () => {
    const rows = [{ key: "barOpacity", label: "Menubar opacity" }];
    const setting = A.changeRow({ id: "ch-1", kind: "setting", key: "barOpacity", before: 1, after: 0.8,
        hadBefore: true, hasAfter: true, status: "applied", undoable: true }, rows);
    assert.deepEqual([setting.label, setting.before, setting.after, setting.undoable, setting.action],
        ["Menubar opacity", "1", "80%", true, "undo"]);
    const unknown = A.changeRow({ kind: "setting", key: "clock24", hadBefore: false, hasAfter: true, after: true }, []);
    assert.deepEqual([unknown.label, unknown.before, unknown.after], ["Clock24", "default", "On"]);
    assert.equal(A.changeRow({ kind: "plugin", name: "CPU", op: "created" }, []).action, "remove");
    assert.equal(A.changeRow({ kind: "app", app: { id: "com.spotify.Client", name: "Spotify" }, op: "installed" }, []).label,
        "Spotify");
    assert.equal(A.changeRow({ kind: "system", transaction: "abc" }, []).action, "review");
    assert.equal(A.humanizeKey("assistantWindowContext"), "Assistant window context");
    assert.equal(A.formatValue("a".repeat(40)).length, 28);
});

test("a setting change is named as Settings names it, with its resolved values", () => {
    const rows = [{ key: "glassEnabled", label: "Glass effect", pageLabel: "Appearance", group: "Theme" }];
    const glass = A.changeRow({ kind: "setting", key: "glassEnabled", hadBefore: false, hasAfter: true, after: true,
        undoable: true }, rows, { glassEnabled: false });
    assert.deepEqual([glass.label, glass.place, glass.before, glass.after], ["Glass effect", "Appearance · Theme", "Off", "On"],
        "a default the file did not hold reads as the value it stood at");
    const undone = A.changeRow({ kind: "setting", key: "glassEnabled", hadBefore: true, before: true, hasAfter: false },
        rows, { glassEnabled: false });
    assert.deepEqual([undone.before, undone.after], ["On", "Off"], "a value taken back to its default");
    const unknown = A.changeRow({ kind: "setting", key: "mystery", hadBefore: false, after: 2 }, rows, { glassEnabled: false });
    assert.deepEqual([unknown.place, unknown.before], ["", "default"], "an unknown default still says so");
    const changes = read("Assistant/AssistantChanges.qml");
    assert.match(changes, /AssistantHelpers\.changeRow\(change, SettingsSearchData\.ROWS,\s*Settings\.defaults\)/);
    assert.match(changes, /case "On": return I18n\.tr\("On"\);/, "values read in the person's language");
});

test("one suggestion fits the moment: a failure, then a kept update, then a repeated warning", () => {
    const now = 10 * 3600 * 1000;
    const warnings = [1, 2, 3].map(minute => ({ key: "nm|Wi-Fi disconnected", summary: "Wi-Fi disconnected",
        at: now - minute * 60000 }));
    assert.equal(A.situation({ now: now, warnings: warnings.slice(0, 2) }), null, "twice is not yet a pattern");
    assert.deepEqual(A.situation({ now: now, warnings: warnings }),
        { kind: "repeated", at: now - 60000, summary: "Wi-Fi disconnected", count: 3 });
    assert.equal(A.situation({ now: now, warnings: warnings, kept: { at: now - 1000, version: "1.0.10" } }).kind, "kept");
    assert.equal(A.situation({ now: now, kept: { at: now - 1000 }, updateFailed: { at: now - 5000 } }).kind,
        "update-failed");
    assert.equal(A.situation({ now: now, updateFailed: { at: now - A.SITUATION_MS - 1 } }), null, "it lasts an hour");
    assert.equal(A.situation({ now: now, updateFailed: { at: now - 5000 }, dismissedAt: now - 1000 }), null,
        "asking anything ends it");
    assert.equal(A.looksLikeFailure("Backup failed", ""), true);
    assert.equal(A.looksLikeFailure("Song changed", "Now playing"), false);
    assert.equal(A.looksLikeFailure("Meeting", "in 5 minutes", true), true, "critical counts");
});

test("a drop near a corner or a side lands there; past a side edge he tucks away", () => {
    const zones = A.snapZones({ width: 1920, height: 1080 }, 88, 40);
    assert.deepEqual(zones.map(zone => zone.id),
        ["top-left", "top-right", "bottom-left", "bottom-right", "left", "right"]);
    const topRight = zones[1];
    assert.equal(A.snapTarget({ x: topRight.x - 30, y: topRight.y + 30 }, zones).id, "top-right");
    assert.equal(A.snapTarget({ x: 900, y: 500 }, zones), null, "the middle of the screen stays where dropped");
    assert.equal(A.tuckSide(1900, 20, 88, 1920), "right");
    assert.equal(A.tuckSide(10, 60, 88, 1920), "left");
    assert.equal(A.tuckSide(960, 40, 88, 1920), "");
    assert.equal(A.tuckedX("right", 88, 1920), 1920 - Math.round(88 * A.TUCK_VISIBLE));
    assert.ok(A.tuckedX("left", 88, 1920) < 0);
    const window = read("AssistantWindow.qml");
    assert.match(window, /Assistant\.tuckTo\(root\.tuckWanted\)/);
    assert.match(window, /zone \? zone\.x : AssistantHelpers\.clamp\(root\.dragX/);
});

test("his size is a setting: Small, Medium (the 88 he always had) or Large, and all of him follows it", () => {
    const H = load("SettingsHelpers.js");
    assert.equal(H.defaults().assistantSize, "medium");
    assert.equal(H.merge({ assistantSize: "large" }).assistantSize, "large");
    assert.equal(H.merge({ assistantSize: "huge" }).assistantSize, "medium");
    const settings = read("Common/Settings.qml");
    assert.match(settings, /property string assistantSize: defaults\.assistantSize/);
    assert.match(settings, /"assistantTuck", "assistantSize", "assistantShown"/);
    const assistant = read("Common/Assistant.qml");
    assert.match(assistant, /readonly property real characterSize: Theme\.scaled\(\(\{ small: 72, medium: 88, large: 112 \}\)\[Settings\.assistantSize\] \|\| 88\)/);
    const page = read("Settings/AssistantPage.qml");
    assert.match(page, /label: I18n\.tr\("Whiz’s size"\)\s*settingKey: "assistantSize"/);
    for (const value of ["small", "medium", "large"])
        assert.match(page, new RegExp(`value: "${value}"`));
    assert.match(read("Common/SettingsSearchData.js"), /label: "Whiz’s size", key: "assistantSize"/, "Settings search finds it");
    // Nothing that places him keeps the old number: his window, its snap
    // zones, tuck and box read the one size.
    const window = read("AssistantWindow.qml");
    assert.match(window, /readonly property real size: Assistant\.characterSize/);
    assert.doesNotMatch(window.replace(/^\s*\/\/.*$/gm, ""), /\b88\b/);
    assert.match(window, /AssistantHelpers\.snapZones\(\{ width: root\.width, height: root\.height \},\s*root\.size/);
    assert.match(window, /AssistantHelpers\.tuckedX\(tuck, root\.size, root\.width\)/);
    // A larger Wiz still snaps and tucks inside the output.
    for (const size of [72, 88, 112]) {
        const zones = A.snapZones({ width: 1920, height: 1080 }, size, 40);
        assert.ok(zones.every(zone => zone.x + size <= 1920 && zone.y + size <= 1080), String(size));
        assert.equal(A.tuckedX("right", size, 1920), 1920 - Math.round(size * A.TUCK_VISIBLE));
    }
});

test("a finished question notifies only when it took a while and the box was not in view", () => {
    assert.equal(A.notifies("closed", "finished", false, 25000), true);
    assert.equal(A.notifies("closed", "finished", true, 25000), false);
    assert.equal(A.notifies("closed", "finished", false, 5000), false);
    assert.equal(A.notifies("always", "finished", true, 25000), true);
    assert.equal(A.notifies("closed", "waiting", false, 0), true, "a waiting question always counts");
    assert.equal(A.notifies("never", "waiting", false, 0), false);
    const H = load("SettingsHelpers.js");
    assert.equal(H.defaults().assistantNotify, "closed");
    assert.equal(H.merge({ assistantNotify: "loud" }).assistantNotify, "closed");
});

test("attachments: local paths, images, sizes", () => {
    assert.equal(A.localPath("file:///home/me/a%20b.txt"), "/home/me/a b.txt");
    assert.equal(A.localPath("https://example.com/x"), "");
    assert.equal(A.isImagePath("/tmp/shot.PNG"), true);
    assert.equal(A.isImagePath("/tmp/build.log"), false);
    assert.equal(A.sizeLabel(48 * 1024), "48 KB");
    assert.equal(A.lineCount("a\nb\n"), 2);
    const assistant = read("Common/Assistant.qml");
    assert.match(assistant, /wl-paste --primary --no-newline/, "Super+Shift+I reads the primary selection");
    assert.match(assistant, /attachments: sent\.map\(item =>/);
    assert.match(read("shell.qml"), /name: "assistantSelection"[\s\S]*?onPressed: Assistant\.askAboutSelection\(\)/);
    assert.match(repo("desktop/hypr/bindings.lua"),
        /bind\(mainMod \.\. " \+ SHIFT \+ I", hl\.dsp\.global\("quickshell:assistantSelection"\)/);
});

test("a routine's finding lights the star amber, and the agent model choice holds for one conversation", () => {
    assert.equal(A.characterPose({ connected: true, attention: true }), "needs-input");
    const W = load("WizRig.js");
    assert.equal(W.light("needs-input", false), "ask");
    assert.deepEqual(W.LIGHT.ask.c, [245, 184, 61], "amber");
    assert.equal(A.characterPose({ connected: true, attention: true, busy: true, step: "Thinking" }), "thinking");
    assert.deepEqual(A.modelChoices("codex").map(choice => choice.value),
        ["default", "gpt-5.6-luna", "gpt-5.6-terra", "gpt-5.6-sol"]);
    assert.equal(A.modelLabel("claude", "opus"), "Opus");
    const assistant = read("Common/Assistant.qml");
    assert.match(assistant, /function startNew\(\) \{[\s\S]*?agentOverride = "";\s*modelOverride = "";/);
    assert.deepEqual(A.modelChoices("claude").map(choice => choice.value), ["default", "fable", "sonnet", "opus"]);
    // The same models Settings offers.
    const page = read("Settings/AssistantPage.qml");
    for (const choice of A.modelChoices("claude").concat(A.modelChoices("codex")).filter(c => c.value !== "default"))
        assert.match(page, new RegExp(`value: "${choice.value}"`));
});

test("the desktop tools the shell carries out never touch the assistant's own settings", () => {
    const tools = read("Common/AssistantTools.qml");
    assert.match(tools, /function blockedKey\(key\) \{\s*return \/\^assistant\/\.test\(key\);/);
    assert.match(tools, /SettingsHelpers\.normalizeKey\(key, value\)/, "values are checked as Settings checks them");
    assert.match(tools, /Settings\.saveNow\(\);/, "written at once, so the change log sees it");
    assert.match(tools, /if \(!windowFor\(address\)\)/, "a window that has gone is refused");
    const service = repo("desktop/assistant/cybexos_assistant/desktop.py");
    for (const name of ["settings_search", "settings_get", "settings_set", "wallpaper_set", "app_open",
        "window_focus", "window_move", "window_close", "workspace_switch", "desktop_status"])
        assert.match(service, new RegExp(`"${name}": \\{[^}]*"where": "shell"`));
    for (const name of ["settings_search", "settings_get", "settings_set", "wallpaper_set", "app_open",
        "window_focus", "window_move", "window_close", "workspace_switch", "desktop_status"])
        assert.match(tools, new RegExp(`case "${name}"`));
});

test("Ask Wiz appears where things go wrong and only prepares the question", () => {
    const notifs = read("Common/Notifs.qml");
    assert.match(notifs, /result\.unshift\(\{ kind: "ask-wiz", text: I18n\.tr\("Ask Wiz"\) \}\)/);
    assert.match(notifs, /if \(action\.kind === "ask-wiz"\) \{[\s\S]*?Assistant\.askWith\(/);
    assert.match(read("SoftwareUpdate/UpdateView.qml"), /objectName: "updateAskWiz"[\s\S]*?Assistant\.askAboutUpdate\(\)/);
    const assistant = read("Common/Assistant.qml");
    assert.match(assistant, /function askWith\(question, item\) \{[\s\S]*?draft = question;/);
    assert.doesNotMatch(assistant.match(/function askWith[\s\S]*?\n    \}/)[0], /send\(/, "nothing is sent until Enter");
});

test("Settings offers the new behaviour, the change log and routines", () => {
    const page = read("Settings/AssistantPage.qml");
    for (const key of ["assistantHover", "assistantNotify", "assistantFade", "assistantWindowContext"])
        assert.match(page, new RegExp(`settingKey: "${key}"`));
    assert.doesNotMatch(page, /assistantExpanded/, "the wide view is gone");
    assert.match(page, /searchAnchor: "assistant-changes"/);
    assert.match(page, /searchAnchor: "assistant-routines"/);
    const H = load("SettingsHelpers.js");
    const d = H.defaults();
    assert.deepEqual([d.assistantHover, d.assistantFade, d.assistantWindowContext, d.assistantTuck],
        ["status", true, true, ""]);
    assert.deepEqual([d.assistantClaudeEffort, d.assistantCodexEffort, d.assistantCodexFast], ["default", "default", false]);
    assert.equal("assistantExpanded" in d || "assistantExpandedWidth" in d, false, "the wide view is gone");
    assert.equal(H.merge({ assistantTuck: "top" }).assistantTuck, "");
});
