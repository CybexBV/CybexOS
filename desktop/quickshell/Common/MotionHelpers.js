// Pure helpers for the shell's small movements. Kept free of Qt APIs so
// tests/quickshell/subtle-motion.test.cjs can run them under Node.

// The keys a list draws while some of its rows are still moving out: `next`
// in its own order, with each key of `shown` that has gone from it kept right
// after the neighbour it stood behind.
function withLeaving(shown, next) {
    var result = (next || []).slice();
    (shown || []).forEach(function (key, index) {
        if (result.indexOf(key) !== -1)
            return;
        var at = 0;
        for (var i = index - 1; i >= 0; i--) {
            var found = result.indexOf(shown[i]);
            if (found !== -1) {
                at = found + 1;
                break;
            }
        }
        result.splice(at, 0, key);
    });
    return result;
}

// Which way a page moves in: 1 from the right (deeper, or further along the
// order), -1 from the left. `root`, when given, is the page every other one
// hangs under, wherever it sits in the order.
function direction(order, from, to, root) {
    if (from === to)
        return 0;
    if (root !== undefined && root !== "" && (from === root || to === root))
        return from === root ? 1 : -1;
    return (order || []).indexOf(to) >= (order || []).indexOf(from) ? 1 : -1;
}

// Two levels of one meter share most of their lines, so the lines that stay
// must not move while one blends into the other. Other marks also grow in.
function sameMeter(before, after) {
    var meters = ["wifi", "volume", "battery"];
    return meters.some(function (meter) {
        return String(before).indexOf(meter) === 0 && String(after).indexOf(meter) === 0;
    });
}

// The workspace a window was moved to, from Hyprland's `movewindowv2` event
// ("address,id,name"), or 0 for a special one (minimized, the scratchpad).
function windowMovedTo(data) {
    var id = Number(String(data || "").split(",")[1]);
    return id > 0 && Math.floor(id) === id ? id : 0;
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { withLeaving: withLeaving, direction: direction, sameMeter: sameMeter,
        windowMovedTo: windowMovedTo };
