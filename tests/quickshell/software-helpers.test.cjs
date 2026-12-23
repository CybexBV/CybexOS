// Software's pure logic (Common/SoftwareHelpers.js): catalogue queries, the
// install queue and the change it stages, following a deployment, updates.
const test = require("node:test");
const assert = require("node:assert/strict");
const { load } = require("./shell.cjs");

const H = load("SoftwareHelpers.js");

const apps = [
    { id: "gimp", attribute: "gimp", name: "GIMP", summary: "Image editor", developer: "The GIMP team",
      category: "create", subcategory: "photo", installs: 60000, free: true, downloadBytes: 180e6,
      desktopIds: ["gimp.desktop"], brand: { light: "#f4e4cb", dark: "#293a56" },
      screenshots: ["https://dl.flathub.org/media/org/gimp/GIMP/x/screenshots/image-1_1248x702@1.png",
                    "http://dl.flathub.org/media/plain.png", "https://example.com/tracker.png"] },
    { id: "krita", attribute: "krita", name: "Krita", summary: "Digital painting", developer: "KDE",
      category: "create", subcategory: "drawing", installs: 40000, free: true, downloadBytes: 400e6,
      desktopIds: ["org.kde.krita.desktop"] },
    { id: "darktable", attribute: "darktable", name: "darktable", summary: "RAW photos", developer: "darktable",
      category: "create", subcategory: "photo", installs: 20000, free: true, downloadBytes: 60e6,
      desktopIds: ["org.darktable.darktable.desktop"] },
    { id: "spotify", attribute: "spotify", name: "Spotify", summary: "Music", developer: "Spotify AB",
      category: "media", subcategory: "audio", installs: 90000, free: false, downloadBytes: null,
      desktopIds: ["spotify.desktop"], installed: true, owner: "cybexos" },
    { id: "okular", attribute: "kdePackages.okular", name: "Okular", summary: "Documents", developer: "KDE",
      category: "work", subcategory: "office", installs: 5000, free: true, downloadBytes: 3e6,
      desktopIds: ["org.kde.okular.desktop"], unavailable: "missing" }
];
const categories = [{ id: "create", name: "Create" }, { id: "media", name: "Watch & Listen" }, { id: "work", name: "Work" }];

test("popularity orders the catalogue, categories and Editor's choice", () => {
    assert.deepEqual(H.popular(apps, 2).map(app => app.id), ["spotify", "gimp"]);
    assert.deepEqual(H.inCategory(apps, "create").map(app => app.id), ["gimp", "krita", "darktable"]);
    assert.deepEqual(H.inCategory(apps, "create", "photo").map(app => app.id), ["gimp", "darktable"]);
    assert.deepEqual(H.inCategory(apps, "").length, apps.length, "an empty category is the whole catalogue");
    // Featured apps first, in featured order, then the most popular of the rest.
    assert.deepEqual(H.editorsChoice(apps, ["darktable", "spotify"], "create", "", 3).map(app => app.id),
        ["darktable", "gimp", "krita"]);
    assert.deepEqual(H.featured(apps, ["krita", "missing", "gimp"]).map(app => app.id), ["krita", "gimp"]);
    assert.deepEqual(H.similar(apps, apps[0], 4).map(app => app.id), ["darktable", "krita"],
        "same subcategory first, never the app itself or another category");
    assert.deepEqual(H.similar(apps, null), []);
});

test("collections offer only apps that are missing and available", () => {
    const byId = H.index(apps, "id");
    const value = H.collection({ apps: ["gimp", "spotify", "okular", "nope"] }, byId);
    assert.deepEqual(value.apps.map(app => app.id), ["gimp", "spotify", "okular"]);
    assert.deepEqual(value.missing.map(app => app.id), ["gimp"]);
    assert.equal(value.downloadBytes, 180e6);
    assert.deepEqual(H.collection(null, byId).apps, []);
});

test("search ranks names before summaries, developers and categories", () => {
    assert.deepEqual(H.searchApps(apps, categories, "gimp").map(app => app.id), ["gimp"]);
    assert.deepEqual(H.searchApps(apps, categories, "  KDE ").map(app => app.id), ["krita", "okular"]);
    assert.deepEqual(H.searchApps(apps, categories, "watch").map(app => app.id), ["spotify"], "category names match");
    assert.deepEqual(H.searchApps(apps, categories, "dark").map(app => app.id), ["darktable"]);
    assert.deepEqual(H.searchApps(apps, categories, "raw photo").map(app => app.id), ["darktable"], "terms in any order");
    assert.deepEqual(H.searchApps(apps, categories, "photo zzz").map(app => app.id), [], "every term must match");
    assert.deepEqual(H.searchApps(apps, categories, "").length, 0);
    assert.deepEqual(H.morePackages([{ attribute: "gimp" }, { attribute: "hello" }], apps).map(row => row.attribute), ["hello"]);
});

test("the queue toggles requests and stages one declaration from today's choices", () => {
    let queue = [];
    queue = H.toggle(queue, { attribute: "gimp", action: "install" });
    queue = H.toggle(queue, { attribute: "hello", action: "remove" });
    assert.equal(H.queued(queue, "gimp"), "install");
    assert.equal(H.queued(queue, "nope"), "");
    assert.deepEqual(H.change(["hello", "git"], queue), { packages: ["gimp", "git"], previous: ["git", "hello"] });
    assert.deepEqual(H.toggle(queue, { attribute: "gimp", action: "install" }).map(row => row.attribute), ["hello"],
        "the same request again takes it off the list");
    assert.deepEqual(H.toggle(queue, { attribute: "gimp", action: "remove" }).find(row => row.attribute === "gimp").action,
        "remove", "a different request replaces it");
    assert.deepEqual(H.withAll(queue, [{ attribute: "gimp", action: "install" }, { attribute: "krita", action: "install" }])
        .map(row => row.attribute), ["gimp", "hello", "krita"]);
    assert.deepEqual(H.change([], [{ attribute: "gimp", action: "install" }, { attribute: "gimp", action: "install" }]).packages,
        ["gimp"]);
    // A refresh drops requests the machine already satisfies.
    const catalogue = { desired: ["gimp", "hello"], apps: [{ attribute: "krita", installed: true }] };
    assert.deepEqual(H.prune([{ attribute: "gimp", action: "install" }, { attribute: "krita", action: "install" },
        { attribute: "darktable", action: "install" }, { attribute: "hello", action: "remove" },
        { attribute: "git", action: "remove" }], catalogue).map(row => row.attribute), ["darktable", "hello"]);
});

// On Arch Linux (lifecycle/cybexos/backends/arch/software.py) the catalogue
// names each app's pacman package (archPackage) and how it arrives
// (delivery); the machine's choices (desired) hold pacman names.
const zed = { id: "zed", attribute: "zed-editor", archPackage: "zed", delivery: "native", name: "Zed",
    installed: true, owner: "software", unavailable: "" };
const office = { id: "libreoffice", attribute: "libreoffice", archPackage: "libreoffice-fresh", delivery: "native",
    name: "LibreOffice", installed: false, unavailable: "" };
const vscode = { id: "vscode", attribute: "vscode", archPackage: null, delivery: "flathub", name: "Visual Studio Code",
    appstream: "com.visualstudio.code", flathub: "com.visualstudio.code", free: false, installed: false, unavailable: "" };

test("on Arch Linux a mapped app is queued, pruned and staged by its pacman package", () => {
    assert.equal(H.packageKey(zed), "zed");
    assert.equal(H.packageKey(office), "libreoffice-fresh");
    assert.equal(H.packageKey(vscode), "vscode", "no Arch package: the attribute");
    assert.equal(H.packageKey(apps[0]), "gimp", "NixOS: the attribute is the package");
    assert.equal(H.packageKey(null), "");
    // Remove Zed: the staged change takes zed itself out of the machine's choices.
    let queue = H.toggle([], { attribute: "zed-editor", action: "remove", package: "zed" });
    assert.equal(H.queued(queue, "zed-editor", "zed"), "remove");
    assert.equal(H.queued(queue, "zed", "zed"), "remove", "the same package, asked for by its pacman name");
    assert.equal(H.queued(queue, "zed"), "remove");
    assert.deepEqual(H.change(["dbeaver", "zed"], queue), { packages: ["dbeaver"], previous: ["dbeaver", "zed"] });
    // A refresh keeps the removal while zed is still chosen, and drops it once it is not.
    const catalogue = { desired: ["dbeaver", "zed"], apps: [zed, office, vscode] };
    assert.deepEqual(H.prune(queue, catalogue), queue);
    assert.deepEqual(H.prune(queue, { desired: ["dbeaver"], apps: [zed] }), [], "removed by another session");
    // Install LibreOffice: staged as libreoffice-fresh; once chosen, never queued again.
    queue = H.toggle([], { attribute: "libreoffice", action: "install", package: "libreoffice-fresh" });
    assert.deepEqual(H.change(["zed"], queue).packages, ["libreoffice-fresh", "zed"]);
    assert.deepEqual(H.prune(queue, catalogue), queue);
    assert.deepEqual(H.prune(queue, { desired: ["libreoffice-fresh"], apps: [office] }), [], "already chosen");
    assert.deepEqual(H.prune([{ attribute: "zed-editor", action: "install", package: "zed" }],
        { desired: ["zed"], apps: [{ ...zed, installed: false }] }), [], "chosen by its pacman name, before it shows as installed");
    assert.deepEqual(H.prune([{ attribute: "zed-editor", action: "install" }], { desired: ["zed"], apps: [{ ...zed, installed: false }] }),
        [], "a request without its package reads it from the catalogue");
    // One request per package, whichever name asked for it.
    assert.deepEqual(H.toggle(queue, { attribute: "libreoffice-fresh", action: "install" }), [], "the same request again takes it off");
    assert.deepEqual(H.toggle(queue, { attribute: "libreoffice-fresh", action: "remove" }).map(row => [row.attribute, row.action]),
        [["libreoffice-fresh", "remove"]], "a different request replaces it");
    assert.deepEqual(H.withAll(queue, [{ attribute: "libreoffice-fresh", action: "install" }]), queue);
    // After a shell restart the change reads back by package, and names each mapped app once, by its
    // attribute (QueueBar's chips, AppAction's Installing…), never by its pacman name as well.
    assert.deepEqual(H.changed({ software: { packages: ["dbeaver", "libreoffice-fresh"], previous: ["dbeaver", "zed"] } }, [zed, office]),
        { installs: ["libreoffice"], removals: ["zed-editor"] });
    assert.deepEqual(H.changed({ software: { packages: ["libreoffice-fresh", "meld", "zed"], previous: [] } }, [zed, office, vscode]),
        { installs: ["libreoffice", "meld", "zed-editor"], removals: [] }, "a package no app maps to keeps its own name");
    assert.deepEqual(H.changed({ software: { packages: ["zed"], previous: [] } }, [zed, { ...zed, id: "zed-2", attribute: "zed-2" }]),
        { installs: ["zed-2", "zed-editor"], removals: [] }, "two apps with one package both read as in flight");
    assert.deepEqual(H.changed({ software: { packages: ["constructor", "toString"], previous: [] } }, [zed]),
        { installs: ["constructor", "toString"], removals: [] });
    assert.deepEqual(H.changed({ software: { packages: ["gimp", "git"], previous: ["git", "hello"] } }, apps),
        { installs: ["gimp"], removals: ["hello"] }, "NixOS reads exactly as before");
    // Search: a repository result an app already shows by its pacman name is not listed again.
    assert.deepEqual(H.morePackages([{ attribute: "zed" }, { attribute: "zed-editor" }, { attribute: "hello" }], [zed])
        .map(row => row.attribute), ["hello"]);
    assert.deepEqual(H.searchApps([office], [], "fresh").map(app => app.id), ["libreoffice"], "its pacman name matches");
});

test("on Arch Linux an app from Flathub never joins the install queue", () => {
    assert.equal(H.archFlathub(vscode), true);
    assert.equal(H.archFlathub(zed), false);
    assert.equal(H.archFlathub(apps[0]), false, "NixOS apps say nothing about delivery");
    assert.equal(H.archFlathub({ attribute: "google-chrome", delivery: "vendor" }), false);
    // A job's option has no delivery: no Arch package and no vendor recipe means Flathub.
    assert.equal(H.archFlathub({ attribute: "vscode", archPackage: null, vendorRecipe: null }), true);
    assert.equal(H.archFlathub({ attribute: "google-chrome", archPackage: null, vendorRecipe: "chrome" }), false);
    assert.equal(H.archFlathub({ attribute: "vscode" }), false, "a NixOS option");
    assert.equal(H.flathubOf(vscode), "com.visualstudio.code");
    assert.equal(H.flathubOf({ appstream: "org.gimp.GIMP" }), "org.gimp.GIMP");
    assert.equal(H.flathubOf({ flathub: "com.example.Spec", appstream: "com.example.App" }), "com.example.Spec");
    assert.equal(H.flathubOf(null), "");
    // Until installed it reads as unavailable to the queue; the machine's own answer is left as it was.
    const catalogue = { schema: 1, desired: ["zed"], apps: [vscode, zed, office] };
    const shown = H.deliveries(catalogue);
    assert.equal(shown.apps[0].unavailable, "flathub");
    assert.equal(shown.apps[1], zed, "other apps are the same objects");
    assert.equal(vscode.unavailable, "");
    assert.deepEqual(H.collection({ apps: ["vscode", "zed", "libreoffice"] }, H.index(shown.apps, "id")).missing.map(app => app.id),
        ["libreoffice"], "Install all adds pacman's apps only");
    assert.equal(H.deliveries({ ...catalogue, apps: [{ ...vscode, installed: true }] }).apps[0].unavailable, "");
    const nixos = { schema: 1, desired: [], apps };
    assert.equal(H.deliveries(nixos), nixos, "a NixOS catalogue is returned as it is");
    // An older queue's native install of it is dropped on refresh.
    assert.deepEqual(H.prune([{ attribute: "vscode", action: "install" }], catalogue), []);
    assert.deepEqual(H.prune([{ attribute: "vscode", action: "install" }], shown), []);
    // A job's option from Flathub arrives from Flathub, or not at all; never as a pacman install.
    const option = { id: "vscode", name: "VS Code", desktop: "code.desktop", attribute: "vscode", archPackage: null,
        vendorRecipe: null, flathub: "com.visualstudio.code", flathubDesktop: "com.visualstudio.code.desktop", free: false,
        unavailable: "" };
    assert.equal(H.roleOption(option, () => false, { flathubOn: true }).source, "flathub");
    assert.equal(H.roleOption(option, () => false, { flathubOn: false }).source, "unavailable");
    const nixosOption = { ...option, archPackage: undefined, vendorRecipe: undefined };
    assert.equal(H.roleOption(nixosOption, () => false, { flathubOn: true }).source, "vendor", "NixOS: from its maker");
});

test("the queue's download prefers checked plans and reports blocked apps", () => {
    const byAttribute = H.index(apps, "attribute");
    const queue = [{ attribute: "gimp", action: "install" }, { attribute: "krita", action: "install" },
        { attribute: "spotify", action: "install" }, { attribute: "hello", action: "remove" }];
    let state = H.queueState(queue, byAttribute, {});
    assert.equal(state.state, "checking");
    assert.equal(state.downloadBytes, 580e6, "catalogue estimates until checked; vendor apps have no NixOS size");
    assert.equal(state.vendor, 1);
    assert.deepEqual([state.count, state.installs, state.removals], [4, 3, 1]);
    state = H.queueState(queue, byAttribute, {
        gimp: { state: "prebuilt", downloadBytes: 1e6 }, krita: { state: "prebuilt", downloadBytes: 0 },
        spotify: { state: "prebuilt", vendor: true, downloadBytes: 5e6 } });
    assert.deepEqual([state.state, state.downloadBytes], ["prebuilt", 6e6]);
    state = H.queueState(queue, byAttribute, { gimp: { state: "compiles" }, krita: { state: "prebuilt" },
        spotify: { state: "unavailable" } });
    assert.deepEqual([state.state, state.blocked], ["blocked", ["gimp", "spotify"]]);
    const verdict = H.verdict({ packages: { gimp: { state: "compiles", compiles: ["gimp-3.0"], vendor: false, version: "3.0" } } }, "gimp");
    assert.deepEqual(verdict, { state: "compiles", reason: "", compiles: ["gimp-3.0"], vendor: false, version: "3.0" });
    assert.equal(H.verdict({ packages: {} }, "gimp"), null);
});

test("a software deployment is followed as one install, including after a shell restart", () => {
    const deployment = state => ({ state, changeKind: "software", requestId: "a".repeat(32) });
    assert.equal(H.owns(deployment("building"), "a".repeat(32)), true);
    assert.equal(H.owns(deployment("building"), "b".repeat(32)), false, "another request's change");
    assert.equal(H.owns({ state: "building", changeKind: "update" }, ""), false);
    assert.equal(H.owns(deployment("ready"), ""), true, "an unfinished change is adopted without a request ID");
    assert.equal(H.owns(deployment("awaiting-boot"), ""), false, "a finished one is not");
    for (const [state, phase] of [["discovering", "preparing"], ["validating", "preparing"], ["ready", "ready"],
        ["activating", "installing"], ["awaiting-boot", "done"], ["done", "done"], ["failed", "failed"], ["stale", "failed"]])
        assert.equal(H.phase("submitted", deployment(state), true), phase, state);
    assert.equal(H.phase("submitted", { state: "idle" }, false), "preparing", "accepted, the worker has not reported yet");
    assert.equal(H.phase("authorizing", { state: "idle" }, false), "authorizing");
    assert.equal(H.phase("submitted", { state: "idle" }, false, { state: "failed" }), "failed", "a worker that never reported");
    assert.equal(H.phase("", {}, false), "idle");
    assert.deepEqual(H.changed({ software: { packages: ["gimp", "git"], previous: ["git", "hello"] } }),
        { installs: ["gimp"], removals: ["hello"] });
    assert.deepEqual(H.changed({}), { installs: [], removals: [] });
});

test("another change, a pending restart or the live system blocks a new install", () => {
    assert.equal(H.blocked({ deployment: { state: "idle" } }), "");
    assert.equal(H.blocked({ deployment: { state: "failed" } }), "", "a failed change does not block retrying");
    assert.equal(H.blocked({ deployment: { state: "awaiting-boot" } }), "restart");
    assert.equal(H.blocked({ deployment: { state: "idle" }, rebootRecommended: true }), "restart");
    assert.equal(H.blocked({ deployment: { state: "building", changeKind: "update" } }), "busy");
    assert.equal(H.blocked({ deployment: { state: "idle" }, runActive: true }), "busy");
    assert.equal(H.blocked({ deployment: { state: "ready", changeKind: "update" } }), "pending");
    assert.equal(H.blocked({ deployment: { state: "ready" }, owned: true }), "", "Software's own change");
    assert.equal(H.blocked({ deployment: { state: "unavailable", available: false } }), "unavailable");
});

test("download progress is measured only when the worker knows the total", () => {
    const progress = (downloads, builds = {}, state = "building") =>
        H.progress({ state, progress: { schema: 1, active: true, downloads, builds } });
    assert.deepEqual(progress({ doneBytes: 25, expectedBytes: 100, totalKnown: true }),
        { fraction: 0.25, done: 25, expected: 100, building: false });
    assert.equal(progress({ doneBytes: 25, expectedBytes: 100 }).fraction, -1);
    assert.equal(progress({ doneBytes: 25, expectedBytes: 100, totalKnown: true }, { active: 1 }).fraction, -1);
    assert.equal(progress({ doneBytes: 25, expectedBytes: 100, totalKnown: true }, {}, "validating").fraction, -1);
    assert.equal(H.progress({ state: "building" }).fraction, -1);
    assert.equal(H.progress({ state: "building", progress: { schema: 2, active: true } }).fraction, -1);
});

test("installed apps group by who put them there, apps before other packages", () => {
    const catalogue = {
        apps: [
            { id: "gimp", attribute: "gimp", name: "GIMP", installed: true, owner: "software", desktopIds: ["gimp.desktop"], installedVersion: "3.0" },
            { id: "firefox", attribute: "firefox", name: "Firefox", installed: true, owner: "cybexos", desktopIds: ["firefox.desktop"] },
            { id: "krita", attribute: "krita", name: "Krita", installed: false, desktopIds: ["org.kde.krita.desktop"] }],
        packages: [
            { path: "/nix/store/a-gimp", name: "gimp", owner: "software", attributes: ["gimp"], apps: [{ id: "gimp.desktop", name: "GIMP" }] },
            { path: "/nix/store/b-firefox", name: "firefox", owner: "cybexos", apps: [{ id: "firefox.desktop", name: "Firefox" }] },
            { path: "/nix/store/c-kitty", name: "kitty", owner: "cybexos", version: "0.40", apps: [{ id: "kitty.desktop", name: "kitty", icon: "kitty" }] },
            { path: "/nix/store/d-obs", name: "obs-studio", owner: "personal", apps: [{ id: "com.obsproject.Studio.desktop", name: "OBS Studio" }] },
            { path: "/nix/store/e-hello", name: "hello", owner: "software", attributes: ["hello"], apps: [] },
            { path: "/nix/store/f-coreutils", name: "coreutils", owner: "cybexos", apps: [] }]
    };
    const groups = H.installedGroups(catalogue);
    assert.deepEqual(groups.software.map(row => row.name), ["GIMP"]);
    assert.deepEqual(groups.cybexos.map(row => row.name), ["Firefox", "kitty"]);
    assert.deepEqual(groups.personal.map(row => row.name), ["OBS Studio"]);
    assert.deepEqual(groups.other.map(row => [row.name, row.owner, row.attribute]),
        [["coreutils", "cybexos", ""], ["hello", "software", "hello"]]);
    assert.equal(groups.software[0].version, "3.0");
    assert.deepEqual(groups.cybexos[1].desktopIds, ["kitty.desktop"]);
    assert.equal(groups.cybexos[1].icon, "kitty");
    assert.equal(H.selectedPackage(catalogue, "hello").name, "hello");
    assert.equal(H.selectedPackage(catalogue, "nope"), null);
    assert.deepEqual(H.installedGroups(null), { software: [], cybexos: [], personal: [], other: [] });
});

test("the Updates tab lists installed apps a prepared system update changes", () => {
    const catalogue = { apps: [{ id: "firefox", name: "Firefox", desktopIds: ["firefox.desktop"] }],
        packages: [{ name: "firefox", apps: [{ id: "firefox.desktop" }] }, { name: "hello", apps: [] }] };
    const highlights = { schema: 1, apps: [{ name: "firefox", title: "Firefox Web Browser", icon: "firefox", kind: "updated", before: "143", after: "144" },
        { name: "kitty", title: "kitty", icon: "kitty", kind: "rebuilt", before: "1", after: "1" }] };
    const rows = H.appUpdates({ changeKind: "update", state: "ready", highlights }, catalogue);
    assert.deepEqual(rows.map(row => [row.title, row.before, row.after, !!row.app]), [["Firefox", "143", "144", true]]);
    assert.deepEqual(H.appUpdates({ changeKind: "software", state: "ready", highlights }, catalogue), []);
    assert.deepEqual(H.appUpdates({ changeKind: "update", state: "building", highlights }, catalogue), []);
    // An older worker without highlights: installed packages with apps only.
    const older = H.appUpdates({ changeKind: "update", state: "ready", packageChanges: [
        { name: "firefox", kind: "updated", before: "1", after: "2" }, { name: "hello", kind: "updated", before: "1", after: "2" }] }, catalogue);
    assert.deepEqual(older.map(row => row.name), ["firefox"]);
});

test("presentation helpers: sizes, colours, descriptions, licences and screenshots", () => {
    assert.equal(H.size(412e6), "412 MB");
    assert.equal(H.size(1.6e9), "1.6 GB");
    assert.equal(H.size(850e3), "850 KB");
    assert.equal(H.size(0), "");
    assert.equal(H.size(null), "");
    assert.equal(H.darkInk("#f4e4cb"), true);
    assert.equal(H.darkInk("#293a56"), false);
    assert.equal(H.mix("#000000", "#ffffff", 0.5), "#808080");
    assert.equal(H.brand(apps[0], null, true), "#293a56");
    assert.equal(H.brand(apps[0], null, false), "#f4e4cb");
    assert.equal(H.brand({ brand: { dark: "#123456" } }, null, false), "#123456", "one brand colour serves both themes");
    assert.equal(H.brand({}, { color: "#ff9f5a" }, true), H.mix("#ff9f5a", "#0f1219", 0.72));
    assert.match(H.brand({}, null, false), /^#[0-9a-f]{6}$/);
    assert.deepEqual(H.paragraphs(["First.", "• Item", "", 3]), [{ text: "First.", bullet: false }, { text: "Item", bullet: true }]);
    assert.deepEqual(H.paragraphs(null), []);
    assert.equal(H.license("GPL-3.0+ AND LGPL-3.0+"), "GPL-3.0+");
    assert.equal(H.license("LicenseRef-proprietary=https://example.com"), "");
    assert.equal(H.license("(MPL-1.1 or GPL-2.0)"), "MPL-1.1");
    assert.equal(H.host("https://www.gimp.org/"), "gimp.org");
    assert.equal(H.host("javascript:alert(1)"), "");
    assert.deepEqual(H.screenshots(apps[0]), [apps[0].screenshots[0]], "only https from Flathub's media server");
    assert.deepEqual(H.screenshots({}), []);
    assert.equal(H.glyph("palette", name => name === "palette"), "palette");
    assert.equal(H.glyph("briefcase", name => name === "files"), "files", "missing Tabler glyphs fall back");
    assert.equal(H.glyph("unknown-icon", () => false), "apps");
    assert.equal(H.columns(1000, 220, 10), 4);
    assert.equal(H.columns(100, 220, 10), 1);
    assert.deepEqual(H.entryIds(["gimp.desktop", "../evil.desktop", "x", 5]), ["gimp"]);
    assert.deepEqual(H.list({ length: 2, 0: "a", 1: "b" }), ["a", "b"], "array-likes from status snapshots");
    assert.deepEqual(H.list(null), []);
    assert.deepEqual(H.changed({ software: { packages: { length: 1, 0: "gimp" }, previous: { length: 0 } } }),
        { installs: ["gimp"], removals: [] });
});

test("Flathub apps: IDs, media, deduplicated results and installed rows", () => {
    assert.equal(H.flathubId("org.mozilla.thunderbird"), true);
    assert.equal(H.flathubId("net._86box._86Box"), true, "later elements may start with a digit or underscore");
    assert.equal(H.flathubId("1net.example.App"), false, "the first element starts with a letter");
    for (const bad of ["org.gimp", "-x.y.z", "org.gimp.GIMP --user", "org/gimp/GIMP", "", null, "a.b." + "c".repeat(260)])
        assert.equal(H.flathubId(bad), false, String(bad));
    assert.equal(H.flathubMedia("https://dl.flathub.org/media//org/mozilla/thunderbird/x/icons/128x128/org.mozilla.thunderbird.png"),
        "https://dl.flathub.org/media//org/mozilla/thunderbird/x/icons/128x128/org.mozilla.thunderbird.png");
    for (const bad of ["http://dl.flathub.org/media/a.png", "https://dl.flathub.org.example.com/media/a.png",
                       "https://dl.flathub.org/repo/a.png", "file:///etc/passwd", "https://dl.flathub.org/media/a.png?x=1"])
        assert.equal(H.flathubMedia(bad), "", bad);

    const catalogue = [{ id: "gimp", appstream: "org.gimp.GIMP", name: "GIMP" }];
    const results = [{ id: "org.gimp.GIMP", name: "GIMP" }, { id: "org.mozilla.thunderbird", name: "Thunderbird" },
                     { id: "bad id", name: "x" }, null];
    assert.deepEqual(H.flathubHits(results, catalogue).map(row => row.id), ["org.mozilla.thunderbird"],
        "catalogue apps are already shown above Flathub's results");
    assert.deepEqual(H.flathubHits({ length: 1, 0: results[1] }, []).map(row => row.id), ["org.mozilla.thunderbird"]);

    const installed = [{ id: "org.gimp.GIMP", name: "GIMP", installation: "system", desktop: true, version: "3.0" },
                       { id: "org.gimp.GIMP", name: "GIMP", installation: "user", desktop: true, version: "3.1" },
                       { id: "org.vim.Vim", name: "Vim", installation: "user", desktop: false, icon: "/x/vim.png" }];
    assert.equal(H.flatpak(installed, "org.gimp.GIMP").installation, "user", "this account's copy first");
    assert.equal(H.flatpak(installed, "org.example.Missing"), null);
    const rows = H.flathubInstalledRows(installed, catalogue);
    assert.deepEqual(rows.map(row => [row.name, row.flatpak.installation, row.desktopIds]),
        [["GIMP", "system", ["org.gimp.GIMP.desktop"]], ["GIMP", "user", ["org.gimp.GIMP.desktop"]], ["Vim", "user", []]]);
    assert.equal(rows[0].catalogue, catalogue[0], "a catalogue app lends its shipped icon");
    assert.equal(rows[2].owner, "flathub");
    assert.deepEqual(H.permissions(["network", "files-all", "unknown", "x11"]), ["files-all", "x11", "network"]);
});

test("Flathub actions follow the change in flight, what is installed and policy", () => {
    const entry = { id: "org.mozilla.thunderbird", name: "Thunderbird" };
    const on = { enabled: true, available: true };
    assert.equal(H.flathubMode(entry, null, null, on), "install");
    assert.equal(H.flathubMode(entry, { id: entry.id }, null, on), "open");
    assert.equal(H.flathubMode(null, null, null, on), "none");
    assert.equal(H.flathubMode({ id: "bad" }, null, null, on), "none");
    assert.equal(H.flathubMode(entry, null, null, { enabled: false, available: true }), "off");
    assert.equal(H.flathubMode(entry, null, null, { enabled: true, available: false }), "off");
    assert.equal(H.flathubMode(Object.assign({ unavailable: "unfree" }, entry), null, null, on), "unfree");
    assert.equal(H.flathubMode(Object.assign({ supported: false }, entry), null, null, on), "unsupported");
    const running = (action, ids, state) => ({ id: "a".repeat(32), action: action, ids: ids, state: state || "running" });
    assert.equal(H.flathubMode(entry, null, running("install", [entry.id]), on), "installing");
    assert.equal(H.flathubMode(entry, null, running("install", [entry.id], "queued"), on), "installing");
    assert.equal(H.flathubMode(entry, { id: entry.id }, running("remove", [entry.id]), on), "removing");
    assert.equal(H.flathubMode(entry, { id: entry.id }, running("update", []), on), "updating", "an update of everything");
    assert.equal(H.flathubMode(entry, null, running("install", ["org.vim.Vim"]), on), "install", "another app's change");
    assert.equal(H.flathubMode(entry, null, running("install", [entry.id], "failed"), on), "install");
    assert.equal(H.flathubTask(running("install", ["org.vim.Vim"]), entry.id), null);
    assert.equal(H.flathubRunning(running("update", [], "done")), false);
    assert.equal(H.flathubRunning(null), false);
});

// ---- default apps ------------------------------------------------------------

const browserRole = { id: "browser", options: [
    { id: "chrome", name: "Google Chrome", desktop: "google-chrome.desktop", included: true, perks: ["1password", "webapps"] },
    { id: "firefox", name: "Firefox", desktop: "firefox.desktop", included: true, perks: ["1password", "-webapps"] },
    { id: "librewolf", name: "LibreWolf", desktop: "librewolf.desktop", attribute: "librewolf", free: true,
      downloadBytes: 128e6, unavailable: "", perks: ["-1password", "-webapps"] },
    { id: "brave", name: "Brave", desktop: "brave-browser.desktop", attribute: "brave-origin", free: false, unavailable: "",
      perks: ["1password", "webapps"] },
    { id: "vivaldi", name: "Vivaldi", desktop: "vivaldi-stable.desktop", attribute: "vivaldi", free: false, unavailable: "unfree" },
    { id: "zen", name: "Zen Browser", desktop: "app.zen_browser.zen.desktop", attribute: null,
      flathub: "app.zen_browser.zen", flathubDesktop: "app.zen_browser.zen.desktop", perks: ["sandbox"] },
    { id: "thunderbird", name: "Thunderbird", desktop: "thunderbird.desktop", attribute: "thunderbird", unavailable: "missing",
      flathub: "org.mozilla.Thunderbird", flathubDesktop: "org.mozilla.Thunderbird.desktop" }] };

test("a job's options say how each would arrive, and hide what this computer can't use", () => {
    const present = id => ["firefox.desktop"].includes(id);
    const rows = H.roleChoices(browserRole, present, { flathubOn: true, flathubInstalled: [] });
    assert.deepEqual(rows.map(row => [row.option.id, row.source, row.desktop]), [
        ["firefox", "installed", "firefox.desktop"],
        ["librewolf", "nixos", "librewolf.desktop"],
        ["brave", "vendor", "brave-browser.desktop"],
        ["zen", "flathub", "app.zen_browser.zen.desktop"],
        ["thunderbird", "flathub", "org.mozilla.Thunderbird.desktop"]],
        "Chrome isn't here (proprietary apps off) and Vivaldi can't be installed: both are hidden");
    assert.equal(rows[0].ready, true);
    const off = H.roleChoices(browserRole, present, { flathubOn: false, flathubInstalled: [] });
    assert.deepEqual(off.map(row => row.option.id), ["firefox", "librewolf", "brave"], "Flathub turned off");
    const fromFlathub = H.roleOption(browserRole.options[6], () => false,
        { flathubInstalled: [{ id: "org.mozilla.Thunderbird", installation: "user" }] });
    assert.deepEqual([fromFlathub.source, fromFlathub.desktop, fromFlathub.ready],
        ["installed", "org.mozilla.Thunderbird.desktop", true]);
    const web = H.roleOption({ id: "gmail", desktop: "cybexos-mail-gmail.desktop", web: true, glyph: "inbox" }, () => false, {});
    assert.deepEqual([web.source, web.ready], ["web", true]);
});

test("a job's card names the app doing it, who chose it, and one on its way", () => {
    const status = { effective: "google-chrome.desktop", system: "google-chrome.desktop", personal: false, pending: "",
        choices: [{ value: "google-chrome.desktop", label: "Google Chrome" }, { value: "epiphany.desktop", label: "Web" }] };
    assert.deepEqual(H.roleCard(browserRole, status).who, "system");
    assert.equal(H.roleCard(browserRole, status).name, "Google Chrome");
    const mine = Object.assign({}, status, { effective: "firefox.desktop", personal: true });
    assert.deepEqual([H.roleCard(browserRole, mine).who, H.roleCard(browserRole, mine).name], ["you", "Firefox"]);
    const same = Object.assign({}, status, { personal: true });
    assert.equal(H.roleCard(browserRole, same).who, "system", "choosing Cybex OS's pick yourself is still its pick");
    const other = Object.assign({}, status, { effective: "epiphany.desktop", personal: true });
    assert.deepEqual([H.roleCard(browserRole, other).name, H.roleCard(browserRole, other).option], ["Web", null]);
    const waiting = Object.assign({}, mine, { pending: "app.zen_browser.zen.desktop" });
    const card = H.roleCard(browserRole, waiting);
    assert.deepEqual([card.who, card.name, card.desktop, card.pending.id], ["switching", "Zen Browser", "app.zen_browser.zen.desktop", "zen"]);
    assert.equal(H.roleCard({ id: "mail", options: [] }, { effective: "", choices: [] }).who, "none");
    assert.deepEqual(H.otherApps(browserRole, status), [{ value: "epiphany.desktop", label: "Web" }]);
    assert.deepEqual(H.roleChanged({ browser: mine, editor: same, terminal: { personal: true, effective: "a", system: "a" },
        unknown: { personal: true, effective: "x", system: "y" } }), ["browser"]);
});

test("an app on its way says whether it needs the person, a restart or only time", () => {
    const wait = (phase, blockReason = "", extra = {}) => H.setupWait(Object.assign({ phase, blockReason, state: "", owned: false }, extra));
    for (const phase of ["checking", "authorizing", "preparing", "installing", "done"])
        assert.equal(wait(phase), "installing", phase);
    assert.deepEqual(["ready", "idle", "blocked", "failed"].map(phase => wait(phase)), Array(4).fill("confirm"),
        "a cancelled or failed change waits for the person too");
    assert.equal(wait("idle", "pending"), "confirm", "another change to confirm first");
    assert.equal(wait("idle", "busy"), "installing");
    assert.equal(wait("idle", "", { flathubBusy: true }), "installing");
    assert.equal(wait("idle", "restart"), "restart");
    assert.equal(wait("done", "", { owned: true, state: "awaiting-boot" }), "restart", "Arch Linux, before Software is dismissed");
});

test("an app with two channels installs one, and changing it replaces the other", () => {
    const ardia = { id: "ardia", name: "Ardia", desktop: "ardia.desktop", attribute: "ardia", nightly: "ardia-nightly",
        vendor: true, unavailable: "" };
    assert.deepEqual([[], ["ardia"], ["gimp", "ardia-nightly"]].map(names => H.channelOf(ardia, names)), ["", "stable", "nightly"]);
    assert.equal(H.channelOf(browserRole.options[3], ["brave-origin"]), "", "Brave has no channels here");
    assert.deepEqual(H.roleAttributes(ardia), ["ardia", "ardia-nightly"]);
    const row = present => H.roleOption(ardia, () => present, {});
    const brief = value => [value.option.attribute, value.option.name, value.channel, value.source, value.ready, value.replaces];
    assert.deepEqual(brief(H.channelRow(row(false), "", "")), ["ardia", "Ardia", "stable", "vendor", false, undefined], "Stable unless asked");
    assert.deepEqual(brief(H.channelRow(row(false), "nightly", "")),
        ["ardia-nightly", "Ardia Nightly", "nightly", "vendor", false, undefined]);
    assert.deepEqual(brief(H.channelRow(row(true), "", "nightly")),
        ["ardia-nightly", "Ardia Nightly", "nightly", "installed", true, undefined], "as it is");
    assert.deepEqual(brief(H.channelRow(row(true), "nightly", "stable")),
        ["ardia-nightly", "Ardia Nightly", "nightly", "vendor", false, "ardia"]);
    assert.deepEqual(brief(H.channelRow(row(true), "stable", "nightly")), ["ardia", "Ardia", "stable", "vendor", false, "ardia-nightly"]);
    const personal = row(true);
    assert.equal(H.channelRow(personal, "nightly", ""), personal, "installed by a personal module: not Software's to change");
    const brave = H.roleOption(browserRole.options[3], () => false, {});
    assert.equal(H.channelRow(brave, "nightly", ""), brave, "an app without channels stays as it is");
});

test("a worker failure is classed for plain words; anything unknown stays unknown", () => {
    assert.equal(H.failureKind("Nix could not download krita. Check your connection."), "download");
    assert.equal(H.failureKind("error: unable to download 'https://cache.nixos.org/x.narinfo': Couldn't resolve host name"), "download");
    assert.equal(H.failureKind("cannot connect: Connection refused"), "download");
    assert.equal(H.failureKind("error: writing to file: No space left on device"), "space");
    assert.equal(H.failureKind("Authentication cancelled"), "cancelled");
    assert.equal(H.failureKind("builder for '/nix/store/abc-gimp.drv' failed with exit code 1"), "");
    assert.equal(H.failureKind(""), "");
    assert.equal(H.failureKind(undefined), "");
});
