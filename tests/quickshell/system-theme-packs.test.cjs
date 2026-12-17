// Every bundled theme pack, dark and light, gives GTK, libadwaita and Qt
// readable colours. The tokens are built from each pack as Common/Theme.qml
// resolves a themed shell (SettingsHelpers' theme helpers, the same floors)
// and Common/SystemTheme.qml exports it.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { shellDir, load } = require("./shell.cjs");
const { python, scriptsDir } = require("./system-theme.cjs");

const S = load("SettingsHelpers.js");
const CHIP_HOVER_ALPHA = 0.13;  // Theme.chipHoverAlpha

function packTokens(pack) {
    const palette = { mode: pack.mode, ...pack.palette };
    const s = S.themeSurfaces(palette);
    const reference = S.themeReference(palette, CHIP_HOVER_ALPHA, S.DARK_CARD_ALPHA);
    const text = S.themeTextPalette(reference, palette);
    const dark = s.mode === "dark";
    const accent = pack.accent.toLowerCase();
    const floor = value => S.ensureContrast(value, reference, 4.5);
    return {
        v: 1, mode: s.mode, source: "fixed",
        colors: {
            background: s.background, surface: s.surface, surfaceRaised: s.surfaceRaised,
            bar: s.background, text: text.textHi, textMuted: text.textMid, textDim: text.textDim,
            // Theme.accentFg: white, else the theme's own background where it
            // reads on the accent, else a near-black.
            accent, onAccent: S.foregroundFor(accent) === "#ffffff" ? "#ffffff"
                : S.contrastRatio(s.background, accent) >= 4.5 ? s.background : "#1c1c12",
            accentText: floor(accent),
            accentContainer: S.mixHex(s.surface, accent, dark ? 0.46 : 0.30),
            stroke: dark ? S.mixHex(s.background, "#ffffff", 0.13) : S.mixHex(s.background, s.ink, 0.13),
            red: floor(s.red), amber: floor(s.amber), green: floor(s.green),
        },
        font: { ui: "Space Grotesk", mono: "JetBrainsMono Nerd Font" },
        radius: 16, glass: false, wallpaper: "",
    };
}

// {pack id: {gtk: [[name, colour]...], qt: {active, disabled}}} in one run.
function renderAll(tokensById) {
    const code = "import json, sys, theme_tokens, theme_gtk, theme_qt\n"
        + "out = {}\n"
        + "for key, raw in json.load(sys.stdin).items():\n"
        + "    t = theme_tokens.validate(raw)\n"
        + "    out[key] = {'gtk': theme_gtk.palette(t), 'qt': theme_qt.roles(t),\n"
        + "                'files': sorted(theme_gtk.render(t)) + sorted(theme_qt.render(t))}\n"
        + "print(json.dumps(out))";
    const result = spawnSync(python, ["-c", code], {
        cwd: scriptsDir, input: JSON.stringify(tokensById), encoding: "utf8",
        env: { ...process.env, PYTHONDONTWRITEBYTECODE: "1", CYBEXOS_THEME_STATE_DIR: "/state/theme" },
    });
    assert.equal(result.status, 0, result.stderr);
    return JSON.parse(result.stdout);
}

test("every bundled theme pack gives apps readable colours", () => {
    const root = path.join(shellDir, "themes");
    const packs = fs.readdirSync(root).filter(id => fs.existsSync(path.join(root, id, "theme.json")))
        .map(id => JSON.parse(fs.readFileSync(path.join(root, id, "theme.json"), "utf8")));
    assert.ok(packs.length >= 5, "the bundled packs are found");
    assert.ok(packs.some(pack => pack.mode === "light") && packs.some(pack => pack.mode === "dark"));
    const tokens = Object.fromEntries(packs.map(pack => [pack.id, packTokens(pack)]));
    // The Prompt theme's ink on its pale grey is its own charcoal, as in the prompt.
    assert.equal(tokens.prompt.colors.onAccent, "#282a36");
    for (const pack of packs)
        assert.ok(S.contrastRatio(tokens[pack.id].colors.onAccent, tokens[pack.id].colors.accent) >= 4.5,
            `${pack.id} ink on the accent`);
    const rendered = renderAll(tokens);
    for (const pack of packs) {
        const gtk = Object.fromEntries(rendered[pack.id].gtk);
        const qt = rendered[pack.id].qt.active;
        const c = tokens[pack.id].colors;
        assert.equal(gtk.accent_bg_color, c.accent, pack.id);
        assert.equal(qt.Highlight, c.accent, pack.id);
        for (const name of ["window", "view", "headerbar", "sidebar", "card", "dialog", "popover"])
            assert.ok(S.contrastRatio(gtk[name + "_fg_color"], gtk[name + "_bg_color"]) >= 4.5, `${pack.id} ${name}`);
        for (const name of ["destructive", "success", "warning"])
            assert.ok(S.contrastRatio(gtk[name + "_fg_color"], gtk[name + "_bg_color"]) >= 4.5, `${pack.id} ${name}`);
        for (const name of ["accent", "destructive", "success", "warning"])
            for (const ground of ["window_bg_color", "view_bg_color"])
                assert.ok(S.contrastRatio(gtk[name + "_color"], gtk[ground]) >= 4.5, `${pack.id} ${name} on ${ground}`);
        for (const [role, ground] of [["Text", "Base"], ["WindowText", "Window"], ["ButtonText", "Button"],
            ["ToolTipText", "ToolTipBase"], ["Link", "Base"], ["Link", "Window"], ["LinkVisited", "Base"]])
            assert.ok(S.contrastRatio(qt[role], qt[ground]) >= 4.5, `${pack.id} Qt ${role} on ${ground}`);
        assert.deepEqual(rendered[pack.id].files,
            ["gtk-3.0.css", "gtk-4.0.css", "gtk.json", "qt/colors.conf", "qt/qt5ct.conf", "qt/qt6ct.conf"]);
    }
});
