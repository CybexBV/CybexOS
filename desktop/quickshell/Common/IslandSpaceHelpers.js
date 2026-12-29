// Whether windows on a workspace can have the strip beside the clock's island.
// No Qt in here, so tests/quickshell/island-space.test.cjs runs it in Node.

// A terminal's first line is always in use, whatever it shows right now.
var TERMINALS = /^(?:com\.mitchellh\.ghostty|ghostty|kitty|alacritty|org\.alacritty\.alacritty|foot|footclient|org\.wezfurlong\.wezterm|wezterm|org\.kde\.konsole|konsole|org\.gnome\.terminal|gnome-terminal(?:-server)?|org\.gnome\.console|org\.gnome\.ptyxis|xterm|st|rio|com\.raggesilver\.blackbox)$/i;

// How far a pixel may be from the rest of its row, of 255, and which part of
// all pixels may be further: the end of a divider is no text.
var NEAR = 16;
var STRAY = 0.006;
// A line is this many rows at most.
var LINE = 2;

function terminal(appClass) {
    return TERMINALS.test(String(appClass || ""));
}

// The tiled windows that would lie under the island, and which part of each:
// { address, appClass, x, width, height, windowWidth, windowHeight }.
// `windows` are Hyprland's own { address, class, at, size, floating, mapped,
// hidden, fullscreen, workspace }, `island` is { left, right, depth } in
// global coordinates and logical pixels, and `strip` what the workspace keeps
// free now.
function under(windows, options) {
    var origin = options.top, found = [];
    windows.forEach(function (item) {
        if (!item || !item.at || !item.size || item.floating || item.mapped === false || item.hidden
                || !item.workspace || item.workspace.id !== options.workspace)
            return;
        var top = item.at[1] - origin - (options.strip || 0);
        var height = Math.ceil(options.island.depth - top);
        var left = Math.max(item.at[0], options.island.left);
        var right = Math.min(item.at[0] + item.size[0], options.island.right);
        if (height <= 0 || right - left < 1)
            return;
        found.push({ address: item.address, appClass: item["class"] || "", x: Math.floor(left - item.at[0]),
            width: Math.ceil(right - left), height: height, windowWidth: item.size[0], windowHeight: item.size[1] });
    });
    return found;
}

// Nothing is drawn there: each row of the picture is one colour, and close to
// the row above it. A header with a line along it still counts; words, tabs,
// icons and a field that starts there don't.
// Where the picture itself has nothing, it failed or isn't known: no.
function empty(data, width, height) {
    var stray = 0, ground = -1, same = 0, other = 0;
    function far(a, b) {
        return Math.abs(data[a] - data[b]) > NEAR || Math.abs(data[a + 1] - data[b + 1]) > NEAR
            || Math.abs(data[a + 2] - data[b + 2]) > NEAR;
    }
    for (var y = 0; y < height; y++) {
        var row = y * width * 4, counts = {}, best = "", most = 0;
        for (var x = 0; x < width; x++) {
            var at = row + x * 4;
            var key = (data[at] >> 4) + "," + (data[at + 1] >> 4) + "," + (data[at + 2] >> 4);
            counts[key] = (counts[key] || 0) + 1;
            if (counts[key] > most) {
                most = counts[key];
                best = at;
            }
        }
        for (var i = 0; i < width; i++) {
            var pixel = row + i * 4;
            if (data[pixel + 3] === 0 || far(pixel, best))
                stray++;
        }
        if (ground >= 0 && far(best, ground)) {
            // The window's own edge is above its header.
            if (++other > LINE && same > LINE)
                return false;
            if (other > LINE) {
                ground = best;
                same = other;
                other = 0;
            }
        } else {
            ground = best;
            same++;
            other = 0;
        }
    }
    return width > 0 && height > 0 && stray <= width * height * STRAY;
}

// One look at a workspace. It gets the strip after two looks in a row found
// nothing there; one that finds something takes it back at once. A workspace
// that keeps changing its mind waits longer each time.
//
// `memory` is { free, seen, turns, until, last }; `clear` what this look
// found. Gives the memory after it, and `again`: in how many milliseconds to
// look once more (0: only when something changes).
var SURE = 1400;
var FIRST_WAIT = 8000;
var LONGEST_WAIT = 300000;
function look(memory, clear, now) {
    var next = Object.assign({ free: false, seen: 0, turns: 0, until: 0, last: 0 }, memory || {});
    next.again = 0;
    if (!clear) {
        if (next.free) {
            next.turns = now - next.last < 2 * LONGEST_WAIT ? next.turns + 1 : 1;
            next.last = now;
            next.until = now + Math.min(LONGEST_WAIT, FIRST_WAIT * Math.pow(2, next.turns - 1));
        }
        next.free = false;
        next.seen = 0;
        return next;
    }
    if (next.free)
        return next;
    if (now < next.until) {
        next.again = next.until - now;
        next.seen = 0;
        return next;
    }
    if (next.seen && now - next.seen >= SURE) {
        next.free = true;
        return next;
    }
    if (!next.seen)
        next.seen = now;
    next.again = Math.max(50, SURE - (now - next.seen));
    return next;
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { NEAR: NEAR, STRAY: STRAY, SURE: SURE, FIRST_WAIT: FIRST_WAIT, LONGEST_WAIT: LONGEST_WAIT,
        terminal: terminal, under: under, empty: empty, look: look };
