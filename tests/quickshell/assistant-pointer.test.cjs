// The pointer on the Assistant's character (docs/assistant.md, "Keeping out
// of the way"): when a pass across him fades him and when he comes back, a
// shaky click against a drag, and where he takes the pointer, tucked or not.
// The real pointer runs in nix/tests/hyprland-pointer.nix and, headless, in
// tests/assistant-overlay.py.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir, load } = require("./shell.cjs");

const A = load("AssistantHelpers.js");
const read = relative => fs.readFileSync(path.join(shellDir, relative), "utf8");
const SIZE = 88;

// Motions from (x0, y) to (x1, y) in `steps`, `every` ms apart, starting at
// t0, each with the speed Qt would report (px/ms), or 0 for none.
function line(x0, x1, y, steps, every, t0, withSpeed = true) {
    const samples = [];
    for (let i = 0; i <= steps; i++)
        samples.push({ x: x0 + (x1 - x0) * i / steps, y: y, t: t0 + i * every,
            v: withSpeed ? Math.abs(x1 - x0) / steps / every : 0 });
    return samples;
}

test("only a pass right across him fades him; coming to rest on him never does", () => {
    const pass = line(100, 188, 140, 6, 16, 1000);
    const left = pass[pass.length - 1].t + 16;
    const table = [
        ["a quick pass across him", pass, left, true],
        ["the same pass where the platform gives no speed", line(100, 188, 140, 6, 16, 1000, false), left, true],
        // Approach, slow down and stop on him; he is left only much later.
        ["approach and stop", [...line(100, 140, 140, 4, 16, 1000), { x: 141, y: 140, t: 1100, v: 0.02 }],
            1900, false],
        ["approach and stop, left at once after the stop", [...line(100, 140, 140, 4, 16, 1000),
            { x: 142, y: 140, t: 1150, v: 0.05 }], 1170, false],
        // Events delivered together look like a pass in no time at all.
        ["a 0–1 ms burst", line(100, 188, 140, 6, 0, 1000), 1001, false],
        ["a slow walk across him", line(100, 188, 140, 20, 40, 1000).map(s => ({ ...s, v: 0.11 })), 1816, false],
        // Slowing down to aim: the steps shrink over the same moments.
        ["a pass that slows down on him", [100, 120, 135, 145, 150, 153, 155].map((x, i) =>
            ({ x: x, y: 140, t: 1000 + i * 16, v: 0 })), left, false],
        ["a pass slowing as it leaves him", pass.map((s, i) => (i === pass.length - 1 ? { ...s, v: 0.1 } : s)),
            left, false],
        // Qt's velocity lags behind a pointer that started from rest just before.
        ["a pass whose first velocities still lag", pass.map((s, i) => (i < 3 ? { ...s, v: 0.1 } : s)), left, true],
        ["a pause on the way", [...line(100, 140, 140, 3, 16, 1000), ...line(140, 188, 140, 3, 16, 1150)], 1214, false],
        ["clipping a corner of him", line(100, 120, 140, 3, 16, 1000), 1064, false],
        ["one motion only (a warped pointer)", [{ x: 140, y: 140, t: 1000, v: 3 }], 1030, false],
        ["lingering", line(100, 188, 140, 10, 50, 1000), 1520, false],
    ];
    for (const [name, samples, leftAt, fades] of table)
        assert.equal(A.passedThrough(samples, leftAt, SIZE), fades, name);
});

test("faded, he comes back when the pointer rests on him, stays away, or cannot be read", () => {
    const area = { x: 100, y: 100, width: 100, height: 100 };
    const run = (points, start) => {
        let state = A.fadeStart(start, points[0].at);
        for (const { at, now } of points.slice(1)) {
            const step = A.fadeStep(state, at, area, now);
            state = step.state;
            if (step.unfade)
                return [step.reason, now];
        }
        return ["", 0];
    };
    // The pointer comes back and rests on him, with a pixel or two of jitter.
    const rest = [{ at: { x: 210, y: 150 } }];
    for (let t = 0; t <= 600; t += 90)
        rest.push({ at: { x: 150 + (t / 90) % 2 * 2, y: 150 }, now: 1000 + t });
    const [why, when] = run(rest, 1000);
    assert.equal(why, "rest");
    assert.ok(when - 1000 <= A.FADE_REST_MS + A.FADE_POLL_NEAR_MS, `back after ${when - 1000} ms`);
    // Moving over him (working in the window under him) keeps him faded.
    const working = [{ at: { x: 210, y: 150 } }];
    for (let t = 90; t <= 3000; t += 90)
        working.push({ at: { x: 110 + (t / 90 * 9) % 80, y: 150 }, now: 1000 + t });
    assert.deepEqual(run(working, 1000), ["", 0]);
    // Gone elsewhere, he waits a few seconds, so a return trip can still
    // click what is under him, then comes back.
    const away = [{ at: { x: 210, y: 150 } }];
    for (let t = 250; t <= 4000; t += 250)
        away.push({ at: { x: 900, y: 600 }, now: 1000 + t });
    const [awayWhy, awayWhen] = run(away, 1000);
    assert.equal(awayWhy, "away");
    assert.ok(awayWhen - 1000 >= A.FADE_HOLD_MS && awayWhen - 1000 < A.FADE_HOLD_MS + 300, awayWhen);
    // Near him but never on him for a long time: back after FADE_MAX_MS.
    const beside = [{ at: { x: 210, y: 150 } }];
    for (let t = 90; t <= A.FADE_MAX_MS + 200; t += 90)
        beside.push({ at: { x: 220 + (t / 90) % 3 * 5, y: 150 }, now: 1000 + t });
    assert.equal(run(beside, 1000)[0], "timeout");
    // No reading at all: back at once.
    assert.equal(A.fadeStep(A.fadeStart(0, null), null, area, 10).unfade, true);
    assert.equal(A.fadeStep(A.fadeStart(0, null), null, area, 10).reason, "unread");
});

test("a short shaky press is a click; the drag distance follows the platform", () => {
    assert.equal(A.dragThreshold(10), 10);
    assert.equal(A.dragThreshold(2), A.DRAG_THRESHOLD, "never below the shell's own");
    assert.equal(A.dragThreshold(undefined), A.DRAG_THRESHOLD);
    assert.equal(A.pressIsClick(12, 5, 180, 10), true, "quick, and back near where it went down");
    assert.equal(A.pressIsClick(30, 0, 180, 10), false, "a quick flick across is a drag");
    assert.equal(A.pressIsClick(12, 5, 600, 10), false, "a slow press is a drag");
    assert.equal(A.clickIgnored(1000, 1200, 400), true, "a double click's second click");
    assert.equal(A.clickIgnored(1000, 1500, 400), false);
    assert.equal(A.clickIgnored(0, 1200, 400), false);
});

test("he takes the pointer where he is drawn: padded, tilted when tucked, never too thin", () => {
    const plain = A.hitArea({ x: 400, y: 200 }, SIZE, "", 1920, 6, 40);
    assert.deepEqual(plain, { x: 394, y: 194, width: 100, height: 100 });
    // Tucked right: the tilted box, cut at the output's edge.
    const right = A.hitArea({ x: A.tuckedX("right", SIZE, 1920), y: 200 }, SIZE, "right", 1920, 6, 40);
    assert.equal(right.x + right.width, 1920);
    const tilt = SIZE * (Math.cos(A.TUCK_TILT * Math.PI / 180) + Math.sin(A.TUCK_TILT * Math.PI / 180));
    assert.equal(right.height, Math.round(tilt + 12));
    assert.ok(right.width > Math.round(SIZE * A.TUCK_VISIBLE), "more than the strip that shows");
    const left = A.hitArea({ x: A.tuckedX("left", SIZE, 1920), y: 200 }, SIZE, "left", 1920, 6, 40);
    assert.equal(left.x, 0);
    assert.equal(left.width, right.width);
    // A small character still has a target of the minimum width.
    assert.equal(A.hitArea({ x: A.tuckedX("right", 40, 1920), y: 200 }, 40, "right", 1920, 0, 40).width, 40);
    assert.equal(A.within({ x: 395, y: 195 }, plain, 0), true);
    assert.equal(A.within({ x: 390, y: 195 }, plain, 0), false);
    assert.equal(A.within({ x: 390, y: 195 }, plain, 8), true);
});

test("the window uses those rules: one hit area, the pass decided on leaving, failsafes", () => {
    const window = read("AssistantWindow.qml");
    // The mask, the hover and the press test share root.hitArea.
    assert.match(window, /readonly property var hitArea: AssistantHelpers\.hitArea\(\{ x: character\.x, y: character\.y \}/);
    assert.match(window, /id: hitBox\s*x: root\.hitArea\.x\s*y: root\.hitArea\.y\s*width: root\.hitArea\.width\s*height: root\.hitArea\.height\s*HoverHandler \{\s*id: characterHover/);
    assert.match(window, /onPressed: mouse => \{\s*if \(!AssistantHelpers\.within\(Qt\.point\(mouse\.x, mouse\.y\), root\.hitArea, 0\) \|\| root\.faded\)/);
    assert.doesNotMatch(window, /character\.contains\(/);
    assert.match(window, /rotation: root\.tuck === "left" \? AssistantHelpers\.TUCK_TILT/);
    // Never decided per motion: only as the pointer leaves.
    assert.match(window, /function pointerLeft\(\) \{[\s\S]*?AssistantHelpers\.passedThrough\(samples, Date\.now\(\), root\.size\)/);
    assert.doesNotMatch(/function pointerMoved[\s\S]*?\n    \}/.exec(window)[0], /fade\(/);
    assert.match(window, /root\.pointerMoved\(x, y, point\.velocity\)/);
    // The probe: faster near him, and every way out of a fade.
    assert.match(window, /interval: cursorProbe\.state\.near \? AssistantHelpers\.FADE_POLL_NEAR_MS : AssistantHelpers\.FADE_POLL_FAR_MS/);
    assert.match(window, /function ended\(\) \{\s*if \(root\.faded && !read\)\s*root\.unfade\("unread"\);/);
    assert.match(window, /id: readWatch\s*interval: AssistantHelpers\.FADE_READ_TIMEOUT_MS\s*running: root\.faded\s*onTriggered: root\.unfade\("unread"\)/);
    assert.match(window, /readonly property bool fadeBlocked: !Settings\.assistantFade \|\| boxOpen/);
    assert.match(window, /onFadeBlockedChanged: \{\s*if \(fadeBlocked && faded\)\s*unfade\(""\);/);
    assert.match(window, /onFadedChanged: Assistant\.faded = faded/);
    // Faded, he stays findable on a dark or busy wallpaper: one named value.
    assert.match(window, /opacity: root\.faded \? AssistantHelpers\.FADED_OPACITY : 1/);
    assert.ok(A.FADED_OPACITY >= 0.3 && A.FADED_OPACITY <= 0.4, String(A.FADED_OPACITY));
    // Back under a still pointer, Hyprland is asked to look at the pointer
    // again, or the next click would still reach the window underneath.
    assert.match(window, /if \(reason === "rest"\) \{\s*rest\.restart\(\);\s*refocus\.restart\(\);/);
    assert.match(window, /"hl\.dispatch\(hl\.dsp\.cursor\.move\(\{ x = " \+ \(at\.x \+ 1\) \+ ", y = " \+ at\.y \+ " \}\)\) "\s*\+ "hl\.dispatch\(hl\.dsp\.cursor\.move\(\{ x = " \+ at\.x \+ ", y = " \+ at\.y \+ " \}\)\)"/);
    assert.match(read("shell.qml"), /faded: Assistant\.faded/);
    // A shaky click stays a click; the drag distance is the platform's.
    assert.match(window, /AssistantHelpers\.dragThreshold\(Application\.styleHints\.startDragDistance\)/);
    assert.match(window, /if \(root\.dragging && click\) \{\s*root\.dragging = false;\s*Assistant\.dragging = false;/);
    // The status line stays across the gap to it and while hovered.
    assert.match(window, /id: statusGrace[\s\S]*?if \(!characterHover\.hovered && !statusHover\.hovered\)\s*root\.statusShown = false;/);
    assert.match(window, /id: statusMask[\s\S]*?height: statusCard\.shown \? statusCard\.height \+ gap : 0/);
    // The right-click menu and the press action of assistive technology.
    assert.match(window, /DrawerMenu \{\s*id: menu/);
    for (const id of ["new", "history", "untuck", "tuck", "settings", "hide"])
        assert.match(window, new RegExp(`case "${id}":`), id);
    assert.match(window, /Region \{\s*item: menuMask\s*\}/);
    assert.match(window, /Accessible\.onPressAction: Assistant\.characterClicked\(\)/);
    // A double click does not close what its first click opened.
    const shared = read("Common/Assistant.qml");
    assert.match(shared, /if \(AssistantHelpers\.clickIgnored\(clickOpenedAt, now, Application\.styleHints\.mouseDoubleClickInterval\)\)\s*return;/);
    // Also for the box a hover opened, which the click gives the keyboard.
    assert.match(shared, /else if \(composing\) \{\s*\/\/[^\n]*\n\s*\/\/[^\n]*\n\s*openComposer\(true\);\s*clickOpenedAt = now;\s*\}/);
});
