const test = require("node:test");
const assert = require("node:assert/strict");
const { load } = require("./shell.cjs");

const H = load("NotesHelpers.js");

function note(id, body, createdAt, updatedAt, title = H.fallbackTitle(body)) {
    return { id, title, body, createdAt, updatedAt };
}

function legacyNote(id, body, createdAt, updatedAt) {
    return { id, body, createdAt, updatedAt };
}

test("a card says the day its note was changed, by the calendar", () => {
    const at = (month, day, hour, year = 2026) => new Date(year, month - 1, day, hour).getTime();
    const now = at(12, 28, 10);
    for (const [when, said] of [[at(12, 28, 0), "today"], [at(12, 29, 9), "today"], [at(12, 27, 23), "yesterday"],
        [at(12, 26, 23), "weekday"], [at(12, 22, 0), "weekday"], [at(12, 21, 23), "date"], [at(1, 1, 0), "date"],
        [at(12, 31, 23, 2025), "year"]])
        assert.equal(H.changedWhen(when, now), said, new Date(when).toString());
    assert.equal(H.changedWhen(at(10, 24, 12), at(10, 25, 12)), "yesterday", "a day of 25 hours is one day");
    assert.equal(H.changedWhen(undefined, now), "");
});

test("Notes state parsing is strict and preserves raw Markdown", () => {
    assert.equal(H.VERSION, 2);
    for (const empty of ["", "  \n", null, undefined])
        assert.equal(H.parseState(empty).status, "corrupt",
            "an existing empty state file must not be silently replaced");

    const body = "  # Heading\n\n- item  \n`code`\n";
    const parsed = H.parseState(JSON.stringify({
        v: 2,
        notes: [note("stable-id", body, 10, 20)]
    }));
    assert.equal(parsed.status, "ok");
    assert.equal(parsed.records[0].body, body,
        "leading, trailing, and Markdown-significant whitespace must survive");
});

test("malformed, duplicate, and invalid records block the complete state", () => {
    const valid = note("one", "body", 1, 2);
    const corrupt = [
        "{broken",
        JSON.stringify([]),
        JSON.stringify({ v: 4, notes: [] }),
        JSON.stringify({ v: 2 }),
        JSON.stringify({ v: 2, notes: [], extra: true }),
        JSON.stringify({ v: 2, notes: "not-an-array" }),
        JSON.stringify({ v: 2, notes: [valid, valid] }),
        JSON.stringify({ v: 2, notes: [note("", "body", 1, 2)] }),
        JSON.stringify({ v: 2, notes: [note("one", " \n\t", 1, 2)] }),
        JSON.stringify({ v: 2, notes: [note("one", "body", -1, 2)] }),
        JSON.stringify({ v: 2, notes: [note("one", "body", 3, 2)] }),
        JSON.stringify({ v: 2, notes: [note("one", "body", 1, 2, "")] }),
        JSON.stringify({ v: 2, notes: [note("one", "body", 1, 2, " bad ")] }),
        JSON.stringify({ v: 1, notes: [{ ...legacyNote("one", "body", 1, 2),
            title: "unexpected" }] })
    ];
    for (const state of corrupt)
        assert.equal(H.parseState(state).status, "corrupt", state);
    assert.equal(H.validRecord(note("one", "body", 0, Number.NaN)), false);
    assert.equal(H.parseState(JSON.stringify({
        v: 2,
        notes: [note("toString", "valid inherited-key id", 1, 2)]
    })).status, "ok");
});

test("a colour and a pin make the file version 3, and only while there is one", () => {
    const plain = note("one", "body", 1, 2), other = note("two", "more", 1, 3);
    const two = H.serializeState([plain, other]);
    assert.equal(JSON.parse(two).v, 2, "the previous release still reads it");

    const pinned = H.styleRecord([plain, other], "one", { pinned: true });
    assert.equal(pinned.changed, true);
    assert.deepEqual(pinned.record, { ...plain, pinned: true }, "a pin is not an edit: the times stay");
    const chosen = H.COLORS.map(color => color.name).find(name => name !== H.ownColor("two"));
    const both = H.styleRecord(pinned.records, "two", { color: chosen });
    const three = H.serializeState(both.records);
    assert.equal(three, JSON.stringify({ v: 3, notes: [{ ...other, color: chosen }, { ...plain, pinned: true }] }, null, 2) + "\n");
    const parsed = H.parseState(three);
    assert.equal(parsed.status, "ok");
    assert.equal(parsed.migrated, false, "reading it changes nothing");
    assert.deepEqual(parsed.records, both.records);
    assert.equal(H.serializeState(parsed.records), three, "it comes back byte for byte");

    const unpinned = H.styleRecord(parsed.records, "one", { pinned: false });
    assert.equal(JSON.parse(H.serializeState(unpinned.records)).v, 3, "a colour is left");
    const back = H.styleRecord(unpinned.records, "two", { color: H.ownColor("two") });
    assert.equal(H.serializeState(back.records), two, "its own colour is not a choice, so nothing is left to store");
    assert.equal(H.serializeState(H.removeRecord(H.removeRecord(both.records, "one").records, "two").records),
        H.serializeState([]), "nor after the notes that had one are gone");
});

test("colours and pins are read as strictly as the rest", () => {
    const plain = note("one", "body", 1, 2);
    const read = (v, styled) => H.parseState(JSON.stringify({ v, notes: [{ ...plain, ...styled }] })).status;
    for (const styled of [{ color: "blue" }, { pinned: true }, { color: "amber", pinned: true }, {}])
        assert.equal(read(3, styled), "ok", JSON.stringify(styled));
    for (const styled of [{ color: "red" }, { color: "#5b9df5" }, { color: "" }, { color: null }, { color: "toString" }, { color: ["blue"] },
        { pinned: false }, { pinned: 1 }, { pinned: "true" }, { pinned: null }, { colour: "blue" }, { archived: true }])
        assert.equal(read(3, styled), "corrupt", JSON.stringify(styled));
    for (const styled of [{ color: "blue" }, { pinned: true }])
        assert.equal(read(2, styled), "corrupt", "version 2 has neither");
    assert.equal(H.styleRecord([plain], "one", { color: "red" }).changed, false);
    assert.equal(H.styleRecord([plain], "two", { pinned: true }).changed, false);
    assert.equal(H.styleRecord([plain], "one", { pinned: false }).changed, false);
});

test("a note keeps its colour and pin through edits, titles and Undo", () => {
    const styled = { ...note("one", "body", 1, 2), color: H.ownColor("one") === "blue" ? "pink" : "blue", pinned: true };
    const style = record => [record.color, record.pinned];
    let records = [styled];
    for (const step of [
        list => H.updateRecord(list, "one", "edited", 5), list => H.updateTitleRecord(list, "one", "Named", 6),
        list => H.applyGeneratedTitle(list, "one", "By the helper"), list => {
            const gone = H.removeRecord(list, "one");
            return H.restoreDeleted(gone.records, gone.deleted);
        }]) {
        const next = step(records);
        assert.equal(next.changed, true);
        assert.deepEqual(style(next.records[0]), style(styled));
        records = next.records;
    }
    assert.equal(H.parseState(H.serializeState(records)).status, "ok");
});

test("a note nobody coloured has one of the five by its id, always the same", () => {
    assert.deepEqual(H.COLORS.map(color => color.hex), ["#e8b04a", "#4fb286", "#5b9df5", "#e0699a", "#9a86ea"]);
    const seen = new Set();
    for (let i = 0; i < 200; i++) {
        const id = `note-mb5k2${i.toString(36)}-${i.toString(36)}-x`;
        assert.equal(H.ownColor(id), H.ownColor(id));
        seen.add(H.noteColor({ id }));
    }
    assert.equal(seen.size, 5);
    assert.equal(H.noteColor({ id: "one", color: "violet" }), "violet");
});

test("the write box: the first of several lines is the title when it can be one", () => {
    for (const [typed, title, body] of [
        ["Bread", "", "Bread"], ["  Bread \n", "", "Bread"], ["", "", ""], [" \n ", "", ""],
        ["Paint\nAsk for the code\n\nRAL 7016", "Paint", "Ask for the code\n\nRAL 7016"],
        ["\nPaint\n\n  indented\n", "Paint", "  indented"],
        ["## Paint **now**\nx", "Paint now", "x"],
        ["- [ ] milk\n- [ ] eggs", "", "- [ ] milk\n- [ ] eggs"], ["- milk\n- eggs", "", "- milk\n- eggs"],
        ["1. one\n2. two", "", "1. one\n2. two"], ["> said\nx", "", "> said\nx"], ["```\ncode\n```", "", "```\ncode\n```"],
        ["---\nx", "", "---\nx"],
        [`${"x".repeat(50)}\ny`, "x".repeat(50), "y"], [`${"x".repeat(51)}\ny`, "", `${"x".repeat(51)}\ny`]
    ])
        assert.deepEqual(H.splitDraft(typed), { title, body }, JSON.stringify(typed));
});

test("a card shows the text without its Markdown signs, and what only looks like them", () => {
    for (const [line, plain] of [["**bold** and _it_ and ***both***", "bold and it and both"], ["~~old~~ *new*", "old new"],
        ["[docs](https://x.org) and <https://nixos.org/a_b_c>", "docs and https://nixos.org/a_b_c"], ["`a*b*` is code", "a*b* is code"],
        ["2 * 3 * 4, a*b*c, snake_case_name", "2 * 3 * 4, a*b*c, snake_case_name"], ["\\*kept\\*", "*kept*"]])
        assert.equal(H.plainText(line), plain);
});

test("a card's parts: text in one run, checkboxes with their line, about five lines", () => {
    const parts = (body, title) => H.cardParts(body, title || H.UNTITLED_TITLE);
    assert.deepEqual(parts("# Trip\n\npack **this**\n---\n- [x] tent\n* [ ] _stove_\n- [ ]\n- maps"), { more: 0, parts: [
        { kind: "text", text: "Trip\npack this", lines: 5 },
        { kind: "check", text: "tent", line: 4, done: true, lines: 3 },
        { kind: "check", text: "stove", line: 5, done: false, lines: 2 },
        { kind: "text", text: "• maps", lines: 1 }] });
    const list = parts(Array.from({ length: 8 }, (_, i) => `- [ ] ${i}`).join("\n"));
    assert.equal(list.parts.length, 5);
    assert.equal(list.more, 3, "what there was no room for is counted");
    assert.deepEqual(parts("```\n- [ ] not a box\n```").parts.map(part => [part.kind, part.text]), [["text", "- [ ] not a box"]]);
    assert.deepEqual(parts("Project Atlas\nsecond", "Project Atlas").parts.map(part => part.text), ["second"],
        "a note named after its first line says it once");
    assert.ok(parts("x".repeat(20) + "\n".repeat(3) + "y\n".repeat(5000)).parts[0].text.length < 1000, "a long note is not laid out whole");
});

test("ticking a box changes that box and nothing else", () => {
    const body = "Intro\r\n- [ ] one\r\n  * [X] two  \n- three";
    assert.equal(H.toggleCheck(body, 1), "Intro\r\n- [x] one\r\n  * [X] two  \n- three");
    assert.equal(H.toggleCheck(body, 2), "Intro\r\n- [ ] one\r\n  * [ ] two  \n- three");
    assert.equal(H.toggleCheck(H.toggleCheck(body, 1), 1), body);
    for (const line of [0, 3, 9, -1])
        assert.equal(H.toggleCheck(body, line), body);
});

test("cards: pinned first, then newest, a ticked one stays, and search takes every word", () => {
    const records = H.sortRecords([note("a", "Café au lait", 1, 10, "Coffee"), note("b", "milk", 1, 20, H.UNTITLED_TITLE),
        { ...note("c", "old but kept", 1, 5, "Pinned"), pinned: true }]);
    assert.deepEqual(H.cardOrder(records, {}, ""), ["c", "b", "a"]);
    const ticked = H.updateRecord(records, "a", "Café au lait!", 30).records;
    assert.deepEqual(H.cardOrder(ticked, {}, ""), ["c", "a", "b"]);
    assert.deepEqual(H.cardOrder(ticked, { a: 10 }, ""), ["c", "b", "a"], "it keeps the place it had");
    assert.deepEqual(H.cardOrder(records, {}, "cafe COFFEE"), ["a"], "title and text, without accents or case");
    assert.deepEqual(H.cardOrder(records, {}, "coffee milk"), []);
    assert.deepEqual(H.cardOrder(records, {}, "untitled"), [], "the label nobody sees is not found");
});

test("schema-v1 notes migrate locally with exact content and timestamps", () => {
    const body = "\n> ## Project **Atlas**\n\n- second line\n";
    const old = legacyNote("legacy", body, 12, 34);
    const parsed = H.parseState(JSON.stringify({ v: 1, notes: [old] }));
    assert.equal(parsed.status, "ok");
    assert.equal(parsed.migrated, true);
    assert.deepEqual(parsed.records, [note("legacy", body, 12, 34, "Project Atlas")]);
    assert.equal(JSON.parse(H.serializeState(parsed.records)).v, 2);
});

test("Markdown fallback titles are plain, bounded, and deterministic", () => {
    assert.equal(H.fallbackTitle("\n```md\n# **Roadmap** and [docs](https://x)\n"),
        "Roadmap and docs");
    assert.equal(H.fallbackTitle("- [ ] Acheter du lait"), "Acheter du lait");
    assert.equal(H.fallbackTitle("---\n~~~\n"), "Untitled note");
    assert.equal(H.fallbackTitle(`# ${"x".repeat(80)}`).length, 50);
    assert.equal(H.validTitle("One line"), true);
    for (const invalid of ["", " spaced ", "two\nlines", "x".repeat(51)])
        assert.equal(H.validTitle(invalid), false, invalid);
});

test("new notes never copy body text into their title", () => {
    const added = H.addRecord([], "Body starts here", "new-id", 10, "");
    assert.equal(added.record.title, H.UNTITLED_TITLE);

    const edited = H.updateRecord(added.records, "new-id", "A different body", 20);
    assert.equal(edited.record.title, H.UNTITLED_TITLE);
});

test("only an untitled note with something to name asks a configured provider", () => {
    const long = "Ask the installer for the paint code, it was something like RAL 7016";
    assert.equal(H.shouldAutoGenerateTitle("", "codex", long), true);
    assert.equal(H.shouldAutoGenerateTitle("  \n", "claude", "two\nlines"), true);
    assert.equal(H.shouldAutoGenerateTitle(H.UNTITLED_TITLE, "claude", long), true);
    assert.equal(H.shouldAutoGenerateTitle("Written title", "codex", long), false);
    assert.equal(H.shouldAutoGenerateTitle("", "off", long), false);
    assert.equal(H.shouldAutoGenerateTitle("", "codex", "Bread and milk\n"), false, "it is its own title");
});

test("serialization has fixed keys and deterministic timestamp ordering", () => {
    const older = note("z", "older", 1, 4);
    const tiedSecond = note("b", "second tie", 2, 8);
    const tiedFirst = note("a", "first tie", 2, 8);
    const records = [older, tiedSecond, tiedFirst];
    assert.deepEqual(H.sortRecords(records).map(record => record.id), ["a", "b", "z"]);

    const one = H.serializeState(records);
    const two = H.serializeState([tiedFirst, older, tiedSecond]);
    assert.equal(one, two);
    assert.equal(one, JSON.stringify({
        v: 2,
        notes: [tiedFirst, tiedSecond, older]
    }, null, 2) + "\n");
    assert.deepEqual(H.parseState(one).records,
        [tiedFirst, tiedSecond, older]);
});

test("editing updates the timestamp and moves a note to the top", () => {
    const records = [note("newer", "new", 10, 30), note("older", "old", 5, 20)];
    const changed = H.updateRecord(records, "older", "**edited**", 40);
    assert.equal(changed.changed, true);
    assert.deepEqual(changed.records.map(record => record.id), ["older", "newer"]);
    assert.deepEqual(changed.records[0],
        note("older", "**edited**", 5, 40, "old"));
    assert.equal(records[1].body, "old", "helpers must not mutate the live model in place");

    const same = H.updateRecord(changed.records, "older", "**edited**", 50);
    assert.equal(same.changed, false, "focus changes alone must not rewrite timestamps");
    assert.equal(same.records[0].updatedAt, 40);
});

test("manual titles update edit time while generated titles do not", () => {
    const original = note("id", "# Body", 10, 20, "Body");
    const manual = H.updateTitleRecord([original], "id", "  My   title  ", 30);
    assert.equal(manual.changed, true);
    assert.deepEqual(manual.record, note("id", "# Body", 10, 30, "My title"));

    const cleared = H.updateTitleRecord(manual.records, "id", "", 40);
    assert.deepEqual(cleared.record,
        note("id", "# Body", 10, 40, H.UNTITLED_TITLE));

    const generated = H.applyGeneratedTitle([original], "id", "AI title");
    assert.equal(generated.changed, true);
    assert.deepEqual(generated.record, note("id", "# Body", 10, 20, "AI title"));
});

test("title request guards reject stale body, title, provider, model, and effort", () => {
    const original = note("id", "Body", 10, 20, "Local title");
    const request = H.captureTitleRequest(original, "codex", "gpt-5.6-luna", "low");
    assert.ok(request);
    assert.equal(H.titleRequestCurrent([original], request,
        "codex", "gpt-5.6-luna", "low"), true);
    assert.equal(H.titleRequestCurrent([
        { ...original, body: "Changed" }
    ], request, "codex", "gpt-5.6-luna", "low"), false);
    assert.equal(H.titleRequestCurrent([
        { ...original, title: "Manual" }
    ], request, "codex", "gpt-5.6-luna", "low"), false);
    assert.equal(H.titleRequestCurrent([original], request,
        "claude", "fable", "low"), false);
    assert.equal(H.titleRequestCurrent([original], request,
        "codex", "gpt-5.6", "low"), false);
    assert.equal(H.titleRequestCurrent([original], request,
        "codex", "gpt-5.6-luna", "high"), false);
    assert.equal(H.titleRequestCurrent([], request,
        "codex", "gpt-5.6-luna", "low"), false);
    assert.equal(H.captureTitleRequest(original,
        "claude", "fable", "none"), null);
});

test("blank drafts delete existing notes but never create empty new notes", () => {
    const records = [note("keep", "Raw Markdown", 10, 20)];
    const untouched = H.commitDraft(records, "", " \n\t", 30, "new-id");
    assert.equal(untouched.changed, false);
    assert.deepEqual(untouched.records, records);

    const deleted = H.commitDraft(records, "keep", "\n  ", 30, "unused");
    assert.equal(deleted.changed, true);
    assert.deepEqual(deleted.records, []);
    assert.deepEqual(deleted.deleted, records[0]);
});

test("Undo restores the exact deleted id, body, and timestamps", () => {
    const original = note("stable-id", "  *raw*\n", 12, 34, "Handwritten title");
    const removed = H.removeRecord([original], original.id);
    const restored = H.restoreDeleted(removed.records, removed.deleted);
    assert.equal(restored.changed, true);
    assert.deepEqual(restored.records, [original]);
    assert.notEqual(restored.records[0], original, "restoration returns an independent record");
    assert.equal(H.restoreDeleted(restored.records, original).changed, false,
        "Undo cannot introduce a duplicate id");
});

test("inline Markdown actions wrap selections and place empty cursors", () => {
    assert.deepEqual(H.transformMarkdown("hello", 0, 5, "bold"), {
        text: "**hello**", selectionStart: 2, selectionEnd: 7, cursorPosition: 7
    });
    assert.deepEqual(H.transformMarkdown("ab", 1, 1, "italic"), {
        text: "a__b", selectionStart: 2, selectionEnd: 2, cursorPosition: 2
    });
    assert.deepEqual(H.transformMarkdown("x", 0, 1, "code"), {
        text: "`x`", selectionStart: 1, selectionEnd: 2, cursorPosition: 2
    });

    const selectedLink = H.transformMarkdown("OpenAI", 0, 6, "link");
    assert.equal(selectedLink.text, "[OpenAI](https://)");
    assert.equal(selectedLink.text.slice(selectedLink.selectionStart,
        selectedLink.selectionEnd), "https://");
    const emptyLink = H.transformMarkdown("", 0, 0, "link");
    assert.equal(emptyLink.text, "[link text](https://)");
    assert.equal(emptyLink.text.slice(emptyLink.selectionStart,
        emptyLink.selectionEnd), "link text");
});

test("list actions toggle all selected lines without stacking prefixes", () => {
    const bullets = H.transformMarkdown("one\ntwo", 0, 7, "bullet");
    assert.equal(bullets.text, "- one\n- two");
    assert.equal(H.transformMarkdown(bullets.text, 0, bullets.text.length, "bullet").text,
        "one\ntwo");

    const checklist = H.transformMarkdown("- one\n* two", 0, 11, "checklist");
    assert.equal(checklist.text, "- [ ] one\n- [ ] two");
    assert.equal(H.transformMarkdown(checklist.text, 0, checklist.text.length,
        "checklist").text, "one\ntwo");

    const atCursor = H.transformMarkdown("item", 2, 2, "bullet");
    assert.equal(atCursor.text, "- item");
    assert.equal(atCursor.cursorPosition, 4);
});
