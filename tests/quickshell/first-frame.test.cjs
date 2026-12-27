// The shell's first frame after login: icon lookups are remembered, and the
// launcher's hidden rows wait until the desktop has drawn (Common/Icons.qml,
// Common/FirstFrame.qml).
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const { shellDir } = require("./shell.cjs");

function read(rel) {
    return fs.readFileSync(path.join(shellDir, rel), "utf8");
}

function qmlFiles(dir, found = []) {
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
        const full = path.join(dir, entry.name);
        if (entry.isDirectory() && !entry.name.startsWith(".") && !["tests", "assets"].includes(entry.name))
            qmlFiles(full, found);
        else if (entry.name.endsWith(".qml"))
            found.push(full);
    }
    return found;
}

function functionBody(source, name) {
    const start = source.indexOf(`function ${name}(`);
    assert.notEqual(start, -1, `${name}() is missing`);
    let depth = 0;
    for (let index = source.indexOf("{", start); index < source.length; index++) {
        if (source[index] === "{") depth++;
        else if (source[index] === "}" && --depth === 0)
            return source.slice(start, index + 1).replace(/\)\s*:\s*\w+\s*\{/, ") {");
    }
    return source.slice(start);
}

test("only the icon memory asks Qt whether the theme has an icon", () => {
    for (const file of qmlFiles(shellDir)) {
        const rel = path.relative(shellDir, file);
        if (rel === path.join("Common", "Icons.qml"))
            continue;
        assert.doesNotMatch(fs.readFileSync(file, "utf8"), /Quickshell\.iconPath\([^()]*,\s*true\s*\)/,
            `${rel} searches the icon theme directly; use Icons.path`);
    }
});

test("each icon name is searched once; names without an icon again once the applications change", () => {
    const source = read("Common/Icons.qml");
    const searched = [];
    const icons = new Set(["firefox"]);
    let replaced = 0;
    // The installed applications' entries and the icon names they use.
    const entries = [{ icon: "firefox" }, { icon: "not-an-icon" }, { icon: "__proto__" }, { icon: undefined }];
    const context = {
        Quickshell: { iconPath: (name, check) => {
            searched.push([name, check]);
            return icons.has(name) ? `image://icon/${name}` : "";
        } },
        DesktopEntries: { applications: { values: entries } }
    };
    // `root.memo` as QML has it: replacing it is what bindings notice.
    let memo = { names: Object.create(null), count: 0 };
    context.root = {};
    Object.defineProperty(context.root, "memo", { get: () => memo, set: value => { memo = value; replaced++; } });
    vm.createContext(context);
    for (const name of ["path", "forget", "recheck"])
        vm.runInContext(functionBody(source, name), context);

    // A lookup runs inside a binding: it must change no property, or QML
    // reports a binding loop and evaluates it again.
    assert.doesNotMatch(functionBody(source, "path"), /root\.\w+\s*(=[^=]|\+\+|--)/);

    for (let round = 0; round < 3; round++) {
        assert.equal(context.path("firefox"), "image://icon/firefox");
        assert.equal(context.path("not-an-icon"), "");
    }
    assert.equal(context.path(""), "");
    assert.equal(context.path(undefined), "");
    assert.deepEqual(searched, [["firefox", true], ["not-an-icon", true]]);
    // A name like "__proto__" is remembered like any other.
    context.path("__proto__");
    context.path("__proto__");
    assert.equal(searched.length, 3);
    assert.equal(replaced, 0, "lookups replace nothing");

    // Rechecking asks only the names that had no icon and that an entry
    // uses, and replaces the memory only when one has one now.
    context.path("notification-only");
    assert.equal(searched.length, 4);
    context.recheck();
    assert.deepEqual(searched.slice(4).map(([name]) => name).sort(), ["__proto__", "not-an-icon"]);
    assert.equal(replaced, 0, "nothing new, so nothing to update");
    icons.add("not-an-icon");
    context.recheck();
    assert.equal(replaced, 1);
    assert.equal(context.path("not-an-icon"), "image://icon/not-an-icon");
    assert.equal(searched.filter(([name]) => name === "firefox").length, 1, "found icons are not searched again");

    context.forget();
    assert.equal(replaced, 2);
    context.path("firefox");
    assert.equal(searched.filter(([name]) => name === "firefox").length, 2, "forgetting searches everything again");

    // The memory starts afresh instead of growing without end.
    for (let index = 0; index < 2100; index++)
        context.path(`notification-icon-${index}`);
    assert.ok(memo.count <= 2000, `${memo.count} names remembered`);
    const before = searched.length;
    assert.equal(context.path("notification-icon-2099"), "");
    assert.equal(searched.length, before, "the newest names are still remembered");
    assert.equal(replaced, 2);

    assert.match(read("Common/OmarchyApplications.qml"),
        /function refreshIcons\(\) \{ Icons\.forget\(\); appsChanged\(\); \}/,
        "a plugin's refresh request finds icons again");
    assert.match(source, /target:\s*DesktopEntries\.applications\s+function onValuesChanged\(\) \{ if \(FirstFrame\.passed\) settle\.restart\(\); \}/,
        "a newly installed application's icon is found once the entries settle");
    // The entries the shell starts with arrive before the first frame has
    // passed; the answers so far saw them.
    assert.match(source, /id:\s*settle\s+interval:\s*2000\s+onTriggered:\s*root\.recheck\(\)/);
    assert.doesNotMatch(source, /property bool started/);
});

test("native icon index handles lookups without calling Quickshell.iconPath", () => {
    const source = read("Common/Icons.qml");
    let qtCalls = 0;
    let refreshes = 0;
    const map = new Map([["firefox", "file:///icons/firefox.svg"]]);
    let memo = { names: Object.create(null), count: 0 };
    let replaced = 0;
    const context = {
        Quickshell: { iconPath: () => { qtCalls++; return "should-not-run"; } },
        DesktopEntries: { applications: { values: [] } },
        root: {
            nativeIndex: {
                path: key => map.get(key) || "",
                refresh: () => { refreshes++; }
            }
        }
    };
    Object.defineProperty(context.root, "memo", { get: () => memo, set: value => { memo = value; replaced++; } });
    vm.createContext(context);
    for (const name of ["path", "forget", "recheck"])
        vm.runInContext(functionBody(source, name), context);

    assert.equal(context.path("firefox"), "file:///icons/firefox.svg");
    assert.equal(context.path("missing"), "");
    assert.equal(qtCalls, 0);
    context.recheck();
    assert.equal(refreshes, 1);
    assert.equal(replaced, 0, "native refresh updates bindings via revisionChanged");
    context.forget();
    assert.equal(refreshes, 2);
    assert.equal(replaced, 1);
    assert.equal(qtCalls, 0);
});

test("FirstFrame passes shortly after the wallpaper's first frame", () => {
    // Icons asks again for missing icons only once it has passed (Icons.qml).
    const gate = read("Common/FirstFrame.qml");
    assert.match(gate, /readonly property bool drawn:\s*Welcome\.wallpaperDrawn/);
    assert.match(gate, /onDrawnChanged:\s*if \(drawn && !passed\) settle\.start\(\)/);
    assert.match(gate, /Component\.onCompleted:\s*if \(drawn\) settle\.start\(\)/);
    // A shell whose wallpaper never draws still passes it.
    assert.match(gate, /running:\s*!root\.passed\s+interval:\s*5000\s+onTriggered:\s*root\.passed = true/);
    assert.match(gate, /property bool barShown:\s*false/);
    assert.match(gate, /readonly property bool barReady:\s*barShown \|\| passed/);
    assert.match(read("Bar/Bar.qml"), /function onFrameSwapped\(\)\s*\{\s*barWindow\.drawnOnce = true;\s*FirstFrame\.barDrawn\(\);/);
    // The closed launcher keeps its rows from the start: making them after
    // the first frame kept a VM's shell from answering for seconds (one
    // missing app icon is a 2 s search there), just as tests and people
    // began to use it.
    assert.match(read("LauncherView.qml"), /model:\s*root\.emojiGrid \? \[\] : root\.rows\n/);
    assert.match(read("LauncherView.qml"), /id: appTiles[\s\S]*?items: LauncherProviders\.homeRows/);
});

test("startup never instantiates system D-Bus singletons before the bar draws", () => {
    // Only the dedicated lazy bridges may touch Quickshell's system D-Bus
    // singletons (PowerProfiles, UPower, Networking, Bluetooth). Startup
    // singletons and drawers read through their non-blocking wrappers.
    const bridges = new Set([
        path.join("Common", "PowerProfilesBridge.qml"),
        path.join("Common", "UPowerBridge.qml"),
        path.join("Common", "NetworkingBridge.qml"),
        path.join("Common", "BluetoothBridge.qml"),
    ]);
    for (const file of qmlFiles(shellDir)) {
        const rel = path.relative(shellDir, file);
        if (bridges.has(rel))
            continue;
        const stripped = fs.readFileSync(file, "utf8")
            .replace(/"(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'/g, '""')
            .replace(/\/\/[^\n]*/g, "");
        assert.doesNotMatch(stripped, /(?:^|[^.\w])(?:PowerProfiles|UPower|Networking|Bluetooth)\./,
            `${rel} touches a system D-Bus singleton directly instead of going through a lazy bridge`);
    }

    for (const rel of bridges) {
        const source = read(rel);
        assert.doesNotMatch(source, /pragma Singleton/, `${rel} must be a lazy QtObject, not a singleton`);
    }

    const shell = read("shell.qml");
    assert.match(shell, /function onBarReadyChanged\(\)[\s\S]{0,120}?Qt\.callLater\(shell\.startSystemServices\)/);
    for (const call of ["PowerProfileState.ensure()", "Battery.ensure()", "WifiState.ensure()", "BluetoothState.ensure()"])
        assert.ok(shell.includes(call), `shell.qml must start ${call} after FirstFrame.barReady`);

    const wrappers = [
        ["Common/PowerProfileState.qml", "PowerProfilesBridge.qml", "StartServiceByName", "org.freedesktop.UPower.PowerProfiles"],
        ["Common/Battery.qml", "UPowerBridge.qml", "StartServiceByName", "org.freedesktop.UPower"],
        ["Common/WifiState.qml", "NetworkingBridge.qml", "GetNameOwner", "org.freedesktop.NetworkManager"],
        ["Common/BluetoothState.qml", "BluetoothBridge.qml", "GetNameOwner", "org.bluez"],
    ];
    for (const [rel, bridge, method, busName] of wrappers) {
        const source = read(rel);
        // Must stay free of FirstFrame (which reads Welcome -> Settings -> Activity)
        // so singleton creation can never recurse.
        assert.doesNotMatch(source, /\bFirstFrame\b/,
            `${rel} must not depend on FirstFrame (orchestrate from shell.qml instead)`);
        assert.match(source, /function ensure\(\): void/, `${rel} must expose ensure()`);
        assert.match(source, new RegExp(`\\b${method}\\b`), `${rel} must probe via ${method} off-thread`);
        assert.match(source, new RegExp(busName.replace(/\./g, "\\.")), `${rel} must probe ${busName}`);
        assert.match(source, new RegExp(`active:\\s*root\\.daemonReady[\\s\\S]{0,120}?source:\\s*active \\? "${bridge}" : ""`),
            `${rel} must load ${bridge} only once daemonReady is true`);
    }

    // PowerProfileState starts in Balanced (not power saver) and queues a
    // user selection made before the daemon finishes starting.
    const powerState = read("Common/PowerProfileState.qml");
    assert.match(powerState, /readonly property int profile:\s*bridge \? bridge\.profile : balancedValue/);
    assert.match(powerState, /readonly property bool powerSaver:\s*profile === powerSaverValue/);
    assert.match(powerState, /pendingProfile = value;\s*ensure\(\);/);
    assert.match(powerState, /onBridgeChanged:[\s\S]{0,160}?bridge\.setProfile\(target\)/);
});
