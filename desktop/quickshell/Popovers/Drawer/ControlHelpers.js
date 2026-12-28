// Pure rules for the Control Center (DrawerPopover.qml and what it is made
// of). Keep this file free of Qt APIs so tests/quickshell/control-center.test.cjs
// runs the exact rules under Node.

// Which row a tray opens under. A tray is the detail of one thing on the
// Control Center, and stays beside it (docs/shell-states.md).
var SLOTS = {
    power: "head", session: "head",
    sound: "stage",
    network: "links", bluetooth: "links",
    focus: "switches", night: "switches", awake: "switches", add: "switches",
    system: "foot"
};

function slotFor(tray) {
    return SLOTS[tray] || "";
}

// The trays that are also panels of their own: each menubar glyph and
// `popouts open` name opens the Control Center with one of them out. The
// others belong to the Control Center alone.
var PANELS = { sound: "audio", network: "wifi", bluetooth: "bluetooth", power: "battery" };

function panelFor(tray) {
    return PANELS[tray] || "";
}

// The header's first line for a computer with a battery: how long it lasts,
// or how long until it is full. `kind` picks the sentence, `seconds` fills it.
function batteryHeadline(battery) {
    var seconds = Number(battery.seconds) || 0;
    if (battery.charging)
        return { kind: seconds > 0 ? "charging" : "status", seconds: seconds };
    if (battery.pluggedIn)
        return { kind: "status", seconds: 0 };
    return { kind: seconds > 0 ? "left" : "level", seconds: seconds };
}

// How serious a reading is: 0 fine, 1 worth a look, 2 act now.
function severity(value, look, act) {
    var number = Number(value);
    return !isFinite(number) ? 0 : number >= act ? 2 : number >= look ? 1 : 0;
}

// The one thing worth saying about a computer without a battery:
// "disk", "memory", "heat", or "" when there is nothing to say.
function concern(readings) {
    var worst = "", most = 0;
    ["disk", "memory", "heat"].forEach(function(key) {
        if ((readings[key] || 0) > most) {
            most = readings[key];
            worst = key;
        }
    });
    return worst;
}

// The newest notifications the Control Center shows at a glance: the first
// `limit` cards of the history's fold (NotifPolicy.historyFold), where a
// source's repeats stand behind its newest. { rows, more }.
function glance(fold, limit) {
    var shown = [], counted = 0;
    fold.entries.forEach(function(entry) {
        var at = fold.fold[entry.key];
        if (at && at.hidden)
            return;
        if (shown.length < limit) {
            shown.push({ entry: entry, count: at && at.lead && !at.open ? at.count : 1 });
            counted += shown[shown.length - 1].count;
        }
    });
    return { rows: shown, more: fold.entries.length - counted };
}

// The event the music's place shows while nothing plays: the one going on,
// else the next one. All-day events are not something to be on time for.
function nextEvent(events, nowMs, untilMs) {
    var next = null;
    (events || []).forEach(function(event) {
        if (!event || event.allDay || !(event.endMs > nowMs) || event.startMs > untilMs)
            return;
        if (next === null || event.startMs < next.startMs)
            next = event;
    });
    return next;
}

// How far a straight line across a rounded tile starts from its side,
// `depth` below (or above) the tile's edge: the corner's own curve.
function cornerInset(depth, radius) {
    var r = Math.max(0, Number(radius) || 0), d = Math.max(0, Number(depth) || 0);
    return d >= r ? 0 : r - Math.sqrt(r * r - (r - d) * (r - d));
}

function toHsl(r, g, b) {
    r /= 255; g /= 255; b /= 255;
    var max = Math.max(r, g, b), min = Math.min(r, g, b), l = (max + min) / 2, d = max - min;
    if (d === 0)
        return [0, 0, l];
    var s = d / (1 - Math.abs(2 * l - 1));
    var h = max === r ? ((g - b) / d + 6) % 6 : max === g ? (b - r) / d + 2 : (r - g) / d + 4;
    return [h / 6, s, l];
}

// The colour a cover is remembered by, for the volume beside it: the hue that
// glows most, which is its light parts rather than its large dark ones, made
// light enough to carry dark marks. `pixels` is RGBA, as a canvas gives it. A
// cover without colour gives a plain light grey.
function coverColour(pixels) {
    var bins = [], total = 0;
    for (var i = 0; i < 18; i++)
        bins.push({ weight: 0, x: 0, y: 0, s: 0 });
    for (var at = 0; at + 3 < pixels.length; at += 4) {
        var hsl = toHsl(pixels[at], pixels[at + 1], pixels[at + 2]);
        var weight = hsl[2] > 0.94 ? 0 : hsl[1] * Math.pow(hsl[2], 1.8) * (pixels[at + 3] / 255);
        var bin = bins[Math.min(17, Math.floor(hsl[0] * 18))];
        bin.weight += weight;
        bin.x += weight * Math.cos(hsl[0] * 2 * Math.PI);
        bin.y += weight * Math.sin(hsl[0] * 2 * Math.PI);
        bin.s += weight * hsl[1];
        total += weight;
    }
    var best = bins.reduce(function(a, b) { return b.weight > a.weight ? b : a; });
    if (total / Math.max(1, pixels.length / 4) < 0.02)
        return { h: 0, s: 0, l: 0.8 };
    var hue = Math.atan2(best.y, best.x) / (2 * Math.PI);
    return { h: (hue + 1) % 1, s: Math.min(1, Math.max(0.45, best.s / best.weight * 1.15)), l: 0.68 };
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { SLOTS: SLOTS, PANELS: PANELS, slotFor: slotFor, panelFor: panelFor,
        batteryHeadline: batteryHeadline, severity: severity, concern: concern, glance: glance,
        nextEvent: nextEvent, cornerInset: cornerInset, coverColour: coverColour };
