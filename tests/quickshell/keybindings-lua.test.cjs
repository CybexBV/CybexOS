const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const {spawnSync} = require('node:child_process');
const {root, luaBinary, stub} = require('./keybindings-support.cjs');
const lua = luaBinary();
function run(source, features = '', preferences, raw) {
    assert.ok(lua, 'Lua is required: run these tests through nix develop');
    const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'cybexos-keybindings-'));
    try {
        for (const dir of ['config/cybexos','runtime/cybexos','data','state']) fs.mkdirSync(path.join(temporary, dir), {recursive:true});
        if (preferences !== undefined || raw !== undefined)
            fs.writeFileSync(path.join(temporary, 'config/cybexos/keybindings.json'), raw === undefined ? JSON.stringify(preferences) : raw);
        const result = spawnSync(lua, ['-'], {input:
            `package.path = ${JSON.stringify(path.join(root, 'desktop/hypr/?.lua'))} .. ';' .. package.path\n`
            + `package.preload.features = function() return {${features}} end\n` + stub + source,
            encoding:'utf8', env:{...process.env, HOME:temporary, XDG_CONFIG_HOME:path.join(temporary,'config'),
                XDG_DATA_HOME:path.join(temporary,'data'), XDG_STATE_HOME:path.join(temporary,'state'), XDG_RUNTIME_DIR:path.join(temporary,'runtime')}});
        assert.equal(result.status, 0, result.stderr);
        const statePath = path.join(temporary, 'runtime/cybexos/keybindings-state.json');
        return {output:result.stdout.split(temporary).join('<TEST_HOME>').trim().split('\n').filter(Boolean).map(line => JSON.parse(line)),
            state:fs.existsSync(statePath) ? JSON.parse(fs.readFileSync(statePath)) : null,
            leftovers:fs.readdirSync(path.dirname(statePath)).filter(name => name.startsWith('.keybindings-'))};
    } finally { fs.rmSync(temporary, {recursive:true, force:true}); }
}
test('defaults preserve the baseline with the reviewed dictation changes, including flags and gates', () => {
    const baseline = path.join(root, 'tests/fixtures/keybindings/bindings-6f4aa2d.lua');
    for (const features of ['', 'developer_tools=true, podman=true', 'assistant=true, private_portal=true, proprietary_apps=true',
        'developer_tools=true, podman=true, assistant=true, private_portal=true, proprietary_apps=true, connected_widgets=true, xps_2026=true']) {
        const old = run(`dofile(${JSON.stringify(baseline)})\nprint(json.encode(registered()))`, features).output[0];
        // Keep the historical fixture intact. Dictation now delegates language
        // selection to Settings and routes all three keys through Quickshell,
        // with no binding allowed on the lock screen (8f3239cd), and
        // Super+Ctrl+Shift+X opens its history beside Super+Ctrl+X. The
        // Control Panel took the shell's one name, Control Center (2026-11-10),
        // and Exit Hyprland the Control Center's Log out (2026-11-24). The
        // Nix, Arch and Debian shells and the Portal launcher, commands no
        // Cybex OS release installs, are gone, and Spotify
        // comes with the proprietary applications (2026-11-29). Log out goes
        // through the session helper, which lets apps quit first (2026-12-03).
        // Apps, web apps and the calculator start through cybexos-launch, in
        // a scope of their own in app.slice (2026-12-05).
        // Shell shortcuts route through Hyprland in-process GlobalShortcuts so
        // they skip the cybexos-runtime -> shell-recovery -> qs IPC chain.
        // The volume keys also tell the shell they were pressed, as an event
        // on Hyprland's socket, for the end of the range (2026-12-22), and so
        // do the media keys and Caps Lock, for the on-screen indicators; the
        // keyboard's light got its keys (2026-12-28).
        // Super+Shift+arrow swaps tiles. A window moved to a workspace now
        // takes you along; Super+Shift+Alt+number sends it alone. Super+arrow
        // goes through tile_marks.lua, which shows where the focus went
        // (2026-12-22).
        const announced = {'Hardware keys: Volume up': 'cybexos-volume-up',
            'Hardware keys: Volume down': 'cybexos-volume-down',
            'Hardware keys: Play or pause': 'cybexos-media-key', 'Hardware keys: Next track': 'cybexos-media-key',
            'Hardware keys: Previous track': 'cybexos-media-key'};
        const lamp = (keys, verb, label, repeating) => ({keys,
            dispatcher: {name: 'exec_cmd', args: ['brightness-control keyboard ' + verb]},
            options: {...(repeating ? {repeating: true} : {}), locked: true, description: 'Hardware keys: ' + label}});
        const renamed = {'Shell: Control Panel': 'Shell: Control Center'};
        const globalShortcuts = {
            'Clipboard: Clipboard history': 'quickshell:clipboardHistory',
            'Shell: Cybex OS Settings': 'quickshell:settingsToggle',
            'Shell: Notifications': 'quickshell:notificationsToggle',
            'Shell: Control Center': 'quickshell:controlPanelToggle',
            'Shell: Keyboard shortcuts': 'quickshell:shortcutsToggle',
        };
        // Plainer words, as the shortcuts sheet shows them (2026-12-28).
        const plain = {
            'Shell: Launcher': 'Shell: Open anything',
            'Shell: Assistant': 'Shell: Ask Cybex',
            'Shell: Ask the assistant about the selection': 'Shell: Ask about the selected text',
            'Shell: Cybex OS Settings': 'Shell: Settings',
            'Shell: Lock screen': 'Shell: Lock',
            'Windows: Close window': 'Windows: Close',
            'Windows: Toggle floating': 'Windows: Float',
            'Windows: Toggle split': 'Windows: Turn the split',
            'Windows: Toggle transparency': 'Windows: See through',
            'Windows: Switch window': 'Windows: Switch to another',
            'Windows: Previous window': 'Windows: Switch back',
            'Windows: Move focus': 'Windows: Go to the one beside it',
            'Windows: Swap with the tile next to it': 'Windows: Swap with the one beside it',
            'Windows: Minimize window': 'Windows: Put away',
            'Windows: Restore minimized window': 'Windows: Bring back',
            'Windows: Move window to display': 'Windows: To another screen',
            'Windows: Toggle window group': 'Windows: Stack with tabs',
            'Windows: Move window out of group': 'Windows: Take out of the stack',
            'Windows: Previous or next window in group': 'Windows: Previous or next tab',
            'Windows: Adjust zoom': 'Windows: Zoom more or less',
            'Windows: Move window': 'Windows: Move',
            'Windows: Resize window': 'Windows: Resize',
            'Workspaces: Next workspace': 'Workspaces: Next',
            'Workspaces: Previous workspace': 'Workspaces: Previous',
            'Workspaces: Cycle workspace layout': 'Workspaces: Next layout',
            'Clipboard: Save copied image to a file': 'Clipboard: Save a copied picture',
            'Clipboard: Clipboard history': 'Clipboard: What you copied before',
            'Capture: Screenshot a region or window': 'Capture: Part or window',
            'Capture: Screenshot the whole screen': 'Capture: Whole screen',
            'Capture: Scrolling screenshot': 'Capture: A long page',
            'Capture: Start or stop screen recording': 'Capture: Film the screen',
            'Capture: Record with webcam': 'Capture: Film with you in it',
            'Capture: Copy text or QR code from a region': 'Capture: Text or QR',
            'Capture: Pick a colour': 'Capture: A colour',
            'Dictation: Start or stop dictation': 'Dictation: Start or stop',
            'Dictation: Show dictation history': 'Dictation: What you dictated',
            'Dictation: Type the last dictation again': 'Dictation: Type the last one again',
            'Development: Docker (lazydocker)': 'Development: Docker',
        };
        const removed = new Set(['Development: Nix development shell', 'Development: Arch container shell',
            'Development: Debian container shell', 'Apps: Portal']);
        const proprietary = features.includes('proprietary_apps=true');
        const expected = old.flatMap(row => {
            if (removed.has(row.options.description)) return [];
            if (row.options.description === 'Apps: 1Password') return [];
            if (row.options.description === 'Apps: Spotify')
                return [...(proprietary ? [row] : []), {
                    keys: 'SUPER + SHIFT + SLASH',
                    dispatcher: {name: 'exec_cmd', args: ['cybexos-apps password']},
                    options: {description: 'Apps: Password manager'}
                }];
            if (row.options.description === 'Shell: Exit Hyprland')
                return [{...row, dispatcher: {name: 'exec_cmd', args: ['cybexos-session-action logout']},
                    options: {...row.options, description: 'Shell: Log out'}}];
            if (renamed[row.options.description])
                row = {...row, options: {...row.options, description: renamed[row.options.description]}};
            if (globalShortcuts[row.options.description])
                return [{...row, dispatcher: {name: 'global', args: [globalShortcuts[row.options.description]]}}];
            if (row.options.description === 'Windows: Move focus')
                row = {...row, dispatcher: [{name: 'focus', args: [row.keys.split(' ').at(-1)]}]};
            if (row.options.description === 'Windows: Move focus' && row.keys === 'SUPER + down')
                return [row, ...['left', 'right', 'up', 'down'].map(way => ({
                    keys: 'SUPER + SHIFT + ' + way,
                    dispatcher: [{name: 'swap', args: [way]}],
                    options: {description: 'Windows: Swap with the tile next to it'}
                }))];
            if (row.options.description.startsWith('Workspaces: Move window to workspace '))
                return [row, {
                    keys: row.keys.replace('SHIFT', 'SHIFT + ALT'),
                    dispatcher: row.dispatcher.map(call => ({...call, name: 'send'})),
                    options: {description: row.options.description.replace('Move', 'Send')}
                }];
            if (row.options.description === 'Windows: Overview') {
                return [row, {
                    ...row,
                    keys: 'ALT + TAB',
                    dispatcher: {name: 'global', args: ['quickshell:windowSwitchNext']},
                    options: {description: 'Windows: Switch window'}
                }, {
                    ...row,
                    keys: 'ALT + SHIFT + TAB',
                    dispatcher: {name: 'global', args: ['quickshell:windowSwitchPrev']},
                    options: {description: 'Windows: Previous window'}
                }];
            }
            if (row.options.description === 'Capture: Pick a colour' && row.keys === 'SUPER + SHIFT + C') {
                return [row, {
                    ...row,
                    keys: 'SUPER + CTRL + Print',
                    dispatcher: {name: 'global', args: ['quickshell:captureStudioToggle']},
                    options: {description: 'Capture: Capture Studio'}
                }];
            }
            if (row.options.description === 'Dictation: Dictate in Dutch') return [];
            if (row.options.description === 'Dictation: Dictate in English') {
                const toggle = {
                    ...row,
                    dispatcher: {name: 'global', args: ['quickshell:dictationToggle']},
                    options: {description: 'Dictation: Start or stop dictation'}
                };
                if (row.keys !== 'SUPER + CTRL + X') return [toggle];
                return [toggle, {
                    ...row,
                    keys: 'SUPER + CTRL + SHIFT + X',
                    dispatcher: {name: 'global', args: ['quickshell:dictationHistory']},
                    options: {description: 'Dictation: Show dictation history'}
                }, {...toggle, keys: 'ALT + SPACE'}, {
                    ...row,
                    keys: 'ALT + SHIFT + SPACE',
                    dispatcher: {name: 'global', args: ['quickshell:dictationAgain']},
                    options: {description: 'Dictation: Type the last dictation again'}
                }];
            }
            if (features.includes('xps_2026=true') && row.dispatcher.name === 'exec_cmd'
                && typeof row.dispatcher.args[0] === 'string'
                && row.dispatcher.args[0].startsWith('xps-speaker-tuning control ')) {
                const [cmd, rest] = row.dispatcher.args[0].split(' || ');
                return [{...row, dispatcher: {...row.dispatcher,
                    args: [`${cmd} || /usr/lib/cybexos/hardware/${cmd} || ${rest}`]}}];
            }
            return [row];
        }).map(row => {
            if (announced[row.options.description])
                return {...row, dispatcher: [row.dispatcher,
                    {name: 'event', args: [announced[row.options.description]]}]};
            const app = /^(Apps|Web apps): /.test(row.options.description)
                || ['Hardware keys: Calculator', 'Development: Docker (lazydocker)'].includes(row.options.description);
            if (!app || row.dispatcher.name !== 'exec_cmd') return row;
            const [command, ...rest] = row.dispatcher.args;
            return {...row, dispatcher: {...row.dispatcher, args: ['cybexos-launch ' + command, ...rest]}};
        }).flatMap(row => row.options.description !== 'Hardware keys: Mute audio' ? [row]
            : [lamp('XF86KbdBrightnessUp', 'up', 'Keyboard light up', true),
                lamp('XF86KbdBrightnessDown', 'down', 'Keyboard light down', true),
                lamp('XF86KbdLightOnOff', 'cycle', 'Keyboard light'),
                {keys: 'Caps_Lock', dispatcher: {name: 'event', args: ['cybexos-caps-lock']},
                    options: {release: true, non_consuming: true, ignore_mods: true, description: 'Hardware keys: Caps Lock'}},
                row])
            .map(row => ({...row, options: {...row.options, description: plain[row.options.description] || row.options.description}}));
        const current = run(`require('bindings')\nrequire('keybinding_preferences')\nprint(json.encode(registered()))`, features);
        assert.deepEqual(current.output[0], expected, features);
        assert.equal(current.state.error, null);
        assert.deepEqual(current.leftovers, []);
    }
});
test('personal 1Password shortcuts follow the password manager without proprietary apps', () => {
    const {output} = run(`require('bindings'); require('keybinding_preferences')
print(json.encode(registered()))`, '', {v:1, actions:{'apps.1password':{keys:['SUPER + ALT + Y']}}});
    const rows = output[0].filter(row => row.options.description === 'Apps: Password manager');
    assert.deepEqual(rows.map(row => row.keys), ['SUPER + ALT + Y']);
    assert.equal(rows[0].dispatcher.args[0], 'cybexos-launch cybexos-apps password');
});
test('reloading removes prior handles and never stacks bindings', () => {
    const {output} = run(`local first=require('bindings')\nrequire('keybinding_preferences')
print(json.encode(registered()))
package.loaded.bindings=nil; package.loaded.keybinding_preferences=nil
require('bindings'); require('keybinding_preferences')
print(json.encode(registered()))`, '', {v:1, actions:{'apps.browser':{keys:['SUPER + ALT + B']}}});
    assert.deepEqual(output[1], output[0]);
    assert.equal(output[0].filter(row => row.keys === 'SUPER + ALT + B').length, 1);
    assert.equal(output[0].some(row => row.keys === 'SUPER + B'), false);
});
test('Lua normalizes, compares and resolves all shared JS vectors', () => {
    const fixture = name => JSON.stringify(path.join(root,'tests/fixtures/keybindings',name+'.json'));
    run(`local helpers=require('keybinding_helpers')
local decoder=require('displays')
local function read(path) local f=assert(io.open(path)); local value=assert(decoder.decode(f:read('*a'))); f:close(); return value end
for _, v in ipairs(read(${fixture('normalize')})) do assert(helpers.normalize(v.input)==v.output, v.input) end
for _, v in ipairs(read(${fixture('same')})) do assert(helpers.same(v.a,v.b)==v.equal, v.a) end
local vectors=read(${fixture('resolution')})
for _, v in ipairs(vectors.cases) do
  local result=helpers.resolve(vectors.catalog,v.preferences)
  for i,row in ipairs(result.actions) do
    assert(#row.keys==#v.keys[i],v.name..' length '..row.id)
    for j,key in ipairs(row.keys) do assert(key==v.keys[i][j],v.name..' key '..row.id) end
  end
  for i,row in ipairs(result.custom) do
    assert(#row.keys==#v.custom[i],v.name..' custom length')
    for j,key in ipairs(row.keys) do assert(key==v.custom[i][j],v.name..' custom key') end
  end
  assert(#result.diagnostics==#v.diagnostics,v.name..' diagnostics length')
  for i,d in ipairs(result.diagnostics) do
    for k,value in pairs(d) do assert(value==v.diagnostics[i][k],v.name..' diagnostic '..k) end
  end
end`);
});
test('the state is published although Hyprland reaps children before Lua collects their status', () => {
    // Under Hyprland 0.56.2, os.execute and pclose return nil,"No child
    // processes",ECHILD even when the command succeeded.
    const {state, leftovers} = run(`local reaped = function() return nil, "No child processes", 10 end
os.execute = reaped
local popen = io.popen
io.popen = function(...)
  local pipe = popen(...)
  return pipe and setmetatable({}, {__index = function(_, name)
    if name == "close" then return function() pipe:close(); return reaped() end end
    return function(_, ...) return pipe[name](pipe, ...) end
  end})
end
require('bindings'); require('keybinding_preferences')`, '', {v: 1, actions: {'apps.browser': {keys: ['SUPER + ALT + B']}}});
    assert.equal(state.error, null);
    assert.deepEqual(state.actions.find(row => row.id === 'apps.browser').keys, ['SUPER + ALT + B']);
    assert.deepEqual(leftovers, []);
});
test('invalid, duplicate-key and oversized data keep defaults and publish the reason', () => {
    for (const raw of ['{"v":1,"v":1}', '{"v":2}', '{"v":1,"custom":{}}', ' '.repeat(65537), Buffer.from([0xff]),
        '{"v":1,"actions":{"apps.browser":{"keys":["SUPER + B; os.execute(\'false\')"]}}}']) {
        const {output,state,leftovers} = run(`require('bindings'); local prefs=require('keybinding_preferences'); print(json.encode(registered()))`, '', undefined, raw);
        assert.equal(typeof state.error, 'string');
        assert.ok(output[0].some(row => row.keys === 'SUPER + B' && row.options.description === 'Apps: Browser'));
        assert.deepEqual(leftovers, []);
    }
});
test('all custom launch types are data; only command entries deliberately reach the shell verbatim', () => {
    const site = "https://example.org/'; touch /tmp/should-never-exist; echo '";
    const entries = [
        {id:'custom.site',run:{type:'url',url:site}},
        {id:'custom.app',run:{type:'app',desktopId:'org.gnome.Calculator.desktop'}},
        {id:'custom.web',run:{type:'webapp',id:'gmail'}},
        {id:'custom.command',run:{type:'command',command:'kitty -e nvim ~/notes.md'}}
    ].map((row,i) => ({...row,group:'Personal',label:row.id,keys:['SUPER + ALT + F'+(i+1)]}));
    const {output,state} = run(`require('bindings'); require('keybinding_preferences'); print(json.encode(registered()))`, '', {v:1,custom:entries});
    assert.equal(state.error, null);
    const commands = output[0].filter(row => row.options.description.startsWith('Personal:')).map(row => row.dispatcher.args[0]);
    // Each runs as an app, in a scope of its own; the launcher starts an app
    // entry in its scope itself.
    assert.deepEqual(commands, ["cybexos-launch cybexos-apps browser 'https://example.org/'\\''; touch /tmp/should-never-exist; echo '\\'''",
        "cybexos-runtime ipc launcher launchDesktop 'org.gnome.Calculator.desktop'", "cybexos-launch cybexos-webapp launch 'gmail'",
        "cybexos-launch sh -c 'kitty -e nvim ~/notes.md'"]);
    for (const runValue of [{type:'app',desktopId:'gimp.desktop; false'}, {type:'webapp',id:'$(false)'}, {type:'url',url:'file:///etc/passwd'}]) {
        const invalid = run(`require('bindings'); require('keybinding_preferences')`, '', {v:1,custom:[{...entries[0],run:runValue}]});
        assert.equal(typeof invalid.state.error, 'string');
    }
});
test('required public IDs exist and mouse/hardware actions are not editable', () => {
    const {state} = run(`require('bindings'); require('keybinding_preferences')`, 'assistant=true');
    for (const id of ['shell.launcher','shell.settings','shell.shortcuts','shell.control-panel','shell.notifications','shell.lock','shell.exit','shell.assistant',
        'apps.terminal','apps.browser','apps.files','windows.close','windows.overview','windows.toggle-floating','webapps.slack','webapps.whatsapp','webapps.youtube','webapps.google-photos','webapps.x','clipboard.history','capture.region', 'windows.zoom-in','windows.zoom-out',
        ...Array.from({length:10},(_,i)=>'workspaces.switch.'+(i+1)),...Array.from({length:10},(_,i)=>'workspaces.move.'+(i+1)),...Array.from({length:10},(_,i)=>'workspaces.send.'+(i+1)),
        ...['left','right','up','down'].map(way=>'windows.swap.'+way)])
        assert.ok(state.actions.some(row => row.id === id), id);
    assert.equal(new Set(state.actions.map(row => row.id)).size, state.actions.length);
    for (const row of state.actions.filter(row => row.hidden || row.keys.some(key => key.includes('mouse:')))) assert.equal(row.editable, false);
    for (const id of ['shell.lock','shell.exit','shell.settings','shell.shortcuts']) assert.equal(state.actions.find(row => row.id === id).protected, true);
});
test('a protected remap to a keysym that does not exist still leaves the reserved keys bound', () => {
    const {output, state} = run(`require('bindings'); require('keybinding_preferences'); print(json.encode(registered()))`, '',
        {v:1, actions:{'shell.lock':{keys:['SUPER + Lcok']}, 'shell.exit':{keys:['SUPER + ALT + X']}}});
    assert.equal(state.error, null);
    const lock = state.actions.find(row => row.id === 'shell.lock');
    assert.deepEqual(lock.keys, ['SUPER + Lcok', 'SUPER + L']);
    assert.equal(lock.changed, true);
    const bound = output[0].filter(row => row.options.description === 'Shell: Lock').map(row => row.keys);
    assert.deepEqual(bound, ['SUPER + Lcok', 'SUPER + L']);
    assert.ok(state.actions.find(row => row.id === 'shell.exit').keys.length === 2);
});
test('custom entries copy only schema fields; unknown nested data cannot change the state\'s shape', () => {
    const raw = '{"v":1,"custom":[{"id":"custom.big","group":"Apps","label":"Big","keys":["SUPER + ALT + F1"],'
        + '"run":{"type":"command","command":"true","extra":{"n":3}},"weight":1e308,"nested":{"n":3},"list":[1,2]}]}';
    const {state, output} = run(`require('bindings'); require('keybinding_preferences'); print(json.encode(registered()))`, '', undefined, raw);
    assert.equal(state.error, null);
    assert.deepEqual(Object.keys(state.custom[0]).sort(), ['group', 'id', 'keys', 'label', 'run']);
    assert.deepEqual(state.custom[0].run, {type:'command', command:'true'});
    assert.ok(output[0].some(row => row.keys === 'SUPER + ALT + F1'));
});
test('numbers that overflow are rejected by the decoder, so the state file stays valid and defaults apply', () => {
    for (const number of ['1e999', '-1e999']) {
        const raw = `{"v":1,"custom":[{"id":"custom.big","group":"Apps","label":"Big","keys":["SUPER + ALT + F1"],`
            + `"run":{"type":"command","command":"true"},"weight":${number}}]}`;
        const {state, output} = run(`require('bindings'); require('keybinding_preferences'); print(json.encode(registered()))`, '', undefined, raw);
        assert.match(state.error, /invalid number/);
        assert.deepEqual(state.custom, []);
        assert.ok(output[0].some(row => row.keys === 'SUPER + B'));
    }
});
test('the state encoder writes non-finite numbers as null instead of invalid JSON', () => {
    const {output} = run(`local encoder=require('keybinding_json')
print(encoder.encode({a=math.huge,b=-math.huge,c=0/0,d=1.5}))`);
    assert.deepEqual(output[0], {a:null, b:null, c:null, d:1.5});
});
test('warm reloads reuse the verified directory without spawning subprocesses and skip identical rewrites', () => {
    const {output, leftovers} = run(`
local popen_calls, bind_calls = 0, 0
local real_popen, real_bind = io.popen, hl.bind
io.popen = function(...) popen_calls = popen_calls + 1; return real_popen(...) end
hl.bind = function(...) bind_calls = bind_calls + 1; return real_bind(...) end
local kp = require('keybinding_preferences')
local first_binds = bind_calls
local first_popens = popen_calls
local ws = require('workspace_state')
assert(ws.write(os.getenv('XDG_RUNTIME_DIR') .. '/cybexos/workspaces.json', {v = 1}))
local after_ws_popens = popen_calls
package.loaded.bindings = nil; package.loaded.keybinding_preferences = nil; package.loaded.workspace_state = nil
bind_calls = 0
require('keybinding_preferences')
print(json.encode({first_popens = first_popens, after_ws_popens = after_ws_popens,
  warm_popens = popen_calls, first_binds = first_binds, second_binds = bind_calls}))
`, '', {v: 1, actions: {'apps.browser': {keys: ['SUPER + ALT + B']}}});
    const stats = output[0];
    assert.equal(stats.first_popens, 1, 'cold boot prepares the runtime directory once');
    assert.equal(stats.after_ws_popens, 1, 'workspace_state shares the verified directory cache');
    assert.equal(stats.warm_popens, 1, 'warm reload spawns zero subprocesses');
    assert.equal(stats.first_binds, stats.second_binds, 'deferred install registers bindings once');
    assert.deepEqual(leftovers, []);
});
test('input.lua and looknfeel.lua share one shell.json read during a compositor reload', () => {
    const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'cybexos-shell-cache-'));
    try {
        fs.mkdirSync(path.join(temporary, '.config/cybexos'), {recursive: true});
        fs.writeFileSync(path.join(temporary, '.config/cybexos/shell.json'),
            JSON.stringify({scrollFactor: 1.5, glassEnabled: false, pointerHideTyping: true, pointerHideIdle: 10, reducedMotion: true}));
        const result = spawnSync(lua, ['-'], {
            input: `package.path = ${JSON.stringify(path.join(root, 'desktop/hypr/?.lua'))} .. ';' .. package.path
local opens = 0
local real_open = io.open
io.open = function(p, mode)
  if type(p) == 'string' and p:match('shell%.json$') then opens = opens + 1 end
  return real_open(p, mode)
end
local noop = function() end
hl = { config = noop, curve = noop, animation = noop, window_rule = noop, gesture = noop,
  get_config = function() return true end, get_monitors = function() return {} end,
  on = function() return { remove = noop } end,
  workspace_rule = function() return { set_enabled = noop } end,
  layer_rule = function() return { set_enabled = noop } end }
_G.__cybexos_shell_json_cache = {}
require('input')
require('looknfeel')
_G.__cybexos_shell_json_cache = nil
print(opens)`,
            encoding: 'utf8',
            env: {...process.env, HOME: temporary}
        });
        assert.equal(result.status, 0, result.stderr);
        assert.equal(result.stdout.trim(), '1', 'shell.json should be opened once across input.lua and looknfeel.lua');
    } finally {
        fs.rmSync(temporary, {recursive: true, force: true});
    }
});
test('deferred bindings still restore defaults when resolve throws, and deleted runtime dir self-heals', () => {
    const {output} = run(`
_G.__cybexos_defer_bindings_install = true
_G.__cybexos_bindings_installed = nil
local bindings_mod = require('bindings')
local helpers = require('keybinding_helpers')
local real_resolve = helpers.resolve
local failed_once = false
helpers.resolve = function(...)
  if not failed_once then failed_once = true; error('boom') end
  return real_resolve(...)
end
local ok = pcall(require, 'keybinding_preferences')
_G.__cybexos_defer_bindings_install = nil
if rawget(_G, '__cybexos_bindings_installed') ~= true then bindings_mod.install() end
local default_installed = rawget(_G, '__cybexos_bindings_installed') == true and #registered() > 0

-- Delete runtime directory and verify workspace_state self-heals on next write.
local ws = require('workspace_state')
local dir = os.getenv('XDG_RUNTIME_DIR') .. '/cybexos'
os.execute('rm -rf ' .. string.format('%q', dir))
local healed = assert(ws.write(dir .. '/workspaces.json', {v = 1}))
print(json.encode({ok = ok, default_installed = default_installed, healed = healed}))
`);
    assert.equal(output[0].ok, true);
    assert.equal(output[0].default_installed, true, 'vendor defaults must install even when resolve throws');
    assert.equal(output[0].healed, true, 'deleted runtime dir must self-heal on write');
});
