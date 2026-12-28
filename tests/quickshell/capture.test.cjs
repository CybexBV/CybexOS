// Capture (CaptureStudioWindow.qml, Capture/, Common/CaptureStudio.qml): what
// it says, how it measures a recording and where its captures come from.
// tests/capture-dictation.py drives the real window.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { executable, load, shellDir, untranslated } = require("./shell.cjs");

const H = load("CaptureHelpers.js");
const read = relative => untranslated(fs.readFileSync(path.join(shellDir, relative), "utf8"));

test("a folder and a film's length are said as a person would", () => {
    assert.equal(H.folderWords("/home/john/Pictures/Screenshots", "/home/john"), "Pictures › Screenshots");
    assert.equal(H.folderWords("/home/johnny/Pictures", "/home/john"), "home › johnny › Pictures");
    assert.equal(H.folderWords("/data/shots", ""), "data › shots");
    for (const [seconds, words] of [[42, "0:42"], [0, "0:00"], [754.6, "12:35"], [3727, "1:02:07"], [undefined, ""], [-1, ""]])
        assert.equal(H.filmLength(seconds), words);
});

test("the moving level follows the recorder's work, and a still screen is flat", () => {
    const stat = (name, user, system) => `4 (${name}) S 1 2 3 4 5 6 7 8 9 10 ${user} ${system} 0 0 20`;
    assert.equal(H.processorTicks(stat("wf-recorder", 30, 12)), 42);
    assert.equal(H.processorTicks(stat("odd) name", 3, 1)), 4);
    assert.equal(H.processorTicks(""), -1);
    // As measured every quarter of a second on a 1440 x 900 screen: nothing,
    // typing, scrolling.
    const at = ticks => H.pictureLevel(0, ticks, 0.25).level;
    assert.equal(at(0), 0);
    assert.ok(at(1) > 0.2 && at(1) < 0.4, String(at(1)));
    assert.ok(at(11) > 0.9 && at(11) <= 1, String(at(11)));
    // A larger screen costs more: its busiest is the measure, and wears off.
    let seen = H.pictureLevel(0, 100, 0.25);
    assert.equal(seen.level, 1);
    assert.ok(H.pictureLevel(seen.most, 11, 0.25).level < 0.4);
    for (let i = 0; i < 200; i++)
        seen = H.pictureLevel(seen.most, 11, 0.25);
    assert.ok(seen.level > 0.9);
});

test("the shortcuts on the tiles are the ones that are set, by the names they have", () => {
    const tiles = read("Capture/CaptureTiles.qml");
    const bindings = fs.readFileSync(path.resolve(shellDir, "../hypr/bindings.lua"), "utf8").replace(/mainMod \.\. "/g, '"SUPER');
    const shown = [...tiles.matchAll(/binding: "([^"]+)", usual: "([^"]+)"/g)];
    assert.equal(shown.length, 6);
    for (const [, id, usual] of shown)
        assert.ok(bindings.split(/^bind\(/m).some(bind => bind.startsWith(`"${usual}"`) && bind.includes(`"${id}")`)), `${usual} runs ${id}`);
    assert.match(tiles, /if \(!Keybindings\.loaded\)\s*return KeybindEditor\.display\(tool\.usual\);/);
    // The camera has a binding too, but says where the picture comes from.
    assert.match(tiles, /argv: \["screen-record", "--webcam"\], note: "From your camera"/);
});

test("nothing of it is on the screen when a capture starts", () => {
    const state = read("Common/CaptureStudio.qml");
    assert.match(state, /function makeWay\(then\) \{[^}]*open = false;\s*leaving = false;\s*launchTimer\.restart\(\);/);
    assert.match(read("shell.qml"), /wanted: CaptureStudio\.open \|\| CaptureStudio\.leaving\n/);
    // A film that is still being made is not one of the captures.
    assert.match(state, /item\.path !== Recorder\.outputFile/);
});

function captures(t) {
    const base = fs.mkdtempSync(path.join(os.tmpdir(), "cybexos-tests.captures-"));
    t.after(() => fs.rmSync(base, { recursive: true, force: true }));
    const at = (...parts) => path.join(base, ...parts);
    for (const folder of ["run", "bin", "Pictures/Screenshots", "Videos/Screen Recordings"])
        fs.mkdirSync(at(folder), { recursive: true });
    const stub = (name, body) => fs.writeFileSync(at("bin", name), `#!${executable("bash")}\n${body}\n`, { mode: 0o755 });
    const run = (...args) => {
        const result = spawnSync(executable("python3"), ["-B", path.join(shellDir, "scripts/recent-captures.py"), ...args],
            { env: { HOME: base, XDG_RUNTIME_DIR: at("run"), PATH: `${at("bin")}:${process.env.PATH}` }, encoding: "utf8" });
        assert.equal(result.status, 0, result.stderr);
        return JSON.parse(result.stdout);
    };
    const add = (file, age) => {
        fs.writeFileSync(at(file), "x");
        fs.utimesSync(at(file), 1_800_000_000 - age, 1_800_000_000 - age);
    };
    return { at, stub, run, add };
}

test("the newest captures come first, and a film brings its still and its length", t => {
    const f = captures(t);
    f.stub("ffmpeg", `echo run >> "${f.at("runs")}"; case "$*" in *broken*) exit 1;; esac\necho "  Duration: 00:00:41.70, start: 0.0" >&2; echo jpg > "\${@: -1}"`);
    f.add("Pictures/Screenshots/old 100%.png", 60);
    f.add("Videos/Screen Recordings/film.mp4", 30);
    f.add("Videos/Screen Recordings/broken.mp4", 20);
    f.add("Pictures/Screenshots/new.png", 10);
    f.add("Pictures/Screenshots/notes.txt", 1);
    // The list alone waits for nothing.
    let items = f.run().items;
    assert.deepEqual(items.map(item => item.name), ["new.png", "broken.mp4", "film.mp4", "old 100%.png"]);
    assert.ok(items[3].url.endsWith("/old%20100%25.png"));
    assert.ok(!fs.existsSync(f.at("runs")) && items.every(item => !item.still));

    items = f.run("--films").items;
    assert.equal(items[2].seconds, 42);
    assert.ok(fs.existsSync(new URL(items[2].still)));
    assert.equal(items[1].still, undefined, "a film that can't be read has none");
    // Made once: from here on the list has it at once.
    assert.equal(f.run().items[2].seconds, 42);
    f.run("--films");
    assert.equal(fs.readFileSync(f.at("runs"), "utf8").trim().split("\n").length, 3, "only the broken one is tried again");
    assert.deepEqual(fs.readdirSync(f.at("run/cybexos/films")).filter(name => name.includes("part")), []);
});

test("software encoding is known from what screen-record says", t => {
    const f = captures(t);
    for (const [line, software] of [["wf-recorder software", true], ["wf-recorder vaapi /dev/dri/renderD128", false]]) {
        f.stub("screen-record", `[ "$1" = --encoder ] && echo "${line}"`);
        fs.utimesSync(f.at("bin/screen-record"), 1, software ? 1 : 2);
        assert.equal(f.run("--encoder").software, software, line);
    }
});
