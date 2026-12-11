// Geometry for Whiz's magic wand arcs (AssistantMagicArc.qml): exact wand tip
// and hat star coordinates in stage pixels, cubic Bezier control points for
// reply, approval, live-stream, send and Settings guide casts, and tightly
// cropped shader bounding boxes so the GPU shades only the arc and target card.
// Plain JavaScript shared by QML and Node tests (wiz-wand-arc.test.cjs).

.pragma library

var MARGIN = 36;

// Rig coordinates (120 x 120 box) aligned with Common/WizRig.js.
var DEFAULT_WAND_LEN = 19;
var DEFAULT_TIP = [81.1, 11.9];
var DEFAULT_DROP = 10.4;

// Hand and wand apex angle for each flick direction (rig units / degrees).
var FLICK_POSE = {
    below: { rx: 87, ry: 94, wandA: 42 },
    above: { rx: 92, ry: 81, wandA: -56 },
    aside: { rx: 88, ry: 90, wandA: 6 }
};

function clamp(value, lo, hi) {
    return Math.max(lo, Math.min(hi, value));
}

function rigPoint(charRect, rx, ry, facing) {
    var fx = (facing < 0 ? 120 - rx : rx) / 120;
    var fy = ry / 120;
    return {
        x: charRect.x + fx * charRect.width,
        y: charRect.y + fy * charRect.height
    };
}

// Tip of Whiz's wand in parent coordinates for a given aim:
// "below", "above", "aside", "cast", "point-below", "point-above".
function wandTip(charRect, facing, aim, rig) {
    var reach = rig && rig.LAYOUT ? rig.LAYOUT.wand : DEFAULT_WAND_LEN;
    var hand;
    if (aim === "cast") {
        hand = rig && rig.POSES && rig.POSES.casting
            ? rig.POSES.casting : { rx: 89, ry: 78, wandA: -58 };
    } else if (aim === "point-below") {
        hand = rig && rig.LAYOUT && rig.LAYOUT.aim
            ? rig.LAYOUT.aim.below : { rx: 87, ry: 95, wandA: 70 };
    } else if (aim === "point-above") {
        hand = rig && rig.LAYOUT && rig.LAYOUT.aim
            ? rig.LAYOUT.aim.above : { rx: 95, ry: 80, wandA: -78 };
    } else if (aim === "aside") {
        hand = rig && rig.POSES && rig.POSES.pointing
            ? rig.POSES.pointing : FLICK_POSE.aside;
    } else {
        hand = FLICK_POSE[aim] || FLICK_POSE.below;
    }
    var rad = hand.wandA * Math.PI / 180;
    return rigPoint(charRect, hand.rx + reach * Math.cos(rad), hand.ry + reach * Math.sin(rad), facing);
}

// Centre of Whiz's twinkling hat star in parent coordinates.
function starOrigin(charRect, facing, rig) {
    var tip = rig && rig.LAYOUT ? rig.LAYOUT.tip : DEFAULT_TIP;
    var drop = rig && rig.LAYOUT ? rig.LAYOUT.drop : DEFAULT_DROP;
    return rigPoint(charRect, tip[0], tip[1] + drop, facing);
}

// Where the assistant box's tail meets the card edge, in stage coordinates.
function tailPoint(charRect, dockRect, above, radius, tailWidth) {
    var r = radius == null ? 16 : radius;
    var tw = tailWidth == null ? 18 : tailWidth;
    var rawX = charRect.x + charRect.width * 0.5 - dockRect.x;
    var minX = r + tw * 0.5 + 2;
    var maxX = Math.max(minX, dockRect.width - r - tw * 0.5 - 2);
    var centerX = clamp(rawX, minX, maxX);
    return {
        x: dockRect.x + centerX,
        y: above ? dockRect.y + dockRect.height : dockRect.y
    };
}

// Crop to the tight bounding box around the cubic Bezier control polygon and
// optional target card, expanded by `margin`, and translate all coordinates
// into that local box.
function cropSpec(p0, p1, p2, p3, card, sweepDir, margin) {
    var pad = margin == null ? MARGIN : margin;
    var minX = Math.min(p0.x, p1.x, p2.x, p3.x);
    var maxX = Math.max(p0.x, p1.x, p2.x, p3.x);
    var minY = Math.min(p0.y, p1.y, p2.y, p3.y);
    var maxY = Math.max(p0.y, p1.y, p2.y, p3.y);
    var hasCard = !!(card && card.width > 0 && card.height > 0);
    if (hasCard) {
        minX = Math.min(minX, card.x);
        maxX = Math.max(maxX, card.x + card.width);
        minY = Math.min(minY, card.y);
        maxY = Math.max(maxY, card.y + card.height);
    }
    var left = Math.floor(minX - pad);
    var top = Math.floor(minY - pad);
    var right = Math.ceil(maxX + pad);
    var bottom = Math.ceil(maxY + pad);
    return {
        x: left,
        y: top,
        width: Math.max(4, right - left),
        height: Math.max(4, bottom - top),
        p0: { x: p0.x - left, y: p0.y - top },
        p1: { x: p1.x - left, y: p1.y - top },
        p2: { x: p2.x - left, y: p2.y - top },
        p3: { x: p3.x - left, y: p3.y - top },
        card: hasCard
            ? { x: card.x - left, y: card.y - top, width: card.width, height: card.height }
            : { x: 0, y: 0, width: 0, height: 0 },
        sweepDir: sweepDir
    };
}

// Whether this work pose holds the wand raised for streaming, vs streaming from
// the twinkling hat star so the arc never clips through a book, orb or scroll.
function streamsFromWand(pose) {
    return pose === "casting" || pose === "working";
}

// Arc geometry for AssistantWindow:
//   opts = { kind, charRect, dockRect, above, facing, pose, radius, tailWidth, margin, rig }
//   kind: "reply" | "approval" | "stream" | "send"
function assistantArc(opts) {
    if (!opts || !opts.charRect || !opts.dockRect)
        return null;
    var kind = opts.kind || "reply";
    var charRect = opts.charRect;
    var dockRect = opts.dockRect;
    var above = !!opts.above;
    var facing = opts.facing < 0 ? -1 : 1;
    var dir = facing;
    var tail = tailPoint(charRect, dockRect, above, opts.radius, opts.tailWidth);
    var p0, p1, p2, p3, card, sweepDir;

    if (kind === "send") {
        p0 = tail;
        p3 = starOrigin(charRect, facing, opts.rig);
        var sAbsDy = Math.abs(p3.y - p0.y);
        var sBow = dir * Math.max(20, charRect.width * 0.30);
        p1 = {
            x: p0.x + sBow * 0.35,
            y: p0.y + (above ? Math.max(16, sAbsDy * 0.38) : -Math.max(16, sAbsDy * 0.38))
        };
        p2 = {
            x: p3.x + sBow * 0.75,
            y: p3.y + (above ? -Math.max(10, sAbsDy * 0.22) : Math.max(12, sAbsDy * 0.28))
        };
        card = null;
        sweepDir = above ? 0 : 1;
    } else if (kind === "stream") {
        p0 = streamsFromWand(opts.pose)
            ? wandTip(charRect, facing, "cast", opts.rig)
            : starOrigin(charRect, facing, opts.rig);
        p3 = tail;
        var stAbsDy = Math.abs(p3.y - p0.y);
        var stBow = dir * Math.max(24, charRect.width * 0.36);
        p1 = {
            x: p0.x + stBow,
            y: p0.y + (above ? -Math.max(12, stAbsDy * 0.28) : Math.max(18, stAbsDy * 0.36))
        };
        p2 = {
            x: p3.x + stBow * 0.28,
            y: p3.y + (above ? Math.max(16, stAbsDy * 0.42) : -Math.max(16, stAbsDy * 0.42))
        };
        card = dockRect;
        sweepDir = above ? 1 : 0;
    } else {
        // "reply" or "approval": wand flick cast from wand tip into box tail.
        p0 = wandTip(charRect, facing, above ? "above" : "below", opts.rig);
        p3 = tail;
        var dx = p3.x - p0.x;
        var absDy = Math.abs(p3.y - p0.y);
        var swing = dir * clamp(absDy * 0.44, 18, 46);
        p1 = {
            x: p0.x + swing * 0.85,
            y: p0.y + (above ? -Math.max(14, absDy * 0.34) : Math.max(14, absDy * 0.34))
        };
        p2 = {
            x: p3.x + dx * 0.14 + swing * 0.15,
            y: p3.y + (above ? Math.max(16, absDy * 0.48) : -Math.max(16, absDy * 0.48))
        };
        card = dockRect;
        sweepDir = above ? 1 : 0;
    }

    return cropSpec(p0, p1, p2, p3, card, sweepDir, opts.margin);
}

// Arc geometry for SettingsGuide ("Show me where"):
//   opts = { spot, ringRect, margin, rig }
// Handles all five SettingsGuide.js placements: left, gap, right, above, below.
function settingsArc(opts) {
    if (!opts || !opts.spot || !opts.ringRect)
        return null;
    var spot = opts.spot;
    var ring = opts.ringRect;
    var charRect = { x: spot.x, y: spot.y, width: spot.width, height: spot.height };
    var aim = spot.aside ? "aside" : (spot.boxAbove ? "point-above" : "point-below");
    var p0 = wandTip(charRect, spot.facing, aim, opts.rig);
    var p1, p2, p3, sweepDir;

    if (spot.name === "right") {
        p3 = {
            x: ring.x + ring.width,
            y: clamp(p0.y, ring.y + 6, ring.y + Math.max(6, ring.height - 6))
        };
        var rSpan = Math.max(14, Math.abs(p0.x - p3.x));
        p1 = { x: p0.x - rSpan * 0.35, y: p0.y - 8 };
        p2 = { x: p3.x + rSpan * 0.35, y: p3.y - 5 };
        sweepDir = 3;
    } else if (spot.name === "above") {
        p3 = {
            x: clamp(p0.x, ring.x + 10, ring.x + Math.max(10, ring.width - 10)),
            y: ring.y
        };
        var aSpan = Math.max(14, Math.abs(p3.y - p0.y));
        p1 = { x: p0.x + 9, y: p0.y + aSpan * 0.35 };
        p2 = { x: p3.x + 5, y: p3.y - aSpan * 0.35 };
        sweepDir = 0;
    } else if (spot.name === "below") {
        p3 = {
            x: clamp(p0.x, ring.x + 10, ring.x + Math.max(10, ring.width - 10)),
            y: ring.y + ring.height
        };
        var bSpan = Math.max(14, Math.abs(p0.y - p3.y));
        p1 = { x: p0.x + 9, y: p0.y - bSpan * 0.35 };
        p2 = { x: p3.x + 5, y: p3.y + bSpan * 0.35 };
        sweepDir = 1;
    } else if (spot.name === "gap") {
        var targetX = spot.target ? spot.target.x + 10 : p0.x + 14;
        p3 = {
            x: clamp(targetX, ring.x + 8, ring.x + Math.max(8, ring.width - 8)),
            y: clamp(p0.y, ring.y + 6, ring.y + Math.max(6, ring.height - 6))
        };
        var gSpan = Math.max(12, Math.abs(p3.x - p0.x));
        p1 = { x: p0.x + gSpan * 0.35, y: p0.y - 8 };
        p2 = { x: p3.x - gSpan * 0.35, y: p3.y - 5 };
        sweepDir = 2;
    } else {
        // "left"
        p3 = {
            x: ring.x,
            y: clamp(p0.y, ring.y + 6, ring.y + Math.max(6, ring.height - 6))
        };
        var lSpan = Math.max(14, Math.abs(p3.x - p0.x));
        p1 = { x: p0.x + lSpan * 0.35, y: p0.y - 8 };
        p2 = { x: p3.x - lSpan * 0.35, y: p3.y - 5 };
        sweepDir = 2;
    }

    return cropSpec(p0, p1, p2, p3, ring, sweepDir, opts.margin);
}

var exported = {
    MARGIN: MARGIN,
    FLICK_POSE: FLICK_POSE,
    wandTip: wandTip,
    starOrigin: starOrigin,
    tailPoint: tailPoint,
    cropSpec: cropSpec,
    streamsFromWand: streamsFromWand,
    assistantArc: assistantArc,
    settingsArc: settingsArc
};

if (typeof module !== "undefined" && module.exports)
    module.exports = exported;
