// What the on-screen indicators say, without Qt, so Node can check it.

// The keyboard being typed on, out of `hyprctl devices -j`: whether Caps Lock
// is on, and which of its layouts is in use.
function keyboard(devices) {
    var list = (devices && devices.keyboards) || [];
    var main = list.find(function(entry) { return entry && entry.main === true; });
    if (!main)
        return null;
    var layouts = String(main.layout || "").split(",").map(function(name) { return name.trim(); });
    var variants = String(main.variant || "").split(",").map(function(name) { return name.trim(); });
    return {
        name: String(main.name || ""),
        caps: main.capsLock === true,
        layouts: layouts.filter(function(name) { return name !== ""; }).map(function(name, index) {
            return { layout: name, variant: variants[index] || "" };
        }),
        index: Math.max(0, Number(main.active_layout_index) || 0),
        label: String(main.active_keymap || "")
    };
}

function layoutKey(entry) {
    return entry.layout + (entry.variant ? ":" + entry.variant : "");
}

// The layouts as choices beside each other: `names` holds what the catalogue
// calls them; the one in use is named by the compositor until that is known.
function layoutChoices(board, names) {
    if (!board)
        return [];
    return board.layouts.map(function(entry, index) {
        var known = names ? names[layoutKey(entry)] : "";
        return { label: known || (index === board.index && board.label) || entry.layout.toUpperCase(),
            on: index === board.index };
    });
}

// A keyboard with one layout has nothing to switch, and Hyprland repeats the
// layout whenever it reads its configuration again. `before` holds the last
// layout of each keyboard; one not seen yet was on its first.
function layoutSwitched(board, before) {
    return !!board && board.layouts.length > 1 && board.index !== ((before || {})[board.name] || 0);
}

// Which player the media keys reached: the one whose song or state is not
// what it was when the key went down.
function changedPlayer(before, now) {
    return (now || []).find(function(entry) {
        var old = (before || []).find(function(candidate) { return candidate.key === entry.key; });
        return old ? old.state !== entry.state : entry.playing;
    }) || null;
}

// A lamp's level as brightness-control says it: "2 of 3".
function lampLevel(value, max) {
    var most = Number(max), level = Number(value);
    return most > 0 && level >= 0 ? Math.min(1, level / most) : -1;
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { keyboard: keyboard, layoutKey: layoutKey, layoutChoices: layoutChoices,
        layoutSwitched: layoutSwitched, changedPlayer: changedPlayer, lampLevel: lampLevel };
