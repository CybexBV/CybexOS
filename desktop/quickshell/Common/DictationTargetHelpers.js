.pragma library

// Whether dictated words may still be typed: nothing that must not get them has
// the keyboard, and it is where it was when the dictation was stopped. `address`
// is a window's, or "" for none; `box` one of the shell's own places to type.
function allows(target, now) {
    if (!target || target.blocked || now.blocked)
        return false;
    return (target.address !== "" || target.box !== "")
        && now.address === target.address && now.box === target.box;
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { allows: allows };
