// The installer says where things stand in words and OS icons, with no
// assistant character (installer/kiosk/README.md): no pictures of one, no
// component or Store property that draws or poses one, and the screens that
// once showed it now show their state (installer/kiosk/tests/interaction.rs
// drives them).
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '../..');
const kiosk = path.join(root, 'installer/kiosk');
const read = relative => fs.readFileSync(path.join(root, relative), 'utf8');

function files(dir, keep) {
    const out = [];
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
        const full = path.join(dir, entry.name);
        if (entry.isDirectory()) {
            if (entry.name !== 'target' && entry.name !== 'assets') out.push(...files(full, keep));
        } else if (keep(entry.name)) {
            out.push(full);
        }
    }
    return out;
}

test('the installer and the terminal greeting show no assistant character', () => {
    assert.ok(!fs.existsSync(path.join(kiosk, 'assets/wiz')), 'installer/kiosk/assets/wiz is back');
    const sources = files(kiosk, name => /\.(rs|slint|md|toml)$/.test(name))
        .concat(['installer/cybexos-install', 'installer/cybexos-installerd', 'installer/ui-reference/index.html',
            'desktop/defaults/fish-config.fish', 'desktop/defaults/fastfetch.jsonc', 'desktop/plymouth/cybexos.script']
            .map(relative => path.join(root, relative)));
    assert.ok(sources.length > 30, sources.length);
    const found = [];
    for (const file of sources) {
        fs.readFileSync(file, 'utf8').split('\n').forEach((line, index) => {
            if (/\bWh?iz\b|wiz[-_]art|\b(?:check|install|stop)[-_]pose\b/i.test(line))
                found.push(`${path.relative(root, file)}:${index + 1}: ${line.trim()}`);
        });
    }
    assert.deepEqual(found, []);
});

test('the screens that showed him say where things stand instead', () => {
    const welcome = read('installer/kiosk/ui/screens/welcome.slint');
    assert.match(welcome, /Status \{\s+state: Store\.check-state;\s+text: Store\.check-summary;/);
    const installing = read('installer/kiosk/ui/screens/installing.slint');
    assert.match(installing, /Status \{\s+state: Store\.install-waiting \? 3 : 1;/);
    const outcomes = read('installer/kiosk/ui/screens/outcomes.slint');
    // Done, stopped and failed, each with its badge.
    assert.equal([...outcomes.matchAll(/^\s+Badge \{$/gm)].length, 3);
    assert.match(outcomes, /icon: Icons\.tabler\(Store\.stop-icon\);/);
    // The Software step keeps its heading and cards and gains nothing in his place.
    assert.doesNotMatch(read('installer/kiosk/ui/screens/software.slint'), /Badge|Status \{/);
});
