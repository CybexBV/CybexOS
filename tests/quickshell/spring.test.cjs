// The shell's own spring (Common/Spring.qml): what its formula does, and that
// the marks which can be sent on before they have arrived are on it.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir, load } = require("./shell.cjs");

const S = load("SpringHelpers.js");
const read = relative => fs.readFileSync(path.join(shellDir, relative), "utf8");

// The places a mark passes at `hertz` frames a second; `moves` are
// [milliseconds, where it is sent].
function path_(moves, from, length, hertz, until = 800) {
    const places = [from];
    let value = from, speed = 0, to = from;
    const queue = moves.slice();
    for (let at = 0; at <= until; at += 1000 / hertz) {
        while (queue.length > 0 && at >= queue[0][0])
            to = queue.shift()[1];
        const next = S.step(value - to, speed, length, 1 / hertz);
        value = to + next.gap;
        speed = next.speed;
        places.push(value);
    }
    return places;
}
// The biggest change of pace between two frames.
const jolt = places => Math.max(...places.slice(2).map((place, i) =>
    Math.abs((place - places[i + 1]) - (places[i + 1] - places[i]))));

test("a mark arrives in its length, and from rest never goes past its place", () => {
    for (const length of [90, 140, 210, 320]) {
        const places = path_([[0, 900]], 0, length, 120);
        const frames = Math.ceil(length / (1000 / 120)) + 1;
        assert.ok(900 - places[frames] <= 9.5, `${length} ms: ${places[frames]}`);
        assert.ok(900 - places[Math.floor(frames / 2)] > 9, `${length} ms arrives, it doesn't jump`);
        assert.ok(Math.max(...places) <= 900);
        assert.deepEqual([...places].sort((a, b) => a - b), places, "always forwards");
    }
});

test("sent on, or back, before it has arrived it keeps its speed", () => {
    const straight = jolt(path_([[0, 900]], 0, 210, 120));
    // Three short moves in a row are gentler than one of the same length, and
    // turning back is hardly rougher than setting off.
    assert.ok(jolt(path_([[0, 300], [70, 600], [140, 900]], 0, 210, 120)) < straight / 2);
    assert.ok(jolt(path_([[0, 900], [70, 0]], 0, 210, 120)) < straight * 1.3);
    // The frame after it is sent back still goes on, only slower.
    const before = S.step(500, -8000, 210, 1 / 120), after = S.step(-400, -8000, 210, 1 / 120);
    assert.ok(before.gap < 500 && after.gap < -400);
});

test("frames may come at any pace", () => {
    const once = S.step(-700, 1200, 210, 0.05);
    let bit = { gap: -700, speed: 1200 };
    for (let i = 0; i < 5; i++)
        bit = S.step(bit.gap, bit.speed, 210, 0.01);
    assert.ok(Math.abs(once.gap - bit.gap) < 1e-6 && Math.abs(once.speed - bit.speed) < 1e-6);
    const late = S.step(-700, 1200, 210, 5);
    assert.ok(Math.abs(late.gap) < 1e-9);
    assert.deepEqual(S.step(-700, 1200, 210, 0), { gap: -700, speed: 1200 });
    assert.ok(Number.isFinite(S.step(-700, 1200, 0, 0.01).gap));
});

test("the spring rests, and is simply there under Reduce motion", () => {
    const spring = read("Common/Spring.qml");
    assert.match(spring, /if \(!made \|\| !live \|\| Theme\.reducedMotion\)\s+jump\(\);/);
    assert.match(spring, /function jump\(\) \{\s+clock\.stop\(\);\s+speed = 0;\s+value = to;/);
    assert.match(spring, /FrameAnimation \{/);
    // Qt's moves at most 62 times a second.
    const springs = [];
    (function walk(dir) {
        for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
            const file = path.join(dir, entry.name);
            if (entry.isDirectory())
                walk(file);
            else if (entry.name.endsWith(".qml") && /^\s*(?:id: \w+; )?SpringAnimation\b/m.test(fs.readFileSync(file, "utf8")))
                springs.push(file);
        }
    })(shellDir);
    assert.deepEqual(springs, []);
});

test("every mark that can be sent on halfway is on a spring", () => {
    assert.match(read("Bar/Workspaces.qml"), /leftEdge\.length = way > 0 \? Theme\.calm : Theme\.brief;\s+rightEdge\.length = way < 0 \? Theme\.calm : Theme\.brief;/);
    assert.match(read("Bar/PopoutHost.qml"), /Spring \{ id: cardX; to: host\.renderedX; live: host\.morphs;/);
    assert.match(read("Popovers/Drawer/ControlTray.qml"), /Spring \{\s+id: reveal\s+to: root\.full/);
    assert.match(read("WindowSwitcherWindow.qml"), /Spring \{\s+id: frame\s+to: \(stage\.chosen % stage\.grid\.columns\)[^]*?Spring \{\s+id: frameRow/);
    assert.match(read("LauncherView.qml"), /Spring \{\s+id: lensY/);
    assert.match(read("Common/LauncherTiles.qml"), /Spring \{\s+id: lensX/);
    // A drag takes the bubble off its spring.
    assert.match(read("WebcamOverlay.qml"), /onPressed: \{\s+homeX\.halt\(\);\s+homeY\.halt\(\);/);
});
