// Qt 6.12's incremental garbage collector can miss the JavaScript wrapper of
// a QML object that only its parents keep alive, and the object's own
// properties go with the wrapper. Inside a Flickable that happened to the
// steps view Ask Cybex's reply had until 2026-12-28: read from the action row outside, its `count` came
// back undefined and the "N steps" toggle vanished (assistant-reply-views.py
// with the full Dutch catalog). A shell object in a scroll view whose own
// properties are read from outside it must be held in a property of the
// file's root, `held`, so ordinary marking reaches it.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir } = require("./shell.cjs");

function qmlFiles(dir = "") {
    return fs.readdirSync(path.join(shellDir, dir), { withFileTypes: true }).flatMap(entry => {
        const relative = path.join(dir, entry.name);
        return entry.isDirectory() ? qmlFiles(relative) : entry.name.endsWith(".qml") ? [relative] : [];
    });
}

function block(source, open) {
    let depth = 0;
    for (let i = open; i < source.length; i++) {
        if (source[i] === "{") depth++;
        else if (source[i] === "}" && --depth === 0) return i + 1;
    }
    return source.length;
}

function members(file) {
    const source = fs.readFileSync(path.join(shellDir, file), "utf8");
    return new Set([...source.matchAll(/^\s*(?:readonly\s+|required\s+)?property\s+\S+\s+(\w+)/gm),
        ...source.matchAll(/^\s*function\s+(\w+)/gm)].map(match => match[1]));
}

// Every shell object inside a Flickable, ListView or GridView whose own
// properties or functions are used outside it, with what is used.
function readAcross(file, types) {
    const source = fs.readFileSync(path.join(shellDir, file), "utf8");
    const found = [];
    for (const view of source.matchAll(/\b(?:Flickable|ListView|GridView)\s*\{/g)) {
        const open = view.index + view[0].length - 1;
        const close = block(source, open);
        const inside = source.slice(open, close);
        const outside = source.slice(0, view.index) + source.slice(close);
        for (const object of inside.matchAll(/\b([A-Z]\w*)\s*\{\s*(?:[^{}]*?\n)?\s*id:\s*(\w+)/g)) {
            const [, type, id] = object;
            if (!types.has(type)) continue;
            const own = members(types.get(type));
            const used = [...outside.matchAll(new RegExp(`\\b${id}\\.(\\w+)`, "g"))]
                .map(match => match[1]).filter(name => own.has(name));
            if (used.length > 0) found.push({ file, id, used: [...new Set(used)] });
        }
    }
    return found;
}

test("objects in a scroll view that are read from outside it are held by the root", () => {
    const files = qmlFiles();
    const types = new Map(files.map(file => [path.basename(file, ".qml"), file]));
    const across = files.flatMap(file => readAcross(file, types));
    assert.ok(across.some(entry => entry.file === path.join("Popovers", "Today", "TodayPopover.qml")
        && entry.id === "dayTile"), "the scan still finds Today's tiles");
    for (const { file, id, used } of across) {
        const source = fs.readFileSync(path.join(shellDir, file), "utf8");
        const held = source.match(/^    readonly property var held: \[([^\]]*)\]/m);
        assert.ok(held && held[1].split(",").map(name => name.trim()).includes(id),
            `${file}: ${id} is read from outside its scroll view (${used.join(", ")}); add it to the root's held`);
    }
});
