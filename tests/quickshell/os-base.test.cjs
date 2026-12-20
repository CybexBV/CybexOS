// The installation's base (NixOS or Arch Linux) as the shell reads it from
// /etc/cybexos/release.json, and what changes with it: Software Update's
// single combined source and calm waits, Region applying at once, Storage
// saving at once, and pointer downloads without a Nix store
// (docs/arch.md). A missing or unknown base is NixOS, unchanged.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const vm = require("node:vm");
const { execFileSync } = require("node:child_process");
const { load, shellDir, untranslated } = require("./shell.cjs");
const OsBase = load("OsBaseHelpers.js");
const H = load("UpdatesHelpers.js");
const SoftwareHelpers = load("SoftwareHelpers.js");

const root = path.resolve(__dirname, "../..");
const read = file => fs.readFileSync(path.join(shellDir, file), "utf8");
const python = (script, env = {}) => JSON.parse(execFileSync("python3", ["-B", "-c", script], {
    encoding: "utf8", env: { ...process.env, PYTHONDONTWRITEBYTECODE: "1", ...env } }));

function scratch(t) {
    const directory = fs.mkdtempSync(path.join(os.tmpdir(), "os-base-"));
    t.after(() => fs.rmSync(directory, { recursive: true, force: true }));
    return directory;
}

test("a missing or unknown base is NixOS with NixOS's capabilities", () => {
    for (const release of [undefined, {}, { base: "gentoo" }, { base: 7 }, OsBase.parse("not json"), OsBase.parse("[1]")]) {
        assert.equal(OsBase.base(release), "nixos");
        assert.deepEqual(OsBase.capabilities(release), OsBase.NIXOS_CAPABILITIES);
    }
    const arch = OsBase.parse('{"base": "arch", "version": "1.2.3"}');
    assert.equal(OsBase.base(arch), "arch");
    assert.deepEqual(OsBase.capabilities(arch), OsBase.ARCH_CAPABILITIES);
    assert.equal(OsBase.label("arch"), "Arch Linux");
    assert.equal(OsBase.label("nixos"), "NixOS");
    assert.equal(OsBase.machineConfig("arch"), "/etc/cybexos/machine.json");
    assert.equal(OsBase.machineConfig("unknown"), "/etc/nixos");
    assert.equal(OsBase.shareDir("arch"), "/usr/share/cybexos");
    assert.equal(OsBase.shareDir("nixos"), "/run/current-system/sw/share/cybexos");
    assert.equal(OsBase.shareDir(OsBase.base({ base: "gentoo" })), "/run/current-system/sw/share/cybexos");
});

test("declared capabilities override as the updater merges them", t => {
    const directory = scratch(t);
    const releases = [
        {},
        { base: "arch" },
        { base: "arch", capabilities: { immediateRegion: false, separateUpdateSources: "yes", newThing: true } },
        { base: "nixos", capabilities: { rebootRequiredForUpdates: true, configModel: 3, label: "x", nested: {} } },
        { base: "arch", capabilities: [true] },
    ];
    const files = releases.map((release, index) => {
        const file = path.join(directory, `release-${index}.json`);
        fs.writeFileSync(file, JSON.stringify(release));
        return file;
    });
    const expected = python(`
import json, sys
sys.path.insert(0, ${JSON.stringify(path.join(root, "lifecycle"))})
from cybexos import paths
print(json.dumps([paths.capabilities(path) for path in ${JSON.stringify(files)}]))`);
    releases.forEach((release, index) =>
        assert.deepEqual(OsBase.capabilities(release), expected[index], JSON.stringify(release)));
});

test("OsBase is a singleton reading the release record, overridable like the updater", () => {
    assert.match(read("Common/qmldir"), /^singleton OsBase OsBase\.qml$/m);
    const source = read("Common/OsBase.qml");
    assert.match(source, /^pragma Singleton$/m);
    assert.match(source, /Quickshell\.env\("CYBEXOS_RELEASE_FILE"\) \|\| "\/etc\/cybexos\/release\.json"/);
    for (const name of ["base", "arch", "capabilities", "label", "machineConfig", "shareDir"])
        assert.match(source, new RegExp(`readonly property \\w+ ${name}:`), name);
    assert.match(source, /readonly property string shareDir: Helpers\.shareDir\(base\)/);
});

test("Software's catalogue and Whiz's notification poses come from the base's shared files", () => {
    const software = read("Common/Software.qml");
    assert.match(software, /readonly property string shippedDirectory: OsBase\.shareDir \+ "\/software"/);
    const assistant = read("Common/Assistant.qml");
    assert.match(assistant, /readonly property string posesDir: OsBase\.shareDir \+ "\/wiz\/notify\/"/);
    for (const [file, source] of [["Common/Software.qml", software], ["Common/Assistant.qml", assistant]])
        assert.doesNotMatch(source, /\/run\/current-system\/sw\/share\/cybexos/, file);
});

test("Dictation and Sudo name machine.json on Arch Linux and keep NixOS's words", () => {
    const dictation = read("Settings/DictationPage.qml");
    const nixos = "An administrator can add them: in /etc/nixos/machine.nix, set features.developer to true, run the "
        + "command below, then install the change from Software Update. Compilers and other programming tools come with them.";
    assert.ok(dictation.includes(`I18n.tr("${nixos}")`), "the translated NixOS steps stay as they are");
    assert.match(dictation, /OsBase\.arch \? steps\.split\("\/etc\/nixos\/machine\.nix"\)\.join\(OsBase\.machineConfig\) : steps/);
    // The Arch wording the page shows, with the same command and setting.
    const arch = nixos.split("/etc/nixos/machine.nix").join(OsBase.machineConfig("arch"));
    assert.match(arch, /^An administrator can add them: in \/etc\/cybexos\/machine\.json, set features\.developer to true/);
    const sudo = read("Settings/SudoGroup.qml");
    assert.match(sudo, /root\.declared && OsBase\.arch \? I18n\.tr\("Managed in \/etc\/cybexos\/machine\.json"\)\s*: root\.declared \? I18n\.tr\("Managed in \/etc\/nixos\/local"\)/);
});

test("Security's fingerprint policy reads and names machine.json on Arch Linux", t => {
    const directory = scratch(t);
    const release = path.join(directory, "release.json");
    const machine = path.join(directory, "machine.json");
    const script = () => python(`
import importlib.util, json
from types import SimpleNamespace
spec = importlib.util.spec_from_file_location("security", ${JSON.stringify(path.join(shellDir, "scripts/system_settings_security.py"))})
security = importlib.util.module_from_spec(spec)
spec.loader.exec_module(security)
service = security.SecuritySettings(fprintd=object(), account=SimpleNamespace(pw_name="tester", pw_dir="/nonexistent"),
                                    nixos_policy=${JSON.stringify(path.join(directory, "fingerprint-enabled"))},
                                    machine=${JSON.stringify(machine)})
results = {"base": service.base}
for features in ({}, {"fingerprint": False}):
    open(${JSON.stringify(machine)}, "w").write(json.dumps({"schema": 1, "features": features}))
    results[json.dumps(features)] = service.features()
try:
    service.set_fingerprint_auth({"enabled": True})
except ValueError as error:
    results["message"] = str(error)
print(json.dumps(results))`, { CYBEXOS_RELEASE_FILE: release });
    fs.writeFileSync(release, JSON.stringify({ base: "arch" }));
    const arch = script();
    assert.equal(arch.base, "arch");
    assert.deepEqual(arch["{}"], ["with-fingerprint"], "machine.py turns fingerprint login on by default");
    assert.deepEqual(arch['{"fingerprint": false}'], []);
    assert.match(arch.message, /^Set features\.fingerprint in \/etc\/cybexos\/machine\.json, then prepare it with cybex update stage local/);
    fs.writeFileSync(release, JSON.stringify({ base: "nixos" }));
    const nixos = script();
    assert.equal(nixos.base, "nixos");
    assert.deepEqual(nixos["{}"], [], "NixOS reads its own policy marker, not machine.json");
    assert.match(nixos.message, /^Set cybexos\.authentication\.fingerprint in \/etc\/nixos\/local/);
});

test("Arch Linux's update waits are calm pages, not problems", () => {
    const rebuild = { state: "held", rebuildHold: { active: true, reason: "hyprland-titlebars waits for Hyprland 0.58" } };
    assert.deepEqual(H.repoHold(rebuild, {}), { kind: "rebuild", reason: "hyprland-titlebars waits for Hyprland 0.58" });
    assert.deepEqual(H.repoHold({ state: "held", hold: { active: true, reason: "Canary failed" } }, {}),
        { kind: "snapshot", reason: "Canary failed" });
    assert.deepEqual(H.repoHold({ state: "idle" }, { hold: { active: true } }), { kind: "snapshot", reason: "" });
    assert.deepEqual(H.repoHold({}, { upstream: { state: "held", reason: "Held" } }), { kind: "snapshot", reason: "Held" });
    for (const [deployment, sources] of [[{}, {}], [null, null], [{ rebuildHold: { active: false } }, { hold: { active: false } }],
        [{ hold: "yes" }, { upstream: { state: "available" } }]])
        assert.equal(H.repoHold(deployment, sources), null);

    // The records the Arch updater writes are valid ones.
    assert.ok(H.validDeployment(rebuild));
    assert.ok(H.validSources({ upstream: { state: "held" }, cybexos: { state: "current" } }));

    const base = { statusLoaded: true, sourcesLoaded: true, state: "held", request: {} };
    assert.equal(H.page({ ...base, repoHold: { kind: "rebuild" } }), "held");
    assert.equal(H.page({ ...base, state: "idle", repoHold: { kind: "snapshot" } }), "held");
    assert.equal(H.page({ ...base, state: "awaiting-boot", repoHold: { kind: "snapshot" } }), "restart",
        "a prepared restart still comes first");
    assert.notEqual(H.page({ ...base, state: "idle" }), "held", "no hold, no wait");
    assert.deepEqual(H.statusPose("held", false, false, false), H.statusPose("checking", false, false, false));
});

test("a check after a snapshot hold that finds the channel open leaves the held page", () => {
    const deployment = { state: "held", transaction: "a".repeat(32), finishedAt: 1000, updatedAt: 1002,
        hold: { active: true, reason: "Canary failed" },
        request: { id: "b".repeat(32), action: "stage", state: "failed", error: "Arch Linux updates are on hold: Canary failed." } };
    const open = checkedAt => ({ upstream: { state: "available", available: "gen-8" }, cybexos: { state: "current" },
        hold: null, checkedAt });
    // What Updates.qml derives from status and the latest check (supportsRepoRebuildHold).
    const software = (status, sources) => {
        const repoHold = H.repoHold(status, sources);
        const hasUpdates = !!sources && !repoHold && [sources.upstream, sources.cybexos].some(item => item.state === "available");
        return { repoHold, hasUpdates, page: H.page({ statusLoaded: true, sourcesLoaded: !!sources, hasUpdates, error: "",
            state: status.state, request: status.request, automatic: { prepare: true }, repoHold }) };
    };
    // A cached answer from before the hold, or no check yet, keeps the calm wait.
    for (const sources of [null, open(900), open(999)]) {
        const view = software(deployment, sources);
        assert.deepEqual(view.repoHold, { kind: "snapshot", reason: "Canary failed" });
        assert.equal(view.page, "held");
        assert.equal(H.autoPrepare(view.hasUpdates, { prepare: true }, deployment.state, false), false);
    }
    // "Check again" (a check made after the hold) finds the channel open.
    const cleared = software(deployment, open(1001));
    assert.equal(H.holdCleared(deployment, open(1001)), true);
    assert.equal(cleared.repoHold, null);
    assert.equal(cleared.page, "available");
    assert.equal(H.autoPrepare(cleared.hasUpdates, { prepare: true }, deployment.state, false), true,
        "the held preparation's target may be prepared again");
    assert.equal(H.autoPrepare(cleared.hasUpdates, { prepare: false }, deployment.state, false), false);
    const actions = H.capabilities(deployment, false, true, H.scope(open(1001), ["upstream", "cybexos"]));
    assert.equal(actions.prepare, true);
    assert.equal(actions.discard, true, "a held preparation can be dismissed");
    assert.equal(software(deployment, { ...open(1001), upstream: { state: "current" } }).page, "current");
    // Without both times a clean check wins; an older status without finishedAt uses updatedAt.
    assert.equal(H.repoHold({ ...deployment, finishedAt: undefined, updatedAt: undefined }, open(1)), null);
    assert.equal(H.repoHold({ ...deployment, finishedAt: undefined }, { ...open(1001), checkedAt: undefined }), null);
    assert.deepEqual(H.repoHold({ ...deployment, finishedAt: undefined }, open(1001)), { kind: "snapshot", reason: "Canary failed" });
    // A check that still holds, or never loaded cleanly, keeps it; so does a rebuild hold.
    for (const sources of [{ ...open(2000), hold: { active: true, reason: "Still held" } },
        { ...open(2000), upstream: { state: "held", reason: "Still held" } },
        { ...open(2000), upstream: { state: "unreachable" } }])
        assert.equal(H.repoHold(deployment, sources).kind, "snapshot");
    const rebuild = { ...deployment, hold: null, rebuildHold: { active: true, reason: "titlebars waits for Hyprland" } };
    assert.deepEqual(H.repoHold(rebuild, open(2000)), { kind: "rebuild", reason: "titlebars waits for Hyprland" });
    assert.equal(software(rebuild, open(2000)).page, "held");

    const updates = read("Common/Updates.qml");
    assert.match(updates, /readonly property bool heldPreparation: deployment\.state === "held"/);
    assert.match(updates, /function retryHold\(\) \{[\s\S]*?if \(heldPreparation\) preparedTarget = "";\s*refreshStatus\(\);\s*check\(true\);/);
    assert.match(updates, /!\(\(repoHold \|\| heldPreparation\) && deployment\.request\.action === "stage"\)/);
    assert.match(updates, /nixosPending \|\| repoHold \|\| heldPreparation \? "" : deployment\.error/);
});

test("Arch Linux updates read as one source, with its own component", () => {
    for (const scope of ["both", "upstream", "cybexos"])
        assert.equal(H.scopeLabel(scope, "arch"), "Arch Linux and Cybex OS");
    assert.equal(H.scopeLabel("both"), "NixOS packages and Cybex OS");
    assert.equal(H.scopeLabel("firmware", "arch"), H.scopeLabel("firmware"));
    assert.equal(H.COMPONENTS.arch.label, "Arch Linux");
    assert.ok(H.IDENTITY_ORDER.indexOf("arch") > H.IDENTITY_ORDER.indexOf("cybexos"));
});

test("Software Update gates the NixOS-only choices on the base's capabilities", () => {
    const updates = untranslated(read("Common/Updates.qml"));
    assert.match(updates, /readonly property bool separateSources: osCapabilities\.separateUpdateSources !== false/);
    assert.match(updates, /supportsRepoRebuildHold/);
    assert.match(updates, /"Waiting for Cybex OS package rebuild"/);
    assert.match(updates, /"Updates paused while today's Arch snapshot is checked"/);
    assert.match(updates, /"Restart to finish installing the update\."/);
    assert.match(updates, /function selectSource\([^)]*\) \{\s*if \(runActive \|\| !separateSources \|\|/);
    const view = untranslated(read("SoftwareUpdate/UpdateView.qml"));
    assert.match(view, /case "held":/);
    assert.match(view, /"Restart to finish installing the update"/);
    for (const file of ["SoftwareUpdate/UpdateView.qml", "SoftwareUpdate/TechnicalDetails.qml"])
        assert.match(read(file), /separateSources/, file);
});

test("Software installs Arch Linux apps by their pacman package, and Flathub's through Flathub", () => {
    // Software.qml: the queue carries each app's package; the change stages packages.
    const software = read("Common/Software.qml");
    assert.match(software, /let nextCatalogue = Helpers\.deliveries\(value\);/);
    assert.match(software, /nextCatalogue = Object\.assign\(\{\}, nextCatalogue,/, "a preview merge keeps the deliveries");
    assert.match(software, /root\.queue = Helpers\.prune\(root\.queue, nextCatalogue\);/);
    assert.match(software, /function queued\(attribute\) \{ return Helpers\.queued\(queue, attribute, packageOf\(attribute\)\); \}/);
    assert.match(software, /key !== attribute \? \{ package: key \} : \{\}/, "NixOS items keep their old shape");
    assert.match(software, /function toggleInstall\(attribute\) \{\s*if \(!attribute \|\| queueFrozen \|\| viaFlathubOnly\(attribute, "install"\)\)/);
    assert.match(software, /function toggleRemove\(attribute\) \{\s*if \(!attribute \|\| queueFrozen \|\| viaFlathubOnly\(attribute, "remove"\)\)/);
    assert.match(software, /const request = Helpers\.change\(catalogue\.desired, queue\);/);
    assert.match(software, /return Helpers\.changed\(deployment, apps\);/);
    assert.match(software, /function viaFlathub\(app\) \{ return !!app && !app\.installed && !!flathubApp\(Helpers\.flathubOf\(app\)\); \}/);
    // AppPage: an Arch app from Flathub gets Flathub's own Install and Open instead of the queue's action.
    const page = read("Software/AppPage.qml");
    assert.match(page, /readonly property bool archFlathub: OsBase\.arch && \(Helpers\.archFlathub\(app\)/);
    assert.match(page, /readonly property bool flathubDirect: archFlathub && app\.installed !== true && Helpers\.flathubId\(Helpers\.flathubOf\(app\)\)/);
    assert.match(page, /AppAction \{\s*id: primaryAction\s*objectName: "softwareAppPrimary"\s*visible: primaryAction\.mode !== "none" && !root\.flathubDirect/);
    assert.match(page, /FlathubAction \{\s*id: flathubAction\s*objectName: "softwareAppFlathubInstall"\s*visible: root\.flathubDirect && flathubAction\.mode !== "none"\s*(?:\/\/[^\n]*\s*)*entry: root\.flathubDirect \? primaryAction\.flathubEntry : null/);
    assert.match(page, /onTriggered: Software\.toggleRemove\(root\.app\.attribute\)/, "Remove asks by attribute; Software stages the package");
    assert.match(page, /code: root\.archFlathub \? Helpers\.flathubOf\(root\.app\)\s*: \(OsBase\.arch \? root\.app\.archPackage : ""\) \|\| root\.app\.attribute/);
    const words = untranslated(page);
    assert.match(words, /if \(archFlathub\)\s*return "From Flathub, an app store for Linux\./);
    // Updates: a Flathub app updates in Software's Updates tab; a system app with Software Update.
    assert.match(words, /label: "Updates"\s*(?:\/\/[^\n]*\s*)?value: root\.archFlathub \|\| root\.viaFlathub \? "In Software's Updates tab"\s*: "With Software Update"/);
    // AppAction: in flight by attribute (flowChange is in attribute space), and a Flathub app that
    // cannot install here (Flathub off, proprietary apps off, no build) is Unavailable.
    const action = read("Software/AppAction.qml");
    assert.match(action, /&& Software\.flowChange\.installs\.includes\(attribute\)/);
    assert.doesNotMatch(action, /flowChange\.installs\.includes\(Helpers\.packageKey/);
    assert.match(action, /readonly property string flathubMode: \["off", "unfree", "unsupported", "unavailable"\]\.includes\(flathubState\)\s*\? "unavailable" : flathubState/);
    assert.match(words, /"Flathub isn't available on this computer\."\s*: flathubAction\.mode === "unfree" \? "Proprietary apps are turned off on this computer\."\s*: flathubAction\.mode === "unsupported" \? "Flathub doesn't offer this app for this computer\."\s*: "On Arch Linux, this app comes from Flathub\."/);
});

// One binding of a QML file, as the text after `name:` up to the next
// line at the item's own indentation.
function binding(source, name) {
    const match = source.match(new RegExp(`^    (?:readonly property \\w+ )?${name}: ([^]*?)(?=\\n    \\S)`, "m"));
    assert.ok(match, name);
    return match[1];
}

test("an Arch app page's Flathub action judges the app by its licence and build, as Flathub's worker does", () => {
    // AppPage's FlathubAction takes AppAction's entry, never a bare {id, name}.
    const page = read("Software/AppPage.qml");
    assert.match(page, /entry: root\.flathubDirect \? primaryAction\.flathubEntry : null/);
    assert.doesNotMatch(page, /entry: [^\n]*\(\{ id: Helpers\.flathubOf\(root\.app\), name: root\.app\.name \|\| "" \}\)/);
    const entryExpression = binding(read("Software/AppAction.qml"), "flathubEntry");
    const button = read("Software/FlathubAction.qml");
    const status = { enabled: true, available: true };
    // AppAction's entry for an Arch Flathub app, then FlathubAction's own
    // mode, text and enabled with the real Software.flathubMode.
    function pageAction(app, proprietary) {
        const entry = vm.runInNewContext("(" + entryExpression + ")",
            { app, archFlathub: true, flathubId: SoftwareHelpers.flathubOf(app), Software: { flathub: { proprietary } } });
        const context = vm.createContext({ entry, I18n: { tr: text => text, format: (text, args) => text.replace("%1", args[0]) },
            Software: { flathubBusy: false, flathubMode: value => SoftwareHelpers.flathubMode(value, null, null, status) } });
        for (const name of ["mode", "text", "enabled"])
            context[name] = vm.runInContext("(" + binding(button, name) + ")", context);
        return context;
    }
    const spotify = { id: "spotify", attribute: "spotify", archPackage: null, delivery: "flathub", name: "Spotify",
        appstream: "com.spotify.Client", free: false, installed: false, unavailable: "flathub" };
    assert.deepEqual(["mode", "text", "enabled"].map(key => pageAction(spotify, false)[key]), ["unfree", "Unavailable", false],
        "proprietary apps off: flathub.py would refuse the install");
    assert.deepEqual(["mode", "text", "enabled"].map(key => pageAction(spotify, true)[key]), ["install", "Install", true]);
    const free = Object.assign({}, spotify, { free: true });
    assert.equal(pageAction(free, false).mode, "install");
    assert.deepEqual(["mode", "text", "enabled"].map(key => pageAction(Object.assign({}, free, { supported: false }), true)[key]),
        ["unsupported", "Unavailable", false]);
    assert.equal(pageAction(Object.assign({}, free, { unavailable: "unsupported" }), true).mode, "unsupported");
    assert.equal(pageAction(Object.assign({}, free, { unavailable: "unfree" }), true).mode, "unfree");
    // The reason under it says why, in words the Flathub page already uses.
    const words = untranslated(page);
    assert.match(words, /color: root\.blocked && !root\.viaFlathub && !\(root\.flathubDirect && Software\.flathubOn\s*&& !\["unfree", "unsupported"\]\.includes\(flathubAction\.mode\)\)/);
    const flathubPage = untranslated(read("Software/FlathubPage.qml"));
    for (const reason of ["Proprietary apps are turned off on this computer.", "Flathub doesn't offer this app for this computer."])
        assert.ok(flathubPage.includes(`"${reason}"`), reason);
});

test("Settings speak Arch Linux's words where they differ", () => {
    const storage = untranslated(read("Settings/StoragePage.qml"));
    assert.match(storage, /immediateMaintenancePolicy/);
    assert.match(storage, /"Saved at once\. No restart needed\."/);
    assert.match(storage, /system snapshots/);
    const region = untranslated(read("Settings/RegionPage.qml"));
    assert.match(region, /immediateRegion/);
    assert.match(region, /"Was %1 · applies at your next sign-in"/);
    assert.match(untranslated(read("Settings/AppearancePage.qml")), /"downloaded and checked by Cybex OS"/);
    assert.match(untranslated(read("Software/InstalledPage.qml")), /\/etc\/cybexos\/machine\.json/);
    assert.match(read("Common/Tailscale.qml"), /TailscaleHelpers\.command\([^)]*root\.base\)/);
});

test("Region applies at once on Arch Linux through its polkit helper", t => {
    const directory = scratch(t);
    const release = path.join(directory, "release.json");
    fs.writeFileSync(release, JSON.stringify({ base: "arch" }));
    const supported = path.join(directory, "SUPPORTED");
    fs.writeFileSync(supported, "en_US.UTF-8 UTF-8\nnl_NL.UTF-8 UTF-8\nnl_NL ISO-8859-1\n# x UTF-8\n");
    const helper = path.join(directory, "pkexec");
    fs.writeFileSync(helper, '#!/bin/sh\nprintf \'%s\\n\' "$@" > "$0.args"\n'
        + 'case "$3" in *locale*) echo \'{"applied": true, "reloginRequired": true}\';; '
        + '*) echo \'{"applied": true, "reloginRequired": false}\';; esac\n');
    fs.chmodSync(helper, 0o755);
    const denied = path.join(directory, "denied");
    fs.writeFileSync(denied, "#!/bin/sh\nexit 126\n");
    fs.chmodSync(denied, 0o755);
    const result = python(`
import importlib.util, json
spec = importlib.util.spec_from_file_location("region", ${JSON.stringify(path.join(shellDir, "scripts/system_settings_region.py"))})
region = importlib.util.module_from_spec(spec)
spec.loader.exec_module(region)
region.ARCH_PKEXEC = ${JSON.stringify(helper)}
settings = region.RegionSettings()
zone = settings.apply_arch([("timezone", "Europe/Amsterdam", "Etc/UTC")])
both = settings.apply_arch([("timezone", "Europe/Amsterdam", "Etc/UTC"), ("locale", "nl_NL.UTF-8", ["LANG=en_US.UTF-8"])])
args = open(region.ARCH_PKEXEC + ".args").read().splitlines()
region.ARCH_PKEXEC = ${JSON.stringify(denied)}
try:
    settings.apply_arch([("timezone", "Europe/Amsterdam", "Etc/UTC")])
    error = ""
except ValueError as failure:
    error = str(failure)
print(json.dumps({"base": region.base(), "supported": region.supported_locales(${JSON.stringify(supported)}),
                  "zone": zone, "both": both, "args": args, "error": error}))`, { CYBEXOS_RELEASE_FILE: release });
    assert.equal(result.base, "arch");
    assert.deepEqual(result.supported, ["en_US.UTF-8", "nl_NL.UTF-8"]);
    assert.deepEqual(result.zone, { staged: false, applied: true, reloginRequired: false, message: "Timezone changed." });
    assert.equal(result.both.reloginRequired, true);
    assert.equal(result.both.message, "Timezone changed. The new language takes effect the next time you sign in.");
    assert.deepEqual(result.args.slice(0, 2), ["/usr/bin/cybexos-arch-region", "--payload"]);
    assert.deepEqual(JSON.parse(result.args[2]).changes, [
        { field: "timezone", value: "Europe/Amsterdam", previous: "Etc/UTC" },
        { field: "locale", value: "nl_NL.UTF-8", previous: ["LANG=en_US.UTF-8"] }]);
    assert.match(result.error, /^Authorization was cancelled or denied/);
    // The polkit prompt waits for the person, then locale-gen runs: minutes, not 50 seconds.
    const region = read("scripts/system_settings_region.py");
    assert.match(region, /^ARCH_APPLY_TIMEOUT = 180$/m);
    assert.match(region, /\[ARCH_PKEXEC, ARCH_REGION, '--payload', json\.dumps\(payload\)\],\s*capture_output=True, text=True, timeout=ARCH_APPLY_TIMEOUT\)/);
});

// RegionDrafts' handler for a finished request, run against a stand-in root.
function regionCompleted() {
    const source = read("Settings/RegionDrafts.qml");
    const start = source.indexOf("function onCompleted(result) {");
    assert.ok(start >= 0);
    let depth = 0, end = source.indexOf("{", start);
    for (let index = end; index < source.length; index++) {
        if (source[index] === "{") depth++;
        else if (source[index] === "}" && --depth === 0) { end = index; break; }
    }
    return new Function("root", "result", source.slice(source.indexOf("{", start) + 1, end));
}

test("an immediate Arch Linux region change settles the drafts at the applied values", () => {
    const onCompleted = regionCompleted();
    const drafts = () => ({ timezone: "Europe/Amsterdam", originalTimezone: "Etc/UTC", locale: "nl_NL.UTF-8",
        originalLocale: "en_US.UTF-8", prepared: { timezone: "Asia/Tokyo" },
        service: { request: { action: "stage", changes: [{ field: "timezone", value: "Europe/Amsterdam" },
            { field: "locale", value: "nl_NL.UTF-8" }] } } });
    const arch = drafts();
    onCompleted(arch, { success: true, staged: false, applied: true, reloginRequired: true });
    assert.deepEqual([arch.timezone, arch.originalTimezone, arch.locale, arch.originalLocale],
        ["Europe/Amsterdam", "Europe/Amsterdam", "nl_NL.UTF-8", "nl_NL.UTF-8"], "the rows keep the applied values, clean");
    assert.deepEqual(arch.prepared, {}, "no preview holds an applied change");
    // Only the field the request carried becomes the original.
    const zone = drafts();
    zone.service.request.changes = [{ field: "timezone", value: "Europe/Amsterdam" }];
    onCompleted(zone, { success: true, staged: false, applied: true });
    assert.deepEqual([zone.originalTimezone, zone.originalLocale, zone.locale], ["Europe/Amsterdam", "en_US.UTF-8", "nl_NL.UTF-8"]);
    // NixOS prepares a preview: the drafts return to the running values until the restart.
    const nixos = drafts();
    onCompleted(nixos, { success: true, staged: true });
    assert.deepEqual([nixos.timezone, nixos.originalTimezone, nixos.locale, nixos.originalLocale],
        ["Etc/UTC", "Etc/UTC", "en_US.UTF-8", "en_US.UTF-8"]);
    assert.deepEqual(nixos.prepared, { timezone: "Europe/Amsterdam", locale: "nl_NL.UTF-8" });
    // A failure or another action leaves everything as it was.
    for (const [request, result] of [["stage", { success: false }], ["refresh", { success: true, staged: false, applied: true }]]) {
        const value = drafts();
        value.service.request.action = request;
        onCompleted(value, result);
        assert.deepEqual(value, { ...drafts(), service: value.service });
    }
});

test("pointer downloads on Arch Linux go through the updater's verified installer", t => {
    const directory = scratch(t);
    const release = path.join(directory, "release.json");
    fs.writeFileSync(release, JSON.stringify({ base: "arch" }));
    const sources = path.join(directory, "sources.json");
    fs.writeFileSync(sources, JSON.stringify({ schema: 1, themes: {
        "WhiteSur-cursors": { url: "https://example.org/whitesur.tar.gz", sha256: "a".repeat(64) },
        "Not-Pinned": { url: "http://example.org/x.tar.gz", sha256: "b".repeat(64) } } }));
    // A stand-in for cybexos.backends.arch.pointers: it records what it was asked.
    const backend = path.join(directory, "lib/cybexos/backends/arch");
    fs.mkdirSync(backend, { recursive: true });
    for (const folder of ["lib/cybexos", "lib/cybexos/backends", "lib/cybexos/backends/arch"])
        fs.writeFileSync(path.join(directory, folder, "__init__.py"), "");
    fs.writeFileSync(path.join(backend, "pointers.py"), `
import os, shutil
CALLS = []
def install_theme(theme_id, *, icons_dir=None):
    CALLS.append(("install", theme_id))
    os.makedirs(os.path.join(icons_dir, theme_id, "cursors"))
    open(os.path.join(icons_dir, theme_id, ".cybexos-pointer-managed"), "w").close()
    return {"success": True}
def remove_theme(theme_id, *, icons_dir=None):
    CALLS.append(("remove", theme_id))
    shutil.rmtree(os.path.join(icons_dir, theme_id))
    return {"success": True}
`);
    const home = path.join(directory, "home");
    fs.mkdirSync(path.join(home, ".local/share/icons/Personal/cursors"), { recursive: true });
    const result = python(`
import importlib.util, json, sys
sys.path.insert(0, ${JSON.stringify(path.join(shellDir, "scripts"))})
spec = importlib.util.spec_from_file_location("pointer", ${JSON.stringify(path.join(shellDir, "scripts/pointer.py"))})
pointer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pointer)
pointer.ARCH_SOURCES = (${JSON.stringify(sources)},)
pointer.ARCH_LIFECYCLE = ${JSON.stringify(path.join(directory, "lib"))}
def entry(name):
    return next(theme for theme in pointer.list_themes()["themes"] if theme["id"] == name)
before = entry("WhiteSur-cursors")
pointer.download("WhiteSur-cursors")
after = entry("WhiteSur-cursors")
pointer.remove("WhiteSur-cursors")
from cybexos.backends.arch import pointers
print(json.dumps({"base": pointer.os_base(), "sources": sorted(pointer.arch_sources()), "before": before,
                  "after": after, "gone": not entry("WhiteSur-cursors")["installed"],
                  "personal": pointer.arch_managed("Personal"), "calls": pointers.CALLS}))`, {
        CYBEXOS_RELEASE_FILE: release, HOME: home, XDG_DATA_HOME: path.join(home, ".local/share"),
        XDG_STATE_HOME: path.join(home, ".local/state"), XDG_CACHE_HOME: path.join(home, ".cache"),
        XCURSOR_PATH: path.join(home, ".local/share/icons") });
    assert.equal(result.base, "arch");
    assert.deepEqual(result.sources, ["WhiteSur-cursors"], "only an https archive pinned by SHA-256");
    assert.equal(result.before.downloadable, true);
    assert.equal(result.before.removable, false);
    assert.equal(result.after.removable, true);
    assert.equal(result.gone, true);
    assert.equal(result.personal, false, "the person's own theme is never Cybex OS's to remove");
    assert.deepEqual(result.calls, [["install", "WhiteSur-cursors"], ["remove", "WhiteSur-cursors"]]);
});
