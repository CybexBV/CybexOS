import QtQuick
import "../../Common"
import "../../Common/NotesHelpers.js" as NotesHelpers
import "../../Common/SettingsHelpers.js" as SettingsHelpers

// The five colours as a card wears them: a tint of the panel in the dark, a
// tint of white in daylight. What is written on one is the shell's own ink,
// lifted where the tint would bring it under its contrast.
QtObject {
    id: root

    readonly property var tones: {
        const made = {};
        for (const color of NotesHelpers.COLORS)
            made[color.name] = make(color.hex);
        return made;
    }

    function make(hex) {
        const solid = share => SettingsHelpers.mixHex(Theme.dark ? Theme.popoutBg.toString() : "#ffffff", hex, share);
        const face = solid(Theme.dark ? 0.24 : 0.22);
        const lit = solid(Theme.dark ? 0.31 : 0.3);
        const ink = color => SettingsHelpers.ensureContrast(color.toString(), lit, 4.5);
        return {
            hex: hex,
            face: Theme.dark ? Qt.alpha(hex, 0.24) : face,
            lit: Theme.dark ? Qt.alpha(hex, 0.31) : lit,
            solid: face,
            hi: ink(Theme.textHi),
            mid: ink(Theme.textMid),
            dim: ink(Theme.textDim),
            red: ink(Theme.redText),
            mark: SettingsHelpers.ensureContrast(hex, lit, 3)
        };
    }

    function tone(name) {
        return tones[name] || tones.amber;
    }
}
