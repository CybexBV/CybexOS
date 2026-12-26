.pragma library

// How strongly a microphone's peak reads as a voice (DictationOrb.qml).
//
// PwNodePeakMonitor reports the cube root of the loudness, as volume sliders
// do: a silent room reads about 0.17 and speech about 0.5, so the difference
// only shows on a decibel scale. Rooms and microphones differ too, so the
// scale runs from the room's own noise to the loudest recent speech.

var QUIET = { floor: -45, loudest: -21 };

// How far above the room's noise a sound must be to count, and the least
// distance between the noise and full strength, in decibels.
var MARGIN = 9;
var SPAN = 24;

function decibels(peak) {
    return peak > 0.0001 ? 60 * Math.log(peak) / Math.LN10 : -240;
}

// The next state, with `voice` from 0 to 1, after `seconds` of `peak`.
function step(state, peak, seconds) {
    const db = decibels(peak);
    let floor = state.floor;
    // Nothing at all is a stream that has not started, not a quiet room.
    if (db > -90) {
        // Down with every pause between words, up slowly while there is sound.
        floor = db < floor ? floor + (db - floor) * (1 - Math.exp(-seconds * 12))
            : Math.min(db, floor + 1.5 * seconds);
        floor = Math.max(-75, Math.min(-28, floor));
    }
    const loudest = Math.max(db, floor + SPAN, state.loudest - 3 * seconds);
    const voice = Math.max(0, Math.min(1, (db - floor - MARGIN) / (loudest - floor - MARGIN)));
    return { floor: floor, loudest: loudest, voice: voice };
}

// Whether someone has spoken, and how long it has been quiet since. A sound
// must last a moment to count as speech: a key press does not.
var UNSPOKEN = { sounding: 0, spoke: false, silent: 0 };
var SPOKEN = 0.1;

// Seconds of silence that end a dictation: `chosen` in Settings, or 0 when only
// the speaker does. Even then a microphone nobody talks to is not left on.
var UNUSED = 30;
var FORGOTTEN = 60;

function patience(turn, chosen) {
    return !turn.spoke ? UNUSED : chosen > 0 ? chosen : FORGOTTEN;
}

function listen(turn, voice, seconds) {
    const sounding = voice > 0.15 ? turn.sounding + seconds : 0;
    const speaking = sounding >= SPOKEN;
    return { sounding: sounding, spoke: turn.spoke || speaking, silent: speaking ? 0 : turn.silent + seconds };
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { QUIET: QUIET, step: step, UNSPOKEN: UNSPOKEN, UNUSED: UNUSED, FORGOTTEN: FORGOTTEN,
        patience: patience, listen: listen };
