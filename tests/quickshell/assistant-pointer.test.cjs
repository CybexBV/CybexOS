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

test("a pass fades him only once the pointer is well past him: an overshoot that comes back clicks him", () => {
    const area = { x: 100, y: 100, width: 100, height: 100 };
    const far = A.FADE_NEAR;
    // [name, reading after the pass left him, ms since it left, verdict]
    const table = [
        ["on its way past his surroundings", { x: 200 + far + 1, y: 150 }, 20, "fade"],
        ["out above him", { x: 150, y: 100 - far - 1 }, 20, "fade"],
        ["overshot by a few pixels, not yet back", { x: 220, y: 150 }, 20, "wait"],
        ["overshot to just inside his surroundings", { x: 200 + far - 1, y: 150 }, 200, "wait"],
        ["back on him", { x: 190, y: 150 }, 90, "cancel"],
        ["stopped just past him", { x: 225, y: 150 }, A.PASS_CONFIRM_MS, "cancel"],
        ["no reading", null, 20, "cancel"],
    ];
    for (const [name, point, after, verdict] of table)
        assert.equal(A.passConfirm(point, area, 1000, 1000 + after), verdict, name);
    // An approach that overshoots his far edge by 30 px and comes straight
    // back, read every FADE_POLL_NEAR_MS: never faded, so the click is his.
    const overshoot = [{ x: 215, y: 150 }, { x: 230, y: 150 }, { x: 180, y: 150 }];
    const verdicts = overshoot.map((point, i) => A.passConfirm(point, area, 1000, 1000 + i * A.FADE_POLL_NEAR_MS));
    assert.deepEqual(verdicts, ["wait", "wait", "cancel"]);
    // A pass going on at a person's speed (1.5 px/ms) is far within two readings.
    assert.equal(A.passConfirm({ x: 200 + 1.5 * A.FADE_POLL_NEAR_MS, y: 150 }, area, 1000, 1000 + A.FADE_POLL_NEAR_MS), "fade");
});

test("faded, the pointer is read often only while it has just come near him", () => {
    const area = { x: 100, y: 100, width: 100, height: 100 };
    let state = A.fadeStart(1000, { x: 150, y: 150 });
    assert.equal(A.fadePollMs(state, 1000), A.FADE_POLL_NEAR_MS);
    // Working in the window under him: fast for FADE_POLL_FAST_FOR_MS, then slower.
    let reads = 0;
    let now = 1000;
    while (now < 1000 + A.FADE_MAX_MS) {
        state = A.fadeStep(state, { x: 110 + (reads * 9) % 80, y: 150 }, area, now).state;
        now += A.fadePollMs(state, now);
        reads += 1;
    }
    assert.ok(reads < A.FADE_MAX_MS / A.FADE_POLL_FAR_MS + A.FADE_POLL_FAST_FOR_MS / A.FADE_POLL_NEAR_MS + 2,
        `${reads} readings in ${A.FADE_MAX_MS} ms`);
    assert.equal(A.fadePollMs(state, now), A.FADE_POLL_FAR_MS);
    // Away and back near him: fast again.
    state = A.fadeStep(state, { x: 900, y: 600 }, area, now).state;
    assert.equal(A.fadePollMs(state, now), A.FADE_POLL_FAR_MS);
    state = A.fadeStep(state, { x: 220, y: 150 }, area, now + 250).state;
    assert.equal(A.fadePollMs(state, now + 300), A.FADE_POLL_NEAR_MS);
    assert.equal(A.fadePollMs(state, now + 250 + A.FADE_POLL_FAST_FOR_MS), A.FADE_POLL_FAR_MS);
});

test("faded, a pointer that lands on him after lingering near him is read fast again", () => {
    const area = { x: 100, y: 100, width: 100, height: 100 };
    const near = { x: 220, y: 150 };
    const on = { x: 150, y: 150 };
    // [what happened, the reading, ms after the last, poll wanted]
    const rows = [
        ["lingering near him", near, 0, A.FADE_POLL_NEAR_MS],
        ["near him past the fast spell", near, A.FADE_POLL_FAST_FOR_MS + 100, A.FADE_POLL_FAR_MS],
        ["lands on him", on, 250, A.FADE_POLL_NEAR_MS],
        ["still on him", on, 90, A.FADE_POLL_NEAR_MS],
    ];
    let now = 1000;
    let state = A.fadeStart(now, null);
    state = A.fadeStep(state, { x: 900, y: 600 }, area, now).state;
    for (const [what, at, after, wanted] of rows) {
        now += after;
        const step = A.fadeStep(state, at, area, now);
        state = step.state;
        assert.equal(A.fadePollMs(state, now), wanted, what);
    }
    // At the fast rate he is back within his rest and a reading of it.
    const landed = now - 90;
    let back = null;
    while (back === null && now < 10000) {
        now += A.fadePollMs(state, now);
        const step = A.fadeStep(state, on, area, now);
        state = step.state;
        if (step.unfade)
            back = now;
    }
    assert.equal(state.over, true);
    assert.ok(back - landed <= A.FADE_REST_MS + A.FADE_POLL_NEAR_MS, `back after ${back - landed} ms`);
    // Moving about on him (work in the window under him) slows down after
    // the fast spell; it stopping there is read fast at once.
    state = A.fadeStart(0, null);
    now = 0;
    for (let i = 0; now < 5000; i++) {
        now += A.fadePollMs(state, now);
        state = A.fadeStep(state, { x: 110 + (i * 9) % 80, y: 150 }, area, now).state;
    }
    assert.equal(A.fadePollMs(state, now), A.FADE_POLL_FAR_MS);
    const resting = { x: state.anchor.x, y: state.anchor.y };
    now += A.FADE_POLL_FAR_MS;
    state = A.fadeStep(state, resting, area, now).state;
    assert.equal(A.fadePollMs(state, now), A.FADE_POLL_NEAR_MS);
    assert.equal(A.fadePollMs(null, 0), A.FADE_POLL_FAR_MS);
});

test("a reader's end counts as no reading only for the latest run", () => {
    // [ended run, latest run, read during the latest run, missed]
    const rows = [
        [3, 3, false, true],
        [3, 3, true, false],
        // Reported after the next run started: that run has read nothing yet.
        [2, 3, false, false],
        [2, 3, true, false],
    ];
    for (const [ended, latest, read, missed] of rows)
        assert.equal(A.fadeReadMissed(ended, latest, read), missed, JSON.stringify({ ended, latest, read }));
});

test("back under a still pointer, the nudge goes a pixel towards his middle, never after a moved pointer", () => {
    const area = { x: 1820, y: 100, width: 100, height: 100 };
    // [name, live, stored, expected step or null]
    const table = [
        ["the output's last column: inwards, not onto the next display", { x: 1919, y: 150 }, { x: 1919, y: 150 },
            { x: 1918, y: 150 }],
        ["left of his middle: rightwards", { x: 1830, y: 150 }, { x: 1830, y: 150 }, { x: 1831, y: 150 }],
        ["level with his middle, above it: down", { x: 1870, y: 110 }, { x: 1870, y: 110 }, { x: 1870, y: 111 }],
        ["at his middle", { x: 1870, y: 150 }, { x: 1870, y: 150 }, { x: 1871, y: 150 }],
        ["a pixel or two of jitter", { x: 1902, y: 152 }, { x: 1900, y: 150 }, { x: 1901, y: 152 }],
        ["moved on, still over him", { x: 1830, y: 150 }, { x: 1900, y: 150 }, null],
        ["moved off him", { x: 1700, y: 150 }, { x: 1701, y: 150 }, null],
        ["no reading", null, { x: 1900, y: 150 }, null],
        ["nothing stored", { x: 1900, y: 150 }, null, null],
    ];
    for (const [name, live, stored, step] of table) {
        const got = A.refocusStep(live, stored, area);
        assert.deepEqual(got, step, name);
        if (got)
            assert.ok(A.within(got, area, 0), `${name}: still on him`);
    }
    assert.ok(A.REFOCUS_FIRST_MS < 100 && A.REFOCUS_TRIES >= 2);
});

test("Hyprland moves the pointer for the nudge only while it is still where it was read", () => {
    const lua = A.refocusLua({ x: 1871, y: 150 }, { x: 1870.5, y: 150 });
    assert.equal(lua, "local p = hl.get_cursor_pos() "
        + "if p and math.abs(p.x - 1870.5) <= 1.5 and math.abs(p.y - 150) <= 1.5 then "
        + "hl.dispatch(hl.dsp.cursor.move({ x = 1871, y = 150 })) "
        + "hl.dispatch(hl.dsp.cursor.move({ x = 1870.5, y = 150 })) end");
    // Enough for a reading printed in whole pixels, far less than a move.
    assert.ok(A.REFOCUS_SLACK >= 1 && A.REFOCUS_SLACK < A.FADE_JITTER, String(A.REFOCUS_SLACK));
});

test("his menu opens beside him, level with his top, never over his face", () => {
    const output = { width: 1440, height: 900 };
    const menu = { width: 200, height: 220 };
    const gap = 8;
    const covers = (place, area) => place.x < area.x + area.width && place.x + menu.width > area.x
        && place.y < area.y + area.height && place.y + menu.height > area.y;
    // His default place: by the right edge, below the bar. Left of him.
    const corner = A.hitArea(A.placement({}, 88, output, 40), 88, "", 1440, 6, 40);
    const atCorner = A.menuPlacement(corner, menu, output, "", 32, gap, 40);
    assert.deepEqual(atCorner, { x: corner.x - gap - menu.width, y: corner.y });
    assert.ok(!covers(atCorner, corner));
    // Room on the right: right of him.
    const middle = A.hitArea({ x: 400, y: 300 }, 88, "", 1440, 6, 40);
    assert.deepEqual(A.menuPlacement(middle, menu, output, "", 32, gap, 40), { x: middle.x + middle.width + gap, y: 300 - 6 });
    // Low on the output: raised to stay on it, still beside him.
    const low = A.hitArea({ x: 400, y: 840 }, 88, "", 1440, 6, 40);
    const raised = A.menuPlacement(low, menu, output, "", 32, gap, 40);
    assert.equal(raised.y, 900 - menu.height - A.EDGE);
    assert.ok(!covers(raised, low));
    // Under the bar's band: below it.
    const top = A.hitArea({ x: 400, y: 0 }, 88, "", 1440, 6, 40);
    assert.equal(A.menuPlacement(top, menu, output, "", 32, gap, 40).y, 40);
    // Tucked: beside the strip that shows.
    const right = A.hitArea({ x: A.tuckedX("right", 88, 1440), y: 300 }, 88, "right", 1440, 6, 40);
    assert.equal(A.menuPlacement(right, menu, output, "right", 32, gap, 40).x, 1440 - 32 - gap - menu.width);
    const left = A.hitArea({ x: A.tuckedX("left", 88, 1440), y: 300 }, 88, "left", 1440, 6, 40);
    assert.equal(A.menuPlacement(left, menu, output, "left", 32, gap, 40).x, 32 + gap);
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
    assert.match(window, /onPressed: mouse => \{\s*root\.stopRefocus\(\);\s*if \(!AssistantHelpers\.within\(Qt\.point\(mouse\.x, mouse\.y\), root\.hitArea, 0\) \|\| root\.faded\)/);
    assert.doesNotMatch(window, /character\.contains\(/);
    assert.match(window, /rotation: root\.tuck === "left" \? AssistantHelpers\.TUCK_TILT/);
    // Never decided per motion: only as the pointer leaves.
    assert.match(window, /function pointerLeft\(\) \{[\s\S]*?AssistantHelpers\.passedThrough\(samples, Date\.now\(\), root\.size\)/);
    assert.doesNotMatch(/function pointerMoved[\s\S]*?\n    \}/.exec(window)[0], /fade\(/);
    assert.match(window, /root\.pointerMoved\(x, y, point\.velocity\)/);
    // A pass waits to be well past him before he fades.
    assert.match(window, /AssistantHelpers\.passedThrough\(samples, Date\.now\(\), root\.size\)\)\s*cursorProbe\.confirm\(/);
    assert.match(window, /AssistantHelpers\.passConfirm\(at, root\.hitArea, pendingSince, now\);\s*if \(verdict === "fade" && !root\.fadeBlocked\)\s*root\.fade\(pendingPoint\);/);
    assert.match(window, /if \(hovered\) \{\s*root\.passSamples = \[\];\s*Assistant\.stir\(\);\s*cursorProbe\.pending = false;/);
    // The probe: faster while the pointer has just come near him, and every way out of a fade.
    assert.match(window, /interval: cursorProbe\.interval\s*repeat: true\s*running: \(root\.faded \|\| cursorProbe\.pending\) && root\.visible/);
    assert.match(window, /interval = AssistantHelpers\.fadePollMs\(state, now\);/);
    assert.match(window, /function ended\(endedRun\) \{\s*if \(!AssistantHelpers\.fadeReadMissed\(endedRun, run, read\)\)\s*return;\s*pending = false;\s*if \(root\.faded\)\s*root\.unfade\("unread"\);/);
    assert.match(window, /read = false;\s*run \+= 1;\s*cursorReader\.running = true;/);
    assert.match(window, /onRunningChanged: \{\s*if \(!running\)\s*Qt\.callLater\(cursorProbe\.ended, cursorProbe\.run\);/);
    assert.match(window, /id: readWatch\s*interval: AssistantHelpers\.FADE_READ_TIMEOUT_MS\s*running: root\.faded\s*onTriggered: root\.unfade\("unread"\)/);
    assert.match(window, /readonly property bool fadeBlocked: !Settings\.assistantFade \|\| boxOpen/);
    assert.match(window, /onFadeBlockedChanged: \{\s*if \(fadeBlocked\)\s*cursorProbe\.pending = false;\s*if \(fadeBlocked && faded\)\s*unfade\(""\);/);
    // Back under a resting pointer he looks faded, and reports so, until the
    // pointer is his: the hover, the nudge given up, or a short cap.
    assert.match(window, /readonly property bool looksFaded: faded \|\| returning\s*onLooksFadedChanged: Assistant\.faded = looksFaded/);
    assert.doesNotMatch(window, /onFadedChanged/);
    assert.match(window, /function stopRefocus\(\) \{\s*refocus\.stop\(\);\s*refocusAt = null;\s*returning = false;/);
    assert.match(window, /if \(at !== null && !refocusBlocked\)\s*refocus\.restart\(\);\s*else\s*stopRefocus\(\);/);
    assert.match(window, /id: returnSettle\s*interval: AssistantHelpers\.RETURN_SETTLE_MS\s*running: root\.returning\s*\/\/[^\n]*\n\s*onTriggered: root\.stopRefocus\(\)/);
    assert.ok(A.RETURN_SETTLE_MS > A.REFOCUS_FIRST_MS + A.REFOCUS_RETRY_MS && A.RETURN_SETTLE_MS <= 500,
        String(A.RETURN_SETTLE_MS));
    // Faded, he stays findable on a dark or busy wallpaper: one named value.
    assert.match(window, /opacity: root\.looksFaded \? AssistantHelpers\.FADED_OPACITY : 1/);
    assert.ok(A.FADED_OPACITY >= 0.3 && A.FADED_OPACITY <= 0.4, String(A.FADED_OPACITY));
    // Back under a still pointer, Hyprland is asked to look at the pointer
    // again, or the next click would still reach the window underneath:
    // read live first, a pixel towards his middle, and never once anything
    // else has happened.
    assert.match(window, /if \(reason === "rest"\) \{\s*rest\.restart\(\);\s*returning = !characterHover\.hovered;\s*startRefocus\(cursorProbe\.lastGlobal\);/);
    assert.match(window, /readonly property bool refocusBlocked: faded \|\| characterHover\.hovered \|\| boxOpen \|\| pressing \|\| dragging\s*\|\| root\.menuOpen \|\| !visible \|\| !Assistant\.shown/);
    assert.match(window, /onRefocusBlockedChanged: \{\s*if \(refocusBlocked\)\s*stopRefocus\(\);/);
    assert.match(window, /function fade\(lastPoint\) \{\s*faded = true;\s*stopRefocus\(\);/);
    assert.match(window, /onBoxOpenChanged: \{\s*stopRefocus\(\);/);
    assert.match(window, /id: refocus\s*onTriggered: \{\s*if \(root\.refocusAt !== null && !root\.refocusBlocked && !refocusReader\.running\)\s*refocusReader\.running = true;/);
    assert.match(window, /const step = AssistantHelpers\.refocusStep\(\{ x: x - ox, y: y - oy \}, \{ x: at\.x - ox, y: at\.y - oy \},\s*root\.hitArea\);\s*if \(step === null\) \{\s*stopRefocus\(\);\s*return;/);
    assert.match(window, /refocusCommand\.command = \["hyprctl", "eval",\s*AssistantHelpers\.refocusLua\(\{ x: step\.x \+ ox, y: step\.y \+ oy \}, \{ x: x, y: y \}\)\];/);
    assert.doesNotMatch(window, /at\.x \+ 1/);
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
    assert.match(window, /readonly property var place: AssistantHelpers\.menuPlacement\(root\.hitArea,/);
    assert.doesNotMatch(window, /menuAt/);
    assert.match(window, /Accessible\.onPressAction: Assistant\.characterClicked\(\)/);
    // Nothing claims an action Qt Quick does not have.
    assert.doesNotMatch(window, /Menu key/);
    // A double click does not close what its first click opened.
    const shared = read("Common/Assistant.qml");
    assert.match(shared, /if \(AssistantHelpers\.clickIgnored\(clickOpenedAt, now, Application\.styleHints\.mouseDoubleClickInterval\)\)\s*return;/);
    // Also for the box a hover opened, which the click gives the keyboard.
    assert.match(shared, /else if \(composing\) \{\s*\/\/[^\n]*\n\s*\/\/[^\n]*\n\s*openComposer\(true\);\s*clickOpenedAt = now;\s*\}/);
});
