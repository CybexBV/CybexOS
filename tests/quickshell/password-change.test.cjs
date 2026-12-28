const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { shellDir, load, untranslated } = require("./shell.cjs");

const repo = path.resolve(shellDir, "../..");
const P = load("PasswordHelpers.js");
const read = file => untranslated(fs.readFileSync(path.join(shellDir, file), "utf8"));

// Every sentence the worker can answer with, from its own source: what a
// Failure is raised with, and what a success says.
function workerSays() {
    const script = `
import ast, json, sys
said = {"failed": set(), "done": set()}
def texts(node):
    if isinstance(node, ast.Constant): return [node.value]
    if isinstance(node, ast.IfExp): return texts(node.body) + texts(node.orelse)
    if isinstance(node, ast.BinOp): return [a + b for a in texts(node.left) for b in texts(node.right)]
    raise SystemExit("cannot read " + ast.dump(node))
for path in sys.argv[1:]:
    for top in ast.parse(open(path).read()).body:
        # The installer's own rule, not the worker's.
        if getattr(top, "name", "") == "validate_install_password": continue
        for node in ast.walk(top):
            if isinstance(node, ast.Call) and getattr(node.func, "id", "") == "Failure": said["failed"].update(texts(node.args[0]))
            if isinstance(node, ast.Dict):
                held = {key.value: value for key, value in zip(node.keys, node.values) if isinstance(key, ast.Constant)}
                if "message" in held: said["done"].update(texts(held["message"]))
                if "error" in held and isinstance(held["error"], ast.Constant): said["failed"].update(texts(held["error"]))
print(json.dumps({key: sorted(value) for key, value in said.items()}))
`;
    const run = spawnSync("python3", ["-B", "-", "lifecycle/cybexos/password.py", "lifecycle/cybexos/credentials.py", "lifecycle/bin/cybexos-password-worker"],
        { cwd: repo, input: script, encoding: "utf8" });
    assert.equal(run.status, 0, run.stderr + run.stdout);
    return JSON.parse(run.stdout);
}

test("everything the password worker can say has plain words, and nothing it can't", () => {
    const said = workerSays();
    assert.ok(said.failed.length > 25 && said.done.length === 3, JSON.stringify(said));
    assert.deepEqual(Object.keys(P.FAILED).sort(), said.failed);
    assert.deepEqual(Object.keys(P.DONE).sort(), said.done);
    for (const text of P.texts())
        assert.doesNotMatch(text, /LUKS|slot|keyring|shadow|PAM|credential|authoriz/i, text);
});

test("an answer, no answer and an unknown answer each say how it stands", () => {
    assert.deepEqual(P.outcome('{"success":true,"message":"Your login password has been changed."}', 0),
        { done: true, text: "Your password is changed.", reason: "" });
    assert.deepEqual(P.outcome('{"success":false,"error":"The current login password is incorrect. No password was changed"}', 1),
        { done: false, text: "The first one isn't the password you have now. Nothing was changed.", reason: "" });
    // pkexec ends with 126 or 127 when the worker never ran.
    for (const code of [126, 127])
        assert.equal(P.outcome("", code).text, "It wasn't allowed, so nothing was changed.");
    // It ran, and then nothing: no promise about which password holds.
    assert.match(P.outcome("", 137).text, /see which password opens it/);
    assert.deepEqual(P.outcome('{"success":false,"error":"Something new"}', 1), { done: false, text: "It didn't work.", reason: "Something new" });
    assert.equal(P.outcome("[]", 1).done, false);
});

test("the request reaches the worker whole, in any character set", () => {
    const current = 'q"\\ \u007fé', next = "päss wörd 😀 ’";
    const request = P.request(current, next);
    assert.match(request, /^[\x20-\x7e]+$/, "plain ASCII");
    const run = spawnSync("python3", ["-c", "import json, sys; print(ascii(json.loads(sys.stdin.read(16385))))"],
        { input: request, encoding: "utf8", env: { ...process.env, LC_ALL: "C", PYTHONIOENCODING: "latin-1", PYTHONUTF8: "0" } });
    const kept = spawnSync("python3", ["-c", "import sys; print(ascii(eval(sys.stdin.read())))"],
        { input: "{'current': " + JSON.stringify(current).replace(/\u007f/, "\\x7f") + ", 'new': " + JSON.stringify(next) + "}", encoding: "utf8", env: { ...process.env, PYTHONUTF8: "1" } });
    assert.equal(run.status, 0, run.stderr);
    assert.equal(run.stdout, kept.stdout);
    // As long as can be typed, it still fits what the worker reads.
    assert.ok(P.request("a".repeat(1024), "b".repeat(1024)).length < 16385);
});

test("long enough is counted as the worker counts it", () => {
    assert.equal(P.long("1234567"), false);
    assert.equal(P.long("12345678"), true);
    assert.equal(P.long("😀😀😀😀"), false, "four characters, eight units");
    assert.equal(P.long("        "), true, "spaces are characters");
    assert.equal(P.SHORTEST, Number(/MIN_PASSWORD_LENGTH = (\d+)/.exec(fs.readFileSync(path.join(repo, "lifecycle/cybexos/credentials.py"), "utf8"))[1]));
});

test("only the worker's stdin ever gets the passwords", () => {
    const page = read("Dialogs/PasswordPage.qml");
    assert.deepEqual(P.command("nixos").slice(-2), ["/run/wrappers/bin/pkexec", "/run/current-system/sw/bin/cybexos-password-worker"]);
    assert.deepEqual(P.command("arch").slice(-2), ["/usr/bin/pkexec", "/usr/bin/cybexos-password-worker"]);
    assert.match(page, /command: PasswordHelpers\.command\(OsBase\.base\)/);
    assert.match(page, /onStarted: \{\s*write\(PasswordHelpers\.request\(now\.text, next\.text\)\);\s*root\.empty\(\);[^}]*stdinEnabled = false;/,
        "sent once, emptied at once, and the pipe closed");
    assert.match(page, /Component\.onDestruction: \{\s*empty\(\);/);
    assert.equal((page.match(/now\.text|next\.text/g) || []).length, 8, "a new use of a password needs a look");
    assert.doesNotMatch(page, /console\.|environment|execDetached|Settings\.set|FileView/);
    // The shell's only way in from outside opens the dialog and nothing else.
    const target = read("shell.qml").match(/IpcHandler \{\s*target: "password"([\s\S]*?)\n {4}\}/)[1];
    assert.equal(target.trim(), 'function open(): void { PasswordChange.show(null); }');
    assert.match(read("PasswordWindow.qml"), /active: root\.present/, "what was typed goes with the page");
    assert.match(read("PasswordWindow.qml"), /firm: true/, "the keyboard stays in it");
    assert.match(read("Settings/SecurityPage.qml"), /onTriggered: PasswordChange\.show\(null\)/);
    assert.match(fs.readFileSync(path.join(repo, "assets/scripts/cybexos-password"), "utf8"), /^exec cybexos-runtime ipc password open$/m);
    // Polkit's policy still names that worker.
    assert.match(fs.readFileSync(path.join(repo, "nix/modules/security.nix"), "utf8"),
        /policykit\.exec\.path">\$\{cfg\.updaterPackage\}\/bin\/cybexos-password-worker</);
});
