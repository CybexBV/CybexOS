// The GTK system theme target (scripts/theme_gtk.py) and the NixOS modules that
// hands it the GTK appearance: environment.d no longer pins GTK_THEME, and
// the converge only seeds a dark default the shell has not yet chosen over.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const {
    python, scriptsDir, darkTokens, lightTokens, scratch, runDriver, renderTarget, stubBin,
} = require("./system-theme.cjs");

const repo = path.resolve(__dirname, "../..");
// Resolved once, like python: the scrubbed PATH holds only stubs.
const which = name => spawnSync("sh", ["-c", "command -v " + name], { encoding: "utf8" })
    .stdout.trim() || "/usr/bin/" + name;
const bash = which("bash");
const grep = which("grep");
const SCHEMA = "org.gnome.desktop.interface";

// A gsettings that knows accent-color (GNOME 47+) unless `accent` is false,
// and fails every `set` when `failSet` is given.
function gsettingsStub(t, { accent = true, failSet = "" } = {}) {
    const keys = ["color-scheme", "gtk-theme", "icon-theme"].concat(accent ? ["accent-color"] : []);
    return stubBin(t, {
        gsettings: "case \"$1\" in\n"
            + "  list-keys) printf '%s\\n' " + keys.join(" ") + " ;;\n"
            + (failSet ? "  set) printf '%s\\n' '" + failSet + "' >&2; exit 1 ;;\n" : "")
            + "esac",
    });
}

function apply(state, tokens, bin, args = []) {
    return runDriver(state, ["apply", ...args], JSON.stringify(tokens) + "\n", { bin });
}

function gsettingsCalls(stub) {
    return stub.calls().filter(line => line.startsWith("gsettings "));
}



test("accents map to the nearest libadwaita accent by hue, greys to slate", () => {
    const table = {
        // The shell's accent presets.
        "#d3d283": "yellow", "#9ecbeb": "blue", "#a992e0": "purple",
        "#79b88b": "green", "#d3b47e": "yellow", "#e8837a": "red",
        // libadwaita's own accents map to themselves.
        "#3584e4": "blue", "#2190a4": "teal", "#3a944a": "green", "#c88800": "yellow",
        "#ed5b00": "orange", "#e62d42": "red", "#d56199": "pink", "#9141ac": "purple",
        "#6f8396": "slate",
        // Too little colour for a hue.
        "#888888": "slate", "#000000": "slate", "#ffffff": "slate", "#f5f0e8": "slate",
    };
    const code = "import json, sys, theme_gtk as g\n"
        + "print(json.dumps({h: g.accent_name(h) for h in json.load(sys.stdin)}))";
    const result = spawnSync(python, ["-c", code], {
        cwd: scriptsDir, input: JSON.stringify(Object.keys(table)), encoding: "utf8",
        env: { ...process.env, PYTHONDONTWRITEBYTECODE: "1" },
    });
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(JSON.parse(result.stdout), table);

    const tokens = darkTokens();
    tokens.colors.accent = "#9ecbeb";
    assert.equal(JSON.parse(renderTarget("gtk", tokens)["gtk.json"])["accent-color"], "blue");
});

test("apply sets exactly the interface keys, once per change", t => {
    const state = scratch(t);
    const stub = gsettingsStub(t);
    const dark = apply(state, darkTokens(), stub.bin);
    assert.equal(dark.report.targets.gtk.error, null);
    assert.equal(dark.report.targets.gtk.changed, true);
    assert.deepEqual(gsettingsCalls(stub), [
        `gsettings list-keys ${SCHEMA}`,
        `gsettings set ${SCHEMA} color-scheme prefer-dark`,
        `gsettings set ${SCHEMA} gtk-theme adw-gtk3-dark`,
        `gsettings set ${SCHEMA} accent-color slate`,
    ]);

    // Unchanged tokens leave gsettings alone; only --force reapplies them.
    const again = apply(state, darkTokens(), stub.bin);
    assert.equal(again.report.targets.gtk.changed, false);
    assert.equal(gsettingsCalls(stub).length, 4);
    apply(state, darkTokens(), stub.bin, ["--force"]);
    assert.equal(gsettingsCalls(stub).length, 8);

    const light = lightTokens();
    light.colors.accent = "#a992e0";
    assert.equal(apply(state, light, stub.bin).report.targets.gtk.error, null);
    assert.deepEqual(gsettingsCalls(stub).slice(8), [
        `gsettings list-keys ${SCHEMA}`,
        `gsettings set ${SCHEMA} color-scheme prefer-light`,
        `gsettings set ${SCHEMA} gtk-theme adw-gtk3`,
        `gsettings set ${SCHEMA} accent-color purple`,
    ]);
    assert.deepEqual(JSON.parse(fs.readFileSync(path.join(state, "gtk.json"), "utf8")), {
        "accent-color": "purple", "color-scheme": "prefer-light", "gtk-theme": "adw-gtk3",
        "text-scaling-factor": "1.00",
    });
});

test("a schema without accent-color is left without one", t => {
    const stub = gsettingsStub(t, { accent: false });
    const result = apply(scratch(t), lightTokens(), stub.bin);
    assert.equal(result.report.targets.gtk.error, null);
    assert.deepEqual(gsettingsCalls(stub), [
        `gsettings list-keys ${SCHEMA}`,
        `gsettings set ${SCHEMA} color-scheme prefer-light`,
        `gsettings set ${SCHEMA} gtk-theme adw-gtk3`,
    ]);
});

test("a failing gsettings is reported in a short message", t => {
    const stub = gsettingsStub(t, { failSet: "failed to commit changes to dconf" });
    const result = apply(scratch(t), darkTokens(), stub.bin);
    assert.equal(result.status, 1);
    assert.equal(result.report.success, false);
    assert.equal(result.report.targets.gtk.error,
        "gsettings set color-scheme failed: failed to commit changes to dconf");
    assert.equal(gsettingsCalls(stub).length, 2);

    const silent = stubBin(t, { gsettings: "exit 4" });
    const bare = apply(scratch(t), darkTokens(), silent.bin);
    assert.equal(bare.report.targets.gtk.error, "gsettings list-keys failed: exit status 4");
});

test("without gsettings on PATH there is nothing to reconfigure", t => {
    const result = apply(scratch(t), darkTokens());
    assert.equal(result.report.targets.gtk.error, null);
    assert.equal(result.report.targets.gtk.changed, true);
});

function statefulGsettings(t, initial = "1.0") {
    const stub = stubBin(t, {
        // Shell builtins only: the scrubbed PATH holds nothing but stubs.
        gsettings: "store=\"${0%/*}/$3.value\"\n"
            + "case \"$1\" in\n"
            + "  list-keys) printf '%s\\n' color-scheme gtk-theme accent-color text-scaling-factor ;;\n"
            + "  get) if [ -f \"$store\" ]; then read -r value <\"$store\"; printf '%s\\n' \"$value\";"
            + " else printf '%s\\n' '" + initial + "'; fi ;;\n"
            + "  set) printf '%s\\n' \"$4\" >\"$store\" ;;\n"
            + "esac",
    });
    return {
        ...stub,
        value: key => {
            const file = path.join(stub.bin, key + ".value");
            return fs.existsSync(file) ? fs.readFileSync(file, "utf8").trim() : initial;
        },
        userSets: (key, value) => fs.writeFileSync(path.join(stub.bin, key + ".value"), value + "\n"),
    };
}

function sized(tokens, size) {
    return { ...tokens, font: { ...tokens.font, size } };
}

test("the GTK text scale follows the shell's effective text size", () => {
    const factor = size => JSON.parse(renderTarget("gtk", sized(darkTokens(), size))["gtk.json"])[
        "text-scaling-factor"];
    // 14 px is a fresh install's size and GNOME's 1.0; Large text (x1.15 of
    // 14 rounds to 16 px) and a 150% interface scale (21 px) scale with it.
    assert.equal(factor(14), "1.00");
    assert.equal(factor(16), "1.14");
    assert.equal(factor(18), "1.29");
    assert.equal(factor(21), "1.50");
    assert.equal(factor(28), "2.00");
    // GNOME's own range bounds the extremes.
    assert.equal(factor(6), "0.50");
    assert.equal(factor(96), "3.00");
});

test("the text scale is set only while the shell still owns it", t => {
    const state = scratch(t);
    const stub = statefulGsettings(t);
    const KEY = "text-scaling-factor";
    const scaleCalls = () => gsettingsCalls(stub).filter(line => line.includes(KEY));

    // GNOME's default belongs to nobody: the shell takes it.
    assert.equal(apply(state, sized(darkTokens(), 16), stub.bin).report.targets.gtk.error, null);
    assert.equal(stub.value(KEY), "1.14");
    assert.deepEqual(scaleCalls(), [`gsettings get ${SCHEMA} ${KEY}`,
        `gsettings set ${SCHEMA} ${KEY} 1.14`]);
    assert.equal(fs.readFileSync(path.join(state, "gtk-text-scale"), "utf8"), "1.14\n");

    // Still the value it set: the next size replaces it.
    apply(state, sized(darkTokens(), 18), stub.bin);
    assert.equal(stub.value(KEY), "1.29");

    // A value of the user's own (GNOME Tweaks) wins, even over --force,
    // while the colour keys keep following the shell.
    stub.userSets(KEY, "1.25");
    const lightRun = apply(state, sized(lightTokens(), 21), stub.bin);
    assert.equal(lightRun.report.targets.gtk.error, null);
    assert.equal(stub.value(KEY), "1.25");
    assert.equal(stub.value("color-scheme"), "prefer-light");
    apply(state, sized(lightTokens(), 21), stub.bin, ["--force"]);
    assert.equal(stub.value(KEY), "1.25");

    // `gsettings reset` hands it back: the next change applies again.
    stub.userSets(KEY, "1.0");
    apply(state, sized(lightTokens(), 14), stub.bin);
    assert.equal(stub.value(KEY), "1.00");
});

test("a user's own text scale survives the first export after an upgrade", t => {
    const stub = statefulGsettings(t, "1.25");
    const result = apply(scratch(t), darkTokens(), stub.bin);
    assert.equal(result.report.targets.gtk.error, null);
    assert.equal(stub.value("text-scaling-factor"), "1.25");
    assert.ok(!gsettingsCalls(stub).some(line =>
        line.startsWith(`gsettings set ${SCHEMA} text-scaling-factor`)));
});

// ---- stylesheets ---------------------------------------------------------------

function contrast(a, b) {
    const luminance = hex => {
        const [r, g, bl] = [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16) / 255)
            .map(c => c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
        return 0.2126 * r + 0.7152 * g + 0.0722 * bl;
    };
    const [x, y] = [luminance(a), luminance(b)].sort((m, n) => n - m);
    return (x + 0.05) / (y + 0.05);
}

function gtk3Colors(css) {
    return Object.fromEntries([...css.matchAll(/^@define-color (\w+) (#[0-9a-f]{6});$/gm)]
        .map(m => [m[1], m[2]]));
}

function gtk4Colors(css) {
    return Object.fromEntries([...css.matchAll(/^ {4}--([\w-]+): (#[0-9a-f]{6});$/gm)]
        .map(m => [m[1].replace(/-/g, "_"), m[2]]));
}

test("the stylesheets carry the shell's exact accent and surfaces", () => {
    for (const tokens of [darkTokens(), lightTokens()]) {
        const files = renderTarget("gtk", tokens);
        const c = tokens.colors;
        const dark = tokens.mode === "dark";
        const gtk3 = gtk3Colors(files["gtk-3.0.css"]);
        const gtk4 = gtk4Colors(files["gtk-4.0.css"]);
        // GTK 3 and libadwaita get the very same colours.
        assert.deepEqual(gtk4, gtk3, tokens.mode);
        assert.equal(gtk3.accent_bg_color, c.accent);
        assert.equal(gtk3.accent_fg_color, c.onAccent);
        assert.equal(gtk3.window_bg_color, c.surface);
        assert.equal(gtk3.headerbar_bg_color, c.surfaceRaised);
        assert.equal(gtk3.popover_bg_color, c.surfaceRaised);
        assert.equal(gtk3.card_bg_color, c.surfaceRaised);
        // Views below the window when dark, above it when light; sidebars
        // the other way, as libadwaita's own.
        assert.equal(gtk3.view_bg_color, dark ? c.background : c.surfaceRaised);
        assert.equal(gtk3.sidebar_bg_color, dark ? c.surfaceRaised : c.background);
        assert.equal(gtk3.sidebar_border_color, c.stroke);
        for (const name of ["window", "view", "headerbar", "sidebar", "card", "dialog", "popover"])
            assert.equal(gtk3[name + "_fg_color"], c.text, name);
        assert.equal(gtk3.destructive_bg_color, c.red);
        assert.equal(gtk3.success_bg_color, c.green);
        assert.equal(gtk3.warning_bg_color, c.amber);
        // What the stylesheets derive is readable: text on each filled
        // button, and each colour used as text on windows and views.
        for (const name of ["destructive", "error", "success", "warning"])
            assert.ok(contrast(gtk3[name + "_fg_color"], gtk3[name + "_bg_color"]) >= 4.5, name);
        for (const name of ["accent", "destructive", "error", "success", "warning"])
            for (const surface of ["window_bg_color", "view_bg_color"])
                assert.ok(contrast(gtk3[name + "_color"], gtk3[surface]) >= 4.5, `${tokens.mode} ${name} on ${surface}`);
        // libadwaita's colours apply only to the scheme they were made for.
        assert.match(files["gtk-4.0.css"],
            new RegExp(`^@media \\(prefers-color-scheme: ${tokens.mode}\\) \\{\\n  :root \\{\\n`, "m"));
        assert.match(files["gtk-3.0.css"], /^\/\* Generated by theme-apply\.py/);
    }
    // Every value passed validation, so nothing else can reach the CSS.
    const tokens = darkTokens();
    tokens.colors.accent = "#A992E0";
    assert.match(renderTarget("gtk", tokens)["gtk-3.0.css"], /^@define-color accent_bg_color #a992e0;$/m);
});

function configHome(t) {
    const root = scratch(t);
    return { home: root, config: path.join(root, "config") };
}

function applyIn(state, tokens, where, bin, args = []) {
    return runDriver(state, ["apply", ...args], JSON.stringify(tokens) + "\n",
        { bin, home: where.home, env: { XDG_CONFIG_HOME: where.config } });
}

const MARKER = "/* Cybex OS keeps this file in step with the desktop while this line is here. */";

test("an absent gtk.css imports the stylesheet, even without gsettings", t => {
    const state = scratch(t);
    const where = configHome(t);
    const result = applyIn(state, darkTokens(), where);
    assert.equal(result.report.targets.gtk.error, null);
    for (const version of [3, 4]) {
        const stub = fs.readFileSync(path.join(where.config, `gtk-${version}.0/gtk.css`), "utf8");
        const lines = stub.split("\n");
        assert.equal(lines[0], MARKER);
        assert.match(stub, new RegExp(`GTK ${version} apps`));
        const url = `file://${path.join(state, `gtk-${version}.0.css`)}`;
        assert.ok(stub.endsWith(`@import url("${url}");\n`), stub);
        assert.ok(fs.existsSync(path.join(state, `gtk-${version}.0.css`)));
        assert.equal(fs.statSync(path.join(where.config, `gtk-${version}.0/gtk.css`)).mode & 0o777, 0o644);
        assert.deepEqual(fs.readdirSync(path.join(where.config, `gtk-${version}.0`)), ["gtk.css"],
            "no temporary file is left beside it");
    }
});

test("a gtk.css of the person's own is never replaced", t => {
    const state = scratch(t);
    const where = configHome(t);
    const stub = gsettingsStub(t);
    const own = path.join(where.config, "gtk-3.0/gtk.css");
    fs.mkdirSync(path.dirname(own), { recursive: true });
    fs.writeFileSync(own, "@define-color accent_bg_color #ff0000;\n");
    // Someone took the Cybex OS file over by deleting the marker line.
    const taken = path.join(where.config, "gtk-4.0/gtk.css");
    fs.mkdirSync(path.dirname(taken), { recursive: true });
    fs.writeFileSync(taken, '@import url("file:///x/gtk-4.0.css");\nwindow { opacity: 0.9; }\n');
    for (const args of [[], ["--force"]]) {
        const result = applyIn(state, darkTokens(), where, stub.bin, args);
        assert.equal(result.report.targets.gtk.error, null);
        assert.equal(fs.readFileSync(own, "utf8"), "@define-color accent_bg_color #ff0000;\n");
        assert.equal(fs.readFileSync(taken, "utf8"), '@import url("file:///x/gtk-4.0.css");\nwindow { opacity: 0.9; }\n');
    }
    // The settings keys still follow the shell.
    assert.ok(gsettingsCalls(stub).includes(`gsettings set ${SCHEMA} color-scheme prefer-dark`));
});

test("a linked gtk.css is left alone, whatever it says", t => {
    const state = scratch(t);
    const where = configHome(t);
    const target = path.join(where.home, "dotfiles-gtk.css");
    fs.writeFileSync(target, MARKER + "\n/* managed elsewhere */\n");
    const link = path.join(where.config, "gtk-3.0/gtk.css");
    fs.mkdirSync(path.dirname(link), { recursive: true });
    fs.symlinkSync(target, link);
    fs.mkdirSync(path.join(where.config, "gtk-4.0"));
    fs.symlinkSync(path.join(where.home, "missing.css"), path.join(where.config, "gtk-4.0/gtk.css"));
    assert.equal(applyIn(state, darkTokens(), where).report.targets.gtk.error, null);
    assert.equal(fs.readlinkSync(link), target);
    assert.equal(fs.readFileSync(target, "utf8"), MARKER + "\n/* managed elsewhere */\n");
    assert.equal(fs.readlinkSync(path.join(where.config, "gtk-4.0/gtk.css")), path.join(where.home, "missing.css"));
});

test("Cybex OS's own gtk.css is brought up to date", t => {
    const state = scratch(t);
    const where = configHome(t);
    const file = path.join(where.config, "gtk-3.0/gtk.css");
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, MARKER + "\n@import url(\"file:///an/older/place.css\");\n");
    assert.equal(applyIn(state, lightTokens(), where).report.targets.gtk.error, null);
    assert.match(fs.readFileSync(file, "utf8"),
        new RegExp(`@import url\\("file://${path.join(state, "gtk-3.0.css").replace(/[.]/g, "\\.")}"\\);\\n$`));
    // A new colour rewrites the stylesheet; the import stays as it is.
    const before = fs.readFileSync(file, "utf8");
    const tokens = lightTokens();
    tokens.colors.accent = "#a992e0";
    const again = applyIn(state, tokens, where);
    assert.equal(again.report.targets.gtk.changed, true);
    assert.equal(fs.readFileSync(file, "utf8"), before);
    assert.match(fs.readFileSync(path.join(state, "gtk-3.0.css"), "utf8"), /accent_bg_color #a992e0;/);
});

test("a gtk.css that cannot be written is reported after the settings are applied", t => {
    const state = scratch(t);
    const where = configHome(t);
    fs.writeFileSync(where.config, "not a folder\n");
    const stub = gsettingsStub(t);
    const result = applyIn(state, darkTokens(), where, stub.bin);
    assert.equal(result.report.success, false);
    assert.match(result.report.targets.gtk.error, /^could not write /);
    assert.ok(gsettingsCalls(stub).includes(`gsettings set ${SCHEMA} gtk-theme adw-gtk3-dark`));
});

test("the faces GTK asks for are installed and named as the defaults", () => {
    const repo = path.resolve(__dirname, "../..");
    const applications = fs.readFileSync(path.join(repo, "nix/modules/applications.nix"), "utf8");
    const fonts = applications.match(/fonts\.packages = with pkgs; \[[^]*?\n {4}\];/);
    assert.ok(fonts, "fonts.packages not found");
    assert.match(fonts[0], /\badwaita-fonts\b/);
    assert.match(applications, /sansSerif = lib\.mkDefault \[ "Adwaita Sans" "Noto Sans" \];/);
    assert.match(applications, /monospace = lib\.mkDefault \[ "JetBrainsMono Nerd Font" "JetBrains Mono" "Noto Sans Mono" \];/);
    assert.match(applications, /emoji = lib\.mkDefault \[ "Noto Color Emoji" \];/);
    const desktop = fs.readFileSync(path.join(repo, "nix/modules/desktop.nix"), "utf8");
    const dconf = desktop.match(/programs\.dconf\.profiles\.user\.databases = \[\{[^]*?\}\];/);
    assert.ok(dconf, "the dconf defaults are not found");
    assert.match(dconf[0], /monospace-font-name = "JetBrainsMono Nerd Font 11";/);
    // The terminals' face, as the theme targets name it.
    assert.match(fs.readFileSync(path.join(scriptsDir, "theme_terminal.py"), "utf8"),
        /FONT_FAMILY = 'JetBrainsMono Nerd Font'/);
});
