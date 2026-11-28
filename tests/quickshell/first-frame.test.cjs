// The shell's first frame after login: icon lookups are remembered, and the
// launcher's hidden rows wait until the desktop has drawn (Common/Icons.qml,
// Common/FirstFrame.qml).
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const { shellDir, isVendored } = require("./shell.cjs");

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
        if (rel === path.join("Common", "Icons.qml") || isVendored(rel))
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

test("the launcher's hidden rows wait for the desktop's first frame", () => {
    const launcher = read("LauncherView.qml");
    assert.match(launcher, /model:\s*root\.warmRows >= root\.warmTarget \|\| Launcher\.open\s*\? root\.rows : root\.rows\.slice\(0, root\.warmRows\)/);
    // After the first frame, two rows at a time, so the shell keeps
    // answering between them; past a screenful and the list's cache.
    assert.match(launcher, /readonly property int warmTarget:\s*maxResults \+ 8\s+property int warmRows:\s*0/);
    assert.match(launcher, /running:\s*FirstFrame\.passed && root\.warmRows < root\.warmTarget\s+interval:\s*100\s+repeat:\s*true\s+onTriggered:\s*root\.warmRows \+= 2/);
    // Opening the launcher keeps its rows, so they don't vanish while it
    // fades out before they were all made.
    assert.match(functionBody(launcher, "prepareOpen"), /warmRows = warmTarget;\s*FirstFrame\.passed = true;/);
    const gate = read("Common/FirstFrame.qml");
    assert.match(gate, /readonly property bool drawn:\s*Welcome\.wallpaperDrawn/);
    // Once passed (the launcher opened first), a late wallpaper starts nothing.
    assert.match(gate, /onDrawnChanged:\s*if \(drawn && !passed\) settle\.start\(\)/);
    assert.match(gate, /Component\.onCompleted:\s*if \(drawn\) settle\.start\(\)/);
    // A shell whose wallpaper never draws still fills the launcher.
    assert.match(gate, /running:\s*!root\.passed\s+interval:\s*5000\s+onTriggered:\s*root\.passed = true/);
});
