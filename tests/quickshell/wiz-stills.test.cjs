// Whiz's still pictures, assets/wiz/<pose>.svg (docs/branding.md): the
// desktop package renders them with librsvg for the terminal and the
// assistant's notifications (nix/packages/desktop.nix). librsvg cuts off the
// glow of a turned shape, so no glowing shape in a still may be turned.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {shellDir, load} = require('./shell.cjs');

const W = load('WizRig.js');
const root = path.resolve(shellDir, '../..');
const stillsDir = path.join(root, 'assets/wiz');
const stills = W.STATES.filter(state => state !== 'carried');

function multiply(m, n) {
    return [m[0] * n[0] + m[2] * n[1], m[1] * n[0] + m[3] * n[1], m[0] * n[2] + m[2] * n[3],
        m[1] * n[2] + m[3] * n[3], m[0] * n[4] + m[2] * n[5] + m[4], m[1] * n[4] + m[3] * n[5] + m[5]];
}
// An SVG transform attribute as a matrix.
function matrix(attribute) {
    let m = [1, 0, 0, 1, 0, 0];
    for (const [, kind, args] of attribute.matchAll(/(\w+)\(([^)]*)\)/g)) {
        const v = args.trim().split(/[\s,]+/).map(Number);
        let n;
        if (kind === 'translate') n = [1, 0, 0, 1, v[0], v[1] || 0];
        else if (kind === 'scale') n = [v[0], 0, 0, v.length > 1 ? v[1] : v[0], 0, 0];
        else if (kind === 'matrix') n = v;
        else if (kind === 'rotate') {
            const a = v[0] * Math.PI / 180, cos = Math.cos(a), sin = Math.sin(a), x = v[1] || 0, y = v[2] || 0;
            n = [cos, sin, -sin, cos, x - cos * x + sin * y, y - sin * x - cos * y];
        } else throw new Error(`unknown transform ${kind}`);
        m = multiply(m, n);
    }
    return m;
}
// Each filtered path and the matrix it is drawn with.
function filtered(svg) {
    const stack = [[1, 0, 0, 1, 0, 0]], found = [];
    for (const [tag] of svg.matchAll(/<\/?g[^>]*>|<path[^>]*>/g)) {
        if (tag.startsWith('</g')) stack.pop();
        else if (tag.startsWith('<g')) {
            const t = tag.match(/transform="([^"]*)"/);
            stack.push(t ? multiply(stack[stack.length - 1], matrix(t[1])) : stack[stack.length - 1]);
        } else if (tag.includes('filter="url(')) found.push({tag, m: stack[stack.length - 1]});
    }
    return found;
}

test('no glowing shape in a still is turned, so librsvg draws its whole glow', () => {
    for (const state of stills) {
        const svg = fs.readFileSync(path.join(stillsDir, `${state}.svg`), 'utf8');
        const glows = filtered(svg);
        assert.ok(glows.length > 0, `${state} has his glowing eyes`);
        for (const {tag, m} of glows)
            assert.ok(Math.abs(m[1]) < 2e-3 && Math.abs(m[2]) < 2e-3, `${state}: ${tag.slice(0, 60)} is turned`);
    }
    // The sparkles of a finished turn are turned in the rig, and come out upright
    // at the same place.
    const ops = W.stillOps('finished').filter(op => op.layer === 'sparkle');
    assert.ok(ops.length >= 3);
    const svg = W.stillSVG('finished');
    for (const [x, y] of W.LAYOUT.sparks.map(spark => [spark[0], spark[1]]).slice(0, 3)) {
        const near = filtered(svg).some(({tag, m}) => {
            const d = tag.match(/d="M([-\d.]+) ([-\d.]+)/);
            const px = m[0] * Number(d[1]) + m[2] * Number(d[2]) + m[4], py = m[1] * Number(d[1]) + m[3] * Number(d[2]) + m[5];
            return Math.hypot(px - x, py - y) < 7;
        });
        assert.ok(near, `a sparkle near ${x}, ${y}`);
    }
});

test('the desktop package renders stills that exist', () => {
    const nix = fs.readFileSync(path.join(root, 'nix/packages/desktop.nix'), 'utf8');
    const used = [...nix.matchAll(/assets\/wiz\/([a-z-]+)\.svg/g)].map(match => match[1]);
    const loop = nix.match(/for pose in ([a-z -]+); do/);
    assert.ok(loop, 'the notification poses');
    const all = used.filter(name => name !== '$pose').concat(loop[1].trim().split(/\s+/));
    assert.ok(all.includes('idle') && all.includes('finished') && all.includes('needs-input') && all.includes('sorry'), all.join(' '));
    for (const name of all)
        assert.ok(fs.existsSync(path.join(stillsDir, `${name}.svg`)), `assets/wiz/${name}.svg`);
});

// Every path of `svg` drawn with `stroke`, its points carried through the
// groups around it: [x, y] per point, and the line's width.
function stroked(svg, stroke) {
    const stack = [[1, 0, 0, 1, 0, 0]], found = [];
    for (const [tag] of svg.matchAll(/<\/?g[^>]*>|<path[^>]*>/g)) {
        if (tag.startsWith('</g')) stack.pop();
        else if (tag.startsWith('<g')) {
            const t = tag.match(/transform="([^"]*)"/);
            stack.push(t ? multiply(stack[stack.length - 1], matrix(t[1])) : stack[stack.length - 1]);
        } else if (tag.includes(`stroke="${stroke}"`)) {
            const m = stack[stack.length - 1], numbers = tag.match(/d="([^"]*)"/)[1].match(/-?[\d.]+/g).map(Number);
            const points = [];
            for (let i = 0; i + 1 < numbers.length; i += 2)
                points.push([m[0] * numbers[i] + m[2] * numbers[i + 1] + m[4], m[1] * numbers[i] + m[3] * numbers[i + 1] + m[5]]);
            found.push({tag, points, width: Number(tag.match(/stroke-width="([\d.]+)"/)[1]), opacity: Number((tag.match(/ opacity="([\d.]+)"/) || [0, 1])[1])});
        }
    }
    return found;
}

test('a faint rim outside his cloak, brim and cone keeps him apart from a dark wallpaper', () => {
    const halo = W.COLORS.halo;
    assert.ok(W.RIM.length > 0 && W.RIM.every(ring => ring.a <= 0.2), 'faint: it must not change his look');
    for (const name of ['body', 'brim', 'cone']) {
        const svg = W.layerSVG(name), rims = stroked(svg, halo);
        assert.equal(rims.length, W.RIM.length, name);
        // Under the shape, so only its outer half shows...
        const first = svg.search(/fill="#(?:262A31|1C1F24|363B45)"/);
        assert.ok(first > 0 && rims.every(rim => svg.indexOf(rim.tag) < first), `${name}: the rim lies under the shape`);
        // ...and whole inside the layer's picture.
        const [x, y, w, h] = svg.match(/viewBox="([^"]*)"/)[1].split(' ').map(Number);
        for (const rim of rims)
            for (const [px, py] of rim.points)
                assert.ok(px - rim.width / 2 >= x - 1e-6 && px + rim.width / 2 <= x + w + 1e-6
                    && py - rim.width / 2 >= y - 1e-6 && py + rim.width / 2 <= y + h + 1e-6, `${name}: ${px}, ${py} is cut off`);
    }
    // Nothing else has one: his hands, star and magic are light already.
    for (const name of Object.keys(W.LAYERS).filter(name => !['body', 'brim', 'cone'].includes(name)))
        assert.equal(stroked(W.layerSVG(name), halo).length, 0, name);
    // None of the cone's rim lies on the brim: it stops above the brim's top.
    for (const rim of stroked(W.layerSVG('cone'), halo))
        for (const end of [rim.points[0], rim.points[rim.points.length - 1]])
            assert.ok(end[1] < 50.5, `the cone's rim ends at ${end[1]}`);
    // The notifications' pictures have it too.
    assert.ok(stroked(fs.readFileSync(path.join(stillsDir, 'idle.svg'), 'utf8'), halo).length >= 3 * W.RIM.length);
});

test('waiting for the person, a "!" beside the amber star says so in shape, not colour alone', () => {
    assert.equal(W.LIGHT.ask.mark, 'bang');
    for (const [name, light] of Object.entries(W.LIGHT))
        if (name !== 'ask')
            assert.equal(light.mark, undefined, name);
    assert.equal(W.light('needs-input', false), 'ask');
    const amber = '#F5B83D', mark = svg => [...svg.matchAll(/<path[^>]*>/g)].map(match => match[0])
        .filter(tag => tag.includes(`fill="${amber}"`) && tag.includes(`stroke="${W.COLORS.face}"`));
    const star = W.LAYERS['star-ask'], ask = W.layerSVG('star-ask');
    assert.equal(mark(ask).length, 1, 'the star-ask picture carries the "!"');
    for (const name of ['star-rest', 'star-lit', 'star-bad', 'star-off'])
        assert.equal(mark(W.layerSVG(name)).length, 0, name);
    assert.equal(mark(fs.readFileSync(path.join(stillsDir, 'needs-input.svg'), 'utf8')).length, 1, 'and its notification');
    assert.equal(mark(fs.readFileSync(path.join(stillsDir, 'idle.svg'), 'utf8')).length, 0);
    // Beside the star, clear of the dim star that pulses over it, inside the picture.
    const xs = W.MARK.bar.flatMap(step => step.slice(1).filter((_, i) => i % 2 === 0));
    const ys = W.MARK.bar.flatMap(step => step.slice(1).filter((_, i) => i % 2 === 1)).concat([W.MARK.dot[1] + W.MARK.dot[2]]);
    const scale = 0.92, left = Math.min(...xs) * scale, right = Math.max(...xs) * scale;
    assert.ok(left > 5 * scale + 2, 'apart from the star');
    assert.ok(right + 1 <= star.box[0] + star.box[2] && Math.min(...ys) * scale - 1 >= star.box[1]
        && Math.max(...ys) * scale + 1 <= star.box[1] + star.box[3], 'inside the star-ask picture');
    // Tucked behind either edge, the outer 36 % of him shows: the "!" is in it.
    const A = load('AssistantHelpers.js');
    const outer = 120 * (1 - A.TUCK_VISIBLE);
    assert.ok(star.at[0] + left > outer, 'it shows tucked away');
    // At Small, 72 points, it stands at least 6 pixels tall.
    const tall = (Math.max(...ys) - Math.min(...ys)) * scale * 72 / 120;
    assert.ok(tall >= 6, `${tall.toFixed(1)} px`);
});
