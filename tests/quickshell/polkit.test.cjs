const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { load } = require("./shell.cjs");
const { identityLabel, identityOptions, personName, describe, passwordPrompt, promptLabel, capsLock,
    authenticationCue, cueText, ACTIONS, REQUEST } = load("PolkitHelpers.js");
const repo = path.resolve(__dirname, "../..");

test("Polkit shows the full account name without leaking the other GECOS fields", () => {
    assert.equal(identityLabel({ string: "john", displayName: "John Example,Room 4,555-0100" }),
        "John Example (john)");
    assert.equal(identityLabel({ string: "alice", displayName: "alice" }), "alice");
    assert.equal(identityLabel({ string: "wheel", displayName: "", isGroup: true }), "Group: wheel");
    assert.equal(identityLabel({ id: 0 }), "0");
    assert.equal(identityLabel(null), "");
});

test("identity choices preserve order and distinguish accounts with identical names", () => {
    assert.deepEqual(identityOptions([
        { string: "alice", displayName: "Alice" },
        { string: "admin", displayName: "Alice" }
    ]), [
        { value: 0, label: "Alice (alice)" },
        { value: 1, label: "Alice (admin)" }
    ]);
    assert.deepEqual(identityOptions([
        { string: "john", displayName: "John Example,Room 4" },
        { string: "admin", displayName: "" }
    ]).map(option => option.label), ["John Example", "admin"], "a name nobody shares stands alone");
    assert.deepEqual(identityOptions(null), []);
    assert.equal(personName({ string: "john", displayName: "John Example,Room 4" }), "John Example");
});

test("fingerprint and security-key steps are recognised from PAM's own words", () => {
    for (const message of ["Place your finger on the fingerprint reader",
        "Swipe your right index finger across the fingerprint reader",
        "Place your left thumb on Goodix MOC Fingerprint Sensor",
        "Failed to match fingerprint",
        "Your finger was not centered, try touching the sensor again"])
        assert.equal(authenticationCue(message), "fingerprint", message);
    for (const message of ["Touch your security key", "Please touch the FIDO authenticator.",
        "Please touch the device."])
        assert.equal(authenticationCue(message), "securityKey", message);
    for (const message of ["", null, "Password: ", "Authentication failure",
        "You are required to change your password immediately"])
        assert.equal(authenticationCue(message), "", String(message));
});

test("a sequential PAM step is described honestly", () => {
    assert.equal(cueText("fingerprint", false), "Touch the fingerprint reader");
    assert.equal(cueText("fingerprint", true), "Not recognised. Touch the reader again.");
    assert.equal(cueText("securityKey", false), "Touch your security key");
    assert.equal(cueText("", false), "");
});

test("every job of cybexos-request has a polkit action and words of its own", () => {
    const nix = fs.readFileSync(path.join(repo, "nix/modules/request-jobs.nix"), "utf8");
    const jobs = [...nix.matchAll(/^ {2}([a-z-]+) = \{ en = "[^"]+"; nl = "[^"]+"; \};$/gm)].map(match => match[1]);
    const words = Object.keys(ACTIONS).filter(id => id.startsWith(REQUEST)).map(id => id.slice(REQUEST.length));
    assert.deepEqual(words.sort(), [...jobs].sort());
    // The jobs themselves, as request() and update_arguments() name them.
    const cli = fs.readFileSync(path.join(repo, "lifecycle/cybexos/cli.py"), "utf8");
    const body = name => cli.slice(cli.indexOf(`\ndef ${name}(`)).split(/\n(?=def )/)[1];
    const accepted = new Set();
    for (const source of [body("request"), body("update_arguments")])
        for (const match of source.matchAll(/action (?:==|in) (\([^)]*\)|'[a-z-]+')/g))
            for (const name of match[1].matchAll(/'([a-z-]+)'/g))
                accepted.add(name[1]);
    assert.ok(accepted.size > 10, "the helper's jobs were not found");
    assert.deepEqual([...accepted].sort(), [...jobs].sort());
});

test("the title says what happens, and installing says what is installed", () => {
    const apply = kind => describe("org.cybexos.request.apply", "", kind);
    assert.equal(apply("update").title, "Install the update");
    assert.equal(apply("update").verb, "Install");
    assert.equal(apply("software").title, "Change your installed apps");
    assert.equal(apply("region").title, "Apply the system change");
    assert.equal(apply("").title, "Apply the system change", "an unknown kind is not called an update");
    const network = describe("org.freedesktop.NetworkManager.settings.modify.system",
        "System policy prevents modification of network settings for all users");
    assert.equal(network.title, "Change network settings");
    assert.equal(network.message, "", "the service's own sentence stays under Details");
    const service = describe("org.freedesktop.systemd1.manage-units", "Authentication is required to start 'docker.service'.");
    assert.equal(service.message, "Authentication is required to start 'docker.service'.",
        "which service it is, only the message says");
});

test("a program without a description is named and marked, whatever the language", () => {
    const run = line => describe("org.freedesktop.policykit.exec", line);
    for (const [line, name] of [
        ["Authentication is needed to run `/run/current-system/sw/bin/gparted /dev/sda' as the super user", "gparted"],
        ["Authentication is needed to run `/nix/store/0000-x/bin/.gparted-wrapped' as the super user", "gparted"],
        ["Authenticatie is vereist om “/usr/bin/foo-bar” uit te voeren als de supergebruiker", "foo-bar"],
        ["Authentication is needed to run `/tmp/a\u202eb' as the super user", "ab"]]) {
        assert.equal(run(line).argument, name, line);
        assert.equal(run(line).title, "Let “%1” control this computer?");
        assert.equal(run(line).warn, true);
    }
    assert.equal(run("Something else").title, "Let a program control this computer?");
    // The words belong to the action, never to what the asking program says.
    const other = describe("com.example.install", "Install the update");
    assert.equal(other.title, "An app needs your permission");
    assert.equal(other.message, "Install the update");
    assert.equal(describe("constructor", "").title, "An app needs your permission");
});

test("PAM's password prompt is ours to word, any other question is shown", () => {
    for (const prompt of ["Password: ", "Password:", "", null, "Wachtwoord: ", "[sudo] password for john: "])
        assert.equal(passwordPrompt(prompt), true, String(prompt));
    for (const prompt of ["Verification code: ", "One-time password (OATH) for `john': ", "New PIN:"])
        assert.equal(passwordPrompt(prompt), false, prompt);
    assert.equal(promptLabel("Verification code: "), "Verification code");
});

test("Caps Lock shows in what is typed", () => {
    assert.equal(capsLock("A", false, false), true);
    assert.equal(capsLock("a", true, false), true);
    assert.equal(capsLock("A", true, true), false);
    assert.equal(capsLock("a", false, true), false);
    for (const text of ["1", "", "\r", "ß?"])
        assert.equal(capsLock(text, false, true), true, "keeps what was known: " + JSON.stringify(text));
});
