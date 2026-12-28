// What the password box says (PolkitPrompt.qml). Every text here is English
// source text: the view translates it, and tests/quickshell/i18n-keys.cjs
// lists it for the catalogs.

// Identity names come from NSS; GECOS may also contain phone/office fields.
function login(identity) {
    return identity ? String(identity.string || identity.name || (identity.id ?? "")) : "";
}

function personName(identity) {
    if (!identity)
        return "";
    return String(identity.displayName || "").split(",")[0].trim() || login(identity);
}

function identityLabel(identity) {
    if (!identity)
        return "";
    const account = login(identity);
    const name = personName(identity);
    const label = name === account ? account : name + " (" + account + ")";
    return identity.isGroup ? "Group: " + label : label;
}

// A name alone, unless two of the choices share it.
function identityOptions(identities) {
    const all = identities || [];
    return all.map((identity, index) => {
        const name = personName(identity);
        const alone = !identity.isGroup && all.filter(other => personName(other) === name).length === 1;
        return { value: index, label: alone ? name : identityLabel(identity) };
    });
}

// ---- What is asked --------------------------------------------------------
// Per polkit action: the title says what happens, the button does it.
// `detail` replaces "Enter your password to continue."; `message` shows the
// asking app's own sentence there instead, because it names something the
// title can't. `brand` draws the Cybex OS mark in place of `glyph`.
//
// cybexos-request does many jobs, so nix/modules/lifecycle.nix gives each its
// own action, org.cybexos.request.<job>, by the helper's first argument.
var REQUEST = "org.cybexos.request.";
var UPDATE = { title: "Install the update", verb: "Install", brand: true };
var APPS = { title: "Change your installed apps", verb: "Continue", glyph: "apps" };
var SYSTEM_CHANGE = { title: "Apply the system change", verb: "Apply", brand: true };
var UPDATE_SETTINGS = { title: "Change how updates are installed", verb: "Change", brand: true };
var REGION = { title: "Change language and region", verb: "Change", glyph: "language" };
var CLEANUP = { title: "Free up disk space", verb: "Clean up", glyph: "delete" };
var CLEANUP_SETTINGS = { title: "Change what is kept for recovery", verb: "Change", glyph: "history" };

var ACTIONS = {
    "org.cybexos.request.apply": SYSTEM_CHANGE,
    "org.cybexos.request.stage": { title: "Prepare a system change", verb: "Prepare", brand: true },
    "org.cybexos.request.rollback": { title: "Go back to the previous version", verb: "Go back", brand: true },
    "org.cybexos.request.retry-failed": { title: "Allow this version to be tried again", verb: "Allow", brand: true },
    "org.cybexos.request.confirm": { title: "Keep this version", verb: "Keep", brand: true },
    "org.cybexos.request.discard": { title: "Discard the prepared update", verb: "Discard", brand: true },
    "org.cybexos.request.automatic": UPDATE_SETTINGS,
    "org.cybexos.request.channel": UPDATE_SETTINGS,
    "org.cybexos.request.packages": UPDATE_SETTINGS,
    "org.cybexos.request.software": APPS,
    "org.cybexos.request.region": REGION,
    "org.cybexos.request.maintenance-clean": CLEANUP,
    "org.cybexos.request.maintenance-resume": CLEANUP,
    "org.cybexos.request.maintenance-preview": { title: "Check how much space can be freed", verb: "Check", glyph: "delete" },
    "org.cybexos.request.maintenance-pin": CLEANUP_SETTINGS,
    "org.cybexos.request.maintenance-policy": CLEANUP_SETTINGS,
    "org.cybexos.arch-region": REGION,
    "org.cybexos.update-records": { title: "Read the update history", verb: "Show", brand: true },
    "org.cybexos.update-routine": { title: "Prepare, keep or discard an update", verb: "Continue", brand: true },
    "org.cybexos.password": { title: "Change your Cybex OS password", verb: "Change", glyph: "key" },
    "org.cybexos.passwordless-sudo": { title: "Change when the terminal asks for your password", verb: "Change", glyph: "terminal" },
    "org.cybexos.ssh-server": { title: "Change remote sign-in to this computer", verb: "Change", glyph: "terminal" },
    "com.1password.1Password.unlock": { title: "Unlock 1Password", verb: "Unlock", glyph: "key" },
    "com.1password.1Password.authorizeCLI": { title: "Let a terminal command use 1Password", verb: "Allow", glyph: "key", message: true },
    "com.1password.1Password.authorizeSshAgent": { title: "Let an app use your SSH key", verb: "Allow", glyph: "key", message: true },
    "dev.ardia.linux.reauthenticate": { title: "Use your saved passwords in Ardia", verb: "Continue", glyph: "key" }
};

// System services with a family of actions each, by the start of the name.
var FAMILIES = [
    ["org.freedesktop.NetworkManager.", { title: "Change network settings", verb: "Allow", glyph: "public",
        detail: "This applies to everyone who uses this computer." }],
    ["org.freedesktop.systemd1.", { title: "Change a background service", verb: "Allow", glyph: "settings", message: true }],
    ["org.freedesktop.timedate1.", { title: "Change the date and time", verb: "Change", glyph: "schedule" }],
    ["org.freedesktop.locale1.", REGION],
    ["org.freedesktop.hostname1.", { title: "Change this computer's name", verb: "Change", glyph: "settings" }],
    ["org.freedesktop.accounts.", { title: "Change account settings", verb: "Change", glyph: "account_circle" }],
    ["org.freedesktop.udisks2.", { title: "Use a disk or drive", verb: "Allow", glyph: "database", message: true }],
    ["org.freedesktop.fwupd.", { title: "Update device firmware", verb: "Update", glyph: "devices" }]
];

var EXEC = "org.freedesktop.policykit.exec";
var PROGRAM = { title: "Let “%1” control this computer?", verb: "Allow", glyph: "terminal", warn: true,
    detail: "Only continue if you just opened it yourself." };
var SOME_PROGRAM = { title: "Let a program control this computer?", verb: "Allow", glyph: "terminal", warn: true,
    detail: "Only continue if you just opened it yourself." };
var UNKNOWN = { title: "An app needs your permission", verb: "Allow", glyph: "security", message: true };

// The mark's colour goes with what it shows, as on the Settings sidebar.
var TINTS = { apps: "#3169d7", language: "#08848f", "delete": "#b86b12", history: "#627389", key: "#0d8185",
    terminal: "#67788e", "public": "#1178ce", settings: "#627389", schedule: "#625dc1", account_circle: "#306cbd",
    database: "#b86b12", devices: "#286dd7", security: "#0d8185" };
var WARNING = "#c2740c";

// pkexec's sentence for a program without a description of its own holds the
// whole command line, in the session's language. The name is the program's
// file, without what a Nix wrapper adds and without characters that could
// make it read as something else.
function programName(message) {
    const path = /\/[^\s'`"’”»]+/.exec(String(message || ""));
    if (!path)
        return "";
    return path[0].split("/").pop().replace(/[\u0000-\u001f\u007f\u200b-\u200f\u202a-\u202e\u2066-\u2069]/g, "")
        .replace(/^\.(.+)-wrapped_*$/, "$1").slice(0, 40);
}

// `changeKind` is what the prepared deployment changes (Updates.deployment):
// installing it is one job for the helper, whatever it holds.
function describe(actionId, message, changeKind) {
    const id = String(actionId || "");
    let found = Object.prototype.hasOwnProperty.call(ACTIONS, id) ? ACTIONS[id] : null;
    if (id === REQUEST + "apply")
        found = changeKind === "update" ? UPDATE : changeKind === "software" ? APPS : SYSTEM_CHANGE;
    const program = id === EXEC ? programName(message) : "";
    if (id === EXEC)
        found = program ? PROGRAM : SOME_PROGRAM;
    if (!found) {
        const family = FAMILIES.find(entry => id.startsWith(entry[0]));
        found = family ? family[1] : UNKNOWN;
    }
    return {
        title: found.title, argument: program, verb: found.verb, glyph: found.glyph || "", brand: !!found.brand,
        tint: found.warn ? WARNING : TINTS[found.glyph] || TINTS.security,
        warn: !!found.warn, detail: found.detail || "", message: found.message ? String(message || "").trim() : ""
    };
}

// ---- How it is answered ---------------------------------------------------
// PAM's own "Password: ", in any of its spellings, as opposed to a code or a
// question the person has to read.
function passwordPrompt(prompt) {
    return /^\s*(\[[^\]]*\]\s*)?(password|wachtwoord)\b[^:]*:?\s*$/i.test(String(prompt || "Password"));
}

function promptLabel(prompt) {
    return String(prompt || "").trim().replace(/\s*:$/, "");
}

// Caps Lock, from what is typed: a capital without Shift, or a small letter
// with it. Returns whether it is on; `before` when the text can't tell.
function capsLock(text, shift, before) {
    const typed = String(text || "");
    if (typed.length !== 1 || typed.toLowerCase() === typed.toUpperCase())
        return before;
    return (typed === typed.toUpperCase()) !== shift;
}

// PAM announces a fingerprint or security-key step with a message and no
// input request: pam_fprintd's "Place your finger on the fingerprint reader"
// (or "Swipe…", "Failed to match fingerprint"), and pam_u2f's cue, "Touch your
// security key" in the Cybex OS stacks or its stock "Please touch the FIDO
// authenticator.". Returns "fingerprint", "securityKey" or "".
function authenticationCue(message) {
    const text = String(message || "").toLowerCase();
    if (/\bfinger|fingerprint|\bswipe\b/.test(text))
        return "fingerprint";
    if (/security key|\bfido\b|\bu2f\b|authenticator|touch the device|touch your key/.test(text))
        return "securityKey";
    return "";
}

// The dialog's words for that step. `retry` follows a scan that did not match.
function cueText(cue, retry) {
    if (cue === "fingerprint")
        return retry ? "Not recognised. Touch the reader again." : "Touch the fingerprint reader";
    return cue === "securityKey" ? "Touch your security key" : "";
}

// The stacks are sequential (pam_fprintd and pam_u2f wait for a touch, then
// hand over), so the password field follows rather than sits beside them: say
// so instead of showing a field that cannot take input yet.
var CUE_NOTE = "Or wait a moment to type your password.";

function texts() {
    const out = [CUE_NOTE];
    for (const entry of Object.values(ACTIONS).concat(FAMILIES.map(family => family[1]),
        [UPDATE, PROGRAM, SOME_PROGRAM, UNKNOWN]))
        out.push(entry.title, entry.verb, entry.detail || "");
    for (const [cue, retry] of [["fingerprint", false], ["fingerprint", true], ["securityKey", false]])
        out.push(cueText(cue, retry));
    return out.filter(text => text !== "");
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { identityLabel, identityOptions, personName, login, describe, programName, passwordPrompt,
        promptLabel, capsLock, authenticationCue, cueText, CUE_NOTE, texts, ACTIONS, REQUEST };
