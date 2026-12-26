// Programs the shell starts get the session's Qt platform theme, not the
// shell's empty one (Common/AppEnvironment.qml, AppEnvironmentHelpers.js):
// otherwise a Qt app opened from the launcher, the dock or Settings ignores
// the desktop's colours and dark mode.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { shellDir, load } = require("./shell.cjs");

const A = load("AppEnvironmentHelpers.js");
const P = load("PointerHelpers.js");
const repo = path.resolve(shellDir, "../..");
const read = relative => fs.readFileSync(path.join(shellDir, relative), "utf8");

test("the session's value comes from the user manager's environment", () => {
    const environment = ["HOME=/home/a", "QT_QPA_PLATFORMTHEME=qt5ct", "XDG_SESSION_TYPE=wayland"].join("\n");
    assert.deepEqual(A.overridesFrom(environment + "\n"), { QT_QPA_PLATFORMTHEME: "qt5ct" });
    // The older installations' portal theme passes through unchanged.
    assert.deepEqual(A.overridesFrom("QT_QPA_PLATFORMTHEME=xdgdesktopportal"),
        { QT_QPA_PLATFORMTHEME: "xdgdesktopportal" });
    // A session without one: apps get none either, not the shell's empty one.
    assert.deepEqual(A.overridesFrom("HOME=/home/a\n"), { QT_QPA_PLATFORMTHEME: null });
    assert.deepEqual(A.overridesFrom(""), { QT_QPA_PLATFORMTHEME: null });
    // A value systemd had to quote is left as the shell has it.
    assert.deepEqual(A.overridesFrom("QT_QPA_PLATFORMTHEME=$'a b'"), {});
    // Only the exact name counts.
    assert.deepEqual(A.overridesFrom("XQT_QPA_PLATFORMTHEME=kde\nQT_QPA_PLATFORMTHEME_X=kde"),
        { QT_QPA_PLATFORMTHEME: null });
});

test("a started program gets the session's variables, and nothing when there are none", () => {
    const command = ["xdg-open", "/home/a/file name.pdf"];
    assert.deepEqual(A.context(command, { QT_QPA_PLATFORMTHEME: "qt5ct" }),
        { command, environment: { QT_QPA_PLATFORMTHEME: "qt5ct" } });
    assert.deepEqual(A.context(command, { QT_QPA_PLATFORMTHEME: null }),
        { command, environment: { QT_QPA_PLATFORMTHEME: null } });
    // Before the session's environment is known: exactly a plain command.
    assert.deepEqual(A.context(command, {}), { command });
    assert.deepEqual(A.context(command, undefined), { command });
    assert.notEqual(A.context(command, {}).command, command, "the command list is copied");
    assert.deepEqual(A.context(["x"], { QT_QPA_PLATFORMTHEME: "qt5ct" }, { QT_QPA_PLATFORMTHEME: "kde", A: "1" }).environment,
        { QT_QPA_PLATFORMTHEME: "kde", A: "1" });
});

test("desktop entries get the session's variables with the pointer in use", () => {
    const entry = { command: ["qbittorrent"], workingDirectory: "/home/a" };
    assert.deepEqual(P.launchContext(entry, "Bibata 24", [], { QT_QPA_PLATFORMTHEME: "qt5ct" }), {
        command: ["qbittorrent"], workingDirectory: "/home/a",
        environment: { QT_QPA_PLATFORMTHEME: "qt5ct", XCURSOR_THEME: "Bibata", XCURSOR_SIZE: "24" } });
    assert.deepEqual(P.launchContext(entry, "", [], { QT_QPA_PLATFORMTHEME: null }).environment,
        { QT_QPA_PLATFORMTHEME: null });
    assert.deepEqual(P.launchContext(entry, "", [], {}), { command: ["qbittorrent"], workingDirectory: "/home/a" });
    const session = { QT_QPA_PLATFORMTHEME: "qt5ct" };
    P.launchContext(entry, "Bibata 24", [], session);
    assert.deepEqual(session, { QT_QPA_PLATFORMTHEME: "qt5ct" }, "the shared overrides are not changed");
});

test("the shell reads the session's environment once, at start", () => {
    const qml = read("Common/AppEnvironment.qml");
    assert.match(qml, /command: \["systemctl", "--user", "show-environment"\]/);
    assert.match(qml, /root\.overrides = AppEnvironmentHelpers\.overridesFrom\(body\)/);
    assert.match(qml, /Component\.onCompleted: request\.running = true/);
    assert.equal((qml.match(/request\.running = true/g) || []).length, 1, "read once, never again");
    assert.match(qml, /function run\(command\) \{\s*Quickshell\.execDetached\(context\(scoped\(command\)\)\);/);
    assert.match(read("Common/qmldir"), /^singleton AppEnvironment AppEnvironment\.qml$/m);
    assert.match(read("shell.qml"), /Component\.onCompleted: \{[^}]*void AppEnvironment\.loaded;/);
    assert.match(read("Common/Pointer.qml"),
        /PointerHelpers\.launchContext\(desktopEntry, current, args,\s*AppEnvironment\.overrides\)/);
});

test("an app the shell starts gets a scope of its own, its command untouched", () => {
    const { spawnSync } = require("node:child_process");
    const command = ["printf", "%s|", "a; b", "x y", "$HOME"];
    const scoped = A.scoped(command);
    assert.deepEqual(command, ["printf", "%s|", "a; b", "x y", "$HOME"], "the caller's list is not changed");
    // Without cybexos-launch on PATH the command runs as given, argv intact.
    const bare = spawnSync(scoped[0], scoped.slice(1), { env: { PATH: "/nonexistent:" + process.env.PATH
        .split(":").filter(dir => !require("node:fs").existsSync(dir + "/cybexos-launch")).join(":") }, encoding: "utf8" });
    assert.equal(bare.stdout, "a; b|x y|$HOME|");
    // With it, cybexos-launch gets the command after "--".
    const fs = require("node:fs"), os = require("node:os"), path = require("node:path");
    const bin = fs.mkdtempSync(path.join(os.tmpdir(), "scoped-"));
    try {
        fs.writeFileSync(path.join(bin, "cybexos-launch"), `#!${require("./shell.cjs").executable("sh")}\nprintf "launch:"; printf "%s|" "$@"\n`, { mode: 0o755 });
        const launched = spawnSync(scoped[0], scoped.slice(1), { env: { PATH: bin + ":" + process.env.PATH }, encoding: "utf8" });
        assert.equal(launched.stdout, "launch:--|printf|%s||a; b|x y|$HOME|");
    } finally {
        fs.rmSync(bin, { recursive: true, force: true });
    }
    assert.match(read("Common/Pointer.qml"),
        /context\.command = AppEnvironment\.scoped\(context\.command\);\s*Quickshell\.execDetached\(context\);/);
});

test("every place the shell starts an app or a terminal passes the session's variables", () => {
    // Programs that start or open apps. Their own helpers (notifications,
    // the clipboard, scripts) keep the shell's environment.
    const starters = ["xdg-open", "gio", "flatpak", "cybexos-apps", "cybexos-password", "gnome-calendar"];
    const files = spawnSync("git", ["-C", repo, "ls-files", "desktop/quickshell"], { encoding: "utf8" }).stdout
        .split("\n").filter(file => /\.(qml|js)$/.test(file))
        // The recovery shell is kept minimal: its one terminal is kitty.
        .filter(file => !file.startsWith("desktop/quickshell/safe-mode/"));
    const direct = [];
    for (const file of files) {
        const source = fs.readFileSync(path.join(repo, file), "utf8").replace(/\/\/.*$/gm, "");
        for (const match of source.matchAll(/Quickshell\.execDetached\(\[\s*"([^"]+)"/g))
            if (starters.includes(match[1]))
                direct.push(file + ": " + match[1]);
    }
    assert.deepEqual(direct, []);

    assert.match(read("Common/AppEnvironment.qml"),
        /function openDefault\(target\) \{\s*run\(\["sh", "-c", 'gio open -- "\$1" \|\| exec xdg-open "\$1"', "open", target\]\)/);
    const providers = read("Common/LauncherProviders.qml");
    assert.match(providers, /AppEnvironment\.openDefault\(row\.path\)/);
    assert.match(providers, /AppEnvironment\.openDefault\("https:\/\/duckduckgo\.com/);
    assert.match(providers, /AppEnvironment\.run\(action\.command\)/);
    assert.match(providers, /AppEnvironment\.run\(root\.pendingCommand\)/);
    assert.match(read("Common/Launcher.qml"), /AppEnvironment\.run\(\["sh", "-c",/);
    assert.match(read("Common/OmarchyBarApi.qml"), /_run: command => AppEnvironment\.run\(\["bash", "-c", command\]\)/);
    const software = read("Common/Software.qml");
    assert.match(software, /AppEnvironment\.run\(\["gio", "launch", path\]\)/);
    assert.match(software, /AppEnvironment\.run\(\["flatpak", "run", id\]\)/);
    for (const [file, pattern] of [
        ["Common/Calendar.qml", /AppEnvironment\.run\(\["gnome-calendar", "--date", isoDate\]\)/],
        ["Settings/WallpaperPage.qml", /AppEnvironment\.openDefault\(Wallpaper\.dir\)/],
        ["Settings/HomePage.qml", /AppEnvironment\.openDefault\(Settings\.filePath\)/],
        ["Settings/SettingsPalette.qml", /AppEnvironment\.openDefault\(Settings\.filePath\)/],
        ["Settings/SecurityPage.qml", /AppEnvironment\.run\(\["cybexos-password"\]\)/],
        ["Assistant/AssistantMarkdown.qml", /AppEnvironment\.openDefault\(link\)/],
    ])
        assert.match(read(file), pattern, file);
});

test("the shell's own service keeps Qt's default platform theme", () => {
    const desktop = fs.readFileSync(path.join(repo, "nix/modules/desktop.nix"), "utf8");
    const service = desktop.match(/systemd\.user\.services\.quickshell = \{[^]*?\n {4}\};/);
    assert.ok(service, "quickshell.service not found");
    assert.match(service[0], /QT_QPA_PLATFORMTHEME = "";/);
});
