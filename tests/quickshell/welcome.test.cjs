const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const {load, shellDir} = require('./shell.cjs');
const W = load('WelcomeHelpers.js');
test('state validates, round trips, and protects malformed or future documents', () => {
    const state = W.visit(W.initial('1.0.0-beta.3'), 'shortcuts');
    state.checklist.backup = 'later';
    assert.deepEqual(W.parse(W.serialize(state)).value, state);
    for (const raw of ['', 'null', '[]', '{}', '{', ' '.repeat(65537)])
        assert.equal(W.parse(raw).error, 'invalid');
    for (const patch of [{v: 2}, {step: 'missing'}, {status: 'finished'}, {seen: ['hello', 'hello']},
        {seen: ['unknown']}, {step: 'keys'},
        {checklist: {backup: 'done'}}, {notified: 1}, {future: true}]) {
        const value = Object.assign({}, state, patch);
        assert.equal(W.validate(value), false, JSON.stringify(patch));
        assert.throws(() => W.serialize(value));
    }
});
test('dismissal resumes progress, completion starts at hello, explicit steps take precedence', () => {
    const saved = {...W.visit(W.initial(), 'wallpaper'), status: 'dismissed'};
    assert.equal(W.resume(saved, '').step, 'wallpaper');
    assert.equal(W.resume({...saved, status: 'completed'}, '').step, 'hello');
    assert.equal(W.resume({...saved, status: 'completed'}, 'shortcuts').step, 'shortcuts');
    assert.equal(W.resume(saved, 'bad'), null);
    assert.equal(saved.status, 'dismissed', 'reducers never mutate saved state');
    assert.deepEqual(W.STEPS, ['hello', 'apps', 'connect', 'wallpaper', 'style', 'shortcuts', 'finish']);
    assert.deepEqual(W.MIDDLE, W.STEPS.slice(1, -1));
});
test('Connect follows Apps only when there is something to connect', () => {
    const full = W.steps(true), bare = W.steps(false);
    assert.deepEqual(full, W.STEPS);
    assert.deepEqual(bare, ['hello', 'apps', 'wallpaper', 'style', 'shortcuts', 'finish']);
    assert.equal(W.neighbour(full, 'hello', 1), 'apps');
    assert.equal(W.neighbour(full, 'apps', 1), 'connect');
    assert.equal(W.neighbour(full, 'connect', 1), 'wallpaper');
    assert.equal(W.neighbour(full, 'wallpaper', -1), 'connect');
    assert.equal(W.neighbour(bare, 'hello', 1), 'apps');
    assert.equal(W.neighbour(bare, 'apps', 1), 'wallpaper');
    assert.equal(W.neighbour(bare, 'wallpaper', -1), 'apps');
    // A saved Connect step on a computer without it moves to its neighbours.
    assert.equal(W.neighbour(bare, 'connect', 1), 'wallpaper');
    assert.equal(W.neighbour(bare, 'connect', -1), 'apps');
    assert.equal(W.neighbour(full, 'finish', 1), 'finish');
    assert.equal(W.neighbour(full, 'hello', -1), 'hello');
    const saved = W.visit(W.initial(), 'connect');
    assert.deepEqual(W.parse(W.serialize(saved)).value.seen, ['connect']);
});
test('Hyprland openwindow data names the window class even when the title has commas', () => {
    assert.deepEqual(W.openedWindow('55d1c0a0,2,1Password,Lock Screen, 1Password'),
        {address: '55d1c0a0', windowClass: '1Password'});
    assert.equal(W.openedWindow('55d1c0a0'), null);
    assert.equal(W.openedWindow(undefined), null);
});
test('1Password is known by its desktop entry id from 8.12.42 on, and before', () => {
    assert.equal(W.isPassword('com.onepassword.OnePassword'), true);
    assert.equal(W.isPassword('1password'), true);
    assert.equal(W.isPassword('1password-beta'), false);
    assert.equal(W.isPassword(undefined), false);
});
test('a sign-in owns every window it opens; 1Password and Chrome only their own', () => {
    assert.deepEqual(W.connectWindow('a1,1,kitty,claude auth login', 'sign-in'), {address: 'a1', action: 'sign-in'});
    assert.deepEqual(W.connectWindow('b2,1,google-chrome,Claude', 'sign-in'), {address: 'b2', action: 'sign-in'});
    assert.deepEqual(W.connectWindow('c3,1,1Password,Lock Screen, 1Password', 'password'), {address: 'c3', action: 'password'});
    assert.deepEqual(W.connectWindow('c4,1,1password,1Password', 'password'), {address: 'c4', action: 'password'});
    assert.deepEqual(W.connectWindow('c5,1,com.onepassword.OnePassword,1Password', 'password'), {address: 'c5', action: 'password'});
    for (const [manager, app] of [['bitwarden', 'com.bitwarden.desktop'], ['keepassxc', 'org.keepassxc.KeePassXC'], ['protonpass', 'me.proton.Pass']]) {
        assert.deepEqual(W.connectWindow('c6,1,' + app + ',Vault', 'password', manager), {address: 'c6', action: 'password'});
        assert.equal(W.connectWindow('c7,1,1Password,Vault', 'password', manager), null);
    }
    assert.deepEqual(W.connectWindow('g1,1,google-chrome,Settings - Google Chrome', 'google'), {address: 'g1', action: 'google'});
    assert.deepEqual(W.connectWindow('g2,1,Google-chrome,Settings - Google Chrome', 'google'), {address: 'g2', action: 'google'});
    assert.equal(W.connectWindow('d4,1,thunderbird,Inbox', 'password'), null, 'mail opened for a code stays');
    assert.equal(W.connectWindow('d5,1,com.onepassword.OnePassword.Helper,1Password', 'password'), null);
    assert.equal(W.connectWindow('d6,1,1password,1Password', 'google'), null, '1Password asked to fill in stays');
    assert.equal(W.connectWindow('d7,1,google-chrome,New Tab', 'password'), null);
    assert.equal(W.connectWindow('e5,1,1Password,1Password', ''), null, 'not while the guide shows');
    assert.equal(W.connectWindow('e6,1,google-chrome,New Tab', ''), null, 'not while the guide shows');
    assert.equal(W.connectWindow('f6', 'sign-in'), null);
});
test('leaving closes the Connect windows, but not a sign-in still waiting', () => {
    const windows = [{address: 'c3', action: 'password'}, {address: 'g1', action: 'google'},
        {address: 'a1', action: 'sign-in'}, {address: 'b2', action: 'sign-in'}];
    assert.deepEqual(W.windowsToClose(windows, false), ['c3', 'g1', 'a1', 'b2']);
    assert.deepEqual(W.windowsToClose(windows, true), ['c3', 'g1']);
    assert.deepEqual(W.windowsToClose(undefined, false), []);
});
test('resuming from 1Password or Chrome closes their windows, not a sign-in\'s', () => {
    const windows = [{address: 'c3', action: 'password'}, {address: 'a1', action: 'sign-in'},
        {address: 'c4', action: 'password'}, {address: 'g1', action: 'google'}];
    assert.deepEqual(W.appWindows(windows), ['c3', 'c4', 'g1']);
    assert.deepEqual(W.appWindows(undefined), []);
});
test('Chrome\'s Local State names the signed-in Google account, and tolerates a missing or partial file', () => {
    const state = (cache, last) => JSON.stringify({profile: Object.assign({info_cache: cache}, last ? {last_used: last} : {})});
    assert.deepEqual(W.chromeAccount(state({Default: {gaia_id: '1234', user_name: 'ada@example.com'}})),
        {account: 'ada@example.com'});
    assert.deepEqual(W.chromeAccount(state({Default: {gaia_id: '1234', user_name: ''}})), {account: ''},
        'an account id alone is signed in');
    assert.deepEqual(W.chromeAccount(state({Default: {gaia_id: '', user_name: 'ada@example.com'}})),
        {account: 'ada@example.com'});
    // The profile used last comes first; a signed-out one is passed over.
    const two = {Default: {gaia_id: '1', user_name: 'home@example.com'}, 'Profile 1': {gaia_id: '2', user_name: 'work@example.com'}};
    assert.deepEqual(W.chromeAccount(state(two, 'Profile 1')), {account: 'work@example.com'});
    assert.deepEqual(W.chromeAccount(state(two, 'Gone')), {account: 'home@example.com'});
    assert.deepEqual(W.chromeAccount(state({Default: {gaia_id: '', user_name: ''},
        'Profile 1': {gaia_id: '2', user_name: 'work@example.com'}}, 'Default')), {account: 'work@example.com'});
    for (const text of ['', '{', 'null', '[]', '{}', '{"profile": null}', '{"profile": {"info_cache": []}}',
        '{"profile": {"info_cache": {"Default": null}}}', state({Default: {gaia_id: ' ', user_name: ''}}),
        state({Default: {gaia_id: 12, user_name: true}}), state({Default: {name: 'Person 1'}}), undefined])
        assert.equal(W.chromeAccount(text), null, String(text));
});
test('checklist derives actual readiness independently of Later or opening Settings', () => {
    const facts = {reader: false, backupKnown: false, accountsKnown: false};
    let rows = W.checklist(facts, {backup: 'later'});
    assert.equal(rows.find(row => row.id === 'backup').later, true);
    assert.equal(rows.some(row => row.id === 'assistant'), false, 'the assistant has its own step');
    assert.equal(rows.some(row => row.id === 'fingerprint'), false);
    assert.equal(rows.find(row => row.id === 'webapps').done, null);
    assert.equal(rows.find(row => row.id === 'backup').done, null);
    rows = W.checklist({...facts, reader: true, fingerprint: true, backupKnown: true, backup: true,
        accountsKnown: true, accounts: true}, {});
    assert.ok(rows.filter(row => !['webapps', 'security'].includes(row.id)).every(row => row.done));
});
test('guide wiring stays out of safe mode and exposes its stable IPC and launcher routes', () => {
    const read = name => fs.readFileSync(path.join(shellDir, name), 'utf8');
    assert.doesNotMatch(read('safe-mode/shell.qml'), /Welcome|welcome/);
    assert.match(read('shell.qml'), /WelcomeWindow \{\}/);
    assert.match(read('shell.qml'), /target: "welcome"/);
    assert.match(read('shell.qml'), /onFrameSwapped/);
    const action = load('LauncherProviders.js').BUILTIN_ACTIONS.find(action => action.id === 'welcome');
    assert.ok(action);
    const run = read('Common/LauncherProviders.qml').match(/^    function runAction\([^]*?^    }/m)[0];
    const events = [];
    const context = vm.createContext({root: {resetPending() {}}, Launcher: {close() { events.push('close'); }},
        Qt: {callLater(fn) { events.push('queued'); fn(); }}, Welcome: {show(step) { events.push(['show', step]); }}});
    vm.runInContext(run.replace(': void', ''), context);
    context.runAction(action);
    assert.deepEqual(events, ['close', 'queued', ['show', '']]);
});
test('FileView writes coalesce changes, protect unreadable data and retry identical failures', () => {
    const qml = fs.readFileSync(path.join(shellDir, 'Common/Welcome.qml'), 'utf8');
    const context = vm.createContext({Helpers: W, loaded: true, protectedFile: false, writeInFlight: false,
        resetPending: false, directoryReady: true, document: W.initial(), persistedText: '', storeText: '',
        writeSnapshot: '', makeDirectory: {}, FileViewError: {FileNotFound: 2}, error: '',
        I18n: {tr: value => value}, saveTimer: {restart() {}}, resetRequest: {}, console});
    let pending;
    const writes = [];
    context.store = {setText(text) { if (text === context.storeText) return; writes.push(text); pending = text; }};
    for (const name of ['saveNow', 'settled', 'loadFailed']) {
        const match = qml.match(new RegExp('^    function ' + name + '\\([^]*?^    }', 'm'));
        assert.ok(match, name); vm.runInContext(match[0], context);
    }
    context.root = context; context.maybeOpen = () => {};
    context.saveNow(); assert.equal(writes.length, 1);
    context.document = W.visit(context.document, 'shortcuts'); context.saveNow();
    assert.equal(writes.length, 1, 'one in-flight write at a time');
    context.settled(true); context.saveNow(); assert.equal(W.parse(pending).value.step, 'shortcuts');
    context.settled(false); context.saveNow();
    assert.equal(writes.length, 3); assert.ok(writes[2].endsWith('\n\n'), 'same bytes are retried with a newline');
    context.settled(true); context.loadFailed(3); context.document = W.visit(context.document, 'finish'); context.saveNow();
    assert.equal(writes.length, 3, 'unreadable data closes every write path');
});
