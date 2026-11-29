// How one answer reads around Whiz's box: the streamed lines in the working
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

test("the working box streams the answer under the step, inside its room", () => {
    const working = read("Assistant/AssistantWorking.qml");
    assert.match(working, /objectName: "assistantStream"/);
    assert.match(working, /AssistantTurnViews\.streamTail\(root\.turn\.text/);
    // A few lines at most, and a share of the room the box has.
    assert.match(working, /cap: Math\.max\(lineHeight \* 2, Math\.min\(lineHeight \* 5, root\.room \* 0\.3\)\)/);
    assert.match(working, /height: visible \? Math\.min\(streamText\.implicitHeight, cap\) : 0/);
    assert.match(working, /textFormat: Text\.PlainText/);
    // A refused question asked alongside comes back to that field only.
    assert.match(working, /function onAsideReturned\(text\)/);
    assert.match(working, /Assistant\.send\(text, true\)/);
    assert.doesNotMatch(working, /function onDraftChanged/);
});

test("the reply keeps its draft, offers steps, Try again, Edit, attachments and the lost-context notice", () => {
    const reply = read("Assistant/AssistantReply.qml");
    // Hiding no longer empties the field: it is the conversation's draft.
    assert.doesNotMatch(reply, /replyInput\.text = ""/);
    assert.match(reply, /Component\.onCompleted: text = Assistant\.draft/);
    assert.match(reply, /if \(!syncing\)\n\s+Assistant\.draft = text;/);
    assert.match(reply, /AssistantSteps \{[^}]*steps: root\.steps/);
    assert.match(reply, /objectName: "assistantRetry"[^]*Assistant\.retry\(\)/);
    assert.match(reply, /objectName: "assistantEditQuestion"/);
    assert.match(reply, /AssistantAttachments \{/);
    assert.match(reply, /Assistant\.pasteImage\(\)/);
    assert.match(reply, /Assistant\.toggleScreen\(\)/);
    assert.match(reply, /Assistant\.attachUrls\(drop\.urls\)/);
    assert.match(reply, /visible: root\.contextLost/);
    assert.match(reply, /I lost track of our earlier messages, so I answered this one on its own\./);
    assert.match(reply, /objectName: "assistantWidgetOnBar"/);
    assert.match(reply, /UserPlugins\.enabledWidgets/);
});

test("Assistant keeps a draft per conversation and clears only what was sent", () => {
    const source = read("Common/Assistant.qml");
    assert.match(source, /onContinuingChanged: \{[^}]*storeDraft\(drafts, draftKey, draft\)[^}]*draftFor\(drafts, continuing\)/);
    // Words from elsewhere (alongside, Try again) leave the draft alone.
    assert.match(source, /const fromDraft = !aside && \(text === undefined \|\| prompt === draft\.trim\(\)\);/);
    assert.match(source, /if \(fromDraft\)\n\s+draft = "";/);
    // A stopped question goes back to its own conversation's field.
    assert.match(source, /setDraftFor\(next\.conversation \|\| "", next\.prompt \|\| ""\)/);
    // Try again asks the same words in the same conversation.
    assert.match(source, /function retry\(shown\) \{[^]*?followReply\(\);[^]*?send\(last\.prompt\);/);
    // An answer of the conversation the composer shows is asked again there,
    // never in a new one, and Edit puts its own question in the field.
    assert.match(source, /const last = shown \|\| turn;\n\s*if \(busy \|\| !AssistantTurnViews\.retryable\(last\) \|\| \(shown && continuing === ""\)\)/);
    assert.match(source, /if \(!shown && \(last\.conversation \|\| ""\) !== ""\)\n\s*followReply\(\);/);
    assert.match(source, /function editQuestion\(shown\) \{[^}]*const last = shown \|\| turn;[^]*?draft = last\.prompt;/);
});

test("the conversation view shows each answer's steps, the lost-context notice and Try again", () => {
    const composer = read("Assistant/AssistantComposer.qml");
    const exchange = /delegate: Column \{\n\s*id: exchange[^]*?\n {12}\}\n {8}\}/.exec(composer)[0];
    assert.match(exchange, /AssistantSteps \{[^}]*steps: exchange\.modelData\.steps \|\| \[\][^}]*turnId: exchange\.modelData\.id \|\| ""/);
    assert.match(exchange, /objectName: "assistantConversationContextLost"[^]*?visible: AssistantTurnViews\.contextLost\(exchange\.modelData\)/);
    assert.match(exchange, /I lost track of our earlier messages, so I answered this one on its own\./);
    // Only the latest answer, failed or stopped, is offered again.
    assert.match(exchange, /readonly property bool canRetry: exchange\.latest && AssistantTurnViews\.retryable\(exchange\.modelData\)/);
    assert.match(exchange, /objectName: "assistantConversationRetry"[^]*?visible: exchange\.canRetry[^]*?Assistant\.retry\(exchange\.modelData\)/);
    assert.match(exchange, /objectName: "assistantConversationEdit"[^]*?Assistant\.editQuestion\(exchange\.modelData\)/);
    assert.match(exchange, /visible: exchange\.latest && \(exchange\.canCopy \|\| exchange\.canRetry\)/);
    // Copy and Speak only for an answer there is.
    assert.match(exchange, /readonly property bool canCopy: !exchange\.failed && exchange\.answer !== ""/);
    assert.match(exchange, /objectName: "assistantCopyAnswer"\n\s*visible: exchange\.canCopy/);
});

test("the composer shows what goes with the question as the reply does", () => {
    const composer = read("Assistant/AssistantComposer.qml");
    // One component for both fields; no chips of its own.
    assert.match(composer, /AssistantAttachments \{\n\s*id: attached\n\s*width: parent\.width\n\s*blockRadius: root\.innerRadius\n\s*visible: hasAny && !Assistant\.setupRequired\n/);
    assert.doesNotMatch(composer, /id: screenChip|id: attachmentFlow|Assistant\.detachScreen\(\)|Assistant\.removeAttachment\(/);
    // Its height counts above the field and against the transcript's room.
    assert.match(composer, /readonly property real aboveField:[^]*?\+ \(attached\.visible \? attached\.height \+ root\.spacing : 0\)\n/);
    assert.match(composer, /readonly property real chrome:[^]*?attached\.visible \? attached\.height \+ root\.spacing : 0/);
    const chips = read("Assistant/AssistantAttachments.qml");
    assert.match(chips, /objectName: "assistantScreenChip"/);
    assert.match(chips, /objectName: "assistantAttachment_" \+ attachmentChip\.modelData\.id/);
    assert.match(chips, /onTriggered: Assistant\.detachScreen\(\)/);
    assert.match(chips, /onTriggered: Assistant\.removeAttachment\(attachmentChip\.modelData\.id\)/);
    // Each image still says whether it is a desktop screenshot when it is sent.
    assert.match(read("Common/Assistant.qml"),
        /item\.kind === "image" \? \{ screenshot: item\.screenshot === true \} : \{\}/);
});
