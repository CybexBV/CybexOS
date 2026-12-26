.pragma library

// Escape ends a dictation, but only while it listens: the rest of the time it
// belongs to the window in use. The orb never takes the keyboard, so Hyprland
// holds the key for it, bound here through `hyprctl eval` and let go as soon as
// it stops listening. The Lua travels with the shell rather than in a module of
// desktop/hypr: a compositor that started before an update would not have it.
//
// A shell that stops while it listens would leave Escape held. The next one
// lets go of it as it starts, and Hyprland itself does after LONGEST.

// Milliseconds: past the longest dictation (max_duration_secs, voxtype.toml).
var LONGEST = 330000;

function lua(held) {
    const release = "local held = rawget(_G, '__cybexos_dictation_escape'); "
        + "if held then _G.__cybexos_dictation_escape = nil; held:remove() end";
    if (!held)
        return release;
    return release + "; local key = hl.bind('Escape', hl.dsp.global('quickshell:dictationFinish'), "
        + "{ description = 'Dictation: Finish dictation' }); _G.__cybexos_dictation_escape = key; "
        + "hl.timer(function() if rawget(_G, '__cybexos_dictation_escape') == key then "
        + "_G.__cybexos_dictation_escape = nil; key:remove() end end, { type = 'oneshot', timeout = " + LONGEST + " })";
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { LONGEST: LONGEST, lua: lua };
