// How one answer reads around the assistant's box: the streamed lines in the working
// box, drafts kept per conversation, Try again and Edit, the lost-context
// notice and a widget already on the bar (Common/AssistantTurnViews.js and the
// QML that uses it). tests/assistant-reply-views.py drives the same in the
// real shell.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir, load } = require("./shell.cjs");

const V = load("AssistantTurnViews.js");
const read = relative => fs.readFileSync(path.join(shellDir, relative), "utf8");

test("the streaming answer shows as plain lines, without half-written Markdown", () => {
    assert.equal(V.streamTail(""), "");
    assert.equal(V.streamTail(null), "");
    assert.equal(V.streamTail("## Wi-Fi\n\nThe **signal** is `strong`."), "Wi-Fi\n\nThe signal is strong.");
    assert.equal(V.streamTail("- one\n* two\n+ three"), "• one\n• two\n• three");
    assert.equal(V.streamTail("> quoted\n\n\n\nafter"), "quoted\n\nafter");
    assert.equal(V.streamTail("See [the guide](https://example.org/x) and [half](https://exa"),
        "See the guide and half");
    assert.equal(V.streamTail("```sh\nnmcli radio wifi\n```\n---\ndone"), "nmcli radio wifi\n\ndone");
    // A bold marker still open while it streams does not show.
    assert.equal(V.streamTail("This is **impor"), "This is impor");
    assert.equal(V.streamTail("\n\n  \nfirst"), "first");
});

test("a long streaming answer keeps only its end, cut at a line with an ellipsis", () => {
    const lines = Array.from({ length: 80 }, (_, i) => "Line number " + i + " of the answer.");
    const tail = V.streamTail(lines.join("\n"));
    assert.ok(tail.startsWith("…Line number "), tail.slice(0, 30));
    assert.ok(tail.endsWith("Line number 79 of the answer."));
    assert.ok(tail.length <= V.STREAM_TAIL + 1);
    // Without a line break near the cut, it starts at a word.
    const words = Array.from({ length: 200 }, (_, i) => "word" + i).join(" ");
    const cut = V.streamTail(words, 50);
    assert.match(cut, /^…word\d+ /);
    assert.ok(cut.endsWith("word199"));
});

test("drafts are kept per conversation and an empty one leaves no entry", () => {
    let drafts = V.storeDraft({}, "", "A new question");
    drafts = V.storeDraft(drafts, "c-1", "Half a thought");
    assert.deepEqual(drafts, { "": "A new question", "c-1": "Half a thought" });
    assert.equal(V.draftFor(drafts, "c-1"), "Half a thought");
    assert.equal(V.draftFor(drafts, ""), "A new question");
    assert.equal(V.draftFor(drafts, "c-2"), "");
    assert.equal(V.draftFor(undefined, "c-2"), "");
    // Sent (or emptied), the conversation keeps nothing.
    drafts = V.storeDraft(drafts, "c-1", "  ");
    assert.deepEqual(drafts, { "": "A new question" });
    // The input is not changed.
    const before = { "c-3": "x" };
    V.storeDraft(before, "c-4", "y");
    assert.deepEqual(before, { "c-3": "x" });
});

test("only the newest drafts are kept", () => {
    let drafts = {};
    for (let i = 0; i < V.MAX_DRAFTS + 5; i++)
        drafts = V.storeDraft(drafts, "c-" + i, "draft " + i);
    const keys = Object.keys(drafts);
    assert.equal(keys.length, V.MAX_DRAFTS);
    assert.equal(keys[0], "c-5");
    // Left again, an old one becomes the newest.
    drafts = V.storeDraft(drafts, "c-5", "again");
    assert.equal(Object.keys(drafts).pop(), "c-5");
});

test("Try again is offered for a failed or stopped question, not a routine's", () => {
    assert.equal(V.retryable(null), false);
    assert.equal(V.retryable({ status: "failed", prompt: "Connect my printer" }), true);
    assert.equal(V.retryable({ status: "stopped", prompt: "Clean up" }), true);
    assert.equal(V.retryable({ status: "completed", prompt: "Clean up" }), false);
    assert.equal(V.retryable({ status: "running", prompt: "Clean up" }), false);
    assert.equal(V.retryable({ status: "failed", prompt: "  " }), false);
    assert.equal(V.retryable({ status: "failed", prompt: "Check", routine: { id: "r-1" } }), false);
});

test("a missing contextLost means nothing was lost", () => {
    assert.equal(V.contextLost(null), false);
    assert.equal(V.contextLost({}), false);
    assert.equal(V.contextLost({ contextLost: "yes" }), false);
    assert.equal(V.contextLost({ contextLost: true }), true);
});

test("a widget added from the reply, Settings or the command line is on the bar", () => {
    assert.equal(V.widgetOnBar("personal.cputemp", [], []), false);
    assert.equal(V.widgetOnBar("personal.cputemp", ["personal.cputemp"], []), true);
    assert.equal(V.widgetOnBar("personal.cputemp", undefined, ["personal.cputemp"]), true);
});

test("the panel streams the answer under its steps, a few lines at most", () => {
    const working = read("Assistant/AssistantWorking.qml");
    assert.match(working, /objectName: "assistantStream"/);
    assert.match(working, /AssistantTurnViews\.streamTail\(root\.turn\.text/);
    assert.match(working, /cap: 5 \* lines\.lineSpacing/);
    assert.match(working, /height: visible \? Math\.min\(streamText\.implicitHeight, cap\) : 0/);
    assert.match(working, /textFormat: Text\.PlainText/);
    // The service writes a step down as it starts: the last one is at hand.
    assert.match(working, /return thinking \|\| Assistant\.waiting \? steps : steps\.slice\(0, -1\);/);
    // A refused question asked alongside comes back to that field only:
    // its words when the field is empty, and its chips first.
    const line = read("Assistant/AssistantLine.qml");
    assert.match(line, /function onAsideDraftChanged\(\)/);
    const assistant = read("Common/Assistant.qml");
    assert.match(assistant, /function returnAside\(prompt, chips\) \{\s*if \(asideDraft\.trim\(\) === ""\)\s*asideDraft = prompt;/);
    assert.match(assistant, /if \(aside\) \{\s*root\.returnAside\(prompt, sent\);/);
    // A question on its way shows at once: the panel never closes in between.
    assert.match(assistant, /if \(!wasBusy\)\s*asking = prompt;/);
    assert.match(assistant, /onConnectedChanged: if \(!connected\) asking = ""/);
});

test("the one line keeps each draft where it belongs", () => {
    const line = read("Assistant/AssistantLine.qml");
    // What it holds follows its use; hiding or changing use empties nothing.
    assert.match(line, /onUseChanged: sync\(\)/);
    assert.match(line, /if \(!syncing\)\n\s+root\.keep\(text\);/);
    assert.match(line, /input\.syncing = true;\s*input\.text = words;/);
    // Every paste key attaches a picture: Ctrl+V, and Shift+Insert, which
    // Super+V sends.
    assert.match(line, /else if \(event\.matches\(StandardKey\.Paste\) && root\.use === "ask"\) \{[^}]*Assistant\.pasteImage\(\);/);
    assert.doesNotMatch(line, /Qt\.Key_V/);
    assert.match(line, /Assistant\.toggleScreen\(\)/);
    // It stands at the panel's foot, whatever grows above it.
    const panel = read("Assistant/AssistantPanel.qml");
    assert.equal(panel.match(/AssistantLine \{/g).length, 1);
    assert.match(panel, /id: line\s*x: root\.inset\s*y: root\.height - root\.inset - height/);
    assert.match(panel, /if \(root\.shownView === "reply"\)\s*Assistant\.followReply\(\);\s*Assistant\.attachUrls\(drop\.urls\);/);
});

test("an answer offers its steps, Try again, the question, and says what it lost", () => {
    const exchange = read("Assistant/AssistantExchange.qml");
    assert.match(exchange, /objectName: root\.live \? "assistantRetry" : "assistantConversationRetry"/);
    assert.match(exchange, /objectName: root\.live \? "assistantEditQuestion" : "assistantConversationEdit"/);
    assert.match(exchange, /objectName: "assistantStepsToggle"[^]*?onTriggered: root\.stepsRequested\(root\.turn\)/);
    assert.match(exchange, /visible: root\.contextLost/);
    assert.match(exchange, /I lost track of our earlier messages, so I answered this one on its own\./);
    // Copy and Speak only for an answer there is; only the newest one,
    // failed or stopped, is offered again.
    assert.match(exchange, /canCopy: !failed && !confirmsInstall && answer !== ""/);
    assert.match(exchange, /canSpeak: latest && Assistant\.speechAvailable && canCopy/);
    assert.match(exchange, /canRetry: latest && !failed && AssistantTurnViews\.retryable\(turn\)/);
    // Too many for one line, they wrap beside the steps.
    assert.match(exchange, /Flow \{\s*id: row\s*width: parent\.width - \(stepsButton\.visible/);
    const failure = read("Assistant/AssistantFailure.qml");
    assert.match(failure, /visible: root\.latest/);
    for (const source of [exchange, failure])
        assert.match(source, /I18n\.tr\("Ask the same question again, with the same model\. Attached images are not sent again\."\)/);
    // The answer that just came and a conversation from the list ask and
    // edit each their own.
    const reply = read("Assistant/AssistantReply.qml"), thread = read("Assistant/AssistantThread.qml");
    assert.match(reply, /onRetried: Assistant\.retry\(\)/);
    assert.match(thread, /onRetried: Assistant\.retry\(modelData\)/);
    assert.match(thread, /Assistant\.editQuestion\(modelData\);/);
    assert.match(thread, /latest: index === 0/);
    const extras = read("Assistant/AssistantExtras.qml");
    assert.match(extras, /objectName: "assistantWidgetOnBar"/);
    assert.match(extras, /UserPlugins\.enabledWidgets/);
});

test("Assistant keeps a draft per conversation and clears only what was sent", () => {
    const source = read("Common/Assistant.qml");
    const switched = /onContinuingChanged: \{[^]*?\n    \}\n/.exec(source)[0];
    assert.match(switched, /storeDraft\(drafts, draftKey, draft\)[^]*draftFor\(drafts, continuing\)/);
    // Words from elsewhere (alongside, Ask Cybex) leave the draft alone; Try
    // again says so itself, never by comparing words.
    assert.match(source, /fromDraft: !aside && \(text === undefined \|\| prompt === draft\.trim\(\)\)/);
    assert.match(source, /const fromDraft = how\.fromDraft === true && !standalone;/);
    assert.match(source, /if \(fromDraft\)\n\s+draft = "";/);
    // A stopped question goes back to its own conversation's field.
    assert.match(source, /setDraftFor\(next\.conversation \|\| "", next\.prompt \|\| ""\)/);
    // Try again asks the same words in the same conversation.
    assert.match(source, /function retry\(shown\) \{[^]*?followReply\(\);[^]*?startTurn\(String\(last\.prompt\)\.trim\(\), \{ again: again \}\);/);
    assert.doesNotMatch(/function retry\(shown\) \{[^]*?\n    \}\n/.exec(source)[0], /send\(|agentOverride/,
        "Try again neither guesses its source from the words nor changes the picker");
    // An answer of the conversation the composer shows is asked again there,
    // never in a new one, and Edit puts its own question in the field.
    assert.match(source, /const last = shown \|\| turn;\n\s*if \(busy \|\| !AssistantTurnViews\.retryable\(last\) \|\| \(shown && continuing === ""\)\)/);
    assert.match(source, /if \(!shown && \(last\.conversation \|\| ""\) !== ""\)\n\s*followReply\(\);/);
    assert.match(source, /function editQuestion\(shown\) \{[^}]*const last = shown \|\| turn;[^]*?draft = last\.prompt;/);
});

test("what goes with a question shows in the line that asks it", () => {
    const chips = read("Assistant/AssistantAttachments.qml");
    assert.match(chips, /objectName: "assistantScreenChip"/);
    assert.match(chips, /objectName: "assistantAttachment_" \+ modelData\.id/);
    assert.match(chips, /onRemoved: Assistant\.detachScreen\(\)/);
    assert.match(chips, /property var remove: id => Assistant\.removeAttachment\(id\)/);
    assert.match(chips, /onRemoved: root\.remove\(modelData\.id\)/);
    // Its height counts in the line's, and the line's in the panel's room.
    assert.match(read("Assistant/AssistantLine.qml"), /chips\.visible \? chips\.height \+ Theme\.scaled\(7\) : 0/);
    assert.match(read("Assistant/AssistantPanel.qml"), /readonly property real chrome:[^]*?line\.visible \? line\.height \+ gap : 0/);
    // Each image still says whether it is a desktop screenshot when it is sent.
    assert.match(read("Common/Assistant.qml"),
        /item\.kind === "image" \? \{ screenshot: item\.screenshot === true \} : \{\}/);
});

test("each draft keeps its own chips and screenshot, and an empty one leaves no entry", () => {
    const shot = { attachments: [{ id: "a1", kind: "image", path: "/run/x/drop-1.png" }],
        screenPath: "/run/x/screen-1.png", screenOutput: "DP-1" };
    let parked = V.parkExtras({}, "c-1", shot);
    parked = V.parkExtras(parked, "", { attachments: [{ id: "a2", kind: "file", path: "/home/me/notes.txt" }],
        screenPath: "", screenOutput: "" });
    assert.deepEqual(Object.keys(parked), ["c-1", ""]);
    assert.deepEqual(V.extrasFor(parked, "c-1"), shot);
    assert.equal(V.extrasFor(parked, "").attachments[0].id, "a2");
    assert.deepEqual(V.extrasFor(parked, "c-2"), { attachments: [], screenPath: "", screenOutput: "" });
    assert.deepEqual(V.extrasFor(undefined, "c-2").attachments, []);
    // Taken into view (or emptied), the draft keeps nothing parked.
    parked = V.parkExtras(parked, "c-1", null);
    assert.deepEqual(Object.keys(parked), [""]);
    assert.deepEqual(Object.keys(V.parkExtras(parked, "", { attachments: [], screenPath: "" })), []);
    // Copies: changing what comes back changes nothing stored.
    const before = V.parkExtras({}, "c-3", shot);
    V.extrasFor(before, "c-3").attachments.push({ id: "a9" });
    assert.equal(before["c-3"].attachments.length, 1);
    assert.equal(shot.attachments.length, 1);
});

test("a refused question's chips go back first, one window and selection, within the limit", () => {
    const sent = [{ id: "a1", kind: "window", label: "Files · Downloads" }, { id: "a2", kind: "image", path: "/s/1.png" }];
    const present = [{ id: "a3", kind: "window", label: "Terminal" }, { id: "a4", kind: "file", path: "/f" },
        { id: "a5", kind: "image", path: "/s/2.png" }, { id: "a2", kind: "image", path: "/s/1.png" }];
    const back = V.returnAttachments(present, sent, 3);
    assert.deepEqual(back.attachments.map(item => item.id), ["a1", "a2", "a4"]);
    assert.deepEqual(back.dropped.map(item => item.id), ["a3", "a5"], "the overflow's images are deleted");
    assert.deepEqual(V.returnAttachments([], sent, 6).attachments, sent);
    assert.deepEqual(V.returnAttachments(undefined, [], 6), { attachments: [], dropped: [] });
});

test("Try again asks with what the answer was first asked with, not the picker's choice now", () => {
    const picker = { agent: "codex", model: "gpt-x", effort: "high", fast: true };
    const recorded = { agent: "claude", model: "opus", effort: "low", fast: false };
    assert.deepEqual(V.askedWith({ agent: "claude" }, recorded, picker), recorded);
    // The service's own report wins when it has one.
    assert.deepEqual(V.askedWith({ agent: "claude", model: "sonnet", effort: "", fast: false }, recorded, picker),
        { agent: "claude", model: "sonnet", effort: "", fast: false });
    // An answer from before this shell started: its agent, else the picker's.
    assert.deepEqual(V.askedWith({ agent: "claude" }, undefined, picker),
        { agent: "claude", model: "gpt-x", effort: "high", fast: true });
    // Reported as null, it was the agent's own default: that, not the picker.
    assert.deepEqual(V.askedWith({ agent: "claude", model: null, effort: null, fast: false }, recorded, picker),
        { agent: "claude", model: "", effort: "", fast: false });
    assert.deepEqual(V.askedWith({ agent: "codex", model: null, effort: "low", fast: null }, undefined, picker),
        { agent: "codex", model: "", effort: "low", fast: null });
    // A stored conversation's answer says it the same way (turns[].model,
    // .effort, .fast); one stored before that falls back.
    const stored = { id: "t-1", agent: "claude", prompt: "Hi", status: "failed", model: "opus", effort: null, fast: true };
    assert.deepEqual(V.askedWith(stored, undefined, picker), { agent: "claude", model: "opus", effort: "", fast: true });
    assert.deepEqual(V.askedWith({ id: "t-0", agent: "claude", prompt: "Hi", status: "failed" }, undefined, picker),
        { agent: "claude", model: "gpt-x", effort: "high", fast: true });
    let asked = {};
    for (let i = 0; i < V.MAX_ASKED + 3; i++)
        asked = V.noteAsked(asked, "t-" + i, recorded);
    assert.equal(Object.keys(asked).length, V.MAX_ASKED);
    assert.equal(Object.keys(asked)[0], "t-3");
    assert.deepEqual(asked["t-5"], recorded);
    assert.deepEqual(V.noteAsked({}, "", recorded), {});
});

test("chips, the screenshot and copies stay with the draft they were added to", () => {
    const source = read("Common/Assistant.qml");
    const switched = /onContinuingChanged: \{[^]*?\n    \}\n/.exec(source)[0];
    assert.match(switched, /parkExtras\(parkedExtras, draftKey, \{ attachments: attachments,\s*screenPath: screenAttached \? screenPath : "", screenOutput: screenOutput \}\)/);
    assert.match(switched, /const extras = AssistantTurnViews\.extrasFor\(parkedExtras, continuing\);/);
    assert.match(switched, /attachments = extras\.attachments;[^]*screenAttached = extras\.screenPath !== "";/);
    // A copy, a paste or a capture that finishes later lands in its own draft.
    assert.match(source, /function imageCopied\(copy, ok\) \{\s*const owner = imageOwner\(copy\);/);
    assert.match(source, /setAttachmentsOf\(owner, list\.map\(/);
    assert.match(source, /capture\.owner = draftKey;\s*captureDelay\.restart\(\);/);
    assert.match(source, /if \(code === 0 && capture\.owner !== root\.draftKey\) \{[^]*?parkExtras\(root\.parkedExtras, capture\.owner, extras\)/);
    assert.match(source, /imagePaste\.owner = draftKey;/);
    // A refused question's chips go back to the draft it was asked from.
    assert.match(source, /const owner = gone \? "" : continued;[^]*?if \(carries && sent\.length > 0\) \{\s*const back = AssistantTurnViews\.returnAttachments\(root\.attachmentsOf\(owner\), sent,/);
    assert.match(source, /root\.setAttachmentsOf\(owner, back\.attachments\);/);
    assert.doesNotMatch(source, /root\.attachments = sent;/, "never into whichever draft is in view");
    // A deleted conversation's chips go with it.
    assert.match(source, /root\.discardExtras\(id\);/);
});

test("only the draft's own question carries what is attached", () => {
    const source = read("Common/Assistant.qml");
    assert.match(source, /const carries = !aside && !again && !standalone;/);
    // Besides the focused window's chip, taken afresh for a standalone one.
    // Asked alongside, what Ask Cybex attached to the working box's field.
    assert.match(source, /const sent = carries \? attachments : aside \? asideAttachments : fresh !== null \? \[fresh\] : \[\];/);
    assert.match(source, /if \(carries\) \{\s*screenAttached = false;\s*screenPath = "";\s*attachments = \[\];\s*\}/);
    // Dropped on him while he works: it waits for the next question there,
    // and says so only when it took the drop.
    assert.match(source, /if \(working && owner === busyConversation && chips\.length === paths\.length\)\s*notice = I18n\.tr\("Attached to your next question in this conversation\."\);/);
});

test("a paste holds Send once it is a picture, a send before that waits, and a copy's last lines are read first", () => {
    const source = read("Common/Assistant.qml");
    // Plain text never disables Send: only a picture's own chip holds it.
    assert.match(source, /readonly property bool attachmentsPending: attachments\.some\(item => item\.status === "pending"\)\n/);
    assert.doesNotMatch(source, /attachmentsPending:[^\n]*\n\s*\|\| \(imagePaste\.running/);
    // A question sent while the clipboard is still asked waits for its answer,
    // then goes through startTurn again: with the picture's chip (and waits
    // for it) or without, if its draft and words are still there.
    const start = /function startTurn\(prompt, how\) \{[^]*?\n    \}\n/.exec(source)[0];
    assert.match(start, /if \(carries && imagePaste\.running && imagePaste\.owner === draftKey && !imagePaste\.announced\) \{\s*heldSend = \{ prompt: prompt, how: how, owner: draftKey \};\s*return;\s*\}\s*heldSend = null;\s*\/\/ An image still being copied[^]*?if \(carries && !attachmentsReady\)/);
    assert.match(source, /function pasteSettled\(\) \{\s*const held = heldSend;\s*heldSend = null;\s*if \(!held \|\| held\.owner !== draftKey \|\| \(held\.how\.fromDraft && draft\.trim\(\) !== held\.prompt\)\)\s*return;\s*startTurn\(held\.prompt, held\.how\);/);
    assert.match(source, /imagePaste\.owner = draftKey;\s*imagePaste\.announced = false;\s*imagePaste\.running = true;/);
    assert.match(source, /function pasteImage\(\) \{\s*if \(imagePaste\.running\)\s*return;/);
    assert.match(source, /if \(line\.trim\(\) === "image"\) \{\s*root\.attach\([^]*?imagePaste\.owner\);\s*imagePaste\.announced = true;\s*root\.pasteSettled\(\);/);
    assert.match(source, /else if \(line\.trim\(\) === "pasted"\) \{\s*root\.imageCopied\(imagePaste\.target, true\);/);
    assert.match(source, /const target = imagePaste\.target;\s*Qt\.callLater\(\(\) => \{\s*root\.imageCopied\(target, false\);\s*root\.pasteSettled\(\);\s*\}\);/);
    const copy = /id: imageCopy[^]*?\n    \}\n/.exec(source)[0];
    assert.match(copy, /onExited: \{[^]*?const done = batch;\s*batch = \[\];\s*Qt\.callLater\(\(\) => \{\s*for \(const copy of done\)\s*root\.imageCopied\(copy\.to, false\);\s*root\.copyNextImages\(\);/);
    // The paste script: a picture announced, then written, and none half there.
    const fragments = /id: imagePaste[\s\S]*?command: \["sh", "-c", ((?:'[^']*'\s*\+?\s*)+), "sh"/.exec(source)[1];
    const script = [...fragments.matchAll(/'([^']*)'/g)].map(match => match[1]).join("");
    assert.match(script, /grep -qx "image\/png" \|\| exit 3; echo image; /);
    assert.match(script, /then echo pasted; else rm -f -- "\$2"; exit 1; fi$/);
});

test("the notice stays by the line, outside what scrolls", () => {
    const panel = read("Assistant/AssistantPanel.qml");
    assert.match(panel, /id: notice\s*objectName: "assistantNotice"/);
    assert.match(panel, /readonly property real chrome:[^]*?notice\.visible \? notice\.height \+ gap : 0/);
    for (const file of ["AssistantReply", "AssistantThread", "AssistantExchange", "AssistantScroller"])
        assert.doesNotMatch(read(`Assistant/${file}.qml`), /Assistant\.notice/, file);
});

test("a chip keeps room for Remove and its spinner turns", () => {
    const chips = read("Assistant/AssistantAttachments.qml");
    assert.match(chips, /readonly property real fixed: Theme\.scaled\(7\) \+ mark\.width \+ row\.spacing \+ cross\.width/);
    assert.match(chips, /readonly property real textRoom: Math\.max\(0, root\.width - fixed\)/);
    assert.match(chips, /RotationAnimator on rotation \{\s*running: chip\.pending && root\.visible && !Theme\.reducedMotion/);
});

test("asked alongside, the conversation in view stays, and the reply answers in its own", () => {
    const source = read("Common/Assistant.qml");
    const start = /function startTurn\(prompt, how\) \{[^]*?\n    \}\n/.exec(source)[0];
    // A question of its own goes in a new conversation without leaving the
    // one in view (whose draft and chips stay where they are).
    assert.match(start, /const continued = aside \|\| standalone \? "" : continuing;/);
    assert.doesNotMatch(start, /if \(aside\) \{\s*continuing = "";/);
    // The reply on screen is always its own conversation's field, as a drop
    // on him while it is open.
    assert.match(source, /onReplyOpenChanged: \{\s*if \(replyOpen && !composing && !historyOpen\)\s*followReply\(\);\s*\}/);
    const drop = /function attachUrls\(urls\) \{[^]*?\n    \}\n/.exec(source)[0];
    assert.match(drop, /if \(replyOpen && !composing && !historyOpen\)\s*followReply\(\);/);
});

test("Ask Cybex and the system check go on their own, leaving the new question's draft as it is", () => {
    const source = read("Common/Assistant.qml");
    assert.match(source, /function ask\(text\) \{[^]*?startTurn\(String\(text === undefined \? "" : text\)\.trim\(\), \{ standalone: true \}\);/);
    assert.match(source, /function checkSystem\(\) \{[^]*?startNew\(\);\s*startTurn\(systemCheckQuestion, \{ standalone: true \}\);/);
    assert.match(source, /const standalone = how\.standalone === true;/);
    // The launcher's Ask Cybex is ask().
    assert.match(read("Common/LauncherProviders.qml"), /if \(handoff\.mode === "send"\) \{[^}]*Assistant\.ask\(handoff\.text\);/);
    // A new conversation keeps that draft's chips and copies; only the
    // focused window's chip is taken afresh.
    const fresh = /function startNew\(\) \{[^]*?\n    \}\n/.exec(source)[0];
    assert.doesNotMatch(fresh, /clearAttachments\(\)/);
    assert.match(fresh, /attachments = attachments\.filter\(item => item\.kind !== "window"\);[^]*?attachWindow\(\);/);
});

test("a refused question gives back only what its draft lacks now", () => {
    const source = read("Common/Assistant.qml");
    const start = /function startTurn\(prompt, how\) \{[^]*?\n    \}\n/.exec(source)[0];
    // Newer words in that draft stay, also for a conversation gone meanwhile.
    // Lost, the words don't join the other question's chips; it says why.
    assert.match(start, /if \(!again && !lost && root\.draftOf\(owner\)\.trim\(\) === ""\)\s*root\.setDraftFor\(owner, prompt\);\s*if \(lost\)\s*root\.notice = /);
    // The working box stays while the assistant works on the conversation in view.
    assert.match(start, /if \(!root\.busy \|\| \(root\.continuing !== "" && root\.continuing !== root\.busyConversation\)\)\s*root\.composing = true;/);
    assert.doesNotMatch(start, /fromDraft \|\| present\.trim\(\)/);
    // The screenshot goes back to its draft unless the service turned it
    // down itself, or its conversation is gone and the new question's draft
    // holds something else (lost); never deleted for a refusal of something else.
    assert.match(start, /const lost = gone && root\.draftHolds\(""\);/);
    assert.match(start, /const badShot = error\.code === -32602 && \/screenshot\/i\.test\(error\.message \|\| ""\);\s*if \(shot !== "" && \(badShot \|\| lost\)\)\s*Quickshell\.execDetached\(\["rm", "-f", "--", shot\]\);\s*else if \(shot !== ""\)\s*root\.giveScreenBack\(owner, shot, shotOutput\);/);
    // Lost, its images go; else only a draft's own chips come back.
    assert.match(start, /if \(lost\) \{[^]*?\} else if \(carries && sent\.length > 0\) \{/);
    // The focused window's chip never counts as the person's own.
    const holds = /function draftHolds\(id\) \{[^]*?\n    \}\n/.exec(source)[0];
    assert.match(holds, /attachmentsOf\(key\)\.some\(item => item\.kind !== "window"\)/);
    // A standalone question takes that window's chip afresh, nothing else.
    assert.match(start, /const fresh = standalone && Settings\.assistantWindowContext \? windowChip\(\) : null;\s*const sent = carries \? attachments : aside \? asideAttachments : fresh !== null \? \[fresh\] : \[\];/);
    const back = /function giveScreenBack\(key, path, output\) \{[^]*?\n    \}\n/.exec(source)[0];
    // One taken there meanwhile wins; the returned one goes.
    assert.match(back, /if \(key === draftKey\) \{\s*if \(screenAttached && screenPath !== ""\) \{\s*Quickshell\.execDetached\(\["rm", "-f", "--", path\]\);\s*return;\s*\}\s*screenPath = path;\s*screenOutput = output;\s*screenAttached = true;/);
    assert.match(back, /if \(extras\.screenPath !== ""\) \{\s*Quickshell\.execDetached\(\["rm", "-f", "--", path\]\);\s*return;\s*\}\s*extras\.screenPath = path;[^]*?parkExtras\(parkedExtras, key, extras\)/);
});

test("a drop while he works waits with the conversation at work, its sizes only there", () => {
    const source = read("Common/Assistant.qml");
    const drop = /function attachUrls\(urls\) \{[^]*?\n    \}\n/.exec(source)[0];
    assert.match(drop, /const owner = working && busyConversation !== "" && !turn\.routine \? busyConversation : draftKey;/);
    assert.match(drop, /id = attach\(\{ kind: "image", label: name, path: copy, status: "pending" \}, owner\);/);
    assert.match(drop, /id = attach\(\{ kind: "file", label: name, path: path \}, owner\);/);
    assert.match(drop, /fileSizes\.owner = owner;\s*fileSizes\.chips = chips;/);
    const sizes = /id: fileSizes[^]*?\n    \}\n/.exec(source)[0];
    // By the chips the drop made, in its own draft; never by name elsewhere.
    assert.match(sizes, /const ids = fileSizes\.chips\.filter\(chip => chip\.path === path\)\.map\(chip => chip\.id\);/);
    assert.match(sizes, /root\.setAttachmentsOf\(fileSizes\.owner, root\.attachmentsOf\(fileSizes\.owner\)\.map\(/);
    assert.doesNotMatch(sizes, /item\.label ===|Object\.keys\(root\.parkedExtras\)/);
});

test("a conversation gone from the history takes its parked chips with it", () => {
    const source = read("Common/Assistant.qml");
    const adopt = /function adoptConversations\(rows\) \{[^]*?\n    \}\n/.exec(source)[0];
    assert.match(adopt, /const kept = \[draftKey, turn \? turn\.conversation \|\| "" : "", side \? side\.conversation \|\| "" : ""\];/);
    assert.match(adopt, /for \(const key of Object\.keys\(parkedExtras\)\) \{\s*if \(key !== "" && kept\.indexOf\(key\) === -1 && !rows\.some\(row => row\.id === key\)\)\s*discardExtras\(key\);/);
});

test("steps and the model open in one tray over the line, which takes its room from the answer", () => {
    const panel = read("Assistant/AssistantPanel.qml");
    assert.match(panel, /ControlTray \{\s*id: trays/);
    assert.match(panel, /\{ name: "model", content: picker \},\s*\{ name: "steps", content: stepsList \}/);
    assert.match(panel, /restingBody: Math\.max\(0, Math\.min\(natural, room - chrome - trays\.full\)\)/);
    // Another view starts without one, and Esc closes it before the panel.
    assert.match(panel, /onViewChanged: \{[^}]*tray = "";/);
    assert.match(panel, /function backOut\(\) \{\s*if \(tray !== ""\) \{\s*tray = "";\s*return;/);
    // A long list scrolls in it.
    assert.match(read("Assistant/AssistantSteps.qml"), /implicitHeight: Math\.min\(list\.implicitHeight, most\)/);
});

test("Ask Cybex's question goes after the words a field holds, once", () => {
    assert.equal(V.withQuestion("", "Why did this happen?"), "Why did this happen?");
    assert.equal(V.withQuestion("  \n", "Why did this happen?"), "Why did this happen?");
    assert.equal(V.withQuestion("My own words \n", "Why did this happen?"), "My own words\n\nWhy did this happen?");
    assert.equal(V.withQuestion("My own words\n\nWhy did this happen?", "Why did this happen?"),
        "My own words\n\nWhy did this happen?");
    assert.equal(V.withQuestion("Why did this happen?", "Why did this happen?"), "Why did this happen?");
    assert.equal(V.withQuestion("Kept", "  "), "Kept");
});

test("the same thing asked about twice is attached once", () => {
    const list = [{ id: "a1", kind: "text", label: "Disk full", text: "Disk full" }];
    assert.equal(V.holdsSame(list, { kind: "text", label: "Disk full", text: "Disk full" }), true);
    assert.equal(V.holdsSame(list, { kind: "text", label: "Disk full", text: "Other" }), false);
    assert.equal(V.holdsSame([], { kind: "text", label: "x" }), false);
    assert.equal(V.holdsSame(list, null), false);
});
