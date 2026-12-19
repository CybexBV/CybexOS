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
    for (const name of ['packageOf', 'queued', 'item', 'viaFlathubOnly', 'toggleInstall', 'toggleRemove']) {
        const one = source.match(new RegExp(`^    function ${name}\\(.*\\}$`, 'm'));
        vm.runInContext((one || source.match(new RegExp(`^    function ${name}\\([^]*?^    }`, 'm')))[0], context);
    }
    return context;
}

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

test("Software's chrome and states follow the shell's vocabulary", () => {
    // The same small header Close as Settings.
    const header = read('Software/HeaderBar.qml');
    assert.match(header, /SettingsUi\.SettingsAction \{\s*id: closeAction\s*objectName: "softwareClose"[\s\S]*?compact: true\s*glyph: "close"\s*text: I18n\.tr\("Close"\)\s*onTriggered: Software\.close\(\)/);
    // Keyboard rings only for keyboard modality, never a raw activeFocus border.
    for (const name of ['Software/HeaderBar.qml', 'Software/SoftwareButton.qml', 'Software/AppCard.qml',
        'Software/CategoryTile.qml', 'Software/CategoryPage.qml', 'Software/DefaultCard.qml',
        'Software/CollectionCard.qml', 'Software/InstalledPage.qml', 'Software/DefaultOption.qml',
        'Software/PickCard.qml', 'Software/HeroCarousel.qml', 'Software/ScreenshotTile.qml']) {
        const source = read(name);
        assert.doesNotMatch(source, /border\.width: (?:\w+\.)?activeFocus \? 2/, name);
        assert.doesNotMatch(source, /visible: root\.activeFocus/, name);
        assert.match(source, /Theme\.focusWidth\(/, name);
    }
    // The selected filter is the shared selected chip, not a solid pill.
    const category = read('Software/CategoryPage.qml');
    assert.match(category, /color: selected \? Theme\.selectedFill/);
    assert.match(category, /selected \? Theme\.selectedMark : Theme\.stroke/);
    // A featured app's icon is drawn once.
    assert.match(read('Software/PickCard.qml'), /id: icon\s*visible: root\.shot !== ""/);
    assert.match(read('Software/HeroCarousel.qml'), /AppIcon \{\s*visible: slide\.shot !== ""/);
    // Summaries get two lines in a grid row.
    for (const name of ['Software/AppRow.qml', 'Software/CategoryTile.qml'])
        assert.match(read(name), /wrapMode: Text\.Wrap\s*maximumLineCount: 2/, name);
});
