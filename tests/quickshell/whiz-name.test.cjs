// The assistant's character is called Whiz; he was Wiz before
// (docs/assistant.md). Only the name people see changed: these tests keep
// "Wiz" out of the shell's and the installer's text, and keep the few places
// that still have to know the old name working.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir, load, isVendored } = require("./shell.cjs");
const { allKeys } = require("./i18n-keys.cjs");

const root = path.resolve(shellDir, "../..");
const A = load("AssistantHelpers.js");
const OLD = /\bWiz\b/;

// Where "Wiz" is still right: the names of his files and types, kept so
// personal configs, imports and saved state go on working.
//   Wiz.qml, Wiz.slint      a file name
//   Wiz {, .Wiz {           an instance of the type
//   .Wiz perch / as .Wiz)   the type in an annotation or a cast
//   Wiz Wiz.qml             the qmldir entry
//   import { Wiz }          the installer's Slint import
//   component Wiz           the installer's Slint component
const IDENTIFIER = /\bWiz(?=\.qml\b|\.slint\b)|(?:^\s*|\.)Wiz\s*\{\s*$|\.Wiz(?=\s+\w+:|\)\?)|^Wiz Wiz\.qml$|import \{ Wiz \}|component Wiz\b/;
// The one place the old name is spelled out on purpose: notifications saved
// before the rename were sent as "Wiz" and are still his.
const ALLOWED = new Set(['Common/AssistantHelpers.js:var OWN_APP_NAMES = [NOTIFY_APP_NAME, "Wiz"];']);

function files(dir, keep, skip = []) {
    const out = [];
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
        const full = path.join(dir, entry.name);
        if (entry.isDirectory()) {
            if (!skip.includes(entry.name) && !isVendored(full))
                out.push(...files(full, keep, skip));
        } else if (keep(entry.name)) {
            out.push(full);
        }
    }
    return out;
}

// Every line of these files that says "Wiz" for anything but a file or type name.
function oldNames(paths, base) {
    const found = [];
    for (const file of paths) {
        const relative = path.relative(base, file);
        fs.readFileSync(file, "utf8").split("\n").forEach((line, index) => {
            const rest = line.replace(new RegExp(IDENTIFIER.source, "g"), "");
            if (OLD.test(rest) && !ALLOWED.has(`${relative}:${line.trim()}`))
                found.push(`${relative}:${index + 1}: ${line.trim()}`);
        });
    }
    return found;
}

test("no text the shell translates says Wiz", () => {
    assert.deepEqual([...allKeys()].filter(key => OLD.test(key)), []);
    assert.ok(allKeys().has("Whiz") && allKeys().has("Ask Whiz"));
});

test("the Dutch catalogue says Whiz too, in its keys and its translations", () => {
    const { MESSAGES } = require(path.join(shellDir, "Common/i18n/nl.js"));
    assert.deepEqual(Object.entries(MESSAGES).filter(([key, value]) => OLD.test(key) || OLD.test(value)), []);
    assert.equal(MESSAGES["Ask Whiz"], "Vraag het aan Whiz");
});

test("the shell's QML and JS name him Whiz, and Wiz only as a file or type", () => {
    const sources = files(shellDir, name => /\.(qml|js|cjs)$/.test(name) || name === "qmldir",
        ["tests", "assets", "compat", "themes"]);
    assert.ok(sources.length > 100);
    assert.deepEqual(oldNames(sources, shellDir), []);
});

test("the installer, the CLI completions and the terminal greeting name him Whiz", () => {
    const kiosk = path.join(root, "installer/kiosk");
    const sources = files(kiosk, name => /\.(rs|slint|md)$/.test(name), ["target", "assets"])
        .concat(["installer/cybexos-install", "lifecycle/completions/cybex.fish",
            "desktop/defaults/fish-config.fish", "desktop/defaults/fastfetch.jsonc"]
            .map(relative => path.join(root, relative)));
    assert.deepEqual(oldNames(sources, root), []);
    assert.match(fs.readFileSync(path.join(kiosk, "src/software.rs"), "utf8"), /"Whiz assistant"/);
});

test("he sends notifications as Whiz and knows the ones saved as Wiz are his", () => {
    assert.equal(A.NOTIFY_APP_NAME, "Whiz");
    assert.deepEqual(A.OWN_APP_NAMES, ["Whiz", "Wiz"]);
    for (const name of ["Whiz", "Wiz"])
        assert.equal(A.ownNotification(name), true, name);
    for (const name of ["wiz", "Whizz", "Cybex OS", "Software Update", "", undefined, null])
        assert.equal(A.ownNotification(name), false, String(name));
    const assistant = fs.readFileSync(path.join(shellDir, "Common/Assistant.qml"), "utf8");
    const sent = [...assistant.matchAll(/"notify-send", "--app-name=([^"]*)"( \+ [\w.]+)?/g)];
    assert.equal(sent.length, 2);
    for (const match of sent)
        assert.deepEqual([match[1], match[2]], ["", " + AssistantHelpers.NOTIFY_APP_NAME"]);
    // Nothing compares an app name with his name by hand: ownNotification() does.
    const sources = files(shellDir, name => /\.(qml|js)$/.test(name), ["tests", "assets", "compat", "themes"]);
    const byHand = sources.filter(file => /appName\s*[!=]==?\s*["']Wh?iz["']/.test(fs.readFileSync(file, "utf8")));
    assert.deepEqual(byHand, []);
    for (const file of ["Common/Assistant.qml", "Common/Notifs.qml", "Assistant/AssistantComposer.qml"])
        assert.match(fs.readFileSync(path.join(shellDir, file), "utf8"), /AssistantHelpers\.ownNotification\(entry\.appName\)/, file);
});

test("Settings search finds him by either name", () => {
    const rows = load("SettingsSearchData.js").ROWS;
    const named = rows.filter(row => /\bwiz\b/.test(row.terms || ""));
    assert.ok(named.length >= 5);
    for (const row of named)
        assert.match(row.terms, /\bwhiz\b/, row.label);
    assert.ok(rows.some(row => row.tab === "wiz" && /\bWhiz\b/.test(row.label)));
});
