const test = require("node:test");
const { untranslated } = require("./shell.cjs");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir } = require("./shell.cjs");

function read(relative) {
    return untranslated(fs.readFileSync(path.join(shellDir, relative), "utf8"));
}

function qmlFiles(directory) {
    const out = [];
    const walk = current => {
        for (const entry of fs.readdirSync(current, { withFileTypes: true })) {
            const full = path.join(current, entry.name);
            if (entry.isDirectory())
                walk(full);
            else if (entry.name.endsWith(".qml"))
                out.push(full);
        }
    };
    walk(path.join(shellDir, directory));
    return out;
}

test("glass switches every shell surface through semantic fills", () => {
    const theme = read("Common/Theme.qml");
    assert.match(theme,
        /readonly property bool glassActive:\s*Settings\.glassEnabled && !Settings\.highContrast/);
    // The solid bar carries the terminal's 0.95 translucency; glass and the
    // opaque high-contrast fill stay their own.
    assert.match(theme,
        /readonly property color barSurface:\s*glassActive \? glass\s*: Settings\.highContrast \? barBg\s*: Qt\.rgba\(barBg\.r, barBg\.g, barBg\.b, 0\.95\)/);
    assert.match(theme,
        /readonly property color popoutSurface:\s*glassActive \? glassPopout : popoutBg/);
    assert.match(theme,
        /readonly property color surfaceStrong:\s*glassActive \? glassStrong : popBg/);
    assert.match(theme,
        /readonly property color surfaceMenu:\s*glassActive \? glassMenu : menuBg/);

    assert.match(theme,
        /readonly property color panelSurface:\s*glassActive \? glassPanel : background/);

    // Bar-attached popouts use popoutSurface so contrasting bar presets fall
    // back to the shell base while matching bars stay unified. Menus floating
    // above a panel keep the denser surfaceMenu variant.
    const expected = {
        "Bar/Bar.qml": "barSurface",
        "Bar/PopoutHost.qml": "popoutSurface",
        "Bar/BarTooltip.qml": "surfaceMenu",
        "LauncherWindow.qml": "panelSurface",
        "NotificationToasts.qml": "panelSurface",
        "OsdWindow.qml": "panelSurface",
        "Dialogs/DialogWindow.qml": "panelSurface",
        "DockWindow.qml": "panelSurface",
        "Windows/DockMenuWindow.qml": "panelSurface",
        "WindowSwitcherWindow.qml": "panelSurface",
        "OverviewView.qml": "panelSurface",
        "Popovers/PopoutPanel.qml": "popoutSurface",
        "Settings/FolderDialog.qml": "surfaceMenu"
    };
    for (const [file, token] of Object.entries(expected))
        assert.match(read(file), new RegExp(`Theme\\.${token}\\b`),
            `${file} does not follow the glass setting`);

    assert.match(read("Popovers/Surface.qml"), /color:\s*root\.surfaceColor\b/,
        "shared surfaces must honor the panel-specific surface contract");
    assert.match(read("Bar/PopoutHost.qml"),
        /host\.activePanel \? host\.activePanel\.surfaceColor : Theme\.popoutSurface/,
        "the host must preserve global glass as the default while allowing product canvases");

    for (const file of qmlFiles(".")) {
        if (file === path.join(shellDir, "Common", "Theme.qml"))
            continue;
        assert.doesNotMatch(untranslated(fs.readFileSync(file, "utf8")), /Theme\.glass(?:Popout|Strong|Menu|Panel)?\b/,
            `${path.relative(shellDir, file)} bypasses the semantic glass tokens`);
    }
});

test("every bar preset and custom bar keeps popout copy at 4.5:1 in both modes", () => {
    const H = require("./shell.cjs").load("SettingsHelpers.js");
    const modes = [
        { mode: "dark", dark: true, bg: "#1a1917", faint: "#9f9b92", hi: "#f2f0ea" },
        { mode: "light", dark: false, bg: "#eae9ef", faint: "#57556c", hi: "#1f1d2b" },
    ];
    for (const { mode, dark, bg, faint, hi } of modes) {
        for (const preset of H.BAR_COLOR_IDS) {
            const candidates = preset === "custom"
                ? [H.hslToHex(220, 40, 10), H.hslToHex(220, 30, 50), H.hslToHex(45, 25, 92)]
                : [H.resolveBarColor(preset, mode, 230, 14, 9)];
            for (const barHex of candidates) {
                const resolved = H.popoutBg(barHex, bg, faint, dark, H.DARK_CARD_ALPHA, 0.13, "#18162c");
                const worst = dark
                    ? H.mixHex(resolved, "#ffffff", H.DARK_CARD_ALPHA)
                    : H.mixHex(resolved, "#18162c", 0.13);
                assert.ok(H.contrastRatio(faint, resolved) >= 4.5,
                    `${mode} ${preset} (${barHex} -> ${resolved}) faint on bare`);
                assert.ok(H.contrastRatio(faint, worst) >= 4.5,
                    `${mode} ${preset} (${barHex} -> ${resolved}) faint on nested`);
                assert.ok(H.contrastRatio(hi, resolved) >= 7.0,
                    `${mode} ${preset} (${barHex} -> ${resolved}) hi on bare`);
            }
        }
    }
    // Matching dark/light presets stay unified with the bar; contrasting ones fall back.
    assert.equal(H.popoutBg("#1a1917", "#1a1917", "#9f9b92", true), "#1a1917");
    assert.equal(H.popoutBg("#000000", "#1a1917", "#9f9b92", true), "#000000");
    assert.equal(H.popoutBg("#ffffff", "#1a1917", "#9f9b92", true), "#1a1917");
    assert.equal(H.popoutBg("#344054", "#1a1917", "#9f9b92", true), "#1a1917");
    assert.equal(H.popoutBg("#ffffff", "#eae9ef", "#57556c", false), "#ffffff");
    assert.equal(H.popoutBg("#000000", "#eae9ef", "#57556c", false), "#eae9ef");
    assert.equal(H.popoutBg("#2c2c2e", "#eae9ef", "#57556c", false), "#eae9ef");
});

test("detached solid surfaces draw drop shadows only when glass is inactive", () => {
    const shadowed = [
        "Bar/Bar.qml", "Bar/PopoutHost.qml", "NotificationToasts.qml",
        "LauncherWindow.qml", "DockWindow.qml", "OsdWindow.qml",
        "DictationOrb.qml", "DictationOffer.qml", "DictationHistory.qml", "CaptureStudioWindow.qml",
        "WindowSwitcherWindow.qml", "Windows/DockMenuWindow.qml",
    ];
    for (const file of shadowed) {
        const text = read(file);
        assert.match(text, /RectangularShadow\s*\{[\s\S]{0,120}!Theme\.glassActive/,
            `${file} must gate its shadow on !Theme.glassActive`);
        assert.doesNotMatch(text, /RectangularShadow\s*\{[\s\S]{0,120}!Settings\.glassEnabled/,
            `${file} must use !Theme.glassActive so high contrast keeps its shadow`);
    }
    for (const file of ["LauncherWindow.qml", "DockWindow.qml", "NotificationToasts.qml",
        "OsdWindow.qml", "DictationOrb.qml", "DictationOffer.qml", "DictationHistory.qml", "CaptureStudioWindow.qml"])
        assert.match(read(file), /border\.width:\s*Math\.max\(1,\s*Theme\.surfaceBorderWidth\)/,
            `${file} must keep a 1 px hairline in solid mode`);
    // Bar-attached popouts rely on shadow rather than an extra outer rim.
    assert.match(read("Bar/PopoutHost.qml"), /border\.width:\s*Theme\.surfaceBorderWidth/);
});

test("menubar content uses its colour-derived palette", () => {
    const exempt = new Set(["BarTooltip.qml", "PopoutHost.qml"]);
    const globalPalette = /Theme\.(?:glass|chip|chipHover|wsOccupied|dotDim|stroke|icon|textHi|textMid|textLow|textDim|textFaint|accent|accentFg|accentGlow|red|redText|redBg|amber|amberBg|wxSun|wxMoon|wxCloud|wxFog|wxRain|wxSnow|wxStorm)\b/;

    for (const file of qmlFiles("Bar")) {
        if (exempt.has(path.basename(file)))
            continue;
        assert.doesNotMatch(untranslated(fs.readFileSync(file, "utf8")), globalPalette,
            `${path.relative(shellDir, file)} bypasses the automatic menubar palette`);
    }

    const theme = read("Common/Theme.qml");
    assert.match(theme,
        /readonly property color barBg:\s*Settings\.effectiveBarColor/,
        "wallpaper accents must not replace the selected menubar background");
    assert.match(theme,
        /readonly property var barPalette:\s*SettingsHelpers\.barPalette\(barBg\.toString\(\)\)/);
    assert.match(theme, /readonly property color barAccent:\s*SettingsHelpers\.ensureContrast/);
    assert.match(read("Common/Weather.qml"), /function barGlyphColor/);
    assert.match(read("Bar/Modules/Weather.qml"), /Weather\.barGlyphColor/);
});

test("the named Hyprland blur rule persists and applies without remapping surfaces", () => {
    const look = untranslated(fs.readFileSync(
        path.resolve(shellDir, "../hypr/looknfeel.lua"), "utf8"));
    const settings = read("Common/Settings.qml");

    assert.match(look, /local function persisted_glass_enabled\(\)/);
    assert.match(look, /return flag\("glassEnabled", true\) and not flag\("highContrast", false\)/);
    assert.match(look,
        /quickshell_blur_rule = hl\.layer_rule\(\{[\s\S]*?enabled = persisted_glass_enabled\(\)/);
    assert.match(look,
        /namespace = \[\[\^qs-\(bar\|bar-popout\|launcher\|notifications\|osd\|shortcuts\|dock\|dock-menu\|assistant\|switcher\|capture-studio\|dictation-offer\|dictation-history\|network-overlay\|password\|polkit\)\$\]\]/);
    assert.match(look,
        /name = "quickshell-no-animation"[\s\S]{0,400}?polkit\|recovery/);
    assert.match(settings,
        /"hyprctl", "eval",[\s\S]{0,120}?"quickshell_blur_rule:set_enabled\("/);
    assert.match(settings, /exitSeen \? lastExit : ProcHelpers\.NOT_STARTED/,
        "a missing hyprctl binary must surface as an apply error");
    assert.match(settings,
        /if \(root\.dispatchedGlassEnabled !== \(root\.glassEnabled && !root\.highContrast\)\)\s*glassReplayTimer\.restart\(\)/,
        "a second toggle while hyprctl is busy must be replayed");

    for (const file of ["Bar/Bar.qml", "Bar/BarPopoutWindow.qml", "LauncherWindow.qml",
        "NotificationToasts.qml", "OsdWindow.qml", "ShortcutsOverlay.qml",
        "Dialogs/DialogWindow.qml", "PasswordWindow.qml",
        "DockWindow.qml", "OverviewWindow.qml", "DictationOrb.qml",
        "DictationOffer.qml", "DictationHistory.qml", "NetworkOverlayWindow.qml",
        "PolkitWindow.qml"])
        assert.doesNotMatch(read(file), /WlrLayershell\.namespace:\s*Settings\./,
            `${file} must keep a stable namespace when glass changes`);
});

// Runs looknfeel.lua under luajit with a minimal `hl` double against a stored
// shell.json and returns whether the blur rule starts enabled.
const luajit = ["/usr/bin/luajit", "/usr/local/bin/luajit"].find(file => fs.existsSync(file))
    || (require("node:child_process").spawnSync("sh", ["-c", "command -v luajit"], { encoding: "utf8" })
        .stdout || "").trim();

function persistedBlur(t, settings) {
    const root = fs.mkdtempSync(path.join(require("node:os").tmpdir(), "cybexos-tests.glass."));
    t.after(() => fs.rmSync(root, { recursive: true, force: true }));
    const template = untranslated(fs.readFileSync(
        path.resolve(shellDir, "../hypr/looknfeel.lua"), "utf8"));
    fs.writeFileSync(path.join(root, "looknfeel.lua"), template.replace(/\{\{.*?\}\}/g, "false"));
    if (settings !== undefined) {
        fs.mkdirSync(path.join(root, ".config/cybexos"), { recursive: true });
        fs.writeFileSync(path.join(root, ".config/cybexos/shell.json"), settings);
    }
    const driver = `
local rules = {}
local noop = function() end
hl = { config = noop, curve = noop, animation = noop, window_rule = noop,
  get_config = function() return nil end, get_monitors = function() return {} end,
  on = function() return { remove = noop } end,
  workspace_rule = function() return { set_enabled = noop } end,
  layer_rule = function(spec) rules[spec.name] = spec.enabled
    return { set_enabled = noop } end }
dofile(${JSON.stringify(path.join(root, "looknfeel.lua"))})
io.write(tostring(rules["quickshell-blur"]))
`;
    const result = require("node:child_process").spawnSync(luajit, ["-e", driver], {
        encoding: "utf8", env: { HOME: root, PATH: process.env.PATH },
    });
    assert.equal(result.status, 0, result.stderr);
    return result.stdout;
}

test("a compositor reload keeps blur off under high contrast", {
    skip: luajit ? false : "luajit is not installed",
}, t => {
    const json = value => JSON.stringify(value, null, 4);
    assert.equal(persistedBlur(t), "true", "no stored settings: glass is on by default");
    assert.equal(persistedBlur(t, json({ glassEnabled: true })), "true");
    assert.equal(persistedBlur(t, json({ glassEnabled: false })), "false");
    assert.equal(persistedBlur(t, json({ glassEnabled: true, highContrast: true })), "false",
        "high contrast turns glass off in the shell, so blur must not return on reload");
    assert.equal(persistedBlur(t, json({ highContrast: true, glassEnabled: true })), "false");
    assert.equal(persistedBlur(t, json({ glassEnabled: true, highContrast: false })), "true");
    assert.equal(persistedBlur(t, JSON.stringify({ glassEnabled: true, highContrast: true })),
        "false", "compact JSON reads the same");
});
