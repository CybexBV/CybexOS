const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {spawnSync} = require('node:child_process');
const {root, luaBinary} = require('./keybindings-support.cjs');
const lua = luaBinary();
// Hyprland 0.56.2 statically embeds Lua 5.5, which rejects at compile time what
// 5.4 accepts, such as assigning to a for-loop variable. The Lua tests must run
// the same language version as the compositor.
function luaFiles(directory) {
    return fs.readdirSync(directory, {withFileTypes: true}).flatMap(entry => {
        const file = path.join(directory, entry.name);
        return entry.isDirectory() ? luaFiles(file) : entry.name.endsWith('.lua') ? [file] : [];
    });
}
test('the Lua tests run the Lua version Hyprland embeds', () => {
    assert.ok(lua, 'Lua is required: run these tests through nix develop');
    const result = spawnSync(lua, ['-v'], {encoding: 'utf8'});
    assert.match(result.stdout + result.stderr, /^Lua 5\.5\./);
});
test('every Hyprland configuration and fixture Lua file compiles under Lua 5.5', () => {
    const files = [...luaFiles(path.join(root, 'desktop/hypr')), ...luaFiles(path.join(root, 'tests/fixtures'))];
    assert.ok(files.some(file => file.endsWith('keybinding_helpers.lua')));
    for (const file of files) {
        const result = spawnSync(lua, ['-', file], {input: 'assert(loadfile(arg[1]))', encoding: 'utf8'});
        assert.equal(result.status, 0, result.stderr);
    }
});
test('the workspace and mode fixtures pass under Lua 5.5', () => {
    assert.ok(lua, 'Lua is required: run these tests through nix develop');
    // The modules keep state under HOME and the XDG directories: all of them private.
    const home = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'cybexos-hypr-lua-'));
    const env = {...process.env, HOME: home, XDG_CONFIG_HOME: path.join(home, '.config'),
        XDG_STATE_HOME: path.join(home, '.local/state'), XDG_RUNTIME_DIR: path.join(home, 'run')};
    for (const directory of [env.XDG_CONFIG_HOME, env.XDG_STATE_HOME, env.XDG_RUNTIME_DIR])
        fs.mkdirSync(directory, {recursive: true, mode: 0o700});
    try {
        const result = spawnSync(lua, ['tests/fixtures/hyprland-workspace-modes.lua'],
            {cwd: root, encoding: 'utf8', env});
        assert.equal(result.status, 0, result.stdout + result.stderr);
        assert.match(result.stdout, /fixtures passed \(\d+ assertions\)/);
    } finally {
        fs.rmSync(home, {recursive: true, force: true});
    }
});
test('windows leave the strip for the island, and get it back where nothing is under it', () => {
    assert.ok(lua, 'Lua is required: run these tests through nix develop');
    const result = spawnSync(lua, ['tests/fixtures/hyprland-window-space.lua'], {cwd: root, encoding: 'utf8'});
    assert.equal(result.status, 0, result.stdout + result.stderr);
    assert.match(result.stdout, /fixtures passed \(\d+ assertions\)/);
});
// hyprland.lua takes the development checkout only from cybexos-runtime
// (desktop/hypr/dev_source.lua), and starts no process without the switch.
test('the compositor loads a development checkout only when cybexos-runtime accepts it', () => {
    assert.ok(lua, 'Lua is required: run these tests through nix develop');
    const entry = fs.readFileSync(path.join(root, 'desktop/hypr/hyprland.lua'), 'utf8');
    assert.match(entry, /pcall\(dofile, generated_dir \.\. "\/dev_source\.lua"\)/);
    assert.doesNotMatch(entry, /dev-source/, 'hyprland.lua leaves the switch file to dev_source.lua');
    const os = require('node:os');
    const base = fs.mkdtempSync(path.join(os.tmpdir(), 'cybexos-dev-source-'));
    try {
        const config = path.join(base, 'config'), bin = path.join(base, 'bin'), calls = path.join(base, 'calls');
        const installed = path.join(base, 'installed/hypr');
        const checkout = path.join(base, 'checkout');
        for (const directory of [path.join(config, 'cybexos'), bin, installed]) fs.mkdirSync(directory, {recursive: true});
        for (const file of ['desktop/quickshell/shell.qml', 'desktop/hypr/hyprland.lua', 'desktop/hypr/bindings.lua',
            'desktop/hypr/autostart.lua']) {
            fs.mkdirSync(path.dirname(path.join(checkout, file)), {recursive: true});
            fs.writeFileSync(path.join(checkout, file), '');
        }
        // Absolute, so a test PATH without cybexos-runtime still finds Lua.
        const luaPath = path.isAbsolute(lua) ? lua
            : spawnSync('sh', ['-c', 'command -v -- "$1"', 'sh', lua], {encoding: 'utf8'}).stdout.trim();
        assert.ok(path.isAbsolute(luaPath), `Lua not found: ${lua}`);
        const resolve = (env = {}) => {
            const result = spawnSync(luaPath, ['-'], {encoding: 'utf8',
                input: `local find = dofile(${JSON.stringify(path.join(root, 'desktop/hypr/dev_source.lua'))})\n`
                    + `print(tostring(find(${JSON.stringify(config)}, ${JSON.stringify(installed)})))`,
                env: {...process.env, PATH: `${bin}:${process.env.PATH}`, HOME: base,
                    XDG_CONFIG_HOME: config, ...env}});
            assert.equal(result.status, 0, result.stderr);
            return result.stdout.trim();
        };
        const stub = body => {
            fs.writeFileSync(path.join(bin, 'cybexos-runtime'),
                `#!/bin/sh\necho "$*" >> ${JSON.stringify(calls)}\n${body}\n`, {mode: 0o755});
            fs.rmSync(calls, {force: true});
        };
        const switchFile = path.join(config, 'cybexos/dev-source');
        const hypr = path.join(checkout, 'desktop/hypr');

        stub(`printf '%s\\n' ${JSON.stringify(hypr)}`);
        assert.equal(resolve(), 'nil', 'no switch file, no checkout');
        assert.equal(fs.existsSync(calls), false, 'a normal session starts no process');

        fs.writeFileSync(switchFile, checkout + '\n');
        assert.equal(resolve(), hypr);
        assert.equal(fs.readFileSync(calls, 'utf8'), 'path hypr-source\n');
        for (const [output, why] of [
            [`printf '%s\\n' ${JSON.stringify(installed)}`, 'the runtime rejected the checkout'],
            [`printf '%s\\n' ${JSON.stringify(path.join(base, 'elsewhere/desktop/hypr'))}`, 'no bindings.lua there'],
            [`printf '%s\\n' desktop/hypr`, 'not absolute'],
            [`printf '%s\\n%s\\n' ${JSON.stringify(hypr)} ${JSON.stringify(hypr)}`, 'more than one line'],
            [`printf '%s' ${JSON.stringify(hypr)}`, 'an unfinished line'],
            [`printf '%s\\n' ${JSON.stringify(path.join(checkout, 'desktop'))}`, 'not a desktop/hypr folder'],
            [`printf '%s\\n' ${JSON.stringify(hypr)}; exit 1`, 'the runtime failed'],
        ]) {
            stub(output);
            assert.equal(resolve(), 'nil', why);
        }
        fs.rmSync(path.join(bin, 'cybexos-runtime'));
        assert.equal(resolve({PATH: bin}), 'nil', 'no cybexos-runtime at all');

        // The real runtime: a safe checkout counts, a world-writable one does not.
        fs.copyFileSync(path.join(root, 'assets/scripts/cybexos-runtime'), path.join(bin, 'cybexos-runtime'));
        fs.chmodSync(path.join(bin, 'cybexos-runtime'), 0o755);
        const git = spawnSync('git', ['init', '-q', checkout], {encoding: 'utf8'});
        assert.equal(git.status, 0, git.stderr);
        const real = fs.realpathSync(hypr);
        assert.equal(resolve(), real);
        fs.chmodSync(checkout, 0o777);
        try {
            assert.equal(resolve(), 'nil', 'a world-writable checkout is refused');
        } finally {
            fs.chmodSync(checkout, 0o755);
        }
    } finally {
        fs.rmSync(base, {recursive: true, force: true});
    }
});
