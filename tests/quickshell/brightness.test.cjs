const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir } = require("./shell.cjs");

function read(relative) {
    return fs.readFileSync(path.join(shellDir, relative), "utf8");
}

// Which screen is in front of you decides whether brightness is a sysfs
// backlight or an Apple display on USB HID. brightness-control is where that
// decision lives; a view or singleton that reaches for a tool itself gets it
// wrong the moment the laptop is docked, and gets it wrong silently — it
// moves the closed lid's panel and reads back that panel's level.
test("the shell never picks a brightness backend for itself", () => {
    const walk = dir => fs.readdirSync(dir, { withFileTypes: true })
        .flatMap(entry => {
            const full = path.join(dir, entry.name);
            if (entry.isDirectory())
                return ["assets", "scripts"].includes(entry.name) ? [] : walk(full);
            return /\.(?:qml|js)$/.test(entry.name) ? [full] : [];
        });

    for (const file of walk(shellDir)) {
        const label = path.relative(shellDir, file).split(path.sep).join("/");
        assert.doesNotMatch(fs.readFileSync(file, "utf8"),
            /"(?:brightnessctl|asdcontrol)"/,
            `${label} must go through brightness-control, not a backend directly`);
    }
});

test("SysInfo reads and writes brightness through brightness-control", () => {
    const sys = read("Common/SysInfo.qml");

    assert.match(sys,
        /readonly property string brightnessTool:\s*\n?\s*"brightness-control"/);
    assert.match(sys, /command:\s*\[root\.brightnessTool, "get"\]/,
        "the reading must come from the same helper that writes it");
    assert.match(sys, /\[root\.brightnessTool, "set",/,
        "the slider must write an absolute percent");

    // The old sysfs fast path read the laptop backlight whatever was plugged
    // in. It is not a fast path worth having if the number is the wrong one.
    assert.doesNotMatch(sys, /class\/backlight|max_brightness/,
        "no direct sysfs backlight reads may come back");

    // A drag emits a value on every mouse move; one process per move is not
    // survivable when each costs tens of milliseconds.
    const setter = sys.slice(sys.indexOf("function setBrightness"),
        sys.indexOf("Process {", sys.indexOf("function setBrightness")));
    assert.match(setter, /brightness = pct/,
        "the reading must follow the pointer so the slider stays live");
    assert.match(setter, /brightnessWrite\.restart\(\)/,
        "the write itself must be coalesced onto the last value");

    // A read that overtakes an unlanded write drags the slider backwards.
    assert.match(sys,
        /function refreshBrightness\(\) \{[\s\S]{0,200}?brightnessWrite\.running[\s\S]{0,80}?brightnessSettle\.running/);
});

test("the OSD wheel waits for a real reading before stepping brightness", () => {
    // Brightness is -1 until something reads it (nothing does at login), so
    // a step computed from it would set the display to about 4 %.
    const osd = read("OsdWindow.qml");
    const wheel = osd.slice(osd.indexOf("function step(steps)"));
    const guard = wheel.indexOf("SysInfo.brightness < 0");
    assert.ok(guard > 0, "the wheel must check for an unread brightness");
    assert.ok(guard < wheel.indexOf("SysInfo.setBrightness("),
        "the check must come before any write");
    assert.match(wheel, /SysInfo\.brightness < 0\) \{[^}]*SysInfo\.refreshBrightness\(\);/,
        "an unread wheel asks for the reading instead");
});

test("a refresh during a running read re-reads once that read settles", () => {
    const vm = require("node:vm");
    const sys = read("Common/SysInfo.qml");
    const refresh = sys.match(/^    function refreshBrightness\(\) \{[^]*?^    }/m)[0];
    const block = sys.slice(sys.indexOf("id: brightnessRead"));
    const edge = block.match(/onRunningChanged: \{([^]*?)\n        \}/)[1];
    let starts = 0;
    const later = [];
    const ctx = {
        brightnessReadPending: false,
        brightnessWrite: { running: false },
        brightnessSettle: { running: false },
        brightnessSet: { running: false },
        brightnessRead: {
            _running: false,
            get running() { return this._running; },
            set running(value) { if (value) starts++; this._running = value; }
        },
        Qt: { callLater: fn => later.push(fn) }
    };
    ctx.root = ctx;
    vm.createContext(ctx);
    vm.runInContext(refresh, ctx);
    const settle = () => {
        ctx.brightnessRead._running = false;
        vm.runInContext("(function (running) {" + edge + "})(false)", ctx);
        later.splice(0).forEach(fn => fn());
    };

    ctx.refreshBrightness();
    assert.equal(starts, 1);
    // Key repeat: several pings while that read is still out.
    ctx.refreshBrightness();
    ctx.refreshBrightness();
    assert.equal(starts, 1, "a running read is not interrupted");
    settle();
    assert.equal(starts, 2, "the pings coalesce into exactly one re-read");
    settle();
    assert.equal(starts, 2, "and nothing more once it is answered");

    // A local write in flight still owns the next read.
    ctx.brightnessSettle.running = true;
    ctx.refreshBrightness();
    assert.equal(starts, 2);
});

test("brightness-control keeps the verbs its callers use", () => {
    const script = fs.readFileSync(path.resolve(shellDir,
        "../../assets/scripts/brightness-control"), "utf8");
    const bindings = fs.readFileSync(path.resolve(shellDir,
        "../hypr/bindings.lua"), "utf8");

    for (const verb of ["up", "down", "set", "get"])
        assert.ok(script.includes(verb), `brightness-control must handle ${verb}`);
    // The keybinds are the other caller, and they predate the slider.
    assert.match(bindings, /brightness-control up 5/);
    assert.match(bindings, /brightness-control down 5/);
});

test("a computer without a screen backlight has no brightness, whatever other lights it has", () => {
    // brightnessctl left to itself takes the first light there is: on a
    // desktop PC the Caps Lock LED, so the Control Center showed a slider at 0%.
    const { spawnSync } = require("node:child_process");
    const dir = fs.mkdtempSync(path.join(require("node:os").tmpdir(), "brightness-"));
    try {
        fs.writeFileSync(path.join(dir, "brightnessctl"), `#!/bin/sh
case " $* " in
  *" --class=backlight "*) [ -n "$PANEL" ] || { echo "Failed to read any devices of class 'backlight'." >&2; exit 1; }
    echo "intel_backlight,backlight,300,72%,416" ;;
  *) echo "input3::capslock,leds,0,0%,1" ;;
esac
`, { mode: 0o755 });
        const get = env => spawnSync("bash", [path.join(shellDir, "../../assets/scripts/brightness-control"), "get"],
            { env: { ...process.env, PATH: dir + ":" + process.env.PATH, XDG_RUNTIME_DIR: dir, ...env }, encoding: "utf8" }).stdout.trim();
        assert.equal(get({ PANEL: "1" }), "72");
        assert.equal(get({}), "");
    } finally {
        fs.rmSync(dir, { recursive: true });
    }
});

test("the keyboard's light moves by its own steps, and says so", () => {
    const { spawnSync } = require("node:child_process");
    const dir = fs.mkdtempSync(path.join(require("node:os").tmpdir(), "brightness-"));
    try {
        const lamp = path.join(dir, "lamp"), pings = path.join(dir, "pings");
        fs.writeFileSync(path.join(dir, "brightnessctl"), `#!/bin/sh
now=$(cat "${lamp}")
case " $* " in
  *" set "*) [ "$2" = "--device=tpacpi::kbd_backlight" ] || exit 1; for last; do :; done; echo "$last" > "${lamp}" ;;
  *) [ "$MAX" -gt 0 ] || exit 1; echo "tpacpi::kbd_backlight,leds,$now,0%,$MAX" ;;
esac
`, { mode: 0o755 });
        fs.writeFileSync(path.join(dir, "cybexos-runtime"), `#!/bin/sh\necho "$*" >> "${pings}"\n`, { mode: 0o755 });
        const press = (max, from, ...words) => {
            fs.writeFileSync(lamp, String(from));
            fs.writeFileSync(pings, "");
            const run = spawnSync("bash", [path.join(shellDir, "../../assets/scripts/brightness-control"), "keyboard", ...words],
                { env: { ...process.env, PATH: dir + ":" + process.env.PATH, XDG_RUNTIME_DIR: dir, MAX: String(max) }, encoding: "utf8" });
            return [run.status, Number(fs.readFileSync(lamp, "utf8")), fs.readFileSync(pings, "utf8").trim()];
        };
        assert.deepEqual(press(2, 1, "up"), [0, 2, "ipc osd keyboard"]);
        assert.deepEqual(press(2, 2, "up"), [0, 2, "ipc osd keyboard"], "the end still answers");
        assert.deepEqual(press(2, 0, "down"), [0, 0, "ipc osd keyboard"]);
        assert.deepEqual(press(2, 2, "cycle"), [0, 0, "ipc osd keyboard"]);
        assert.deepEqual(press(3, 1, "cycle"), [0, 2, "ipc osd keyboard"]);
        assert.deepEqual(press(255, 100, "up"), [0, 126, "ipc osd keyboard"], "a long range by a tenth");
        assert.deepEqual(press(3, 0, "set", "66"), [0, 2, "ipc osd keyboard"]);
        assert.deepEqual(press(0, 0, "up"), [1, 0, ""], "a keyboard without one");
        assert.equal(press(3, 0, "set", "bright")[0], 2);
        assert.equal(press(3, 0)[0], 2);
    } finally {
        fs.rmSync(dir, { recursive: true });
    }
});
