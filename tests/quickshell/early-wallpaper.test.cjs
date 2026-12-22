// The desktop from the boot splash's last frame on: the early wallpaper
// (desktop/hypr/early_wallpaper.lua) that Hyprland starts first thing, the
// shell's wallpaper that takes its place without a flat frame
// (Common/EarlyWallpaper.qml, shell.qml), and the menubar fading in once it
// has (Bar/Bar.qml).
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const vm = require("node:vm");
const { spawn, spawnSync } = require("node:child_process");
const { root, luaBinary } = require("./keybindings-support.cjs");
const { shellDir } = require("./shell.cjs");

const lua = luaBinary();
const needsLua = { skip: lua ? false : "Lua is required: run these tests through nix develop" };
const hypr = path.join(root, "desktop/hypr");
const read = rel => fs.readFileSync(path.join(shellDir, rel), "utf8");
// Resolved once: some runs below give the shell a PATH without it.
const sh = spawnSync("sh", ["-c", "command -v sh"], { encoding: "utf8" }).stdout.trim() || "/bin/sh";

function scratch(t) {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "cybexos-early-wallpaper-"));
    t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
    return dir;
}

// Runs `code` after the hypr modules are on the path; returns stdout.
function runLua(code, env = {}) {
    const result = spawnSync(lua, ["-"], {
        input: `package.path = ${JSON.stringify(hypr + "/?.lua;")} .. package.path\n${code}`,
        encoding: "utf8", env: { ...process.env, ...env },
    });
    assert.equal(result.status, 0, result.stderr);
    return result.stdout;
}

function tokens(overrides = {}) {
    return JSON.stringify({
        v: 1, mode: "dark", source: "fixed",
        colors: { background: "#2A2B30", text: "#f2f0ea" },
        font: { ui: "Figtree", mono: "JetBrainsMono Nerd Font", size: 14 },
        radius: 16, glass: false, wallpaper: "", ...overrides,
    }, null, 2);
}

function choose(t, files) {
    const dir = scratch(t);
    for (const [name, content] of Object.entries(files)) {
        fs.mkdirSync(path.dirname(path.join(dir, name)), { recursive: true });
        fs.writeFileSync(path.join(dir, name), content);
    }
    const out = runLua(`local early = require("early_wallpaper")
local color, picture = early.choose()
print(color .. "|" .. tostring(picture))`, { CYBEXOS_THEME_STATE_DIR: path.join(dir, "theme"), HOME: dir });
    const [color, picture] = out.trim().split("|");
    return { dir, color, picture: picture === "nil" ? null : picture };
}

test("the early wallpaper shows the exported wallpaper over the theme's base colour", needsLua, t => {
    const dir = scratch(t);
    const picture = path.join(dir, "Pictures/it's a sunset.JPG");
    fs.mkdirSync(path.dirname(picture), { recursive: true });
    fs.writeFileSync(picture, "jpeg");
    const chosen = choose(t, { "theme/tokens.json": tokens({ wallpaper: picture }) });
    assert.deepEqual([chosen.color, chosen.picture], ["#2a2b30", picture]);
});

test("without a picture the shell draws, the early wallpaper is the base colour alone", needsLua, t => {
    // No tokens yet: a fresh installation's dark base.
    assert.deepEqual(Object.values(choose(t, {})).slice(1), ["#1a1917", null]);
    // A malformed or foreign file is ignored as a whole.
    assert.equal(choose(t, { "theme/tokens.json": "{not json" }).color, "#1a1917");
    assert.equal(choose(t, { "theme/tokens.json": tokens({ v: 2 }) }).color, "#1a1917");
    assert.equal(choose(t, { "theme/tokens.json": tokens({ colors: { background: "red" } }) }).color, "#1a1917");
    // No wallpaper, a missing one, a video, an empty file or a relative path.
    const cases = { none: "", missing: "/nonexistent/wall.png", video: "VIDEO", empty: "EMPTY", relative: "wall.png" };
    for (const [name, wallpaper] of Object.entries(cases)) {
        const dir = scratch(t);
        const video = path.join(dir, "loop.mp4"), empty = path.join(dir, "blank.png");
        fs.writeFileSync(video, "mp4");
        fs.writeFileSync(empty, "");
        const value = wallpaper === "VIDEO" ? video : wallpaper === "EMPTY" ? empty : wallpaper;
        const chosen = choose(t, { "theme/tokens.json": tokens({ wallpaper: value }) });
        assert.deepEqual([chosen.color, chosen.picture], ["#2a2b30", null], name);
    }
});

test("the command records swaybg's process and this compositor, then becomes swaybg", needsLua, t => {
    const dir = scratch(t);
    const bin = path.join(dir, "bin"), runtime = path.join(dir, "run");
    fs.mkdirSync(bin);
    fs.mkdirSync(runtime, { mode: 0o700 });
    const record = path.join(dir, "swaybg");
    fs.writeFileSync(path.join(bin, "swaybg"), `#!/bin/sh
printf '%s\\n' "$$" > '${record}.pid'
for a in "$@"; do printf '%s\\n' "$a"; done > '${record}.args'
`);
    fs.chmodSync(path.join(bin, "swaybg"), 0o755);
    const picture = "/home/me/Pictures/it's a \"sunset\" $HOME.jpg";
    const command = color => runLua(`local early = require("early_wallpaper")
io.write(early.command(${JSON.stringify(color)}, ${color === "#1a1917" ? "nil" : JSON.stringify(picture)}))`);
    const run = (script, env) => spawnSync(sh, ["-c", script], {
        encoding: "utf8", env: { ...process.env, PATH: `${bin}:${process.env.PATH}`, ...env },
    });
    const env = { XDG_RUNTIME_DIR: runtime, HYPRLAND_INSTANCE_SIGNATURE: "abc_123_456" };

    let result = run(command("#2a2b30"), env);
    assert.equal(result.status, 0, result.stderr);
    const marker = fs.readFileSync(path.join(runtime, "cybexos/early-wallpaper"), "utf8");
    const pid = fs.readFileSync(`${record}.pid`, "utf8").trim();
    assert.equal(marker, `${pid} abc_123_456\n`, "the marker names the process swaybg runs as");
    assert.deepEqual(fs.readFileSync(`${record}.args`, "utf8").trim().split("\n"),
        ["-o", "*", "-c", "#2a2b30", "-m", "fill", "-i", picture]);
    assert.equal(fs.statSync(path.join(runtime, "cybexos")).mode & 0o777, 0o700);

    run(command("#1a1917"), env);
    assert.deepEqual(fs.readFileSync(`${record}.args`, "utf8").trim().split("\n"), ["-o", "*", "-c", "#1a1917"]);

    // Without swaybg, or a runtime directory to say so in, nothing starts and
    // no marker promises an early wallpaper.
    fs.rmSync(path.join(runtime, "cybexos"), { recursive: true });
    fs.rmSync(`${record}.pid`);
    result = spawnSync(sh, ["-c", command("#2a2b30")], { encoding: "utf8",
        env: { ...process.env, PATH: path.join(dir, "none"), ...env } });
    assert.equal(result.status, 0);
    assert.ok(!fs.existsSync(path.join(runtime, "cybexos/early-wallpaper")));
    const { XDG_RUNTIME_DIR: _, ...noRuntime } = { ...process.env, ...env };
    result = spawnSync(sh, ["-c", command("#2a2b30")], { encoding: "utf8",
        env: { ...noRuntime, PATH: `${bin}:${process.env.PATH}` } });
    assert.notEqual(result.status, 0);
    assert.ok(!fs.existsSync(`${record}.pid`), "swaybg did not start");
});

test("Hyprland starts the early wallpaper before the session, and the session whatever happens", needsLua, () => {
    const harness = `
local calls = {}
local handlers = {}
hl = { on = function(name, fn) handlers[name] = fn end,
  exec_cmd = function(cmd) calls[#calls + 1] = cmd end }
%PRELOAD%
dofile(${JSON.stringify(path.join(hypr, "autostart.lua"))})
assert(#calls == 0, "nothing runs before Hyprland's first frame")
handlers["hyprland.start"]()
for _, cmd in ipairs(calls) do print((cmd:gsub("\\n", " | "))) end
print("error: " .. tostring(rawget(_G, "__cybexos_early_wallpaper_error")))`;
    const working = runLua(harness.replace("%PRELOAD%", ""), { CYBEXOS_THEME_STATE_DIR: "/nonexistent" }).trim().split("\n");
    assert.equal(working.length, 3, working.join("\n"));
    assert.match(working[0], /exec swaybg -o '\*' -c '#1a1917'$/);
    assert.equal(working[1], "cybexos-session-start");
    assert.equal(working[2], "error: nil");
    const broken = runLua(harness.replace("%PRELOAD%",
        'package.preload.early_wallpaper = function() error("broken module") end')).trim().split("\n");
    assert.equal(broken[0], "cybexos-session-start");
    assert.match(broken[1], /broken module/);
    // hyprland.lua reloads it with the other modules.
    assert.match(fs.readFileSync(path.join(hypr, "hyprland.lua"), "utf8"), /"autostart", "early_wallpaper",/);
});

test("the compositor fades the early wallpaper in at the display's own size", () => {
    const look = fs.readFileSync(path.join(hypr, "looknfeel.lua"), "utf8");
    // Only a fade, and beneath the shell's wallpaper whichever maps first.
    assert.match(look, /hl\.layer_rule\(\{\s*name = "early-wallpaper",\s*match = \{ namespace = "\^wallpaper\$" \},\s*animation = "fade",\s*order = 1,\s*\}\)/);
    assert.match(look, /hl\.animation\(\{ leaf = "monitorAdded", enabled = false \}\)/);
    // The shell's own layers appear at once; swaybg's is not one of them.
    const shellLayers = new RegExp(look.match(/name = "quickshell-no-animation",\s*match = \{ namespace = \[\[([^\]]+)\]\]/)[1]);
    assert.ok(shellLayers.test("qs-wallpaper") && !shellLayers.test("wallpaper"));
});

// ---- the shell ----------------------------------------------------------

function functionBody(source, name) {
    const start = source.indexOf(`function ${name}(`);
    assert.notEqual(start, -1, `${name}() is missing`);
    let depth = 0;
    for (let index = source.indexOf("{", start); index < source.length; index++) {
        if (source[index] === "{") depth++;
        else if (source[index] === "}" && --depth === 0)
            return source.slice(start, index + 1);
    }
    throw new Error(`${name}() is unterminated`);
}

// EarlyWallpaper's bookkeeping, with its marker file and stop process doubled.
function earlyWallpaper(markerText) {
    const source = read("Common/EarlyWallpaper.qml");
    const context = {
        instance: "abc_123_456", markerPath: "/run/user/1000/cybexos/early-wallpaper",
        pid: 0, waiting: 0, shown: false, rechecked: false, stopScript: "STOP", reloads: 0, stops: [],
    };
    Object.defineProperty(context, "underneath", { get: () => context.pid > 0 });
    context.marker = { reload: () => { context.reloads++; context.pid = context.parse(markerText()); } };
    context.stopper = { command: null, set running(value) { if (value) context.stops.push(this.command); } };
    vm.createContext(context);
    for (const name of ["parse", "hold", "shownBy", "dropped", "settle"])
        vm.runInContext(functionBody(source, name), context);
    return context;
}

test("the shell trusts only a marker for its own compositor", () => {
    // Read as the singleton is made, before the first window asks: text()
    // is the blocking read that loads it (a VM showed the shell's flat
    // frames over the early wallpaper for 8 s when it only checked loaded).
    assert.match(read("Common/EarlyWallpaper.qml"),
        /Component\.onCompleted: \{[^}]*const text = marker\.text\(\);\s*if \(marker\.loaded\)\s*pid = parse\(text\);/);
    const early = earlyWallpaper(() => "");
    assert.equal(early.parse("4242 abc_123_456\n"), 4242);
    for (const text of ["", "4242", "4242 another_instance", "0 abc_123_456", "-1 abc_123_456",
        "42x abc_123_456", "4242 abc_123_456 extra", "12345678901 abc_123_456"])
        assert.equal(early.parse(text), 0, JSON.stringify(text));
});

test("the early wallpaper stops once every wallpaper window has shown its picture", () => {
    const early = earlyWallpaper(() => "");
    early.pid = 4242;
    const first = early.hold(), second = early.hold();
    assert.ok(first && second && early.waiting === 2);
    early.shownBy(first);
    assert.deepEqual(early.stops, [], "one output still shows only the early wallpaper");
    early.shownBy(second);
    assert.equal(early.stops.length, 1);
    assert.deepEqual(JSON.parse(JSON.stringify(early.stops[0])),
        ["sh", "-c", "STOP", "sh", "4242", "abc_123_456", "/run/user/1000/cybexos/early-wallpaper"]);
    assert.equal(early.underneath, false, "a window made after this draws as it always did");
    assert.equal(early.hold(), false);
    early.shownBy(false);
    assert.equal(early.stops.length, 1, "stopped once");

    // A window that goes before it showed anything (its output went away)
    // no longer holds it.
    const unplugged = earlyWallpaper(() => "");
    unplugged.pid = 77;
    const kept = unplugged.hold(), gone = unplugged.hold();
    unplugged.shownBy(kept);
    unplugged.dropped(gone);
    assert.equal(unplugged.stops.length, 1);
});

test("a shell with no early wallpaper looks for one once, and stops one it finds", () => {
    let text = "";
    const restart = earlyWallpaper(() => text);
    assert.equal(restart.hold(), false, "a restarted shell draws as before");
    restart.shownBy(false);
    restart.shownBy(false);
    assert.equal(restart.reloads, 1);
    assert.deepEqual(restart.stops, []);
    // A marker that appeared only after the shell had started.
    text = "99 abc_123_456";
    const late = earlyWallpaper(() => text);
    late.shownBy(false);
    assert.equal(late.stops.length, 1);
    assert.equal(late.stops[0][4], "99");
});

test("the stop removes only the early wallpaper the marker names", async t => {
    const source = read("Common/EarlyWallpaper.qml");
    const script = source.match(/readonly property string stopScript: '([^']*)'/)[1];
    const dir = scratch(t);
    const marker = path.join(dir, "early-wallpaper");
    // A process whose name is swaybg's: a script's process takes its file's name.
    const start = name => {
        const file = path.join(dir, name);
        fs.writeFileSync(file, "#!/bin/sh\nwhile :; do sleep 0.05; done\n");
        fs.chmodSync(file, 0o755);
        const child = spawn(file, [], { stdio: "ignore" });
        const exited = new Promise(resolve => child.on("exit", (code, signal) => resolve(signal)));
        t.after(() => child.kill("SIGKILL"));
        return { pid: String(child.pid), exited };
    };
    const stop = (pid, instance) => spawnSync(sh, ["-c", script, "sh", pid, instance, marker], { encoding: "utf8" });
    const alive = pid => fs.existsSync(`/proc/${pid}`) && !/^State:\s+Z/m.test(fs.readFileSync(`/proc/${pid}/status`, "utf8"));
    const settle = () => new Promise(resolve => setTimeout(resolve, 150));

    for (const name of ["swaybg", ".swaybg-wrapped"]) {
        const early = start(name);
        await settle();
        fs.writeFileSync(marker, `${early.pid} abc_123_456\n`);
        assert.equal(stop(early.pid, "abc_123_456").status, 0);
        assert.equal(await early.exited, "SIGTERM", name);
        assert.ok(!fs.existsSync(marker));
    }

    // Another compositor's marker, or one naming another process: left alone.
    const early = start("swaybg");
    await settle();
    fs.writeFileSync(marker, `${early.pid} another_instance\n`);
    stop(early.pid, "abc_123_456");
    assert.ok(fs.existsSync(marker));
    fs.writeFileSync(marker, `${Number(early.pid) + 1} abc_123_456\n`);
    stop(early.pid, "abc_123_456");
    assert.ok(alive(early.pid));
    // The number now belongs to something else: the marker goes, the process stays.
    const other = start("not-swaybg");
    await settle();
    fs.writeFileSync(marker, `${other.pid} abc_123_456\n`);
    stop(other.pid, "abc_123_456");
    assert.ok(!fs.existsSync(marker));
    assert.ok(alive(other.pid));
});

test("the wallpaper window draws nothing over the early wallpaper until its picture is on screen", () => {
    const shell = read("shell.qml");
    const window = shell.slice(shell.indexOf("WlrLayershell.namespace: \"qs-wallpaper\"") - 1200,
        shell.indexOf("id: wallpaperImage"));
    assert.doesNotMatch(window, /#101116/, "the fallback is the theme's base colour, as the early wallpaper's");
    assert.match(window, /color: holding && wallpaperImage\.status === Image\.Loading \? "transparent" : Theme\.background/);
    assert.match(window, /Component\.onCompleted: holding = EarlyWallpaper\.hold\(\)/);
    assert.match(window, /Component\.onDestruction: if \(!presented\) EarlyWallpaper\.dropped\(holding\)/);
    // The second frame after the picture settled is the first known to carry it.
    assert.match(window, /settledFrames < 2\) \{\s*wallpaperImage\.Window\.window\.update\(\);\s*return;/);
    assert.match(window, /presented = true;\s*EarlyWallpaper\.shownBy\(wallpaperWindow\.holding\);/);
    // The welcome guide still waits for the first frame with the picture.
    assert.match(window, /return;\s*Welcome\.wallpaperReady\(\);/);
    // The safe-mode shell never stops it: the wallpaper stays behind it.
    assert.doesNotMatch(read("safe-mode/shell.qml"), /EarlyWallpaper/);
});

test("the menubar fades in with the desktop at the first start of a session", () => {
    const bar = read("Bar/Bar.qml");
    assert.match(bar, /property real entrance: Startup\.firstStart \? 0 : 1/);
    assert.match(bar, /entranceDue: drawnOnce && \(EarlyWallpaper\.underneath \|\| FirstFrame\.drawn \|\| FirstFrame\.passed\)/);
    assert.match(bar, /duration: Theme\.barEntranceDuration/);
    for (const id of ["slabLayer", "contentFrame"]) {
        const item = bar.slice(bar.indexOf(`id: ${id}`), bar.indexOf(`id: ${id}`) + 400);
        assert.match(item, /opacity: barWindow\.entrance/, id);
        assert.match(item, /y: barWindow\.hideShift \+ barWindow\.entranceShift/, id);
    }
    assert.match(read("Bar/ScreenCorners.qml"), /opacity: root\.shown \? root\.bar\.entrance : 0/);
    // Short, and under Reduce motion a short fade without movement.
    const theme = read("Common/Theme.qml");
    assert.match(theme, /barEntranceDuration: reducedMotion \? brief : calm/);
    assert.match(theme, /barEntranceTravel: reducedMotion \? 0 : 6/);
});
