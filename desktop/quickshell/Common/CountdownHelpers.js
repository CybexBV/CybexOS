// Reminder countdowns read in whole minutes (and hours) until their final
// minute, then in whole seconds. Everything here takes the time left in
// milliseconds, so a view can wake exactly when a label changes instead of
// re-reading a seconds clock for as long as it is open.

function remainingLabel(leftMs, format) {
    var fill = format || fillTemplate;
    var seconds = Math.max(0, Math.ceil(Number(leftMs) / 1000));
    if (seconds < 60)
        return fill("%1s", [seconds]);
    var minutes = Math.ceil(seconds / 60);
    if (minutes < 60)
        return fill("%1m", [minutes]);
    var hours = Math.floor(minutes / 60);
    return fill("%1h %2m", [hours, minutes % 60]);
}

// The compact units above, whole, so a view can pass I18n.format and
// translate them (tests/quickshell/i18n-keys.cjs lists them).
var REMAINING_FORMATS = ["%1s", "%1m", "%1h %2m"];

function fillTemplate(template, values) {
    return template.replace(/%([1-9])/g, function (match, digit) {
        var value = values[Number(digit) - 1];
        return value === undefined ? match : String(value);
    });
}

// Milliseconds until remainingLabel(leftMs) next reads differently, or 0 once
// the countdown has run out. A minute label steps when the time left reaches
// a whole minute; inside the final minute the label steps every second.
function nextChangeMs(leftMs) {
    var left = Number(leftMs);
    if (!(left > 0))
        return 0;
    var unit = left > 60000 ? 60000 : 1000;
    return left - unit * (Math.ceil(left / unit) - 1);
}

// The soonest label change across due times given in epoch seconds, or 0
// when nothing is still counting down.
function soonestChangeMs(dueSecs, nowMs) {
    var list = (Array.isArray(dueSecs) || dueSecs instanceof Array) ? dueSecs : [];
    var wait = 0;
    for (var i = 0; i < list.length; i++) {
        var next = nextChangeMs(Number(list[i]) * 1000 - nowMs);
        if (next > 0 && (wait === 0 || next < wait))
            wait = next;
    }
    return wait;
}

// The time left in the whole units remainingLabel steps by, for a view that
// words them itself ("14 min", "1 h 5 min", "45 sec" in the Reminders
// popover). It changes exactly where remainingLabel does, so nextChangeMs
// wakes such a view on time too. `seconds` is set only inside the final
// minute; `hours` and `minutes` only outside it.
function remainingParts(leftMs) {
    var left = Number(leftMs);
    var seconds = left > 0 ? Math.ceil(left / 1000) : 0;
    if (seconds < 60)
        return { hours: 0, minutes: 0, seconds: seconds };
    var minutes = Math.ceil(seconds / 60);
    return { hours: Math.floor(minutes / 60), minutes: minutes % 60, seconds: 0 };
}

// The Reminders popover's quick times, in minutes: the choices Settings
// offers for the indicator's default reminder (SettingsHelpers.js).
var PRESET_MINUTES = [5, 15, 30, 60];

// Minutes typed in the popover's Other field, or 0 while it holds no time
// the reminder helper takes (a positive whole number).
function typedMinutes(text) {
    var value = String(text === undefined || text === null ? "" : text).trim();
    return /^[0-9]+$/.test(value) && Number(value) >= 1 ? Number(value) : 0;
}

// What the popover's time row shows chosen and Add uses. A number in the
// Other field takes over from the presets, so none of them shows chosen
// (and one that is not a time leaves nothing to add); an empty field returns
// to the last preset chosen.
function reminderChoice(lastPreset, otherText) {
    var typed = String(otherText === undefined || otherText === null ? "" : otherText).trim();
    if (typed === "") {
        var preset = PRESET_MINUTES.indexOf(Number(lastPreset)) >= 0 ? Number(lastPreset) : 0;
        return { preset: preset, minutes: preset };
    }
    return { preset: 0, minutes: typedMinutes(typed) };
}

// The first choice, from the indicator's default reminder length: that
// preset when it is one; otherwise the Other field holds it, over the first
// preset at least as long, which an emptied field returns to.
function initialReminderChoice(minutes) {
    var value = typedMinutes(minutes);
    if (PRESET_MINUTES.indexOf(value) >= 0)
        return { preset: value, other: "" };
    var fallback = PRESET_MINUTES[PRESET_MINUTES.length - 1];
    for (var i = 0; i < PRESET_MINUTES.length; i++) {
        if (PRESET_MINUTES[i] >= value) {
            fallback = PRESET_MINUTES[i];
            break;
        }
    }
    return { preset: fallback, other: value > 0 ? String(value) : "" };
}

if (typeof module !== "undefined" && module.exports) {
    module.exports = { remainingLabel: remainingLabel, REMAINING_FORMATS: REMAINING_FORMATS,
        nextChangeMs: nextChangeMs, soonestChangeMs: soonestChangeMs,
        remainingParts: remainingParts, PRESET_MINUTES: PRESET_MINUTES,
        typedMinutes: typedMinutes, reminderChoice: reminderChoice,
        initialReminderChoice: initialReminderChoice };
}
