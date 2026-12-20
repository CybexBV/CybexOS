// Retired character names must stay out of the system.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir, load, isVendored } = require("./shell.cjs");
const { allKeys } = require("./i18n-keys.cjs");

const root = path.resolve(shellDir, "../..");
const A = load("AssistantHelpers.js");
const OLD = /\bWh?iz\b/i;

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

test("the shell, installer and terminal never use a retired name", () => {
    const sources = files(shellDir, name => /\.(qml|js|cjs)$/.test(name) || name === "qmldir",
        ["tests", "assets", "compat", "themes"])
        .concat(files(path.join(root, "installer/kiosk"), name => /\.(rs|slint|md)$/.test(name), ["target", "assets"]))
        .concat(["installer/cybexos-install", "lifecycle/completions/cybex.fish",
            "desktop/defaults/fish-config.fish", "desktop/defaults/fastfetch.jsonc"]
            .map(relative => path.join(root, relative)));
    assert.ok(sources.length > 100);
    assert.deepEqual(sources.filter(file => OLD.test(fs.readFileSync(file, "utf8"))), []);
    assert.deepEqual([...allKeys()].filter(key => OLD.test(key)), []);
    assert.ok(allKeys().has("Ask Cybex"));
    const { MESSAGES } = require(path.join(shellDir, "Common/i18n/nl.js"));
    assert.equal(MESSAGES["Ask Cybex"], "Vraag het Cybex");
});

test("notifications and search use Ask Cybex", () => {
    assert.equal(A.NOTIFY_APP_NAME, "Ask Cybex");
    assert.equal(A.ownNotification("Ask Cybex"), true);
    for (const name of ["Cybex OS", "Software Update", "", undefined, null])
        assert.equal(A.ownNotification(name), false, String(name));
    const assistant = fs.readFileSync(path.join(shellDir, "Common/Assistant.qml"), "utf8");
    const sent = [...assistant.matchAll(/"notify-send", "--app-name=([^"]*)"( \+ [\w.]+)?/g)];
    assert.equal(sent.length, 2);
    for (const match of sent)
        assert.deepEqual([match[1], match[2]], ["", " + AssistantHelpers.NOTIFY_APP_NAME"]);
    for (const file of ["Common/Assistant.qml", "Common/Notifs.qml", "Assistant/AssistantComposer.qml"])
        assert.match(fs.readFileSync(path.join(shellDir, file), "utf8"), /AssistantHelpers\.ownNotification\(entry\.appName\)/, file);
    const rows = load("SettingsSearchData.js").ROWS;
    assert.ok(rows.some(row => row.page === "assistant" && row.terms.includes("ask cybex")));
});
