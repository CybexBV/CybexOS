const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { shellDir } = require('./shell.cjs');
const read = name => fs.readFileSync(path.join(shellDir, name), 'utf8');

test('a successful status containing a domain error still settles and publishes its snapshot', () => {
    const source = read('Common/JsonCommand.qml');
    const handler = source.match(/onCompleted: (\(code, body, diagnostics\) => \{[\s\S]*?)\n        }\n    }/)[1] + '\n}';
    const completions = [], failures = [];
    const root = {completed: value => completions.push(value), failed: value => failures.push(value)};
    const complete = vm.runInNewContext('(' + handler + ')', {root});
    complete(0, '{"state":"failed","error":"Review is stale","recoveryPending":true}', '');
    assert.equal(completions.length, 1);
    assert.equal(completions[0].recoveryPending, true);
    assert.equal(failures.length, 0);
    complete(1, '', '{"error":"Authentication cancelled"}');
    assert.deepEqual(failures, ['Authentication cancelled']);
});

test('a catalogue refresh drops satisfied requests and forgets checks from an older configuration', () => {
    const source = read('Common/Software.qml');
    const handler = source.match(/id: loader\s+onCompleted: (\(\) => \{[\s\S]*?)\n        }\n/)[1] + '\n}';
    const Helpers = require(path.join(shellDir, 'Common/SoftwareHelpers.js'));
    const root = {catalogue: {identity: 'old'}, checks: {gimp: {state: 'prebuilt'}}, loaded: false, loadError: '',
        queue: [{attribute: 'gimp', action: 'install'}, {attribute: 'krita', action: 'install'}]};
    // The handler reads loader.result: a `var` signal argument would carry
    // sequence-wrapped arrays.
    const loader = {result: null};
    const run = vm.runInNewContext('(' + handler + ')', {root, loader, Helpers, I18n: {tr: text => text}});
    const complete = value => { loader.result = value; run(); };
    complete({schema: 1, identity: 'new', desired: ['gimp'], apps: []});
    assert.equal(root.loaded, true);
    assert.deepEqual(Object.keys(root.checks), []);
    assert.deepEqual(Array.from(root.queue, row => row.attribute), ['krita']);
    complete({schema: 2});
    assert.match(root.loadError, /invalid catalogue/);
    assert.equal(root.catalogue.identity, 'new', 'an invalid answer keeps the last good catalogue');
});

// Software.qml's own queue functions, run as they are against a catalogue.
function softwareQueue(catalogue, extra = {}) {
    const source = read('Common/Software.qml');
    const Helpers = require(path.join(shellDir, 'Common/SoftwareHelpers.js'));
    const flathub = [];
    const context = Object.assign({
        Helpers, catalogue, queue: [], queueFrozen: false, flowError: '', localPhase: 'idle', queueState: {blocked: []},
        appsByAttribute: Helpers.index(catalogue.apps, 'attribute'), roleOptionsByAttribute: {}, flathubOn: true,
        requestCheck: () => {}, flathubMode: () => 'install', viaFlathub: () => false,
        installFlathub: (id, name) => flathub.push(['install', id, name]),
        removeFlathub: (id, name) => flathub.push(['remove', id, name]),
        flathub
    }, extra);
    vm.createContext(context);
    for (const name of ['packageOf', 'queued', 'item', 'viaFlathubOnly', 'toggleInstall', 'toggleRemove', 'before', 'installDefaults']) {
        const one = source.match(new RegExp(`^    function ${name}\\(.*\\}$`, 'm'));
        vm.runInContext((one || source.match(new RegExp(`^    function ${name}\\([^]*?^    }`, 'm')))[0], context);
    }
    return context;
}

test('Welcome batches both choices by source without submitting unrelated installs', () => {
    const {roles} = JSON.parse(read('../software/catalogue.json'));
    const pending = [], tasks = [], changes = [];
    const software = softwareQueue({apps: [], desired: []}, {
        loaded: true, flowActive: false, blockReason: '', flathubBusy: false, roleStates: {}, switchedFrom: {},
        DefaultApplications: {selectWhenInstalled: (role, desktop) => pending.push([role, desktop])},
        startFlathub: (action, ids) => tasks.push([action, ...ids]),
        install: () => changes.push(Array.from(software.queue, row => row.attribute))
    });
    function pick(role, id) {
        const option = roles.find(r => r.id === role).options.find(o => o.id === id);
        return {role, row: software.Helpers.roleOption(option, () => false, {flathubOn: true})};
    }
    const ardia = pick('browser', 'ardia'), bitwarden = pick('password', 'bitwarden');
    const zen = pick('browser', 'zen'), proton = pick('password', 'protonpass');
    software.queue = [{attribute: 'gimp', action: 'install'}];
    assert.equal(software.installDefaults([ardia, proton]), false);
    assert.deepEqual(software.queue, [{attribute: 'gimp', action: 'install'}]);
    assert.deepEqual([pending, tasks, changes], [[], [], []]);
    software.queue = [];
    assert.equal(software.installDefaults([ardia, bitwarden]), true);
    assert.deepEqual(changes, [['ardia', 'bitwarden-desktop']]);
    assert.deepEqual(pending.splice(0), [['browser', 'ardia.desktop'], ['password', 'bitwarden.desktop']]);
    software.queue = [];
    assert.equal(software.installDefaults([zen, proton]), true);
    assert.deepEqual(tasks, [['install', 'app.zen_browser.zen', 'me.proton.Pass']]);
    assert.deepEqual(pending.splice(0), [['browser', 'app.zen_browser.zen.desktop'], ['password', 'me.proton.Pass.desktop']]);
    software.flathubBusy = true;
    assert.equal(software.installDefaults([ardia, proton]), false);
    assert.deepEqual(pending, []);
    software.flathubBusy = false;
    assert.equal(software.installDefaults([ardia, proton]), true);
    assert.deepEqual(tasks[1], ['install', 'me.proton.Pass']);
    assert.deepEqual(changes[1], ['ardia']);
    assert.deepEqual(pending, [['browser', 'ardia.desktop'], ['password', 'me.proton.Pass.desktop']]);
});

test('changing the channel is one install and one removal in the same change', () => {
    const {roles} = JSON.parse(read('../software/catalogue.json'));
    const option = roles.find(r => r.id === 'browser').options.find(o => o.id === 'ardia');
    const pending = [];
    const software = softwareQueue({apps: [], desired: ['ardia', 'gimp']}, {
        loaded: true, flowActive: false, blockReason: '', flathubBusy: false, roleStates: {}, switchedFrom: {},
        DefaultApplications: {selectWhenInstalled: (role, desktop) => pending.push([role, desktop])}, install: () => {}
    });
    const row = software.Helpers.channelRow(software.Helpers.roleOption(option, () => true, {}), 'nightly', 'stable');
    assert.equal(software.installDefaults([{role: 'browser', row}]), true);
    assert.deepEqual(JSON.parse(JSON.stringify(software.Helpers.change(software.catalogue.desired, software.queue))),
        {packages: ['ardia-nightly', 'gimp'], previous: ['ardia', 'gimp']});
    assert.deepEqual(pending, [['browser', 'ardia.desktop']], 'both channels share the desktop entry');
});

test('a choice whose app waits for a restart is not dropped as abandoned', () => {
    const {roles} = JSON.parse(read('../software/catalogue.json'));
    const source = read('Common/Software.qml');
    const cancelled = [];
    const context = softwareQueue({apps: [], desired: []}, {
        roles, flowActive: false, blockReason: 'restart', roleEntryPresent: () => false,
        roleStates: {browser: {pending: 'ardia.desktop', effective: 'google-chrome.desktop', choices: []}},
        DefaultApplications: {cancel: role => cancelled.push(role)}
    });
    vm.runInContext(source.match(/^    function dropAbandoned\([^]*?^    }/m)[0], context);
    context.dropAbandoned();
    assert.deepEqual(cancelled, [], 'Arch Linux: the app is there after the restart');
    context.blockReason = '';
    context.queue = [{attribute: 'ardia-nightly', action: 'install'}];
    context.dropAbandoned();
    assert.deepEqual(cancelled, [], 'either channel on the list keeps the choice');
    context.queue = [];
    context.dropAbandoned();
    assert.deepEqual(cancelled, ['browser']);
});

test('on Arch Linux Software removes and installs mapped apps by their pacman package', () => {
    const zed = {id: 'zed', attribute: 'zed-editor', archPackage: 'zed', delivery: 'native', name: 'Zed',
        installed: true, owner: 'software', unavailable: ''};
    const office = {id: 'libreoffice', attribute: 'libreoffice', archPackage: 'libreoffice-fresh', delivery: 'native',
        name: 'LibreOffice', installed: false, unavailable: ''};
    const software = softwareQueue({desired: ['dbeaver', 'zed'], apps: [zed, office]});
    // Zed's Remove (AppPage, InstalledRow) names its attribute; the change takes zed out.
    software.toggleRemove('zed-editor');
    assert.deepEqual(JSON.parse(JSON.stringify(software.queue)),
        [{attribute: 'zed-editor', action: 'remove', id: 'zed', name: 'Zed', package: 'zed'}]);
    assert.equal(software.queued('zed-editor'), 'remove');
    assert.equal(software.queued('zed'), 'remove', 'an Arch search result for the same package');
    software.toggleInstall('libreoffice');
    const request = software.Helpers.change(software.catalogue.desired, software.queue);
    assert.deepEqual(JSON.parse(JSON.stringify(request)),
        {packages: ['dbeaver', 'libreoffice-fresh'], previous: ['dbeaver', 'zed']});
    // Pressing Remove again keeps Zed.
    software.toggleRemove('zed-editor');
    assert.deepEqual(Array.from(software.queue, row => row.attribute), ['libreoffice']);
});

test('on Arch Linux an app from Flathub installs and goes through Flathub, never the queue', () => {
    const vscode = {id: 'vscode', attribute: 'vscode', archPackage: null, delivery: 'flathub', name: 'Visual Studio Code',
        appstream: 'com.visualstudio.code', flathub: 'com.visualstudio.code', installed: false, unavailable: 'flathub'};
    let software = softwareQueue({desired: [], apps: [vscode]});
    software.toggleInstall('vscode');
    assert.deepEqual(software.queue, []);
    assert.deepEqual(software.flathub, [['install', 'com.visualstudio.code', 'Visual Studio Code']]);
    software = softwareQueue({desired: [], apps: [vscode]}, {flathubOn: false});
    software.toggleInstall('vscode');
    assert.deepEqual([software.queue, software.flathub], [[], []], 'Flathub off: nothing to do');
    software = softwareQueue({desired: [], apps: [vscode]}, {viaFlathub: () => true});
    software.toggleRemove('vscode');
    assert.deepEqual(software.queue, []);
    assert.deepEqual(software.flathub, [['remove', 'com.visualstudio.code', 'Visual Studio Code']]);
});

test('on NixOS Software queues exactly as before: the attribute is the package', () => {
    const gimp = {id: 'gimp', attribute: 'gimp', name: 'GIMP', installed: false, unavailable: ''};
    const software = softwareQueue({desired: ['git'], apps: [gimp]});
    software.toggleInstall('gimp');
    software.toggleRemove('git');
    assert.deepEqual(JSON.parse(JSON.stringify(software.queue)), [
        {attribute: 'gimp', action: 'install', id: 'gimp', name: 'GIMP'},
        {attribute: 'git', action: 'remove', id: '', name: 'git'}]);
    assert.deepEqual(JSON.parse(JSON.stringify(software.Helpers.change(software.catalogue.desired, software.queue))),
        {packages: ['gimp'], previous: ['git']});
    assert.deepEqual(software.flathub, []);
    // Once checked, neither another click nor a direct request may
    // change what will be installed or removed.
    software.queueFrozen = true;
    software.toggleInstall('gimp');
    software.toggleRemove('git');
    assert.deepEqual(Array.from(software.queue, row => row.action), ['install', 'remove']);
    for (const queued of [() => '', () => 'install']) {
        assert.equal(appAction(gimp, {queued}).enabled, true);
        assert.equal(appAction(gimp, {queued, queueFrozen: true}).enabled, false);
    }
});

// AppAction.qml's own bindings (its readonly properties, text and enabled),
// evaluated in order against a stand-in Software.
function appAction(app, software = {}, extra = {}) {
    const source = read('Software/AppAction.qml');
    const Helpers = require(path.join(shellDir, 'Common/SoftwareHelpers.js'));
    const context = Object.assign({
        Helpers, app, OsBase: {arch: true},
        I18n: {tr: text => text, format: (text, args) => text.replace(/%(\d)/g, (_, n) => args[n - 1])},
        Software: Object.assign({
            previewed: false, loaded: true, checks: {}, queue: [], queueFrozen: false, phase: 'idle', blockReason: '',
            flowChange: {installs: [], removals: []}, flathubBusy: false, flathub: {proprietary: false},
            queued: () => '', flathubMode: () => 'install', viaFlathub: () => false, canOpenApp: () => true
        }, software)
    }, extra);
    vm.createContext(context);
    const bindings = [...source.matchAll(/^    (?:readonly property \w+ (\w+)|(text|enabled)): ([^]*?)(?=\n    \S)/gm)];
    assert.ok(bindings.some(binding => binding[1] === 'inFlight') && bindings.some(binding => binding[2] === 'text'));
    for (const [, name, plain, expression] of bindings)
        context[name || plain] = vm.runInContext('(' + expression + ')', context);
    return context;
}

test('an Arch app in flight reads as installing by its attribute, live and after a shell restart', () => {
    const Helpers = require(path.join(shellDir, 'Common/SoftwareHelpers.js'));
    const office = {id: 'libreoffice', attribute: 'libreoffice', archPackage: 'libreoffice-fresh', delivery: 'native',
        name: 'LibreOffice', installed: false, unavailable: ''};
    // Live: Software.flowChange comes from the queue's items, by attribute.
    const live = {installs: ['libreoffice'], removals: []};
    assert.equal(appAction(office, {phase: 'preparing', flowChange: live}).text, 'Installing…');
    assert.equal(appAction(office, {phase: 'ready', flowChange: live}).text, 'Ready to install');
    // After a shell restart: read back from the deployment's pacman packages.
    const adopted = Helpers.changed({software: {packages: ['dbeaver', 'libreoffice-fresh'], previous: ['dbeaver']}}, [office]);
    const action = appAction(office, {phase: 'installing', flowChange: adopted});
    assert.equal(action.inFlight, true);
    assert.equal(action.text, 'Installing…');
    assert.equal(appAction(office, {phase: 'preparing', flowChange: {installs: ['libreoffice-fresh'], removals: []}}).inFlight,
        false, 'flowChange names attributes, never pacman packages');
    assert.equal(appAction(office).text, 'Add', 'nothing in flight');
    // NixOS: the attribute is the package, as before.
    const gimp = {id: 'gimp', attribute: 'gimp', name: 'GIMP', installed: false, unavailable: ''};
    const nixos = {OsBase: {arch: false}};
    assert.equal(appAction(gimp, {phase: 'preparing', flowChange: {installs: ['gimp'], removals: []}}, nixos).text,
        'Installing…');
    assert.equal(appAction(gimp, {}, nixos).text, 'Add');
    assert.equal(appAction(gimp, {queued: () => 'install'}, nixos).text, 'Added');
});

test('an Arch app from Flathub that cannot install here reads Unavailable, never Add', () => {
    const vscode = {id: 'vscode', attribute: 'vscode', archPackage: null, delivery: 'flathub', name: 'Visual Studio Code',
        appstream: 'com.visualstudio.code', flathub: 'com.visualstudio.code', installed: false, unavailable: 'flathub'};
    for (const state of ['off', 'unfree', 'unsupported']) {
        const action = appAction(vscode, {flathubMode: () => state});
        assert.equal(action.archFlathub, true, state);
        assert.deepEqual([action.mode, action.text, action.enabled, action.adds, action.installsNow],
            ['unavailable', 'Unavailable', false, false, false], state);
    }
    const install = appAction(vscode);
    assert.deepEqual([install.mode, install.text, install.enabled], ['install', 'Install', true]);
    assert.deepEqual([appAction(vscode, {flathubMode: () => 'open'}).text, appAction(vscode, {flathubMode: () => 'installing'}).text],
        ['Open', 'Installing…']);
    assert.equal(appAction(vscode, {flathubBusy: true}).enabled, false, 'another Flathub change is running');
});

test('an Arch app from Flathub is judged by its licence and build, as Flathub\'s worker judges it', () => {
    const Helpers = require(path.join(shellDir, 'Common/SoftwareHelpers.js'));
    const status = {enabled: true, available: true};
    // Software.flathubMode as Software.qml calls it: the real helper, with
    // nothing installed or changing.
    const real = (proprietary, value = status) => ({flathub: {proprietary},
        flathubMode: entry => Helpers.flathubMode(entry, null, null, value)});
    const spotify = {id: 'spotify', attribute: 'spotify', archPackage: null, delivery: 'flathub', name: 'Spotify',
        appstream: 'com.spotify.Client', flathub: 'com.spotify.Client', free: false, installed: false,
        unavailable: 'flathub'};
    const plain = entry => JSON.parse(JSON.stringify(entry));
    // Proprietary apps turned off: Unavailable, never an Install that flathub.py refuses.
    const off = appAction(spotify, real(false));
    assert.deepEqual(plain(off.flathubEntry),
        {id: 'com.spotify.Client', name: 'Spotify', free: false, supported: true, unavailable: 'unfree'});
    assert.equal(Helpers.flathubMode(off.flathubEntry, null, null, status), 'unfree');
    assert.deepEqual([off.flathubState, off.mode, off.text, off.enabled, off.adds, off.installsNow],
        ['unfree', 'unavailable', 'Unavailable', false, false, false]);
    // Proprietary apps allowed: Install, from Flathub, at once.
    const on = appAction(spotify, real(true));
    assert.equal(plain(on.flathubEntry).unavailable, '');
    assert.deepEqual([on.flathubState, on.mode, on.text, on.enabled], ['install', 'install', 'Install', true]);
    // A free app installs whatever the setting; Software's own queue marker is not Flathub's.
    const flatseal = Object.assign({}, spotify, {id: 'flatseal', attribute: 'flatseal', name: 'Flatseal',
        appstream: 'com.github.tchx84.Flatseal', flathub: 'com.github.tchx84.Flatseal', free: true});
    assert.deepEqual(plain(appAction(flatseal, real(false)).flathubEntry),
        {id: 'com.github.tchx84.Flatseal', name: 'Flatseal', free: true, supported: true, unavailable: ''});
    assert.equal(appAction(flatseal, real(false)).text, 'Install');
    // No build for this computer: unsupported, Unavailable.
    for (const app of [Object.assign({}, flatseal, {supported: false}), Object.assign({}, flatseal, {unavailable: 'unsupported'})]) {
        const action = appAction(app, real(true));
        assert.equal(plain(action.flathubEntry).supported, false);
        assert.equal(Helpers.flathubMode(action.flathubEntry, null, null, status), 'unsupported');
        assert.deepEqual([action.flathubState, action.text, action.enabled], ['unsupported', 'Unavailable', false]);
    }
    // The catalogue's own "unfree" holds even with proprietary apps allowed.
    const listed = appAction(Object.assign({}, flatseal, {unavailable: 'unfree'}), real(true));
    assert.deepEqual([listed.flathubState, listed.text], ['unfree', 'Unavailable']);
    // Flathub turned off still reads off first.
    assert.equal(appAction(spotify, real(true, {enabled: false, available: true})).flathubState, 'off');
    // Installed from Flathub: Open, whatever the licence.
    const opened = appAction(spotify, {flathub: {proprietary: false},
        flathubMode: entry => Helpers.flathubMode(entry, {id: entry.id, installation: 'user'}, null, status)});
    assert.deepEqual([opened.mode, opened.text, opened.enabled], ['open', 'Open', true]);
    // NixOS: no Flathub entry; a proprietary app reads as it always has.
    const nixos = {OsBase: {arch: false}};
    const vscode = {id: 'vscode', attribute: 'vscode', name: 'Visual Studio Code', appstream: 'com.visualstudio.code',
        free: false, installed: false, unavailable: ''};
    for (const proprietary of [false, true]) {
        const action = appAction(vscode, real(proprietary), nixos);
        assert.deepEqual([action.flathubEntry, action.flathubState, action.text], [null, 'none', 'Add']);
    }
    assert.equal(appAction(Object.assign({}, vscode, {unavailable: 'unfree'}), real(false), nixos).text, 'Unavailable');
});

test('an Arch catalogue refresh keeps Flathub apps off the queue and prunes by pacman package', () => {
    const source = read('Common/Software.qml');
    const handler = source.match(/id: loader\s+onCompleted: (\(\) => \{[\s\S]*?)\n        }\n/)[1] + '\n}';
    const Helpers = require(path.join(shellDir, 'Common/SoftwareHelpers.js'));
    const root = {catalogue: {identity: 'old'}, checks: {}, loaded: false, loadError: '', previewed: false,
        queue: [{attribute: 'vscode', action: 'install'}, {attribute: 'zed-editor', action: 'install', package: 'zed'},
            {attribute: 'zed-editor', action: 'remove', package: 'zed'}, {attribute: 'libreoffice', action: 'install',
                package: 'libreoffice-fresh'}]};
    const loader = {result: null};
    const run = vm.runInNewContext('(' + handler + ')', {root, loader, Helpers, I18n: {tr: text => text}});
    loader.result = {schema: 1, identity: 'new', desired: ['zed'], apps: [
        {id: 'vscode', attribute: 'vscode', archPackage: null, delivery: 'flathub', installed: false, unavailable: ''},
        {id: 'zed', attribute: 'zed-editor', archPackage: 'zed', delivery: 'native', installed: true, unavailable: ''},
        {id: 'libreoffice', attribute: 'libreoffice', archPackage: 'libreoffice-fresh', delivery: 'native', installed: false,
            unavailable: ''}]};
    run();
    assert.equal(root.catalogue.apps[0].unavailable, 'flathub');
    assert.deepEqual(Array.from(root.queue, row => [row.attribute, row.action]),
        [['zed-editor', 'remove'], ['libreoffice', 'install']]);
});

test('cleanup preference drafts retain their original policy until explicitly discarded', () => {
    // The draft outlives the Recovery points tab (RetentionDraft), so the
    // header's Changes review sees it too.
    const source = read('Settings/RetentionDraft.qml');
    const root = {policyBaseline:{automatic:false, keepConfirmed:5, keepDays:30}, draft:{automatic:true, keepConfirmed:5, keepDays:30},
        status:{policy:{automatic:false, keepConfirmed:10, keepDays:60}}};
    root.configuredPolicy = root.status.policy;
    vm.createContext(root);
    for (const name of ['same', 'discard', 'edit'])
        vm.runInContext(source.match(new RegExp(`^    function ${name}\\([^]*?^    }`, 'm'))[0], root);
    assert.equal(root.same(root.policyBaseline, root.status.policy), false);
    root.edit({keepDays:90});
    assert.equal(root.policyBaseline.keepDays, 30);
    root.discard();
    assert.equal(root.draft.keepConfirmed, 10);
    assert.equal(root.same(root.draft, root.policyBaseline), true);
});

test("Software controls use keyboard focus rings", () => {
    // Keyboard rings only for keyboard modality, never a raw activeFocus border.
    // The header, the buttons, the tabs and the rows wear the shared pieces' own.
    for (const name of ['Software/StoreCard.qml', 'Software/CategoryTile.qml', 'Software/DefaultCard.qml',
        'Software/DefaultOption.qml', 'Software/HeroCarousel.qml', 'Software/ScreenshotTile.qml',
        'Popovers/PanelButton.qml', 'Popovers/SegmentedChoice.qml', 'Popovers/Drawer/DrawerIconButton.qml', 'Panes/PaneRow.qml']) {
        const source = read(name);
        assert.doesNotMatch(source, /border\.width: (?:\w+\.)?activeFocus \? 2/, name);
        assert.doesNotMatch(source, /visible: root\.activeFocus/, name);
        assert.match(source, /Theme\.focusWidth\(/, name);
    }
});

test('what is added is called ready to use only once every app was checked', () => {
    const source = read('Software/QueueBar.qml');
    const Helpers = require(path.join(shellDir, 'Common/SoftwareHelpers.js'));
    const detail = (checks, apps = ['gimp', 'krita']) => {
        const queue = apps.map(name => ({attribute: name, action: 'install', name}));
        const byAttribute = {gimp: {downloadBytes: 180e6}, krita: {downloadBytes: 400e6}, discord: {downloadBytes: 0, free: false}};
        const context = vm.createContext({Helpers, phase: 'idle', blocked: '', installs: queue, Software: {flowError: ''},
            queueState: Helpers.queueState(queue, byAttribute, checks),
            I18n: {tr: text => text, format: (text, args) => text.replace(/%(\d)/g, (_, n) => args[n - 1])}});
        vm.runInContext(source.match(/^    function detail\([^]*?^    }/m)[0], context);
        return vm.runInContext('detail()', context);
    };
    const ready = bytes => ({state: 'prebuilt', downloadBytes: bytes});
    assert.equal(detail({gimp: ready(182e6)}), "About 582 MB. Checking that it's ready to use…");
    assert.equal(detail({gimp: ready(182e6), krita: ready(400e6)}), '582 MB, ready to use. Keep looking around.');
    assert.equal(detail({gimp: ready(0)}, ['gimp']), 'Nothing to download, ready to use. Keep looking around.');
    assert.equal(detail({discord: Object.assign(ready(0), {vendor: true})}, ['discord']), 'Comes straight from the maker. Keep looking around.');
    assert.match(detail({gimp: ready(182e6), krita: {state: 'compiles'}}), /can't be installed yet/);
});
