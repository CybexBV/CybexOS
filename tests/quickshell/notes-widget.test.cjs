const test = require("node:test");
const { untranslated } = require("./shell.cjs");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir, load } = require("./shell.cjs");

const Settings = load("SettingsHelpers.js");
const Catalog = load("WidgetCatalog.js");
const Registry = load("PanelRegistryData.js");

function read(relative) {
    return untranslated(fs.readFileSync(path.join(shellDir, relative), "utf8"));
}

test("defaults enable Notes immediately after Weather with opt-in title settings", () => {
    assert.equal(Settings.VERSION, 36);
    const center = Settings.defaultMods().center;
    const weather = center.findIndex(entry => entry.id === "weather");
    assert.equal(center[weather + 1].id, "notes");
    assert.equal(center[weather + 1].on, true);
    assert.equal(Settings.moduleGroup("notes", Settings.defaultModOpts()), "solo");
    assert.deepEqual(Settings.defaultModOpts().notes, {
        titleProvider: "off",
        codexModel: "gpt-5.6-luna",
        codexEffort: "none",
        claudeModel: "fable",
        claudeEffort: "low"
    });
    assert.equal(Settings.merge({ v: 20, modOpts: {
        notes: { titleProvider: "codex", codexModel: "gpt-5.6-luna" }
    } }).modOpts.notes.titleProvider, "off",
    "a pre-provider schema must not accidentally opt in");
    const migrated = Settings.merge({ v: 21, modOpts: {
        notes: { titleProvider: "codex", codexModel: "gpt-5.6-terra" }
    } }).modOpts.notes;
    assert.equal(migrated.titleProvider, "codex");
    assert.equal(migrated.codexModel, "gpt-5.6-terra");
    assert.equal(migrated.codexEffort, "none");
    assert.equal(Catalog.WIDGETS.notes.name, "Notes");
    assert.equal(Catalog.WIDGETS.notes.short, "Notes");
});

test("schema-19 migration follows Weather without changing another widget", () => {
    const oldIds = Settings.MODULE_IDS.filter(id => !["notes", "control"].includes(id));
    const entries = oldIds.map((id, index) => ({
        id,
        on: index % 2 === 0,
        detail: ["compact", "prefer", "auto"][index % 3]
    }));
    const weather = entries.find(entry => entry.id === "weather");
    const raw = {
        left: entries.slice(0, 3),
        center: entries.slice(3, 4),
        right: entries.slice(4)
    };
    raw.left.push(raw.right.splice(raw.right.indexOf(weather), 1)[0]);

    const migrated = Settings.merge({ v: 19, mods: raw }).mods;
    for (const col of ["left", "center", "right"])
        assert.deepEqual(migrated[col].filter(entry => !["notes", "control"].includes(entry.id)), raw[col]);
    const weatherIndex = migrated.left.findIndex(entry => entry.id === "weather");
    assert.deepEqual(migrated.left[weatherIndex + 1],
        { id: "notes", on: true, detail: "auto" });
});

test("Notes owns one center popout and every loader/index knows it", () => {
    assert.deepEqual(Registry.byName("notes"), {
        name: "notes",
        island: "center",
        moduleId: "notes",
        source: "Popovers/NotesPopover.qml"
    });
    assert.equal(Registry.panelForModule("notes"), "notes");
    assert.equal(Registry.NOTES, "notes");
    assert.match(read("Bar/Bar.qml"), /notes:\s*"Modules\/Notes\.qml"/);
    assert.match(read("Common/qmldir"), /^singleton Notes Notes\.qml$/m);
    assert.match(read("Bar/Modules/qmldir"), /^Notes Notes\.qml$/m);
    assert.match(read("Popovers/qmldir"), /^NotesPopover NotesPopover\.qml$/m);
});

test("Notes persistence and title generation are independently queued and retryable", () => {
    const notes = read("Common/Notes.qml");
    for (const property of ["records", "ready", "error", "undoAvailable"])
        assert.match(notes, new RegExp(`property[^\\n]*${property}|property ${property}`));
    for (const fn of ["add", "update", "updateTitle", "remove", "undoDelete",
        "retrySave", "requestTitle", "retryTitle", "titlePending", "titleError"])
        assert.match(notes, new RegExp(`function ${fn}\\(`));
    assert.match(notes, /\.local\/state\/cybexos\/shell\/notes\.json/);
    assert.match(notes, /atomicWrites:\s*true/);
    assert.match(notes, /blockWrites:\s*false/,
        "a save follows every typing pause; its fsync must not stall the shell");
    assert.match(notes, /id:\s*saveTimer[\s\S]*?interval:\s*400/);
    assert.match(notes, /changedWhileSaving[\s\S]*?saveTimer\.restart\(\)/,
        "edits made during a write must queue another snapshot");
    assert.match(notes, /status === "corrupt"[\s\S]*?ready = false/);
    assert.match(notes, /errorKind !== "load"/,
        "a malformed file must close every mutation path");
    assert.match(notes, /property var titleQueue:\s*\[\]/);
    assert.match(notes,
        /titleRequestCurrent\(records, request, provider,[\s\S]*?titleModel\(provider\), titleEffort\(provider\)\)/,
        "provider, model, effort, body, and title changes must stale a result");
    assert.match(notes, /effort:\s*request\.effort/);
    assert.match(notes, /body:\s*request\.body\.slice\(0, 12000\)/);
    assert.match(notes, /command:\s*\["python3", Quickshell\.shellDir \+ "\/scripts\/note-title\.py"\]/);
    assert.match(notes, /stderr:\s*StdioCollector\s*\{\}/,
        "CLI diagnostics must not be copied into the shell journal");
    assert.match(notes, /dirty = parsed\.migrated === true[\s\S]*?saveTimer\.restart\(\)/,
        "a valid v1 file must be rewritten atomically as v2");
});

// What the panel does with a pointer and a keyboard is tests/notes-panel.py,
// which drives the real one. These are the contracts a run would not notice.

test("the write box keeps its draft in Notes and hands what is typed to it", () => {
    const composer = read("Popovers/Notes/NoteComposer.qml");
    assert.match(composer, /onTyped: Notes\.draft = text/, "closing the panel, or losing it, loses nothing");
    assert.match(composer, /field\.set\(Notes\.draft\)/);
    assert.match(composer, /most: lineHeight \* 6/);
    assert.match(composer, /NotesHelpers\.isBlank\(field\.text\) \? "" : Notes\.keep\(field\.text\)/);
    const notes = read("Common/Notes.qml");
    const keep = notes.slice(notes.indexOf("function keep("), notes.indexOf("function update("));
    assert.match(keep, /NotesHelpers\.splitDraft\(text\)/);
    assert.match(keep, /shouldAutoGenerateTitle\(written\.title, titleProvider\(\), written\.body\)\)\s*requestTitle\(id\)/);
});

test("the editor keeps every action, its shortcuts and one way out", () => {
    const editor = read("Popovers/Notes/NoteEditor.qml");
    const text = read("Popovers/Notes/NoteText.qml");
    for (const action of ["bold", "italic", "bullet", "checklist", "link", "code"])
        assert.match(editor, new RegExp(`written\\.format\\("${action}"\\)`));
    assert.match(text, /Qt\.Key_B \? "bold"\s*: event\.key === Qt\.Key_I \? "italic" : event\.key === Qt\.Key_K \? "link"/);
    assert.match(text, /edit\.select\(written\.selectionStart, written\.selectionEnd\)[\s\S]*?takeFocus\(\)/,
        "a format keeps the selection and the keyboard in the text");
    assert.match(text, /persistentSelection: true/, "a press on a tool must not drop what it is for");
    // Ctrl+Enter is Done wherever the keyboard is; the tools hand it on.
    assert.match(editor, /function leaves\(event\)[\s\S]*?Qt\.ControlModifier[\s\S]*?done\(\)/);
    assert.ok((editor.match(/Keys\.forwardTo: \[root\]/g) || []).length >= 3);
    assert.match(editor, /maximumLength: NotesHelpers\.MAX_TITLE_LENGTH/);
    assert.match(editor, /interval: 250\s*onTriggered: root\.save\(\)/);

    const leave = editor.slice(editor.indexOf("function leave("), editor.indexOf("function remove("));
    assert.match(leave, /isBlank\(written\.text\)\)\s*Notes\.remove\(noteId\)/, "an emptied note is a deleted one, with its Undo");
    assert.match(leave, /touched && NotesHelpers\.shouldAutoGenerateTitle\(heading\.text, Settings\.modOpts\.notes\.titleProvider, written\.text\)/,
        "looking at an untitled note sends it nowhere");
    const panel = read("Popovers/NotesPopover.qml");
    assert.match(panel, /Component\.onDestruction: editor\.leave\(\)/);
    assert.match(panel, /onVisibleChanged: \{\s*if \(visible\)\s*return;\s*leave\(\);/);
    assert.match(panel, /Popouts\.currentName !== PanelRegistry\.NOTES\)\s*root\.leave\(\)/);
});

test("the title helper shows only when it is on, says what it does and can be asked again", () => {
    const editor = read("Popovers/Notes/NoteEditor.qml");
    const card = read("Popovers/Notes/NoteCard.qml");
    assert.match(editor, /helped: Settings\.modOpts\.notes\.titleProvider !== "off"/);
    assert.match(editor, /visible: root\.helped[\s\S]*?"auto_awesome"/);
    assert.match(editor, /"progress_activity"[\s\S]*?running: root\.titlePending && root\.visible && !Theme\.reducedMotion/);
    assert.match(editor, /Generating title…/);
    assert.match(editor, /Accessible\.AlertMessage[\s\S]*?Use the sparkle button to retry/);
    assert.match(editor, /Notes\.retryTitle\(noteId\)[\s\S]*?Notes\.requestTitle\(noteId\)/);
    assert.match(editor, /onRecordsChanged\(\)[\s\S]*?note\.title !== root\.seenTitle/, "a generated title reaches the open note");
    assert.match(card, /root\.naming \? "Generating title…" : root\.namingError !== "" \? "Title failed"/);
});

test("a card and what is on it say what they are to a screen reader", () => {
    const card = read("Popovers/Notes/NoteCard.qml");
    assert.match(card, /Accessible\.role: Accessible\.Button\s*Accessible\.name: I18n\.format\("Edit note: %1", \[name\]\)/);
    assert.match(card, /new Date\(note\.updatedAt\)\.toLocaleString\(\)/, "with the exact time it was changed");
    assert.match(card, /Accessible\.role: Accessible\.CheckBox\s*Accessible\.name: shown\.text\s*Accessible\.checked: shown\.done === true/);
    assert.match(card, /Accessible\.name: root\.pinned \? "Unpin" : "Pin to top"/);
    assert.match(card, /hover\.hovered \|\| root\.holdsFocus \? 1 : 0/, "the pin shows for the pointer and for the keyboard");
    const editor = read("Popovers/Notes/NoteEditor.qml");
    assert.match(editor, /Accessible\.role: Accessible\.RadioButton\s*Accessible\.name: I18n\.tr\(modelData\.label\)\s*Accessible\.checked: on/);
});

test("a hidden Notes panel does nothing, and hundreds of notes are made in steps", () => {
    const panel = read("Popovers/NotesPopover.qml");
    const columns = read("Popovers/Notes/NoteColumns.qml");
    assert.match(read("Bar/PopoutHost.qml"), /warmNames: \[[^\]]*"notes"/, "it stays warm between openings");
    const timers = [...`${panel}\n${columns}`.matchAll(/Timer \{[\s\S]*?running: ([^\n]*)/g)].map(match => match[1]);
    assert.equal(timers.length, 2);
    for (const running of timers)
        assert.match(running, /^root\.visible/);
    assert.match(panel, /live: root\.settled && root\.visible/);
    assert.match(columns, /made < root\.ids\.length && root\.full < root\.reach/);
});

test("the ink on every card clears its contrast, resting and lit", () => {
    const tones = read("Popovers/Notes/NoteTones.qml");
    assert.match(tones, /ink = color => SettingsHelpers\.ensureContrast\(color\.toString\(\), lit, 4\.5\)/);
    assert.match(tones, /mark: SettingsHelpers\.ensureContrast\(hex, lit, 3\)/);
    // The lit card is the lighter of the two in the dark and the darker one in
    // daylight, so what reads on it reads on the resting one as well.
    const Notes = load("NotesHelpers.js");
    for (const [ground, resting, lit, ink] of [["#0f1219", 0.24, 0.31, "#a1abc0"], ["#ffffff", 0.22, 0.3, "#4b536a"]])
        for (const { hex } of Notes.COLORS) {
            const dim = Settings.ensureContrast(ink, Settings.mixHex(ground, hex, lit), 4.5);
            for (const share of [resting, lit])
                assert.ok(Settings.contrastRatio(dim, Settings.mixHex(ground, hex, share)) >= 4.5, `${hex} on ${ground}`);
        }
});

test("Notes widget settings expose provider-specific model and effort selectors", () => {
    const detail = read("Settings/ModuleDetailView.qml");
    const search = read("Common/SettingsSearchData.js");
    const notesStart = detail.indexOf("id: notesOptions");
    const notesEnd = detail.indexOf("id: controlOptions");
    assert.ok(notesStart >= 0 && notesEnd > notesStart, "the Notes options precede the Control Center's");
    const notesOptions = detail.slice(notesStart, notesEnd);
    assert.match(detail, /case "notes": return notesOptions/);
    assert.match(detail,
        /id:\s*notesOptions[\s\S]*?label:\s*"Title provider"[\s\S]*?value:\s*"off", label:\s*"Off"[\s\S]*?value:\s*"codex", label:\s*"Codex CLI"[\s\S]*?value:\s*"claude", label:\s*"Claude Code CLI"/);
    assert.match(detail,
        /label:\s*"Codex model"[\s\S]*?model:\s*SettingsHelpers\.NOTE_CODEX_MODEL_CHOICES[\s\S]*?current:\s*view\.opts\.codexModel/);
    assert.match(detail,
        /label:\s*"Claude model"[\s\S]*?model:\s*SettingsHelpers\.NOTE_CLAUDE_MODEL_CHOICES[\s\S]*?current:\s*view\.opts\.claudeModel/);
    assert.match(detail,
        /model:\s*SettingsHelpers\.NOTE_CODEX_EFFORT_CHOICES[\s\S]*?current:\s*view\.opts\.codexEffort/);
    assert.match(detail,
        /model:\s*SettingsHelpers\.NOTE_CLAUDE_EFFORT_CHOICES[\s\S]*?current:\s*view\.opts\.claudeEffort/);
    assert.deepEqual(Settings.NOTE_CODEX_MODEL_CHOICES.map(choice => choice.value),
        ["gpt-5.6-luna", "gpt-5.6-terra", "gpt-5.6-sol"]);
    assert.deepEqual(Settings.NOTE_CLAUDE_MODEL_CHOICES.map(choice => choice.value),
        ["fable", "sonnet", "opus"]);
    assert.deepEqual(Settings.NOTE_CODEX_EFFORT_CHOICES.map(choice => choice.value),
        ["none", "low", "medium", "high", "xhigh", "max"]);
    assert.deepEqual(Settings.NOTE_CLAUDE_EFFORT_CHOICES.map(choice => choice.value),
        ["low", "medium", "high", "xhigh", "max"]);
    assert.doesNotMatch(notesOptions, /SettingsTextRow/,
        "model and effort values must be selected, not typed");
    assert.match(detail,
        /sent when you click Generate or leave a note untitled, up to 12,000 characters/);
    assert.match(search, /AI note titles[\s\S]*?codex claude model provider effort/);
});
