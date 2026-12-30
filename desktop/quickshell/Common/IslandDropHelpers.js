.pragma library
.import "SpringHelpers.js" as SpringHelpers

// How a window drips out of the clock's island and is drawn back into it
// (IslandDrop.qml). The island, a neck and the window's shape are one liquid
// (Shaders/island_drop.frag); this decides where each of them is.
//
// Everything counts from the edge of the screen the island hangs on: `near` is
// the side of the window that faces it, `far` the other one, `x` the middle and
// `half` half of its width. An island is { x, left, right, depth }, the window's
// place { x, half, near, far }. `unit` is one pixel at the interface's own size.
// Kept free of Qt APIs so tests/quickshell/island-drop.test.cjs can run it.

function clamp(value, least, most) { return Math.min(most, Math.max(least, value)); }
function mix(a, b, part) { return a + (b - a) * part; }
function smooth(from, to, value) {
    var part = clamp((value - from) / (to - from), 0, 1);
    return part * part * (3 - 2 * part);
}

function mark(at, length) { return { at: at, to: at, speed: 0, length: length }; }

// The marks that hang on a spring of their own.
var MARKS = ["x", "near", "far", "half", "link"];
// What Hyprland rounds a window by (looknfeel.lua), and the size of a drop's end.
var ROUND = 16, DROP = 64;

function start(way, island, place, unit) {
    var out = way === "out", narrow = Math.min(island.left, island.right);
    return {
        way: way, unit: unit,
        // The neck holds, and the window is there to be seen through the shape.
        joined: out, mapped: !out, reveal: out ? 0 : 1, done: false,
        x: mark(out ? island.x : place.x, 260),
        near: mark(out ? -10 * unit : place.near, 360),
        far: mark(out ? island.depth - 10 * unit : place.far, 450),
        half: mark(out ? narrow * 0.78 : place.half, 330),
        link: mark(out ? 1 : 0, 180),
        // What the island gives when the neck snaps, and when it has swallowed.
        sway: 0, pace: 0
    };
}

// How far the neck stretches before it snaps: most of the way to the window's
// place, and never a thread across the whole screen.
function reach(island, place, unit) {
    return clamp((place.near - island.depth) * 0.62, 4 * unit, 150 * unit);
}

function aim(state, island, place) {
    var unit = state.unit, gap = state.near.at - island.depth, snap = reach(island, place, unit);
    var narrow = Math.min(island.left, island.right);
    // Going back, the shape first closes over the window and only reaches for
    // the island. It leaves the window's place once that is empty.
    var leaves = state.way === "in" && !state.mapped;
    if (!leaves) {
        var gone = (state.far.at - island.depth) / Math.max(1, place.far - island.depth);
        state.x.to = place.x;
        state.far.to = place.far; state.far.length = 450;
        // It hangs on the edge until it is heavy enough, and is narrow till then.
        state.near.to = state.way === "out" && gone > 0.3 ? place.near : -10 * unit;
        state.near.length = state.way === "out" ? 360 : 250;
        state.half.to = mix(Math.min(narrow * 0.78, place.half), place.half, smooth(0.3, 0.72, gone)); state.half.length = 330;
    } else {
        state.x.to = island.x;
        state.near.to = -10 * unit; state.near.length = 250;
        state.far.to = island.depth - 10 * unit; state.far.length = 400;
        state.half.to = narrow * 0.72; state.half.length = 330;
    }
    if (state.way === "in") {
        if (gap < Math.min(snap, 60 * unit))
            state.joined = true;
    } else if (state.joined && (gap > snap || gone > 0.985)) {
        state.joined = false;
        state.pace -= 190 * unit;
    }
    state.link.to = state.joined ? 1 : 0;
    state.link.length = state.joined ? 130 : 240;
}

// How much of the window shows through: once the shape has room for it, and only
// a window that is there. It comes no faster than the eye can follow.
function shown(state, place) {
    var tall = Math.max(1, place.far - place.near);
    return smooth(0.5, 0.86, state.half.at / Math.max(1, place.half))
        * smooth(0.45, 0.8, (state.far.at - Math.max(0, state.near.at)) / tall);
}

function advance(state, island, place, seconds) {
    var steps = Math.max(1, Math.ceil(seconds / 0.004)), part = seconds / steps;
    for (var n = 0; n < steps && !state.done; n++) {
        aim(state, island, place);
        for (var i = 0; i < MARKS.length; i++) {
            var spring = state[MARKS[i]];
            var next = SpringHelpers.step(spring.at - spring.to, spring.speed, spring.length, part);
            spring.at = spring.to + next.gap;
            spring.speed = next.speed;
        }
        rock(state, part);
        var wanted = state.mapped ? shown(state, place) : 0;
        state.reveal = Math.max(0, Math.min(wanted, state.reveal + part * (state.way === "in" ? -14 : 9)));
        if (state.way === "in") {
            if (state.far.at < island.depth + 6 * state.unit) {
                state.done = true;
                state.pace += 230 * state.unit;
            }
        } else if (state.mapped && off(state, place) < 0.4 && state.link.at < 0.01 && state.reveal > 0.995) {
            state.done = true;
        }
    }
}

// The island on a softer spring, which does pass its place.
function rock(state, seconds) {
    state.pace += (-950 * state.sway - 21 * state.pace) * seconds;
    state.sway += state.pace * seconds;
    if (Math.abs(state.sway) < 0.05 && Math.abs(state.pace) < 1.5)
        state.sway = state.pace = 0;
}

// How far the shape still is from the window's place. Its near side is always
// on the island's side of that place, so for what the window may show only the
// others count.
function short(state, place) {
    return Math.max(Math.abs(state.x.at - place.x), Math.abs(state.half.at - place.half), Math.abs(state.far.at - place.far));
}
function off(state, place) { return Math.max(short(state, place), Math.abs(state.near.at - place.near)); }

// What to draw now.
//
// The window lies under the shape, on a surface of its own. It is cut off inside
// the shape's edge (`inset`), and along that edge the shape stays solid (up to
// `from`, fading till `to`): as deep as it moves in a frame, and to nothing as
// it comes to rest.
function picture(state, island, place) {
    var unit = state.unit, narrow = Math.min(island.left, island.right);
    var gap = state.near.at - island.depth, stretch = clamp(gap / reach(island, place, unit), 0, 1);
    var grown = clamp(state.half.at / Math.max(1, place.half), 0, 1);
    var radius = Math.min(mix(DROP * unit, ROUND, smooth(0.25, 0.9, grown)), state.half.at,
        Math.max(1, (state.far.at - state.near.at) / 2));
    var end = Math.max(2, Math.min(narrow - 10 * unit, state.half.at) * mix(0.92, 0.42, stretch));
    var frame = Math.max(Math.abs(state.far.speed), Math.abs(state.half.speed)) / 60;
    var moving = smooth(0, 16, short(state, place));
    var inset = (radius * 0.3 + 2 + frame) * moving;
    return {
        x: state.x.at, near: state.near.at, far: state.far.at, half: state.half.at,
        radius: radius, reveal: state.reveal,
        inset: inset, from: inset + (frame + 2) * moving, to: inset + (frame + 2) * moving + 16 * moving,
        link: gap > -8 * unit ? clamp(state.link.at, 0, 1) : 0,
        neckX: clamp(island.x, state.x.at - state.half.at + Math.min(40 * unit, state.half.at),
            state.x.at + state.half.at - Math.min(40 * unit, state.half.at)),
        neckEnd: end, neckThin: mix(end * 0.9, 1.5 * unit, Math.pow(stretch, 0.7)),
        melt: mix(3, 26, clamp(state.link.at, 0, 1)) * unit,
        glow: clamp(state.link.at, 0, 1) * smooth(0.35, 1, stretch),
        // The window's own colour before any of it shows.
        tone: smooth(0.2, 0.5, grown)
    };
}

// "OUTPUT x y width height" (desktop/hypr/island_drop.lua), counted from that
// screen's top left corner, as a place; null for anything else.
function parsePlace(text, screens, bottom) {
    var parts = String(text).trim().split(" ");
    var screen = screens.find(function (item) { return item.name === parts[0]; });
    var numbers = parts.slice(1).map(Number);
    if (!screen || numbers.length !== 4 || !numbers.every(isFinite) || numbers[2] < 1 || numbers[3] < 1)
        return null;
    return { output: parts[0], place: placeOf(numbers[0], numbers[1], numbers[2], numbers[3], screen.height, bottom) };
}

function placeOf(x, y, width, height, screenHeight, bottom) {
    return { x: x + width / 2, half: width / 2,
        near: bottom ? screenHeight - y - height : y, far: bottom ? screenHeight - y : y + height };
}

// The part of the window that may show, in its own coordinates. None of it
// lies behind a shape that is still glass.
function cut(shape, place, bottom) {
    if (shape.reveal <= 0)
        return { x: 0, y: 0, width: 0, height: 0 };
    var left = shape.x - shape.half + shape.inset - (place.x - place.half);
    var width = 2 * (shape.half - shape.inset), tall = place.far - place.near;
    var near = Math.max(0, shape.near + shape.inset - place.near);
    var far = Math.min(tall, shape.far - shape.inset - place.near);
    var from = Math.max(0, left), to = Math.min(2 * place.half, left + width);
    return { x: from, y: bottom ? tall - Math.max(near, far) : near,
        width: Math.max(0, to - from), height: Math.max(0, far - near) };
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { start: start, advance: advance, rock: rock, picture: picture, reach: reach, off: off, shown: shown,
        parsePlace: parsePlace, placeOf: placeOf, cut: cut };
