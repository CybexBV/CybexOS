// The Qt system theme target (scripts/theme_qt.py): the shell's palette as a
// qt5ct/qt6ct colour scheme, and settings files that use it, its fonts and
// the portal's dialogs, placed in ~/.config only while they are Cybex OS's.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const {
    python, scriptsDir, darkTokens, lightTokens, scratch, runDriver,
} = require("./system-theme.cjs");

const ROLES = ["WindowText", "Button", "Light", "Midlight", "Dark", "Mid", "Text", "BrightText",
    "ButtonText", "Base", "Window", "Shadow", "Highlight", "HighlightedText", "Link",
    "LinkVisited", "AlternateBase", "NoRole", "ToolTipBase", "ToolTipText", "PlaceholderText", "Accent"];
const MARKER = "; Cybex OS keeps this file in step with the desktop while this line is here.";

// Renders with the state folder the driver would use.
function render(tokens, state) {
    const code = "import json, sys, theme_tokens, theme_qt\n"
        + "print(json.dumps(theme_qt.render(theme_tokens.validate(json.loads(sys.stdin.read())))))";
    const result = spawnSync(python, ["-c", code], {
        cwd: scriptsDir, input: JSON.stringify(tokens), encoding: "utf8",
        env: { ...process.env, PYTHONDONTWRITEBYTECODE: "1", CYBEXOS_THEME_STATE_DIR: state },
    });
    assert.equal(result.status, 0, result.stderr);
    return JSON.parse(result.stdout);
}

function scheme(colorsFile) {
    const groups = {};
    for (const group of ["active", "inactive", "disabled"]) {
        const line = colorsFile.match(new RegExp(`^${group}_colors=(.*)$`, "m"));
        assert.ok(line, group);
        const values = line[1].split(", ");
        assert.equal(values.length, ROLES.length, group);
        for (const value of values)
            assert.match(value, /^#ff[0-9a-f]{6}$/);
        groups[group] = Object.fromEntries(ROLES.map((role, i) => [role, "#" + values[i].slice(3)]));
    }
    return groups;
}

function contrast(a, b) {
    const luminance = hex => {
        const [r, g, bl] = [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16) / 255)
            .map(c => c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
        return 0.2126 * r + 0.7152 * g + 0.0722 * bl;
    };
    const [x, y] = [luminance(a), luminance(b)].sort((m, n) => n - m);
    return (x + 0.05) / (y + 0.05);
}

test("the colour scheme is the shell's palette in Qt's roles", t => {
    const state = scratch(t);
    for (const tokens of [darkTokens(), lightTokens()]) {
        const files = render(tokens, state);
        assert.deepEqual(Object.keys(files).sort(), ["qt/colors.conf", "qt/qt5ct.conf", "qt/qt6ct.conf"]);
        assert.match(files["qt/colors.conf"], /^\[ColorScheme\]$/m);
        const { active, inactive, disabled } = scheme(files["qt/colors.conf"]);
        const c = tokens.colors;
        const dark = tokens.mode === "dark";
        assert.deepEqual(inactive, active, "inactive windows keep their colours");
        assert.equal(active.Window, c.surface);
        assert.equal(active.Base, dark ? c.background : c.surfaceRaised, "lists sit like GTK's views");
        assert.equal(active.Text, c.text);
        assert.equal(active.WindowText, c.text);
        assert.equal(active.Highlight, c.accent);
        assert.equal(active.HighlightedText, c.onAccent);
        assert.equal(active.Accent, c.accent);
        assert.equal(active.ToolTipBase, c.surfaceRaised);
        assert.equal(active.PlaceholderText, c.textDim);
        assert.equal(active.Mid, c.stroke);
        for (const role of ["Link", "LinkVisited"])
            for (const ground of ["Base", "Window"])
                assert.ok(contrast(active[role], active[ground]) >= 4.5, `${tokens.mode} ${role} on ${ground}`);
        // Disabled text is dimmer than the text, and still there.
        assert.ok(contrast(disabled.Text, active.Window) < contrast(active.Text, active.Window));
        assert.ok(contrast(disabled.Text, active.Window) >= 1.5);
        assert.equal(disabled.Accent, c.accentContainer);
    }
});

test("the settings use the scheme, the shell's fonts and the portal's dialogs", t => {
    const state = scratch(t);
    const files = render(darkTokens(), state);
    const schemePath = path.join(state, "qt/colors.conf");
    for (const tool of ["qt5ct", "qt6ct"]) {
        const conf = files[`qt/${tool}.conf`];
        assert.equal(conf.split("\n")[0], MARKER);
        assert.match(conf, new RegExp(`save in ${tool}: Cybex OS then leaves this file alone`));
        assert.match(conf, /^\[Appearance\]\n/m);
        assert.ok(conf.includes(`\ncolor_scheme_path="${schemePath}"\n`), conf);
        for (const line of ["custom_palette=true", "icon_theme=Adwaita", "standard_dialogs=xdgdesktopportal",
            "style=Fusion"])
            assert.ok(conf.includes("\n" + line + "\n"), line);
    }
    // QFont::toString(): Qt 6's sixteen fields, Qt 5's ten with its weight scale.
    assert.match(files["qt/qt6ct.conf"],
        /^general="JetBrainsMono Nerd Font,10,-1,5,400,0,0,0,0,0,0,0,0,0,0,1"$/m);
    assert.match(files["qt/qt6ct.conf"], /^fixed="JetBrainsMono Nerd Font,10,-1,5,400,(0,){10}1"$/m);
    assert.match(files["qt/qt5ct.conf"], /^general="JetBrainsMono Nerd Font,10,-1,5,50,0,0,0,0,0"$/m);
    const light = render(lightTokens(), state);
    assert.match(light["qt/qt6ct.conf"], /^general="Figtree,10,-1,5,400,/m);
    assert.match(light["qt/qt5ct.conf"], /^fixed="JetBrainsMono Nerd Font,10,-1,5,50,/m);
    // The shell's text size scales the font, to the nearest half point.
    const sized = size => render({ ...darkTokens(), font: { ...darkTokens().font, size } }, state)["qt/qt6ct.conf"]
        .match(/^general="[^,]+,([0-9.]+),/m)[1];
    assert.equal(sized(14), "10");
    assert.equal(sized(16), "11.5");
    assert.equal(sized(21), "15");
    assert.equal(sized(6), "5");
});

test("a new palette changes the settings files, so open apps restyle", t => {
    const state = scratch(t);
    const first = render(darkTokens(), state);
    const tokens = darkTokens();
    tokens.colors.accent = "#a992e0";
    const second = render(tokens, state);
    for (const tool of ["qt5ct", "qt6ct"])
        assert.notEqual(second[`qt/${tool}.conf`], first[`qt/${tool}.conf`], tool);
    assert.equal(render(darkTokens(), state)["qt/qt6ct.conf"], first["qt/qt6ct.conf"], "and only then");
});

test("a theme folder path is written so Qt reads it back", t => {
    const root = scratch(t);
    const odd = path.join(root, 'a "quoted" \\ folder');
    assert.ok(render(darkTokens(), odd)["qt/qt6ct.conf"].includes(
        `color_scheme_path="${path.join(root, 'a \\"quoted\\" \\\\ folder', "qt/colors.conf")}"`));
    const code = "import json, sys, theme_tokens, theme_qt\n"
        + "theme_qt.render(theme_tokens.validate(json.loads(sys.stdin.read())))";
    const result = spawnSync(python, ["-c", code], {
        cwd: scriptsDir, input: JSON.stringify(darkTokens()), encoding: "utf8",
        env: { ...process.env, PYTHONDONTWRITEBYTECODE: "1", CYBEXOS_THEME_STATE_DIR: path.join(root, "a\nb") },
    });
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /cannot be written into a Qt settings file/);
});

function where(t) {
    const root = scratch(t);
    return { home: root, config: path.join(root, "config") };
}

function apply(state, tokens, place, args = []) {
    return runDriver(state, ["apply", ...args], JSON.stringify(tokens) + "\n",
        { home: place.home, env: { XDG_CONFIG_HOME: place.config } });
}

test("absent settings files are created from the rendered ones", t => {
    const state = scratch(t);
    const place = where(t);
    const result = apply(state, darkTokens(), place);
    assert.equal(result.report.targets.qt.error, null);
    assert.equal(result.report.targets.qt.changed, true);
    for (const tool of ["qt5ct", "qt6ct"]) {
        const file = path.join(place.config, tool, `${tool}.conf`);
        assert.equal(fs.readFileSync(file, "utf8"), fs.readFileSync(path.join(state, `qt/${tool}.conf`), "utf8"));
        assert.equal(fs.statSync(file).mode & 0o777, 0o644);
        assert.deepEqual(fs.readdirSync(path.dirname(file)), [`${tool}.conf`], "no temporary file is left beside it");
    }
    assert.ok(fs.existsSync(path.join(state, "qt/colors.conf")));
});

test("Cybex OS's settings files follow the shell; a person's own never change", t => {
    const state = scratch(t);
    const place = where(t);
    const qt6 = path.join(place.config, "qt6ct/qt6ct.conf");
    const qt5 = path.join(place.config, "qt5ct/qt5ct.conf");
    apply(state, darkTokens(), place);
    // A new palette rewrites Cybex OS's files.
    const tokens = darkTokens();
    tokens.colors.accent = "#a992e0";
    const before = fs.readFileSync(qt6, "utf8");
    assert.equal(apply(state, tokens, place).report.targets.qt.error, null);
    assert.notEqual(fs.readFileSync(qt6, "utf8"), before);
    assert.equal(fs.readFileSync(qt6, "utf8"), fs.readFileSync(path.join(state, "qt/qt6ct.conf"), "utf8"));
    // Saved from qt6ct (QSettings drops the comments) or written by hand:
    // the person's, even through --force and a light theme.
    const saved = "[Appearance]\ncolor_scheme_path=/usr/share/qt6ct/colors/darker.conf\ncustom_palette=true\nstyle=Breeze\n";
    fs.writeFileSync(qt6, saved);
    fs.writeFileSync(qt5, "[Fonts]\ngeneral=\"Inter,11,-1,5,50,0,0,0,0,0\"\n");
    for (const [next, args] of [[lightTokens(), []], [lightTokens(), ["--force"]]]) {
        assert.equal(apply(state, next, place, args).report.targets.qt.error, null);
        assert.equal(fs.readFileSync(qt6, "utf8"), saved);
        assert.equal(fs.readFileSync(qt5, "utf8"), "[Fonts]\ngeneral=\"Inter,11,-1,5,50,0,0,0,0,0\"\n");
    }
});

test("a linked settings file is left alone", t => {
    const state = scratch(t);
    const place = where(t);
    const target = path.join(place.home, "qt6ct.conf");
    fs.writeFileSync(target, MARKER + "\n[Appearance]\nstyle=Fusion\n");
    fs.mkdirSync(path.join(place.config, "qt6ct"), { recursive: true });
    fs.symlinkSync(target, path.join(place.config, "qt6ct/qt6ct.conf"));
    assert.equal(apply(state, darkTokens(), place).report.targets.qt.error, null);
    assert.equal(fs.readFileSync(target, "utf8"), MARKER + "\n[Appearance]\nstyle=Fusion\n");
    assert.ok(fs.lstatSync(path.join(place.config, "qt6ct/qt6ct.conf")).isSymbolicLink());
    // qt5ct's own file, absent, is still created.
    assert.ok(fs.existsSync(path.join(place.config, "qt5ct/qt5ct.conf")));
});

test("a settings file that cannot be written is reported", t => {
    const state = scratch(t);
    const place = where(t);
    fs.mkdirSync(place.config, { recursive: true });
    fs.writeFileSync(path.join(place.config, "qt5ct"), "a file where the folder goes\n");
    const result = apply(state, darkTokens(), place);
    assert.equal(result.report.success, false);
    assert.match(result.report.targets.qt.error, /^could not write .*qt5ct/);
});

test("the session loads qt5ct and qt6ct, and the shell keeps Qt's own theme", () => {
    const repo = path.resolve(__dirname, "../..");
    const desktop = fs.readFileSync(path.join(repo, "nix/modules/desktop.nix"), "utf8");
    const session = desktop.match(/environment\.sessionVariables = \{[^]*?\n {4}\};/);
    assert.ok(session, "sessionVariables not found");
    // qt6ct answers to "qt5ct" too, so one value serves Qt 5 and Qt 6.
    assert.match(session[0], /QT_QPA_PLATFORMTHEME = lib\.mkDefault "qt5ct";/);
    const applications = fs.readFileSync(path.join(repo, "nix/modules/applications.nix"), "utf8");
    assert.match(applications, /environment\.systemPackages = with pkgs; \[[^]*?\n {6}libsForQt5\.qt5ct qt6Packages\.qt6ct\n/);
    // Nixpkgs' Qt finds the system profile's plugins through PATH; NixOS's
    // qt module would set the theme for shells only.
    assert.doesNotMatch(desktop, /\bQT_PLUGIN_PATH\s*=|\bqt\.(enable|platformTheme)\s*=/);
    const service = desktop.match(/systemd\.user\.services\.quickshell = \{[^]*?\n {4}\};/);
    assert.match(service[0], /QT_QPA_PLATFORMTHEME = "";/);
});
