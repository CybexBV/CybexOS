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

test("each icon name is searched once until the installed applications change", () => {
    const source = read("Common/Icons.qml");
    const searched = [];
    const context = {
        Quickshell: { iconPath: (name, check) => {
            searched.push([name, check]);
            return name === "firefox" ? "image://icon/firefox" : "";
        } },
        known: {}
    };
    context.root = context;
    vm.createContext(context);
    vm.runInContext(functionBody(source, "path"), context);
    vm.runInContext(functionBody(source, "forget"), context);

    for (let round = 0; round < 3; round++) {
        assert.equal(context.path("firefox"), "image://icon/firefox");
        assert.equal(context.path("not-an-icon"), "");
    }
    assert.equal(context.path(""), "");
    assert.equal(context.path(undefined), "");
    assert.deepEqual(searched, [["firefox", true], ["not-an-icon", true]]);

    context.forget();
    context.path("not-an-icon");
    assert.equal(searched.length, 3, "forgetting searches again");
    assert.match(source, /target:\s*DesktopEntries\.applications\s+function onValuesChanged\(\) \{ settle\.restart\(\); \}/,
        "a newly installed application's icon is found once the entries settle");
    assert.match(source, /id:\s*settle\s+interval:\s*2000\s+onTriggered:\s*root\.forget\(\)/);
});

test("the launcher's hidden rows wait for the desktop's first frame", () => {
    assert.match(read("LauncherView.qml"),
        /model:\s*FirstFrame\.passed \|\| Launcher\.open \? root\.rows : \[\]/);
    const gate = read("Common/FirstFrame.qml");
    assert.match(gate, /readonly property bool drawn:\s*Welcome\.wallpaperDrawn/);
    assert.match(gate, /onDrawnChanged:\s*if \(drawn\) settle\.start\(\)/);
    assert.match(gate, /Component\.onCompleted:\s*if \(drawn\) settle\.start\(\)/);
    // A shell whose wallpaper never draws still fills the launcher.
    assert.match(gate, /running:\s*!root\.passed\s+interval:\s*5000\s+onTriggered:\s*root\.passed = true/);
});
