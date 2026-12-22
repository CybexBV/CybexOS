// One rhythm (Common/Theme.qml, "motion"): every movement in the shell lasts
// one of six lengths, and no file has a number of its own.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir } = require("./shell.cjs");

const theme = fs.readFileSync(path.join(shellDir, "Common/Theme.qml"), "utf8");
const LENGTHS = ["quick", "brief", "steady", "calm", "slow", "grand"];
const files = [];
(function walk(dir) {
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
        const file = path.join(dir, entry.name);
        if (entry.isDirectory())
            walk(file);
        else if (entry.name.endsWith(".qml"))
            files.push(file);
    }
})(shellDir);

test("the six lengths each last half as long again as the one before", () => {
    const values = LENGTHS.map(name => Number(theme.match(new RegExp(`readonly property int ${name}: (\\d+)$`, "m"))[1]));
    assert.deepEqual(values, [90, 140, 210, 320, 480, 720]);
    for (let i = 1; i < values.length; i++)
        assert.ok(Math.abs(values[i] / values[i - 1] - 1.5) < 0.06, `${LENGTHS[i]} after ${LENGTHS[i - 1]}`);
});

test("every named length is one of the six, or none under Reduce motion", () => {
    const named = [...theme.matchAll(/readonly property int (\w+Duration): (.*)$/gm)];
    assert.ok(named.length > 20);
    for (const [, name, value] of named)
        assert.match(value, new RegExp(`^(reducedMotion( \\|\\| covered)? \\? (0|${LENGTHS.join("|")}) : )?(${LENGTHS.join("|")})$`), name);
});

test("no movement types its own length", () => {
    const typed = [];
    for (const file of files) {
        const name = path.relative(shellDir, file);
        fs.readFileSync(file, "utf8").split("\n").forEach((line, index) => {
            const at = line.match(/\bduration:\s*([^;}]*)/i);
            if (!at || /^\s*\/\//.test(line))
                return;
            // A drift says its seconds, and a notification stays as long as
            // Settings says.
            const value = at[1].replace(/Theme\.seconds\([\d.]+\)/g, "").replace("Settings.notifDuration * 1000", "");
            if (/(?<![\w.])\d{2,}/.test(value) || /Theme\.\w+ *[-+] *\d/.test(value))
                typed.push(`${name}:${index + 1}: ${line.trim()}`);
        });
    }
    assert.deepEqual(typed, [], "take a name or a length from Theme.qml");
});
