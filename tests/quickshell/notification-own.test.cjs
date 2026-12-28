// What Cybex OS says itself, and what a message's card offers: own marks and
// sentences (NotifOwn.js), codes, replies, files and the bin.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { load, shellDir, executable } = require("./shell.cjs");

const Own = load("NotifOwn.js"), H = load("NotifHelpers.js"), S = load("NotifSmart.js"), P = load("NotifPolicy.js");
const Glyphs = load("TablerGlyphs.js");
const root = path.resolve(__dirname, "../..");

test("every own sender has a mark of its own", () => {
    const help = Glyphs.resolve("no such glyph").outline;
    for (const [name, sender] of Object.entries(Own.SENDERS)) {
        assert.notEqual(Glyphs.resolve(sender.glyph).outline, help, `${name}: ${sender.glyph}`);
        assert.match(sender.tint, /^#[0-9a-f]{6}$/, name);
    }
    assert.equal(Own.of("constructor"), null, "a sender can't name what isn't there");
    assert.equal(Own.of("Slack"), null);
});

test("the tools' sentences are the ones the shell translates, and none says its own name twice", () => {
    const sent = {
        "Screen recording": ["assets/scripts/screen-record", /^\s*notify "([^"$]+)"(?: "([^"$]+)")?/gm],
        "Text from screen": ["assets/scripts/screen-ocr", /\bnotify "([^"$]+)"/g],
        "Colour picker": ["assets/scripts/color-picker", /"(Colour copied)" "\$color"/g]
    };
    for (const [name, [file, pattern]] of Object.entries(sent)) {
        const source = fs.readFileSync(path.join(root, file), "utf8");
        assert.match(source, new RegExp(`--app-name="${name}"`), `${file} gives its own name`);
        const said = [...source.matchAll(pattern)].flatMap(match => match.slice(1).filter(Boolean));
        assert.ok(said.length > 0, file);
        for (const text of said) {
            assert.ok(Own.says(Own.of(name), text), `${name}: “${text}” is not in NotifOwn.js`);
            assert.notEqual(text, name);
        }
    }
    for (const what of ["part of the screen", "the screen", "a window"])
        for (const text of [`Recording ${what}`, `Recording ${what}, with you in it`])
            assert.ok(Own.says(Own.of("Screen recording"), text), text);
    assert.equal(Own.says(Own.of("Text from screen"), "Oosterdoksstraat 80"), false, "what was read is never translated");
    assert.equal(Own.says(null, "Text copied"), false);
});

test("a code reads in halves, and a reply goes to a name only when the title is one", () => {
    for (const [code, shown] of [["418206", "418 206"], ["4182", "4182"], ["12345678", "1234 5678"], ["1234567", "123 4567"], ["A9F3K2", "A9F3K2"]])
        assert.equal(H.spacedCode(code), shown);
    for (const [title, name] of [["Eva in #release", "Eva"], ["Tom", "Tom"], ["Van Dijk Interiors", "Van Dijk Interiors"], ["Eva (2)", "Eva"],
        ["Eva: hi", "Eva"], ["New message from Eva", ""], ["2 new messages", ""], ["Build finished!", ""], ["", ""],
        ["Someone with a very long name indeed", ""]])
        assert.equal(H.replyName(title), name, title);
});

test("a file is offered only when it is the person's own, and a face or a cover never is", () => {
    const home = "/home/me", saved = "/home/me/Pictures/Screenshots/a b.png";
    assert.deepEqual(S.subject("", saved, "", home), { file: saved, picture: "file:///home/me/Pictures/Screenshots/a%20b.png" });
    assert.deepEqual(S.subject(saved, "slack", "", home).file, saved);
    // A film names itself and sends a still.
    assert.deepEqual(S.subject("", "/run/user/1000/screen-record/a.jpg", "/home/me/Videos/a.mp4", home),
        { file: "/home/me/Videos/a.mp4", picture: "file:///run/user/1000/screen-record/a.jpg" });
    const none = { file: "", picture: "" };
    for (const args of [["/tmp/cover.png", "", ""], ["/home/me/.cache/app/face.png", "", ""], ["/home/you/a.png", "", ""], ["image://qsimage/1/2", "", ""],
        ["", "slack", ""], ["", "/home/me/notes.txt", ""], ["", "", "/etc/passwd"], ["", "", "/home/me/../you/a.mp4"], ["", "", "/home/me/.ssh/id"]])
        assert.deepEqual(S.subject(...args, home), none, args.join());
    assert.deepEqual(S.subject(saved, "", "", ""), none, "no home, no files");
});

test("the plan: a code's Copy alone, the bin behind two buttons, snoozes under More", () => {
    const edit = { identifier: "0", text: "Edit" }, copy = { kind: "copy-code", text: "Copy", value: "418206" };
    const show = { kind: "show-file", text: "Show" }, bin = { kind: "bin-file", text: "Move to the bin" };
    const snooze = { kind: "snooze", text: "Snooze 1 hour", minutes: 60 };
    let plan = H.actionPlan([edit, show, bin, snooze], null);
    assert.deepEqual([plan.buttons, plan.bin, plan.more, plan.primary], [[edit, show], bin, [snooze], -1]);
    plan = H.actionPlan([edit, copy, snooze], copy);
    assert.deepEqual([plan.buttons, plan.bin, plan.more, plan.primary], [[copy], null, [edit, snooze], 0]);
    const save = { kind: "offer", id: "save", text: "Save power", tone: "primary" }, fine = { kind: "offer", id: "fine", text: "Fine for now", tone: "quiet" };
    plan = H.actionPlan([save, fine, snooze], save);
    assert.deepEqual(plan.buttons, [save, fine]);
});

test("a message that waits to be dismissed leads its stack", () => {
    const items = [{ key: "a", urgency: 1 }, { key: "b", urgency: 2 }, { key: "c", urgency: 1 }];
    assert.deepEqual(P.leadFirst(items, 2).map(item => item.key), ["b", "a", "c"]);
    assert.equal(P.leadFirst(items.slice(0, 1), 2)[0].key, "a");
    assert.deepEqual(P.leadFirst([], 2), []);
});

test("the bin takes a file, gives it back, and never writes over another", t => {
    const base = fs.mkdtempSync(path.join(os.tmpdir(), "qs-file-bin-"));
    t.after(() => fs.rmSync(base, { recursive: true, force: true }));
    const file = path.join(base, "a b.png"), bin = path.join(base, "data/Trash");
    const run = (...args) => spawnSync(executable("python3"), ["-B", path.join(shellDir, "scripts/file-bin.py"), ...args],
        { env: { ...process.env, HOME: base, XDG_DATA_HOME: path.join(base, "data") }, encoding: "utf8", timeout: 10_000 });
    const put = () => { const done = run("put", file); assert.equal(done.status, 0, done.stderr); return JSON.parse(done.stdout).trashed; };

    fs.writeFileSync(file, "one");
    const first = put();
    assert.equal(first, path.join(bin, "files/a b.png"));
    assert.match(fs.readFileSync(path.join(bin, "info/a b.png.trashinfo"), "utf8"), /^\[Trash Info\]\nPath=.*\/a%20b\.png\nDeletionDate=\d{4}-\d\d-\d\dT/);
    fs.writeFileSync(file, "two");
    const second = put();
    assert.equal(second, path.join(bin, "files/a b.2.png"));
    assert.equal(run("back", second, file).status, 0);
    assert.equal(fs.readFileSync(file, "utf8"), "two");
    assert.deepEqual(fs.readdirSync(path.join(bin, "info")), ["a b.png.trashinfo"]);
    const refused = run("back", first, file);
    assert.equal(refused.status, 1, "the place is taken");
    assert.equal(fs.readFileSync(file, "utf8"), "two");
    assert.equal(fs.readFileSync(first, "utf8"), "one", "and the other stays in the bin");
    assert.equal(run("back", file, path.join(base, "c")).status, 1, "only what is in the bin comes out of it");
    assert.equal(run("put", path.join(base, "gone")).status, 1);
});
