// Whiz's luminous magic wand arcs (docs/assistant.md):
// geometry in Common/WandArcHelpers.js, GPU-guarded default-on rendering in
// Assistant/AssistantMagicArc.qml, and wiring across Wiz, Assistant,
// AssistantWindow and SettingsGuide.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir, load } = require("./shell.cjs");

const Arc = load("WandArcHelpers.js");
const W = load("WizRig.js");
const G = load("SettingsGuide.js");
const read = relative => fs.readFileSync(path.join(shellDir, relative), "utf8");

test("wand tip and star origins scale with Whiz's size and mirror cleanly", () => {
    for (const size of [72, 88, 112]) {
        const rect = { x: 1000, y: 80, width: size, height: size };
        const below = Arc.wandTip(rect, 1, "below", W);
        const mirrored = Arc.wandTip(rect, -1, "below", W);
        const cx = rect.x + rect.width / 2;
        assert.ok(Math.abs((below.x - cx) + (mirrored.x - cx)) < 1e-6, `below x mirrors at size ${size}`);
        assert.ok(Math.abs(below.y - mirrored.y) < 1e-6, `below y matches mirrored at size ${size}`);
        assert.ok(below.y > rect.y + size * 0.75, "below flick aims towards the bottom of his box");

        const above = Arc.wandTip(rect, 1, "above", W);
        assert.ok(above.y < rect.y + size * 0.65, "above flick aims upwards");

        const star = Arc.starOrigin(rect, 1, W);
        const starMirrored = Arc.starOrigin(rect, -1, W);
        const expectedStarX = rect.x + (W.LAYOUT.tip[0] / 120) * size;
        const expectedStarY = rect.y + ((W.LAYOUT.tip[1] + W.LAYOUT.drop) / 120) * size;
        assert.ok(Math.abs(star.x - expectedStarX) < 1e-6);
        assert.ok(Math.abs(star.y - expectedStarY) < 1e-6);
        assert.ok(Math.abs((star.x - cx) + (starMirrored.x - cx)) < 1e-6);
    }
});

test("live streaming starts from the wand when casting/working and from the hat star otherwise", () => {
    assert.equal(Arc.streamsFromWand("casting"), true);
    assert.equal(Arc.streamsFromWand("working"), true);
    for (const pose of ["thinking", "reading", "searching", "writing", "brewing", "delegating"])
        assert.equal(Arc.streamsFromWand(pose), false, `${pose} streams from the hat star`);
});

test("assistantArc builds cropped local Bezier specs for reply, approval, stream and send", () => {
    const charRect = { x: 1700, y: 60, width: 88, height: 88 };
    const dockBelow = { x: 1520, y: 162, width: 360, height: 220 };
    const dockAbove = { x: 1520, y: 600, width: 360, height: 220 };
    const charLow = { x: 1700, y: 834, width: 88, height: 88 };

    // Reply below: wand tip -> card top tail, top->bottom sweep (0), includes card.
    const replyBelow = Arc.assistantArc({
        kind: "reply", charRect, dockRect: dockBelow, above: false, facing: 1, pose: "finished", rig: W
    });
    assert.equal(replyBelow.sweepDir, 0);
    assert.equal(replyBelow.card.width, dockBelow.width);
    assert.equal(replyBelow.card.height, dockBelow.height);
    assert.equal(replyBelow.x + replyBelow.card.x, dockBelow.x);
    assert.equal(replyBelow.y + replyBelow.card.y, dockBelow.y);
    assert.ok(replyBelow.p0.y < replyBelow.p3.y, "below arc travels downward into card tail");
    assert.ok(Math.abs((replyBelow.y + replyBelow.p3.y) - dockBelow.y) < 1e-6, "p3 lands on top edge");
    assert.ok(replyBelow.width < 600 && replyBelow.height < 500, "tightly cropped, not full-screen");

    // Approval above: wand tip -> card bottom tail, bottom->top sweep (1).
    const approvalAbove = Arc.assistantArc({
        kind: "approval", charRect: charLow, dockRect: dockAbove, above: true, facing: 1, pose: "needs-input", rig: W
    });
    assert.equal(approvalAbove.sweepDir, 1);
    assert.ok(approvalAbove.p0.y > approvalAbove.p3.y, "above arc travels upward into bottom tail");
    assert.ok(Math.abs((approvalAbove.y + approvalAbove.p3.y) - (dockAbove.y + dockAbove.height)) < 1e-6);

    // Stream in reading pose starts from Whiz's hat star; casting pose starts from his wand tip.
    const streamRead = Arc.assistantArc({
        kind: "stream", charRect, dockRect: dockBelow, above: false, facing: 1, pose: "reading", rig: W
    });
    const star = Arc.starOrigin(charRect, 1, W);
    assert.ok(Math.abs((streamRead.x + streamRead.p0.x) - star.x) < 1e-6);
    assert.ok(Math.abs((streamRead.y + streamRead.p0.y) - star.y) < 1e-6);

    const streamCast = Arc.assistantArc({
        kind: "stream", charRect, dockRect: dockBelow, above: false, facing: 1, pose: "casting", rig: W
    });
    const castTip = Arc.wandTip(charRect, 1, "cast", W);
    assert.ok(Math.abs((streamCast.x + streamCast.p0.x) - castTip.x) < 1e-6);
    assert.ok(Math.abs((streamCast.y + streamCast.p0.y) - castTip.y) < 1e-6);

    // Send spark reverses from the box tail into Whiz's hat star, with no card glow.
    const sendArc = Arc.assistantArc({
        kind: "send", charRect, dockRect: dockBelow, above: false, facing: 1, pose: "listening", rig: W
    });
    assert.equal(sendArc.card.width, 0);
    assert.equal(sendArc.card.height, 0);
    assert.ok(Math.abs((sendArc.y + sendArc.p0.y) - dockBelow.y) < 1e-6, "starts at box tail");
    assert.ok(Math.abs((sendArc.x + sendArc.p3.x) - star.x) < 1e-6, "lands on hat star");
    assert.ok(Math.abs((sendArc.y + sendArc.p3.y) - star.y) < 1e-6);
});

test("settingsArc handles all five SettingsGuide spots with matching sweep direction", () => {
    const tips = G.tips(W);
    const ring = { x: 114, y: 198, width: 652, height: 48 };
    const cases = [
        { name: "left", facing: 1, aside: true, boxAbove: false, x: 70, y: 190, width: 48, height: 48, sweep: 2 },
        { name: "gap", facing: 1, aside: true, boxAbove: false, x: 260, y: 190, width: 48, height: 48,
            target: { x: 312, y: 222 }, sweep: 2 },
        { name: "right", facing: -1, aside: true, boxAbove: false, x: 770, y: 190, width: 48, height: 48, sweep: 3 },
        { name: "above", facing: 1, aside: false, boxAbove: false, x: 260, y: 146, width: 48, height: 48, sweep: 0 },
        { name: "below", facing: 1, aside: false, boxAbove: true, x: 260, y: 248, width: 48, height: 48, sweep: 1 }
    ];
    for (const spot of cases) {
        const spec = Arc.settingsArc({ spot, ringRect: ring, rig: W });
        assert.ok(spec, spot.name);
        assert.equal(spec.sweepDir, spot.sweep, `${spot.name} sweepDir`);
        assert.equal(spec.x + spec.card.x, ring.x);
        assert.equal(spec.y + spec.card.y, ring.y);
        assert.equal(spec.card.width, ring.width);
        assert.equal(spec.card.height, ring.height);
        // Wand tip matches SettingsGuide.tips for the spot's aim.
        const t = spot.aside ? tips.aside : spot.boxAbove ? tips.up : tips.down;
        const fx = spot.facing > 0 ? t.x : 1 - t.x;
        assert.ok(Math.abs((spec.x + spec.p0.x) - (spot.x + fx * spot.width)) < 1e-6, `${spot.name} wand tip x`);
        assert.ok(Math.abs((spec.y + spec.p0.y) - (spot.y + t.y * spot.height)) < 1e-6, `${spot.name} wand tip y`);
    }
});

test("AssistantMagicArc is default-on, GPU-guarded, and unloads cleanly at rest", () => {
    const arc = read("Assistant/AssistantMagicArc.qml");
    assert.match(arc, /readonly property bool gpuReady: GraphicsInfo\.api !== GraphicsInfo\.Software\s*&& GraphicsInfo\.api !== GraphicsInfo\.Unknown/);
    assert.match(arc, /readonly property bool live: !Theme\.reducedMotion && !Activity\.idle/);
    assert.doesNotMatch(arc, /Theme\.opticalEffects/, "wand animations stay on by default regardless of opticalEffects");
    assert.match(arc, /Loader \{\s*id: shaderLoader\s*anchors\.fill: parent\s*active: root\.active/);
    assert.match(arc, /fragmentShader: Qt\.resolvedUrl\("\.\.\/Shaders\/magic_arc\.frag\.qsb"\)/);
    assert.match(arc, /running: root\.streamActive/);
    assert.match(arc, /onLiveChanged: \{\s*if \(!live\)\s*stopCast\(\);\s*\}/);

    const frag = fs.readFileSync(path.join(shellDir, "Shaders/magic_arc.frag"), "utf8");
    assert.match(frag, /starGlint/);
    assert.match(frag, /ubuf\.u_mode < 0\.5/);
    assert.match(frag, /ubuf\.u_sweepDir/);
    assert.match(frag, /ubuf\.u_dark/);
});

test("Assistant, AssistantWindow, Wiz and SettingsGuide wire all five wand moments safely", () => {
    const assistant = read("Common/Assistant.qml");
    assert.match(assistant, /signal magicEvent\(string kind\)/);
    assert.match(assistant, /property int streamSerial: 0/);
    assert.match(assistant, /if \(!aside && !standalone && present && Settings\.assistantTuck === ""\)\s*magicEvent\("send"\);/);
    assert.match(assistant, /if \(present && Settings\.assistantTuck === ""\)\s*magicEvent\("approval"\);/);
    assert.match(assistant, /if \(next\.status === "completed"\) \{\s*celebrating = true;\s*celebrateTimer\.restart\(\);\s*if \(!unread\)\s*magicEvent\("reply"\);/);
    assert.match(assistant, /if \(nextTurn !== turn\) \{\s*turn = nextTurn;\s*streamSerial\+\+;\s*\}/);

    const wiz = read("Assistant/Wiz.qml");
    assert.match(wiz, /function flickWandCast\(aim\)/);
    assert.match(wiz, /function nudgeStar\(\)/);
    assert.match(wiz, /wandCast\.complete\(\);/);
    assert.doesNotMatch(wiz, /ShaderEffect|AssistantMagicArc/);

    const window = read("AssistantWindow.qml");
    assert.match(window, /readonly property bool streamWanted: root\.showWorking && root\.dockShown\s*&& Assistant\.busy && !Assistant\.waiting && root\.magicLive/);
    assert.match(window, /character\.flickWandCast\(root\.dockPlace\.above \? -1 : 1\)/);
    assert.match(window, /color: isApproval \? Theme\.amber : Theme\.accent/);
    assert.match(window, /character\.nudgeStar\(\)/);
    assert.match(window, /AssistantMagicArc \{\s*id: magicArc/);
    const maskBlock = window.match(/mask: Region \{[\s\S]*?\n    \}/)[0];
    assert.doesNotMatch(maskBlock, /magicArc/, "magic arc never intercepts pointer input");

    const guide = read("Settings/SettingsGuide.qml");
    assert.match(guide, /AssistantUi\.AssistantMagicArc \{\s*id: guideArc/);
    assert.match(guide, /clip: true[\s\S]*?id: guideArc/);
    assert.match(guide, /wiz\.arrive\(\);\s*root\.castAtRow\(\);/);
    assert.match(guide, /guideArc\.stopCast\(\);/);
});
