const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const {spawnSync} = require('node:child_process');
const {root, luaBinary, stub} = require('./keybindings-support.cjs');
const shellDir = path.join(root, 'desktop/quickshell');
const read = name => fs.readFileSync(path.join(shellDir, name), 'utf8');

// The real catalog, resolved by the vendor Lua with every feature gate off
// unless named: the guide must not depend on an optional feature's actions,
// except where it shows them only with that feature (GATED).
function catalog(features = []) {
    const lua = luaBinary();
    assert.ok(lua, 'Lua is required: run these tests through nix develop');
    const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'cybexos-welcome-keys-'));
    try {
        for (const dir of ['config/cybexos', 'runtime/cybexos', 'data', 'state'])
            fs.mkdirSync(path.join(temporary, dir), {recursive: true});
        const result = spawnSync(lua, ['-'], {encoding: 'utf8', input:
            `package.path = ${JSON.stringify(path.join(root, 'desktop/hypr/?.lua'))} .. ';' .. package.path\n`
            + 'package.preload.features = function() return {' + features.map(name => name + ' = true').join(', ') + '} end\n' + stub
            + "require('bindings'); require('keybinding_preferences')\n",
            env: {...process.env, HOME: temporary, XDG_CONFIG_HOME: path.join(temporary, 'config'),
                XDG_DATA_HOME: path.join(temporary, 'data'), XDG_STATE_HOME: path.join(temporary, 'state'),
                XDG_RUNTIME_DIR: path.join(temporary, 'runtime')}});
        assert.equal(result.status, 0, result.stderr);
        return JSON.parse(fs.readFileSync(path.join(temporary, 'runtime/cybexos/keybindings-state.json')));
    } finally { fs.rmSync(temporary, {recursive: true, force: true}); }
}

// Every quoted action ID in the guide's sources.
function guideIds() {
    const sources = fs.readdirSync(path.join(shellDir, 'Welcome')).filter(name => /\.(qml|js)$/.test(name)).map(name => read('Welcome/' + name))
        .concat([read('Common/Welcome.qml'), read('Common/WelcomeHelpers.js'), read('WelcomeWindow.qml')]);
    const ids = new Set();
    for (const source of sources)
        for (const match of source.matchAll(/"((?:shell|apps|windows|workspaces|webapps|clipboard|capture)\.[a-z0-9.-]+[a-z0-9])"/g))
            ids.add(match[1]);
    return [...ids].sort();
}

// Hello names Ask Cybex's key only when the assistant is on this system.
const GATED = {'shell.assistant': 'assistant'};

test('every action ID the welcome guide uses exists in the ungated vendor catalog', () => {
    const state = catalog();
    const ids = guideIds();
    for (const id of ['shell.launcher', 'apps.terminal', 'windows.close', 'windows.overview', 'shell.shortcuts', 'shell.assistant'])
        assert.ok(ids.includes(id), 'scan found ' + id);
    for (const id of ids.filter(id => !(id in GATED))) {
        const row = state.actions.find(action => action.id === id);
        assert.ok(row, id + ' is missing from bindings.lua');
        assert.equal(row.hidden, false, id);
        assert.ok(row.keys.length > 0, id + ' has a default key');
    }
});

test('Hello names the assistant\'s own key, and only with the assistant', () => {
    const state = catalog(['assistant']);
    for (const [id, feature] of Object.entries(GATED)) {
        const row = state.actions.find(action => action.id === id);
        assert.ok(row, `${id} is missing from bindings.lua with the ${feature} feature`);
        assert.deepEqual(row.keys, ['SUPER + I'], id);
        assert.ok(!catalog().actions.some(action => action.id === id), `${id} is gated by ${feature}`);
    }
    const hello = read('Welcome/HelloStep.qml');
    assert.match(hello, /Keybindings\.loaded \? Keybindings\.keysFor\("shell\.assistant"\) : \["SUPER \+ I"\]/);
    // Without the assistant its card, and so its key, stays off the step.
    assert.match(hello, /id: askCard\s*objectName: "helloAskCybex"[\s\S]*?visible: Assistant\.available/);
    assert.match(hello, /model: root\.shortcutParts/);
    assert.match(hello, /Claim \{ active: root\.visible && Assistant\.available && !Keybindings\.loaded; onClaimed: Keybindings\.refresh\(\) \}/);
});

test('the wallpaper step opens on Wallhaven, applies on choice and keeps Space typing in text fields', () => {
    const step = read('Welcome/WallpaperStep.qml');
    assert.match(step, /property string tab: "online"/, 'Wallhaven is the first source');
    assert.match(step, /OnlineWallpapers\.select\(item\.id\);\s*OnlineWallpapers\.apply\(item\);/);
    assert.match(step, /Wallpaper\.set\(item\.path\)/);
    // Automatic listing waits for a known unmetered connection.
    assert.match(step, /OnlineWallpapers\.watchMetering\(\); OnlineWallpapers\.ensureLoaded\(true\);/);
    assert.match(step, /onMeteredKnownChanged[^}]*autoLoadAllowed\(\)/);
    // Space is the guide's peek: tiles choose with Enter only.
    assert.doesNotMatch(step, /Qt\.Key_Space/);
    const view = read('Welcome/WelcomeView.qml');
    assert.match(view, /enabled: Welcome\.open && !Welcome\.aside && !root\.sheetOpen && !root\.typing\s*&& \(Welcome\.step === "wallpaper" \|\| Welcome\.step === "style"\)/);
    assert.match(view, /typing: focusedItem instanceof TextInput \|\| focusedItem instanceof TextEdit/);
    assert.match(view, /event\.key === Qt\.Key_Space && !event\.isAutoRepeat/, 'repeat releases must not end a peek');
});
