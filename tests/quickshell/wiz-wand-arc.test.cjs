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
    assert.match(frag, /ubuf\.u_mode < 1\.5/);
    assert.match(frag, /ubuf\.u_mode < 2\.5/);
    assert.match(frag, /slimBar/);
    assert.match(frag, /ubuf\.u_sweepDir/);
    assert.match(frag, /ubuf\.u_dark/);
});

test("flankedArc, directArc, inwardArc, rippleSpec and hopTrailArc produce exact local geometry", () => {
    // Software Update: single flanked arc clears centred headline/body and lands on progress bar.
    const suChar = { x: 256, y: 80, width: 128, height: 128 };
    const suBar = { x: 130, y: 290, width: 380, height: 6 };
    const suSpec = Arc.flankedArc({
        charRect: suChar, targetRect: suBar, origin: "wand", aim: "below",
        facing: 1, stageWidth: 720, flankOffset: 86, entryFrac: 0.44, sweepDir: 3, rig: W
    });
    assert.ok(suSpec);
    assert.equal(suSpec.x + suSpec.card.x, suBar.x);
    assert.equal(suSpec.y + suSpec.card.y, suBar.y);
    assert.equal(suSpec.card.width, suBar.width);
    assert.equal(suSpec.card.height, suBar.height);
    assert.ok(suSpec.x + suSpec.p1.x > suBar.x + suBar.width, "control point clears right of heading and bar");
    assert.ok(suSpec.x + suSpec.p1.x <= 700, "flank stays clamped inside stage width");
    assert.ok(Math.abs((suSpec.x + suSpec.p3.x) - (suBar.x + suBar.width * 0.44)) < 1e-6);

    // Empty Notes: entryEdge "right" lands on Write a note's right edge.
    const npChar = { x: 116, y: 12, width: 64, height: 64 };
    const npBtn = { x: 80, y: 132, width: 136, height: 32 };
    const npSpec = Arc.flankedArc({
        charRect: npChar, targetRect: npBtn, origin: "wand", aim: "aside",
        facing: 1, stageWidth: 296, flankOffset: 34, entryEdge: "right", sweepDir: 3, rig: W
    });
    assert.ok(Math.abs((npSpec.x + npSpec.p3.x) - (npBtn.x + npBtn.width)) < 1e-6);

    // Direct horizontal/card arc (Welcome System Check amber Ask Whiz, Hello bubble, Launcher row).
    const scChar = { x: 40, y: 240, width: 96, height: 96 };
    const askBtn = { x: 820, y: 266, width: 112, height: 38 };
    const scSpec = Arc.directArc({
        charRect: scChar,
        targetPoint: { x: askBtn.x + askBtn.width * 0.5, y: askBtn.y },
        cardRect: askBtn,
        origin: "star",
        facing: 1,
        lift: 34,
        sweepDir: 2,
        rig: W
    });
    const scStar = Arc.starOrigin(scChar, 1, W);
    assert.ok(Math.abs((scSpec.x + scSpec.p0.x) - scStar.x) < 1e-6);
    assert.ok(scSpec.y + scSpec.p1.y < Math.min(scStar.y, askBtn.y), "arc vaults above text");
    assert.equal(scSpec.sweepDir, 2);
    assert.equal(scSpec.card.width, askBtn.width);

    // Inward catch / receive arc lands cleanly on Whiz's hat star with no card glow.
    const deskChar = { x: 1700, y: 60, width: 88, height: 88 };
    const dropSpec = Arc.inwardArc({ charRect: deskChar, fromPoint: { x: 1580, y: 30 }, facing: 1, rig: W });
    const deskStar = Arc.starOrigin(deskChar, 1, W);
    assert.equal(dropSpec.card.width, 0);
    assert.ok(Math.abs((dropSpec.x + dropSpec.p3.x) - deskStar.x) < 1e-6);
    assert.ok(Math.abs((dropSpec.y + dropSpec.p3.y) - deskStar.y) < 1e-6);

    // Landing ripple spec centres symmetrically around the target point.
    const rip = Arc.rippleSpec({ point: { x: 1744, y: 128 }, margin: 52 });
    assert.equal(rip.width, 104);
    assert.equal(rip.height, 104);
    assert.equal(rip.p0.x, 52);
    assert.equal(rip.p3.y, 52);

    // Hop trail cubic Bezier reproduces WelcomeWindow's exact OutQuad/InQuad parabola apex.
    const from = { x: 150, y: 420 };
    const to = { x: 1760, y: 740 };
    const apex = 350;
    const fromSize = 96;
    const toSize = 88;
    const hop = Arc.hopTrailArc({ from, to, apex, fromSize, toSize });
    const p0y = from.y + fromSize * 0.5;
    const p3y = to.y + toSize * 0.5;
    const apexCenterY = apex + ((fromSize + toSize) * 0.5) * 0.5;
    const rise = p0y - apexCenterY;
    const fall = p3y - apexCenterY;
    const tPeak = Math.sqrt(rise) / (Math.sqrt(rise) + Math.sqrt(fall));
    const u = 1 - tPeak;
    const evalY = hop.y + (
        u * u * u * hop.p0.y
        + 3 * u * u * tPeak * hop.p1.y
        + 3 * u * tPeak * tPeak * hop.p2.y
        + tPeak * tPeak * tPeak * hop.p3.y
    );
    const evalX = hop.x + (
        u * u * u * hop.p0.x
        + 3 * u * u * tPeak * hop.p1.x
        + 3 * u * tPeak * tPeak * hop.p2.x
        + tPeak * tPeak * tPeak * hop.p3.x
    );
    const expectedX = (from.x + fromSize * 0.5) + ((to.x + toSize * 0.5) - (from.x + fromSize * 0.5)) * tPeak;
    assert.ok(Math.abs(evalY - apexCenterY) < 1e-5, `parabola apex matches (${evalY} vs ${apexCenterY})`);
    assert.ok(Math.abs(evalX - expectedX) < 1e-5, `linear x matches (${evalX} vs ${expectedX})`);
});

test("Software Update, Welcome, Launcher, Notes and Desktop polish wire Wave 2 animations cleanly", () => {
    const suStatus = read("SoftwareUpdate/StatusPage.qml");
    assert.match(suStatus, /objectName: "updateProgressArc"/);
    assert.match(suStatus, /WandArcHelpers\.flankedArc/);
    assert.match(suStatus, /updateWiz\.flickWandCast\(1\)/);
    assert.match(suStatus, /readonly property string busyCastKey: visible && busy \? title : ""/);
    assert.doesNotMatch(read("SoftwareUpdate/WhatsNewPage.qml"), /AssistantMagicArc/, "non-busy Software Update pages stay calm");

    const welcomeWin = read("WelcomeWindow.qml");
    assert.match(welcomeWin, /objectName = "welcomeHopTrail"/);
    assert.match(welcomeWin, /WandArcHelpers\.hopTrailArc/);
    assert.match(welcomeWin, /mode: 3/);
    assert.match(welcomeWin, /hopTrailItem\.stopCast\(\)/);
    assert.doesNotMatch(welcomeWin, /import "Assistant"/, "WelcomeWindow lazy-loads Assistant types only during hand-off");

    const hello = read("Welcome/HelloStep.qml");
    assert.match(hello, /objectName: "helloMagicArc"/);
    assert.match(hello, /WandArcHelpers\.directArc/);
    assert.match(hello, /helloWiz\.nudgeStar\(\)/);

    const connect = read("Welcome/ConnectStep.qml");
    assert.match(connect, /objectName: "connectMagicArc"/);
    assert.match(connect, /property bool sawUnready: false/);
    assert.match(connect, /wizItem\.flickWandCast\(0\)/);

    const finish = read("Welcome/FinishStep.qml");
    assert.match(finish, /objectName: "finishMagicArc"/);
    assert.match(finish, /color: Kiosk\.amber/, "System Check uses warm amber cast toward Ask Whiz only");
    assert.doesNotMatch(finish, /color: Kiosk\.accent/, "System Check has no blue animation");
    assert.match(finish, /check\.count > 0 && askButton\.visible/);

    const launcher = read("LauncherView.qml");
    assert.match(launcher, /objectName: "launcherAskArc"/);
    assert.match(launcher, /askWiz\.nudgeStar\(\)/);

    const notes = read("Popovers/NotesPopover.qml");
    assert.match(notes, /objectName: "notesEmptyArc"/);
    assert.match(notes, /WandArcHelpers\.flankedArc/);
    assert.match(notes, /emptyWiz\.flickWandCast\(0\)/);

    const assistant = read("Common/Assistant.qml");
    assert.match(assistant, /magicEvent\("summon"\)/);
    assert.match(assistant, /magicEvent\("receive"\)/);
    assert.match(assistant, /magicEvent\("drop"\)/);

    const window = read("AssistantWindow.qml");
    assert.match(window, /root\.triggerMagic\("ripple"\)/);
    assert.match(window, /WandArcHelpers\.rippleSpec/);
    assert.match(window, /WandArcHelpers\.inwardArc/);
    assert.match(window, /property string pendingMagic: ""/);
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
