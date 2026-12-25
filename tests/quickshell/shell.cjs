// Locates the Quickshell source tree for the tests in this directory.
//
// The tests used to live inside that tree, at Common/tests/, which meant the
// NixOS modules copies them into the vendor runtime along with the shell —
// non-runtime files accumulating in a directory that is supposed to be
// disposable. They are repo tests, so they live with the other repo tests now.
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const executable = name => execFileSync("sh", ["-c", "command -v " + name], { encoding: "utf8" }).trim();

const shellDir = path.resolve(__dirname, "../../desktop/quickshell");
const loadQmlJs = require(path.join(shellDir, "scripts/load-qml-js.cjs"));
const loaded = {};

// Load a pure-JS helper out of Common/ by name, supporting QML .pragma and .import directives.
function load(name) {
    return loadQmlJs(path.join(shellDir, "Common", name), loaded);
}

// QML source as its English text reads: I18n.tr("Text") becomes "Text".
// Structure tests assert the copy a view shows in English; whether that copy
// is translated is i18n.test.cjs's concern (docs/shell-translations.md).
function untranslated(source) {
    return String(source).replace(/I18n\.tr\(("(?:[^"\\]|\\.)*")\)/g, "$1");
}

module.exports = { shellDir, load, untranslated, executable };
