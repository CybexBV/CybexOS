// Optional GPU optical effects (Settings -> Appearance -> Optical effects):
// schema defaults, Theme gating, Qt 6 shader pack freshness, software-backend
// guards, and 0-fps idle/closed invariants.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const vm = require("node:vm");
const { shellDir, load, untranslated } = require("./shell.cjs");

const repo = path.resolve(shellDir, "../..");
const shadersDir = path.join(shellDir, "Shaders");
const S = load("SettingsHelpers.js");
const SearchData = load("SettingsSearchData.js");

function read(relative) {
    return untranslated(fs.readFileSync(path.join(shellDir, relative), "utf8"));
}

const EXPECTED_SHADERS = [
    "bar_sheen",
    "biometric_halo",
    "dock_caustic",
    "island_drop",
    "media_aura",
    "specular_rim",
    "voice_orb",
    "wallpaper_morph",
    "weather_sky"
];

test("opticalEffects defaults on, normalizes cleanly, and stays searchable on Appearance", () => {
    const defaults = S.defaults();
    assert.equal(defaults.opticalEffects, true);
    assert.equal(S.merge(null).opticalEffects, true);
    assert.equal(S.merge({ v: S.VERSION, opticalEffects: false }).opticalEffects, false);
    assert.equal(S.merge({ v: S.VERSION, opticalEffects: "no" }).opticalEffects, true);
    assert.equal(S.normalizeKey("opticalEffects", false), false);
    assert.equal(S.normalizeKey("opticalEffects", 1), true);

    // Sparse persistence: absent unless explicitly set.
    const serializedDefault = JSON.parse(S.serializeDocument(defaults, {}, []));
    assert.equal("opticalEffects" in serializedDefault, false);
    const serializedOff = JSON.parse(S.serializeDocument({ ...defaults, opticalEffects: false }, {}, ["opticalEffects"]));
    assert.equal(serializedOff.opticalEffects, false);

    const settings = read("Common/Settings.qml");
    assert.match(settings, /property bool opticalEffects: defaults\.opticalEffects/);
    assert.match(settings, /onOpticalEffectsChanged: \{\s*scheduleSave\(\);\s*applyMotion\(\);/);
    assert.match(settings, /appearance:\s*\[[^\]]*"opticalEffects"/);

    const row = SearchData.ROWS.find(entry => entry.key === "opticalEffects");
    assert.ok(row, "SettingsSearchData must index opticalEffects");
    assert.equal(row.page, "appearance");
    assert.equal(row.label, "Optical effects");
});

test("Theme gates opticalEffects on reducedMotion, highContrast, powerSaver and idle", () => {
    const theme = read("Common/Theme.qml");
    assert.match(theme,
        /readonly property bool opticalEffects:\s*Settings\.opticalEffects\s*&& !reducedMotion && !Settings\.highContrast && !Activity\.idle/);

    const appearance = read("Settings/AppearancePage.qml");
    assert.match(appearance, /label: "Optical effects"\s*settingKey: "opticalEffects"/);
    assert.match(appearance, /Activity\.powerSaver[\s\S]{0,120}Theme\.reducedMotion/);
});

test("every GLSL 440 fragment shader has a fresh compiled Qt 6 .qsb pack", () => {
    const files = fs.readdirSync(shadersDir).sort();
    const frags = files.filter(name => name.endsWith(".frag")).map(name => name.slice(0, -5));
    const qsbs = files.filter(name => name.endsWith(".frag.qsb")).map(name => name.slice(0, -9));
    assert.deepEqual(frags, EXPECTED_SHADERS);
    assert.deepEqual(qsbs, EXPECTED_SHADERS);

    for (const name of EXPECTED_SHADERS) {
        const src = fs.readFileSync(path.join(shadersDir, `${name}.frag`), "utf8");
        assert.match(src, /^#version 440/m, `${name}.frag must target GLSL 440 for qsb`);
        assert.match(src, /layout\(std140, binding = 0\) uniform buf/, `${name}.frag must declare std140 buf`);
        assert.match(src, /ubuf\.qt_Opacity/, `${name}.frag must multiply by ubuf.qt_Opacity`);
        const qsbSize = fs.statSync(path.join(shadersDir, `${name}.frag.qsb`)).size;
        assert.ok(qsbSize > 512, `${name}.frag.qsb looks empty (${qsbSize} bytes)`);
    }

    const desktopNix = fs.readFileSync(path.join(repo, "nix/packages/desktop.nix"), "utf8");
    assert.match(desktopNix, /\bqt6\.qtshadertools\b/);
    assert.match(desktopNix, /qt6\.qtshadertools\s+"qsb"\}\s+--qt6 --silent/);

    const hasQsb = spawnSync("sh", ["-c", "command -v qsb || command -v qsb-qt6"], { encoding: "utf8" }).status === 0;
    if (hasQsb) {
        const check = spawnSync(path.join(repo, "scripts/build-shaders"), ["--check"], { encoding: "utf8" });
        assert.equal(check.status, 0, check.stderr);
    }
});

test("every GPU ShaderEffect is gated on opticalEffects, GPU availability and active visibility", () => {
    const shaderHolders = [
        "Bar/BarSheen.qml",
        "Common/OpticalRim.qml",
        "Common/WallpaperMorph.qml",
        "Popovers/MediaPopover.qml",
        "Popovers/WeatherPopover.qml",
        "DockWindow.qml",
        "Common/VoiceOrb.qml",
        "PolkitPrompt.qml"
    ];

    for (const rel of shaderHolders) {
        const src = read(rel);
        assert.match(src, /ShaderEffect\s*\{/, `${rel} must use ShaderEffect`);
        assert.match(src, /GraphicsInfo\.api !== GraphicsInfo\.Software\s*&& GraphicsInfo\.api !== GraphicsInfo\.Unknown\s*&& !Theme\.softwareRenderer/,
            `${rel} must guard ShaderEffect against both Qt software and Mesa software GL rendering`);
        assert.match(src, /Theme\.opticalEffects/, `${rel} must gate its shader on Theme.opticalEffects`);
        assert.match(src, /\.frag\.qsb/, `${rel} must load a compiled .frag.qsb pack`);
    }

    // Non-ShaderEffect GPU-gated sites (IslandDrop, RectangularShadow, ClippingRectangle).
    assert.match(read("Bar/ClockIsland.qml"),
        /drawable:\s*GraphicsInfo\.api !== GraphicsInfo\.Software\s*&& GraphicsInfo\.api !== GraphicsInfo\.Unknown\s*&& !Theme\.softwareRenderer/);
    assert.equal([...read("Popovers/BlockMeter.qml").matchAll(
        /root\.GraphicsInfo\.api !== GraphicsInfo\.Software\s*&& !Theme\.softwareRenderer/g)].length, 2);
    assert.match(read("OverviewView.qml"),
        /GraphicsInfo\.api !== GraphicsInfo\.Software\s*&& !Theme\.softwareRenderer/);
    assert.match(read("Software/MediaFrame.qml"),
        /rounded:\s*GraphicsInfo\.api !== GraphicsInfo\.Software\s*&& !Theme\.softwareRenderer/);
    assert.match(read("SoftwareUpdate/UpdateHero.qml"),
        /GraphicsInfo\.api === GraphicsInfo\.Software \|\| Theme\.softwareRenderer \? square : rounded/);

    const orb = read("Common/VoiceOrb.qml");
    assert.match(orb, /glassActive: Theme\.opticalEffects && gpuReady && visible/);
    assert.match(orb, /active: orb\.glassActive/);
    assert.match(read("Assistant/AssistantVisualizer.qml"), /FrameAnimation \{\s*running: orb\.glassActive/);

    // Infinite UniformAnimators must run only while visible and active (0 fps at rest).
    const loopingHolders = [
        ["Popovers/MediaPopover.qml", /running:\s*root\.visible && root\.playing && Theme\.opticalEffects/],
        ["Popovers/WeatherPopover.qml", /running:\s*skyBackdrop\.activeSky/],
        ["PolkitPrompt.qml", /running:\s*root\.waitingHalo && root\.visible && Theme\.opticalEffects/]
    ];
    for (const [rel, pattern] of loopingHolders) {
        const src = read(rel);
        assert.match(src, /UniformAnimator\s*\{[\s\S]*?loops:\s*Animation\.Infinite/, `${rel} uses UniformAnimator`);
        assert.match(src, pattern, `${rel} must stop its UniformAnimator when hidden or idle`);
    }

});

test("optical enhancements stay wired to what still has them", () => {
    // The panels under the menubar and the bar that answers the volume keys are
    // plain glass with a hairline (owner's design, 2026-12-29).
    for (const rel of ["Bar/PopoutHost.qml", "Popovers/Surface.qml", "OsdWindow.qml"])
        assert.doesNotMatch(read(rel), /OpticalRim/, rel);
    for (const rel of ["LauncherWindow.qml", "Assistant/AssistantSurface.qml", "PolkitWindow.qml",
        "DockWindow.qml", "DictationOrb.qml", "NotificationToasts.qml", "OverviewView.qml"])
        assert.match(read(rel), /OpticalRim\s*\{/, `${rel} attaches OpticalRim`);

    assert.match(read("Popovers/BlockMeter.qml"), /property bool backlit:\s*false/);
    assert.match(read("LauncherView.qml"), /id:\s*glassLens/);
    assert.match(read("NotificationToasts.qml"), /id:\s*arrivalSheen/);
    assert.match(read("OverviewView.qml"), /readonly property bool opticalActive:/);
});

test("the rim watches the pointer from its card, so what lies under it still lights up", () => {
    // tests/qml/tst_optical_rim.qml shows why.
    assert.match(read("Common/OpticalRim.qml"), /HoverHandler \{\s*id: rimHover\s*parent: root\.parent\s/);
});

test("Theme.softwareRenderer detects Mesa software GL env vars and honours CYBEXOS_SOFTWARE_GL overrides", () => {
    const theme = read("Common/Theme.qml");
    const block = theme.match(
        /(readonly property string softwareGlValue:[\s\S]*?readonly property bool softwareRenderer:[\s\S]*?wlrRendererValue === "pixman")/
    );
    assert.ok(block, "Theme.qml must declare softwareRenderer from environment variables");
    const js = block[1]
        .replace(/readonly property (?:string|bool) (\w+):/g, "const $1 =")
        + "; softwareRenderer;";
    const evaluate = env => vm.runInNewContext(js, {
        Quickshell: { env: name => env[name] ?? "" }
    });

    assert.equal(evaluate({}), false, "clean hardware environment must default false");
    assert.equal(evaluate({ GALLIUM_DRIVER: "radeonsi" }), false);
    assert.equal(evaluate({ GALLIUM_DRIVER: "iris" }), false);
    assert.equal(evaluate({ CYBEXOS_SOFTWARE_GL: "1" }), true);
    assert.equal(evaluate({ CYBEXOS_SOFTWARE_GL: "true" }), true);
    assert.equal(evaluate({ LIBGL_ALWAYS_SOFTWARE: "1" }), true);
    assert.equal(evaluate({ LIBGL_ALWAYS_SOFTWARE: "yes" }), true);
    assert.equal(evaluate({ GALLIUM_DRIVER: "llvmpipe" }), true);
    assert.equal(evaluate({ GALLIUM_DRIVER: "softpipe" }), true);
    assert.equal(evaluate({ GALLIUM_DRIVER: "swr" }), true);
    assert.equal(evaluate({ QT_QUICK_BACKEND: "software" }), true);
    assert.equal(evaluate({ WLR_RENDERER: "pixman" }), true);
    assert.equal(evaluate({
        CYBEXOS_SOFTWARE_GL: "0",
        LIBGL_ALWAYS_SOFTWARE: "1",
        GALLIUM_DRIVER: "llvmpipe",
        QT_QUICK_BACKEND: "software",
        WLR_RENDERER: "pixman"
    }), false, "CYBEXOS_SOFTWARE_GL=0 must override software detection");
});
