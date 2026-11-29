// Whiz's newer shell rules (docs/assistant.md): how a reply reads (its blocks,
// headline and inline formatting), what changed and how it reads, the
// suggestion that fits the moment, snapping and tucking, notifications,
// attachments, and the wiring that connects them to the service, the settings
// and the compositor.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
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
    const assistant = read("Common/Assistant.qml");
    assert.match(assistant, /function changeValueWord\(text\)[\s\S]*?case "On": return I18n\.tr\("On"\);/,
        "values read in the person's language");
    assert.match(assistant, /function undoVerb\(row\)[\s\S]*?case "delete": return I18n\.tr\("Delete"\);/);
    assert.match(changes, /Assistant\.changeValueWord\(row\.modelData\.before\)/);
    assert.match(changes, /label: Assistant\.undoVerb\(row\.modelData\)/);
    assert.doesNotMatch(changes, /function (value|verb)\(/, "one wording, in Assistant.qml");
    // Settings → Assistant lists the same changes, with the same defaults:
    // "Off → On", never "default → On".
    const page = read("Settings/AssistantPage.qml");
    assert.match(page, /AssistantHelpers\.changeRow\(modelData, SettingsSearchData\.ROWS,\s*Settings\.defaults\)/);
    assert.doesNotMatch(page, /changeRow\([^)]*SettingsSearchData\.ROWS\)/, "every change row resolves defaults");
    assert.match(page, /Assistant\.changeValueWord\(row\.before\) \+ " → " \+ Assistant\.changeValueWord\(row\.after\)/);
    assert.match(page, /text: Assistant\.undoVerb\(changeRowItem\.row\)/);
    assert.doesNotMatch(page, /function (valueWord|undoLabel)\(/, "one wording, in Assistant.qml");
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

test("Send is offered exactly when Enter would send, and while Whiz works too", () => {
    const assistant = read("Common/Assistant.qml");
    const composer = read("Assistant/AssistantComposer.qml");
    // Enter calls Assistant.send(), which refuses only when a question already
    // waits Up next beside one asked alongside.
    assert.match(assistant, /function startTurn\(prompt, how\) \{[\s\S]*?if \(prompt === "" \|\| \(busy && queue !== null && sideBusy\)\)\s*return;/);
    const send = /objectName: "assistantComposerSend"[\s\S]*?onTriggered: Assistant\.send\(\)/.exec(composer)[0];
    assert.match(send, /enabled: Assistant\.draft\.trim\(\) !== "" && Assistant\.connected && Assistant\.attachmentsReady\s*&& !\(Assistant\.busy && Assistant\.queue !== null && Assistant\.sideBusy\)/);
    assert.doesNotMatch(send, /&& !Assistant\.busy\b/, "being busy alone does not disable it");
    assert.match(composer, /Assistant\.send\(\);\s*event\.accepted = true;/, "Enter sends through the same function");
});

test("the first suggestions show what Whiz does here, and change nothing until asked", () => {
    const composer = read("Assistant/AssistantComposer.qml");
    const block = /readonly property var suggestions: \{[\s\S]*?\n    \}/.exec(composer)[0];
    const texts = [...block.matchAll(/I18n\.tr\("([^"]+)"\)/g)].map(match => match[1]);
    assert.deepEqual(texts, ["Show me where to change the wallpaper", "Explain the latest notification",
        "Check this computer", "Find an app for editing photos", "Explain what is on my screen"]);
    assert.ok(!texts.includes("What can you do?"));
    // Each is something his tools do (desktop.py): settings_show, doctor_run, software_search.
    const tools = repo("desktop/assistant/cybexos_assistant/desktop.py");
    for (const tool of ["settings_show", "doctor_run", "software_search"])
        assert.match(tools, new RegExp(`"${tool}": \\{`), tool);
    // The notification one only when there is one, sent with it attached.
    assert.match(block, /if \(root\.lastNotification\)\s*list\.push\(\{ text: I18n\.tr\("Explain the latest notification"\), notification: true \}\)/);
    // The newest one that is not his own: his finished-answer notice must not hide it.
    assert.match(composer, /readonly property var lastNotification: \{[\s\S]*?\.find\(entry => !AssistantHelpers\.ownNotification\(entry\.appName\)[\s\S]*?AssistantHelpers\.SITUATION_MS/);
    assert.match(composer, /function explainNotification\(\) \{[\s\S]*?const attached = Assistant\.attach\(\{ kind: "text"[\s\S]*?if \(attached === ""\)\s*return;\s*Assistant\.send\(/);
    assert.match(composer, /else if \(chip\.modelData\.notification\)\s*root\.explainNotification\(\);/);
    assert.match(block, /return root\.situational \? \[root\.situational\]\.concat\(list\.slice\(0, 3\)\) : list;/);
});

test("a dropped image is attached once its copy is there, and says so when the copy fails", () => {
    const assistant = read("Common/Assistant.qml");
    const composer = read("Assistant/AssistantComposer.qml");
    // No copy left running detached while its chip already looks ready.
    assert.doesNotMatch(assistant, /execDetached\(\["sh", "-c", 'mkdir -p -m 0700 "\$1" && cp/);
    assert.match(assistant, /attach\(\{ kind: "image", label: name, path: copy, status: "pending" \}, owner\)/);
    assert.match(assistant, /readonly property bool attachmentsReady: !attachmentsPending && !attachmentsFailed/);
    assert.match(assistant, /function startTurn\(prompt, how\) \{[\s\S]*?if \(carries && !attachmentsReady\) \{[\s\S]*?return;\s*\}\s*stopSpeaking\(\);/,
        "Send never takes an image still copying or one that failed");
    assert.match(assistant, /Object\.assign\(\{\}, entry, \{ status: ok \? "" : "failed" \}\)/);
    assert.match(assistant, /if \(!item \|\| item\.status !== "pending"\) \{\s*if \(ok\)\s*Quickshell\.execDetached\(\["rm"/,
        "a copy for a chip removed meanwhile is deleted");
    // The composer and the reply show the same chips (AssistantAttachments).
    const chips = read("Assistant/AssistantAttachments.qml");
    assert.match(composer, /AssistantAttachments \{/);
    assert.match(read("Assistant/AssistantReply.qml"), /AssistantAttachments \{/);
    assert.match(chips, /attachmentChip\.pending \? I18n\.tr\("Attaching…"\)\s*: attachmentChip\.failed \? I18n\.tr\("Could not be attached"\)/);
    assert.match(chips, /visible: attachmentChip\.pending\s*name: "progress_activity"/);
    assert.match(chips, /visible: !attachmentChip\.pending\s*name: attachmentChip\.failed \? "error"/);
    assert.match(chips, /color: attachmentChip\.failed \? Theme\.redBgSoft : Theme\.chip/);

    // The copy itself: one line per image, ok or failed, and no half copy left.
    const fragments = /id: imageCopy[\s\S]*?command: \["sh", "-c", ((?:'[^']*'\s*\+?\s*)+), "sh"/.exec(assistant)[1];
    const script = [...fragments.matchAll(/'([^']*)'/g)].map(match => match[1]).join("");
    const base = fs.mkdtempSync(path.join(require("node:os").tmpdir(), "wiz-copy-"));
    try {
        const scratch = path.join(base, "scratch");
        fs.writeFileSync(path.join(base, "a.png"), "png");
        const run = spawnSync("sh", ["-c", script, "sh", scratch, path.join(base, "a.png"), path.join(scratch, "a.png"),
            path.join(base, "missing.png"), path.join(scratch, "b.png")], { encoding: "utf8" });
        assert.equal(run.stdout, `ok ${path.join(scratch, "a.png")}\nfailed ${path.join(scratch, "b.png")}\n`);
        assert.equal(fs.readFileSync(path.join(scratch, "a.png"), "utf8"), "png");
        assert.equal(fs.existsSync(path.join(scratch, "b.png")), false);
        assert.equal((fs.statSync(scratch).mode & 0o777).toString(8), "700");
    } finally {
        fs.rmSync(base, { recursive: true, force: true });
    }
});

test("each image says whether it is a screenshot Whiz took of the desktop", () => {
    const assistant = read("Common/Assistant.qml");
    // The desktop screenshot keeps its own field; every attached image carries
    // an explicit `screenshot` flag, false for one pasted or dropped.
    assert.match(assistant, /const shot = carries && screenAttached \? screenPath : "";/);
    assert.match(assistant, /screenshot: shot,/);
    assert.match(assistant, /attachments: sent\.map\(item => Object\.assign\(\{ kind: item\.kind, label: item\.label, path: item\.path \|\| "",\s*text: item\.text \|\| "" \}, item\.kind === "image" \? \{ screenshot: item\.screenshot === true \} : \{\}\)\)/);
    for (const made of [/root\.attach\(\{ kind: "image", label: I18n\.tr\("Pasted image"\), path: imagePaste\.target,\s*status: "pending" \}, imagePaste\.owner\)/,
        /attach\(\{ kind: "image", label: name, path: copy, status: "pending" \}, owner\)/])
        assert.match(assistant, made, "pasted and dropped images are not marked as screenshots");
    assert.doesNotMatch(assistant, /kind: "image"[^}]*screenshot: true/);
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

test("the first tuck's hint shows once per person, kept in settings, not once per window", () => {
    const H = load("SettingsHelpers.js");
    assert.equal(H.defaults().assistantTuckHintSeen, false, "nobody needs a migration: unseen by default");
    assert.equal(H.merge({ assistantTuckHintSeen: true }).assistantTuckHintSeen, true);
    assert.equal(H.merge({ assistantTuckHintSeen: "yes" }).assistantTuckHintSeen, false);
    assert.match(read("Common/Settings.qml"),
        /property bool assistantTuckHintSeen: defaults\.assistantTuckHintSeen/);
    const window = read("AssistantWindow.qml");
    assert.match(window, /onTuckChanged: \{\s*if \(tuck !== "" && settled && !Settings\.assistantTuckHintSeen\) \{\s*Settings\.set\("assistantTuckHintSeen", true\);\s*tuckHintTimer\.restart\(\);/);
    assert.doesNotMatch(window, /property bool tuckHintSeen/, "a window's own flag returned with the window");
    // Bookkeeping, not a change the assistant would offer to undo.
    assert.match(repo("desktop/assistant/cybexos_assistant/changes.py"),
        /RUNTIME_KEYS = frozenset\(\{[^}]*"assistantTuckHintSeen"/);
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
    // A larger Whiz still snaps and tucks inside the output.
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
    // The same models Settings offers: both read the one list, none of its own.
    const page = read("Settings/AssistantPage.qml");
    assert.match(page, /model: page\.modelChoices\("claude", Settings\.assistantClaudeModel\)/);
    assert.match(page, /model: page\.modelChoices\("codex", Settings\.assistantCodexModel\)/);
    assert.match(page, /function modelChoices\(agent, current\) \{\s*return AssistantHelpers\.modelChoices\(agent, current\)/);
    for (const choice of A.modelChoices("claude").concat(A.modelChoices("codex")).filter(c => c.value !== "default"))
        assert.doesNotMatch(page, new RegExp(`value: "${choice.value}"`), `${choice.value} is listed once, in AgentModels.js`);
});

test("one model list: the picker, Settings and Notes read AgentModels.js, and a renamed model shows as itself", () => {
    const M = load("AgentModels.js");
    const H = load("SettingsHelpers.js");
    const values = choices => choices.map(choice => choice.value);
    assert.deepEqual(values(A.modelChoices("claude")), ["default"].concat(values(M.models("claude"))));
    assert.deepEqual(values(A.modelChoices("codex")), ["default"].concat(values(M.models("codex"))));
    assert.deepEqual(values(H.NOTE_CLAUDE_MODEL_CHOICES), values(M.models("claude")));
    assert.deepEqual(values(H.NOTE_CODEX_MODEL_CHOICES), values(M.models("codex")));
    assert.deepEqual(values(A.effortChoices("codex")).slice(1), values(M.efforts("codex")));
    assert.deepEqual(values(H.NOTE_CLAUDE_EFFORT_CHOICES), values(M.efforts("claude")));
    // Notes' default models are listed ones.
    assert.ok(M.listed("claude", H.defaultModOpts().notes.claudeModel));
    assert.ok(M.listed("codex", H.defaultModOpts().notes.codexModel));
    for (const file of ["Common/AssistantHelpers.js", "Common/SettingsHelpers.js"]) {
        const source = read(file);
        assert.match(source, /^\.import "AgentModels\.js" as AgentModels$/m, file);
        for (const model of ["gpt-5.6-terra", "gpt-5.6-sol", "\"sonnet\"", "\"opus\""])
            assert.ok(!source.includes(model), `${file} lists ${model} itself`);
    }
    // A name the list does not have (a vendor renamed a model) is kept and
    // offered as itself, not silently reset to the default.
    assert.equal(H.merge({ v: 30, assistantClaudeModel: "claude-x" }).assistantClaudeModel, "claude-x");
    assert.equal(H.normalizeKey("assistantCodexModel", "gpt-6-nova"), "gpt-6-nova");
    assert.deepEqual(A.modelChoices("claude", "claude-x").slice(-1), [{ value: "claude-x", label: "claude-x", unknown: true }]);
    assert.equal(A.modelChoices("claude", "opus").length, 4, "a listed model adds nothing");
    assert.equal(A.modelChoices("claude", "").length, 4);
    assert.equal(A.modelChoices("claude", "default").length, 4);
    assert.equal(A.modelLabel("claude", "claude-x"), "claude-x");
    // Still refused: the other agent's models, and anything the service would refuse.
    for (const bad of ["gpt-5.6-sol", "", "bad name", "-x", "a\nb", 3, null, "x".repeat(81)])
        assert.equal(H.merge({ v: 30, assistantClaudeModel: bad }).assistantClaudeModel, "default", String(bad));
    assert.equal(H.merge({ v: 30, assistantCodexModel: "opus" }).assistantCodexModel, "default");
    // Efforts the service does not know still fall back, as it refuses them.
    assert.equal(H.merge({ v: 30, assistantClaudeEffort: "turbo" }).assistantClaudeEffort, "default");
    // The service's own pattern for a model name.
    const server = repo("desktop/assistant/cybexos_assistant/server.py");
    const pattern = /^MODEL = re\.compile\(r"(.*)"\)$/m.exec(server)[1];
    assert.equal(M.MODEL_PATTERN.source.replace(/\\\//g, "/"), pattern);
    // The picker and Settings name it.
    const picker = read("Assistant/AssistantModelPicker.qml");
    assert.match(picker, /AssistantHelpers\.modelChoices\(root\.agent, Assistant\.askModel\)/);
    assert.match(picker, /modelData\.unknown \? I18n\.tr\("Not in the list"\)/);
    assert.match(read("Settings/AssistantPage.qml"), /choice\.unknown \? I18n\.format\("%1 \(not in the list\)", \[choice\.value\]\)/);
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

test("Ask Whiz appears where things go wrong and only prepares the question", () => {
    const notifs = read("Common/Notifs.qml");
    assert.match(notifs, /result\.unshift\(\{ kind: "ask-wiz", text: I18n\.tr\("Ask Whiz"\) \}\)/);
    assert.match(notifs, /if \(action\.kind === "ask-wiz"\) \{[\s\S]*?Assistant\.askWith\(/);
    assert.match(read("SoftwareUpdate/UpdateView.qml"), /objectName: "updateAskWiz"[\s\S]*?Assistant\.askAboutUpdate\(\)/);
    const assistant = read("Common/Assistant.qml");
    const askWith = assistant.match(/function askWith\(question, item\) \{[\s\S]*?\n    \}/)[0];
    assert.doesNotMatch(askWith, /send\(/, "nothing is sent until Enter");
    // A new question, as New question opens one: never the last conversation.
    assert.doesNotMatch(askWith, /openFresh\(/, "Ask Whiz never reopens the last conversation");
    assert.match(askWith, /startNew\(\);[\s\S]*?draft = AssistantTurnViews\.withQuestion\(draft, question\);[\s\S]*?openComposer\(true\);/,
        "the question goes after the words the new question's field holds");
    // While he works, the field in view is the working box's own.
    assert.match(askWith, /if \(busy && canAskAside\) \{[\s\S]*?asideDraft = AssistantTurnViews\.withQuestion\(asideDraft, question\);/);
    assert.match(assistant, /onBusyChanged: \{[\s\S]*?setDraftFor\("", AssistantTurnViews\.withQuestion\(draftOf\(""\), words\)\);/,
        "unsent, the working box's question moves to a new conversation's draft");
    assert.match(assistant, /const sent = carries \? attachments : aside \? asideAttachments :/,
        "what Ask Whiz attached goes with the question asked alongside");
    const working = read("Assistant/AssistantWorking.qml");
    assert.match(working, /items: Assistant\.asideAttachments/);
    assert.match(working, /onTextChanged: \{\s*if \(Assistant\.asideDraft !== text\)\s*Assistant\.asideDraft = text;/);
    assert.match(working, /visible: Assistant\.canAskAside/);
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

test("a screen question no capture took is not kept for a later screenshot", () => {
    const source = read("Common/Assistant.qml");
    assert.match(source, /function askAboutScreen\(question\) \{[\s\S]*?pendingScreenQuestion = question;\s*attachScreen\(\);[\s\S]*?if \(!capturing\)\s*pendingScreenQuestion = "";\s*\}/);
});
