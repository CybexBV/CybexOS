// The Cybex OS Assistant's shell side (docs/assistant.md): placement, the box's
// side, agent choice, and the wiring between the shortcut, the service, the
// bar, the compositor and the installation feature. The service has its own
// tests in tests/nixos/test_assistant.py.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir, load } = require("./shell.cjs");

const A = load("AssistantHelpers.js");

test("the clock tracks an install retry and Undo after the agent has finished", () => {
    for (const status of ["completed", "stopped", "failed"]) {
        for (const state of ["installing", "removing", "done", "failed", "undone"]) {
            const turn = { status, installs: [{ state }] };
            const running = state === "installing" || state === "removing";
            assert.equal(A.active(turn), running);
            assert.equal(A.finished(turn), !running);
        }
    }
});
const root = path.resolve(shellDir, "../..");
const read = relative => fs.readFileSync(path.join(shellDir, relative), "utf8");
const repo = relative => fs.readFileSync(path.join(root, relative), "utf8");

test("tool permissions default to Always allow and Ask first remains an explicit choice", () => {
    const H = load("SettingsHelpers.js");
    assert.equal(H.defaults().assistantApprovalPolicy, "always");
    for (const value of [undefined, null, false, "unknown", "always"])
        assert.equal(H.merge({ assistantApprovalPolicy: value }).assistantApprovalPolicy, "always");
    assert.equal(H.merge({ assistantApprovalPolicy: "ask" }).assistantApprovalPolicy, "ask");
    assert.match(read("Settings/AssistantPage.qml"), /settingKey: "assistantApprovalPolicy"/);
});

test("automatic follows the cybex agent default, then whichever is installed", () => {
    const both = { claude: { available: true }, codex: { available: true } };
    const codexOnly = { claude: { available: false }, codex: { available: true } };
    assert.equal(A.resolveAgent("auto", both, "codex"), "codex");
    assert.equal(A.resolveAgent("auto", both, "opencode"), "claude");
    assert.equal(A.resolveAgent("auto", codexOnly, "claude"), "codex",
        "a default that is not installed gives way to one that is");
    assert.equal(A.resolveAgent("auto", {}, ""), "claude");
    assert.equal(A.resolveAgent("codex", {}, "claude"), "codex",
        "an explicit choice stands, so the service can say it is missing");
    assert.equal(A.anyAgent({ claude: { available: false } }), false);
    assert.equal(A.resolveAgent("auto", {claude: {available: true, auth: "required"},
        codex: {available: true, auth: "ready"}}, "claude"), "codex");
    assert.equal(A.modelFor("claude", "sonnet", "gpt-5.6-sol"), "sonnet");
    assert.equal(A.modelFor("codex", "sonnet", "default"), "");
});

test("the picker's choices are the shell's own segments, named in full for who can't see them", () => {
    const picker = read("Assistant/AssistantModelPicker.qml");
    for (const name of ["assistantModel_", "assistantEffort_", "assistantFast_"])
        assert.match(picker, new RegExp(`segmentName: "${name}"`));
    assert.match(picker, /label: I18n\.tr\(choice\.short\),\s*spoken: I18n\.format\("%1 effort", \[I18n\.tr\(choice\.label\)\]\)/);
    const segments = read("Popovers/SegmentedChoice.qml");
    assert.match(segments, /Accessible\.name: modelData\.spoken \|\| modelData\.label/);
    assert.match(segments, /objectName: root\.segmentName === "" \? "" : root\.segmentName \+ modelData\.value/);
    assert.doesNotMatch(read("Common/Assistant.qml"), /function effortLabel/, "one source for effort names: AgentModels.js");
});

test("effort: Default leaves it to the agent, Codex alone has None", () => {
    assert.deepEqual(A.effortChoices("claude").map(choice => choice.value),
        ["default", "low", "medium", "high", "xhigh", "max"]);
    assert.deepEqual(A.effortChoices("codex").map(choice => choice.value),
        ["default", "none", "low", "medium", "high", "xhigh", "max"]);
    assert.deepEqual(A.effortChoices("codex").map(choice => choice.short),
        ["Default", "None", "Low", "Med", "High", "XHigh", "Max"]);
    assert.deepEqual(A.effortChoices("codex").map(choice => choice.label),
        ["Default", "None", "Low", "Medium", "High", "Extra high", "Max"]);
    assert.deepEqual(A.effortChoices("claude")[0], { value: "default", label: "Default", short: "Default" });
    assert.equal(A.effortFor("claude", "high", "low"), "high");
    assert.equal(A.effortFor("codex", "high", "none"), "none");
    assert.equal(A.effortFor("codex", "high", "default"), "");
    assert.equal(A.effortFor("claude", "none", "low"), "", "Claude Code has no None");
    assert.equal(A.effortFor("claude", "turbo", "low"), "", "an unknown effort is left to the agent");
    assert.equal(A.effortFor("claude", "", "low"), "");
});

test("readouts: elapsed time, home-relative paths and closure changes", () => {
    assert.equal(A.elapsedLabel(8400), "8 s");
    assert.equal(A.elapsedLabel(65000), "1 min 05 s");
    assert.equal(A.elapsedLabel(12 * 60000 + 5000), "12 min");
    assert.equal(A.displayPath("/home/cybex/.config/cybexos/shell.json", "/home/cybex"), "~/.config/cybexos/shell.json");
    assert.equal(A.displayPath("/home/nerdy/x", "/home/cybex"), "/home/nerdy/x");
    const changes = A.closureChanges([
        "obsidian: ∅ → 1.9.12, +148.2 MiB",
        "electron: ∅ → 37.2.4, +201.0 MiB",
        "firefox: 140.0 → 141.0, +1.2 MiB",
        "old-tool: 2.0 → ∅, -3.1 MiB",
        "not a change line"
    ].join("\n"), 3);
    assert.deepEqual(changes.rows.map(row => [row.name, row.kind]),
        [["obsidian", "added"], ["electron", "added"], ["firefox", "changed"]]);
    assert.equal(changes.more, 1);
    assert.deepEqual(A.closureChanges("", 5), { rows: [], more: 0 });
    assert.deepEqual(A.closureChanges("aws-lc: ∅ → 5.12.0, \u001b[31;1m5.1 MiB\u001b[0m\n"
        + "bruno: 4.0.0 → 4.3.0, \u001b[32;1m-14.6 MiB\u001b[0m", 5).rows,
        [{name: "aws-lc", change: "∅ → 5.12.0, 5.1 MiB", kind: "added"},
         {name: "bruno", change: "4.0.0 → 4.3.0, -14.6 MiB", kind: "changed"}]);
    assert.equal(A.errorAction("auth", "codex").auth, true);
    assert.equal(A.errorAction("crashed", "claude"), null);
    assert.equal(A.copyText({ text: "Done.\n\n" }), "Done.");
});

test("Super+I is one in-process shortcut: a tap types, a hold talks", () => {
    const shell = read("shell.qml");
    assert.match(shell, /GlobalShortcut \{\s*appid: "quickshell"\s*name: "assistantTalk"[\s\S]*?onPressed: Assistant\.shortcutPressed\(\)\s*onReleased: Assistant\.shortcutReleased\(\)/);
    const bindings = repo("desktop/hypr/bindings.lua");
    assert.match(bindings, /if features\.assistant then\s*bind\(mainMod \.\. " \+ I", hl\.dsp\.global\("quickshell:assistantTalk"\),\s*\{ description = "Shell: Assistant" \}, "shell.assistant"\)/);
    assert.match(repo("desktop/hypr/features.lua"), /assistant = os\.getenv\("CYBEXOS_ASSISTANT"\) ~= "0"/);
    const assistant = read("Common/Assistant.qml");
    assert.match(assistant, /interval: AssistantHelpers\.HOLD_MS/);
    assert.match(assistant, /function shortcutReleased\(\) \{\s*if \(holdTimer\.running\) \{\s*holdTimer\.stop\(\);[\s\S]*?toggleComposer\(\);/,
        "a release before the hold time is a tap");
    assert.match(assistant, /if \(shortcutHolding && listening && !voiceLatched\)\s*stopListening\(true\);/,
        "releasing a hold sends what was said");
    assert.ok(A.HOLD_MS >= 200 && A.HOLD_MS <= 400);
});

test("the shell is a client: the service owns turns and the shell reconciles with hello", () => {
    const assistant = read("Common/Assistant.qml");
    assert.match(assistant, /readonly property string socketPath: runtimeDir \+ "\/assistant\.sock"/);
    assert.match(assistant, /Socket \{\s*id: socket\s*path: root\.socketPath\s*parser: SplitParser/);
    assert.match(assistant, /onConnectionStateChanged: \{\s*root\.helloed = false;/);
    assert.match(assistant, /case "turn\.updated":\s*if \(params\.lane === "side"\)\s*adoptSide\(params\.turn\);\s*else\s*adopt\(params\.turn\);/);
    assert.match(assistant, /case "turn\.delta":/);
    assert.doesNotMatch(assistant, /Process \{[^}]*"claude"|"codex", "app-server"/,
        "the shell never runs an agent itself");
    // Voice: Voxtype writes the transcript to a file instead of typing it.
    assert.match(assistant, /record start --file="\$2"/);
    assert.match(assistant, /property: "assistantWatching"\s*value: root\.available/);
    // Screen context: hidden for the capture, one output, into the service's directory.
    assert.match(assistant, /exec grim -o "\$2" -l 6 "\$3"/);
    assert.match(assistant, /readonly property string scratchDir: runtimeDir \+ "\/assistant"/);
    assert.match(assistant, /if \(!Settings\.assistantScreenContext \|\| capturing/,
        "no screenshot unless screen context was switched on");
});

test("the assistant is a bottom-centred panel with no desktop surface while closed", () => {
    const window = read("AssistantWindow.qml");
    // Only the panel takes input, and nothing while it leaves.
    assert.match(window, /onPanel: Region \{\s*x: panel\.x\s*y: panel\.y\s*width: panel\.width\s*height: panel\.height\s*\}/);
    assert.match(window, /mask: root\.boxOpen \? root\.onPanel : root\.passThrough/);
    // The layer is as wide as the panel, not the output: all of it is blurred.
    assert.match(window, /implicitWidth: panel\.width \+ root\.pad \* 2/);
    assert.match(window, /left: Math\.round\(\(root\.outputWidth - root\.implicitWidth\) \/ 2\)/);
    assert.match(window, /visible: \(root\.boxOpen \|\| motion\.present\) && Assistant\.screen !== null/);
    assert.match(window, /WlrLayershell\.keyboardFocus: !root\.boxOpen \? WlrKeyboardFocus\.None/);
    // Taking a screenshot of the screen, or another workspace, takes it away
    // at once; only closing it is a flight.
    assert.match(window, /else if \(Assistant\.shown \|\| Assistant\.capturing \|\| root\.covered\) \{\s*root\.hushed = true;\s*motion\.rest\(\);/);
    assert.match(window, /HyprlandFocusGrab/);
    assert.match(window, /Assistant.focusLost\(\)/);
    assert.doesNotMatch(window, /DragHandler|HoverHandler/);
    const bar = read("Bar/Modules/Assistant.qml");
    assert.match(bar, /onClicked: Assistant.toggleShown/);
    assert.match(bar, /Accessible.name: I18n.tr\("Ask Cybex"\)/);
});

test("the bar has still orbs, and the panel one living one that comes to rest", () => {
    const mark = read("Common/AssistantOrb.qml");
    const bar = read("Bar/Modules/Assistant.qml");
    for (const source of [mark, bar])
        assert.doesNotMatch(source, /FrameAnimation|ShaderEffect|Animation\.Infinite|Timer \{/);
    for (const state of ["ready", "listening", "thinking"]) {
        const name = `ask-${state}.png`;
        assert.ok(mark.includes(name));
        const image = fs.readFileSync(path.join(shellDir, "assets", name));
        assert.equal(image.readUInt32BE(16), image.readUInt32BE(20), name);
    }
    assert.match(bar, /AssistantOrb \{[^}]*followActivity: true/);
    assert.match(mark, /!followActivity \? AssistantOrb\.Ready/);
    assert.match(mark, /Assistant\.listening \? AssistantOrb\.Listening/);
    assert.match(mark, /Assistant\.transcribing \|\| \(Assistant\.busy && !Assistant\.waiting\) \? AssistantOrb\.Thinking/);
    const panel = read("Assistant/AssistantPanel.qml");
    assert.equal(panel.match(/AssistantLight \{/g).length, 1, "one orb for every view");
    assert.match(panel, /Assistant\.listening \? peaks\.peak : 0/);
    assert.match(panel, /enabled: Assistant\.listening && Dictation\.recording/);
    assert.match(panel, /mood: root\.talking \? \(Assistant\.transcribing \? "thinking" : "listening"\)/);
    const live = read("Assistant/AssistantLight.qml");
    assert.match(live, /orb\.advance\(seconds \* pace, mood === "listening" \? peak : 0\)/);
    assert.match(live, /AssistantOrb \{[^}]*visible: !orb\.glassActive/);
    // It moves only on screen, never with reduced motion unless it follows a
    // voice, and stops by itself when nothing goes on.
    assert.match(live, /moving: orb\.glassActive && live && awake && \(!Theme\.reducedMotion \|\| mood === "listening"\)/);
    assert.match(live, /if \(pace === 0\)\s*awake = false;/);
    // Every frame for a voice; half as many for the rest, as each one draws
    // the glass behind the panel again.
    assert.match(live, /FrameAnimation \{\s*running: root\.moving && root\.mood === "listening"/);
    assert.match(live, /interval: 33\s*repeat: true\s*running: root\.moving && root\.mood !== "listening"/);
    assert.ok(fs.statSync(path.join(shellDir, "Shaders/voice_orb.frag.qsb")).size > 0);
});

test("the bar preview, widget and drag image use the menubar orb only for the built-in assistant", () => {
    const icon = read("Settings/BarWidgetIcon.qml");
    assert.match(icon, /entry\?\.key === "assistant" \? orb : symbol/);
    assert.match(icon, /AssistantOrb \{[^}]*followActivity: true/);
    for (const [file, entry] of [["BarPreview", "widget.modelData"], ["WidgetPill", "root.entry"], ["ModulesPage", "page.dragMod"]]) {
        const widget = read(`Settings/${file}.qml`).match(/BarWidgetIcon \{[^}]*\}/)?.[0];
        assert.ok(widget?.includes(`entry: ${entry}`), file);
    }
});

test("the approval card never answers for the person", () => {
    const card = read("Assistant/AssistantApproval.qml");
    assert.ok(card.includes("Assistant.respond(approval.id, decision)"));
    for (const decision of ["allow", "always", "deny"])
        assert.match(card, new RegExp(`root\\.answer\\("${decision}"\\)`));
    assert.doesNotMatch(card, /Component\.onCompleted|Timer \{/, "no card answers itself");
    // A staged change is applied by the updater's own reviewed request.
    const extras = read("Assistant/AssistantExtras.qml");
    assert.match(extras, /onTriggered: Assistant\.reviewStagedChange\(\)/);
    assert.doesNotMatch(extras, /Updates\.apply\(\)/);
    assert.match(extras, /Updates\.deployment\.transaction === turn\.staged/);
    // Everything an app may reach is in view before Install.
    assert.match(card, /reach: \{\s*const list = permissions\.map\(/);
    assert.match(card, /accessibleName: root\.installing \? I18n\.format\("Install %1", \[root\.appName\]\)/);
});

test("the installation feature carries the service, the agents and the menubar", () => {
    const options = repo("nix/modules/default.nix");
    assert.match(options, /assistant = mkOption \{ type = types\.bool; default = true; \};/);
    const desktop = repo("nix/modules/desktop.nix");
    assert.match(desktop, /CYBEXOS_ASSISTANT = if cfg\.features\.assistant then "1" else "0";/);
    assert.match(desktop, /systemd\.user\.services\.cybexos-assistant = lib\.mkIf cfg\.features\.assistant \{/);
    assert.match(desktop, /ExecStart = "\$\{assistant\}\/bin\/cybexos-assistant serve";/);
    // The running system's packages through the stable profile link, and no
    // restart by activation: an app install must not end an answer.
    assert.match(desktop, /path = \[ sessionPath \];[^}]*restartIfChanged = false;\s*serviceConfig = \{\s*ExecStart = "\$\{assistant\}/);
    const applications = repo("nix/modules/applications.nix");
    // The agentic OS always carries an agent CLI: Codex everywhere, and Claude
    // Code whenever unfree packages are allowed (it is unfree). Both are the
    // makers' own release builds that Cybex OS pins (nix/packages).
    assert.match(applications, /inherit \(cfg\.apps\.agentTools\) codex claude-code;/);
    // Each command starts the account's own newer copy or the one the release ships.
    const agentTools = repo("nix/packages/agent-tools/default.nix");
    assert.match(agentTools, /shipped = callPackage \.\.\/codex \{\};/);
    assert.match(agentTools, /shipped = callPackage \.\.\/claude-code \{\};/);
    assert.match(applications, /# The agent CLIs are part of every installation\. Claude Code is unfree\.\s*codex\s*\]/);
    assert.match(applications, /lib\.optionals cfg\.features\.proprietary \[[^\]]*claude-code \]/,
        "Claude Code is unfree: it still needs the proprietary feature");
    assert.match(applications, /lib\.optionals cfg\.features\.assistant \[ assistant \]/);
    // The installer offers no switch for it: every installation includes it.
    assert.match(repo("installer/cybexos-install"), /the assistant is always\s*# included/);
    assert.match(repo("lifecycle/cybexos/cli.py"), /PASSTHROUGH = \('agent', 'assistant', 'backup', 'report', 'doctor', 'plugin', 'shell', 'theme'\)/);
    assert.match(read("Common/Settings.qml"), /readonly property bool assistantConfigured:\s*Quickshell\.env\("CYBEXOS_ASSISTANT"\) !== "0"/);
});

test("conversation history: day headings, time labels and live status", () => {
    const now = new Date(2026, 10, 1, 14, 32).getTime();
    const minutes = n => now - n * 60000;
    const days = n => now - n * 24 * 3600000;
    assert.equal(A.historyGroup(minutes(5), now), "today");
    assert.equal(A.historyGroup(days(1), now), "yesterday");
    assert.equal(A.historyGroup(days(4), now), "week");
    assert.equal(A.historyGroup(days(9), now), "older");
    assert.deepEqual(A.historyTime(now - 20000, now), { kind: "now", value: 0 });
    assert.deepEqual(A.historyTime(minutes(2), now), { kind: "minutes", value: 2 });
    assert.equal(A.historyTime(minutes(180), now).kind, "time");
    assert.equal(A.historyTime(days(1), now).kind, "yesterday");
    assert.equal(A.historyTime(days(3), now).kind, "weekday");
    assert.equal(A.historyTime(days(30), now).kind, "date");
    const rows = [{ id: "a", updatedAt: minutes(1) }, { id: "b", updatedAt: minutes(90) },
        { id: "c", updatedAt: days(3) }, { id: "d", updatedAt: days(40) }];
    assert.deepEqual(A.groupConversations(rows, now).map(group => [group.group, group.rows.map(row => row.id)]),
        [["today", ["a", "b"]], ["week", ["c"]], ["older", ["d"]]], "empty headings are left out");
    assert.deepEqual(A.groupConversations(rows, A.startOfDay(now, 0)), A.groupConversations(rows, now),
        "the start of today groups as the moment itself does");
    // History and Settings' change log group by Assistant.today, so the
    // clock's ticks do not rebuild their lists.
    assert.match(read("Assistant/AssistantHistory.qml"), /groupConversations\(Assistant\.historyRows, Assistant\.today\)/);
    assert.match(read("Settings/AssistantPage.qml"), /groupChanges\([\s\S]*?, Assistant\.today\)/);
    assert.match(read("Common/Assistant.qml"), /readonly property double today: AssistantHelpers\.startOfDay\(now, 0\)/);
    const row = { id: "a", status: "completed" };
    assert.equal(A.liveStatus(row, { conversation: "a", status: "waiting" }), "waiting");
    assert.equal(A.liveStatus(row, { conversation: "b", status: "running" }), "completed");
    assert.equal(A.liveStatus(row, { conversation: "a", status: "failed" }), "completed",
        "a finished turn is the list's own status");
    assert.equal(A.RECENT_LIMIT, 3);
    assert.equal(A.conversationText({ turns: [{ prompt: "Hi", text: "Hello.\n" },
        { prompt: "Again", status: "failed", error: "Signed out" }] }), "> Hi\n\nHello.\n\n> Again\n\nSigned out");
});

test("a click opens a new conversation unless the last one still needs the person", () => {
    assert.equal(A.opensLastConversation({}), false);
    assert.equal(A.opensLastConversation({ busy: true }), true, "a question running or waiting");
    assert.equal(A.opensLastConversation({ unread: true, hasReply: true }), true, "an answer not seen");
    assert.equal(A.opensLastConversation({ unread: true, hasReply: false }), false);
    const assistant = read("Common/Assistant.qml");
    assert.match(assistant, /function openFresh\(withFocus, placed\)[\s\S]*?AssistantHelpers.opensLastConversation[\s\S]*?startNew\(\);\s*openComposer\(withFocus, true\);/);
    assert.match(assistant, /function toggleComposer\(\) \{[\s\S]*?else\s*openFresh\(true\);\s*\}/);
    assert.match(assistant, /function ask\(text\) \{[\s\S]*?startNew\(\);/);
    const window = read("AssistantWindow.qml");
    // The question names the conversation it continues; "" starts a new one.
    assert.match(assistant, /conversation: continued,/);
    assert.match(assistant, /case "conversations\.updated":\s*adoptConversations\(params\.conversations \|\| \[\]\);/);
    // History is a box view, closed by a click elsewhere, with the keyboard for its search.
    assert.match(window, /readonly property bool showHistory: Assistant\.historyOpen/);
    assert.match(window, /showComposer \|\| showHistory \|\| showWorking \|\| showReply\)/);
    assert.match(window, /Assistant\.focusLost\(\);/);
    // Clearing asks first; deleting one offers Undo.
    const history = read("Assistant/AssistantHistory.qml");
    assert.match(read("Assistant/AssistantHead.qml"), /onClicked: Assistant\.confirmingClear = !Assistant\.confirmingClear/);
    assert.match(history, /objectName: "assistantClearHistory"[\s\S]*?onTriggered: Assistant\.clearHistory\(\)/);
    assert.match(history, /onTriggered: Assistant\.undoDelete\(\)/);
    // The panel's own line searches it, and Enter opens the first one found.
    const panel = read("Assistant/AssistantPanel.qml");
    assert.match(panel, /root\.shownView === "history" \? "search"/);
    assert.match(panel, /case "search":[\s\S]*?\.openFirst\(\);/);
    assert.match(read("Settings/AssistantPage.qml"), /settingKey: "assistantHistory"/);
    assert.match(repo("desktop/assistant/cybexos_assistant/history.py"), /RETENTION = \("month", "forever", "session"\)/);
});

test("the panel is one of the Control Center's family, with keyboard-only focus rings", () => {
    // 2026-12-28: John's design. One sheet of glass, its tiles, wells and rows
    // in the same corners and colours as the Control Center, Today and Notes.
    const panel = read("Assistant/AssistantPanel.qml");
    assert.match(panel, /radius: Theme\.controlPanelRadius\s*color: Theme\.popoutSurface/);
    assert.match(read("Assistant/AssistantTile.qml"), /radius: Theme\.controlTileRadius\s*color: Theme\.controlTile/);
    assert.match(read("Assistant/AssistantLine.qml"), /radius: Theme\.controlTileRadius\s*color: Theme\.controlWell/);
    for (const file of fs.readdirSync(path.join(shellDir, "Assistant")).filter(name => name.endsWith(".qml"))) {
        const source = read(`Assistant/${file}`);
        assert.doesNotMatch(source, /[rR]adius: Theme\.scaled\(/, `${file} takes its corner from Theme`);
        assert.doesNotMatch(source, /[rR]adius: (?:[2-9]|\d{2,})\b/, `${file} has no corner of its own`);
        assert.doesNotMatch(source, /Theme\.(?:cardFill|well|popBg)\b/, `${file} wears the panel's own surfaces`);
    }
    // A question's bubble points at the person.
    assert.match(read("Assistant/AssistantBubble.qml"), /radius: Theme\.controlTileRadius\n\s*bottomRightRadius: Theme\.assistantPointRadius/);
    assert.match(read("AssistantWindow.qml"), /FocusModalityObserver \{\}/);
    assert.match(read("Assistant/AssistantConversationRow.qml"),
        /color: root\.hovered \|\| root\.activeFocus && FocusModality\.keyboard \? Theme\.controlTileHover : "transparent"/);
});

test("background work is available at the clock, including replies and decisions", () => {
    const activity = read("Bar/LiveActivity.qml");
    for (const kind of ["assistant-wait", "assistant-busy", "assistant-ready"])
        assert.ok(activity.includes('kind: "' + kind + '"'));
    assert.match(activity, /kind: "assistant-busy",[^}]*orb: AssistantOrb\.Thinking,[^}]*pulse: false/);
    assert.match(activity, /kind: "assistant-ready",[^}]*orb: AssistantOrb\.Ready/);
    assert.match(activity, /kind: "assistant-wait",[^}]*glyph: "priority_high"/);
    assert.match(activity, /Assistant.toggleWork\(host.outputName\)/);
    const state = read("Common/Assistant.qml");
    assert.match(state, /unread = !workingOpen \|\| !here/);
    assert.match(state, /replyOpen = !unread/);
    assert.match(read("AssistantWindow.qml"), /showWorking: \(Assistant\.busy \|\| Assistant\.asking !== ""\) && Assistant\.workingOpen/);
});

test("the panel follows its workspace and yields to fullscreen windows", () => {
    for (const id of [0, -1, NaN, undefined, null, "2"])
        assert.equal(A.knownWorkspace(id), false, String(id));
    for (const id of [1, 7, -1337])
        assert.equal(A.knownWorkspace(id), true, String(id));
    assert.equal(A.onWorkspace(false, 2, 2), true);
    assert.equal(A.onWorkspace(false, 2, 3), false);
    assert.equal(A.onWorkspace(true, 2, 3), true, "on every workspace");
    assert.equal(A.onWorkspace(false, 0, 3), true, "not placed yet");
    assert.equal(A.onWorkspace(false, 2, 0), true, "no Hyprland to say");
    // Maximized (1) keeps the bar; full screen (2, 3) covers the display.
    for (const [ipc, covers] of [[null, false], [{}, false], [{ fullscreen: 0 }, false], [{ fullscreen: 1 }, false],
        [{ fullscreen: 2 }, true], [{ fullscreen: 3 }, true], [{ fullscreen: true }, true]])
        assert.equal(A.coversDisplay(ipc), covers, JSON.stringify(ipc));
    const tops = [{ workspace: { id: 1 }, lastIpcObject: { fullscreen: 1 } },
        { workspace: { id: 2 }, lastIpcObject: { fullscreen: 2 } }, { workspace: null, lastIpcObject: { fullscreen: 2 } }];
    assert.equal(A.fullscreenOn(tops, 1), false);
    assert.equal(A.fullscreenOn(tops, 2), true);
    assert.equal(A.fullscreenOn(tops, 0), false);
    assert.equal(A.fullscreenOn(null, 2), false);
    const assistant = read("Common/Assistant.qml");
    assert.match(assistant, /property int workspace: 0/);
    assert.match(assistant, /workspace = DesktopWorkspaces.activeWorkspaceId\(output\)/);
    assert.match(assistant, /here: workspaceVisible && \(!fullscreenHere \|\| overFullscreen\)/);
    assert.match(assistant, /present: shown && here/);
    assert.match(assistant, /overFullscreen = fullscreenHere/);
    assert.match(read("shell.qml"), /wanted: Assistant.shown/);
});
