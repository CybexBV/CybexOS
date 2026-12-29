// Pure rules for the Control Center and the menubar icons' panels
// (DrawerPopover.qml, StatusPopover.qml). Keep this file free of Qt APIs so
// tests/quickshell/control-center.test.cjs runs the exact rules under Node.

// How serious a reading is: 0 fine, 1 worth a look, 2 act now.
function severity(value, look, act) {
    var number = Number(value);
    return !isFinite(number) ? 0 : number >= act ? 2 : number >= look ? 1 : 0;
}

// The battery's mark for a level, as the menubar draws it.
function batteryGlyph(level, charging) {
    if (charging)
        return "battery_charging_full";
    var steps = [[95, "battery_full"], [80, "battery_6_bar"], [65, "battery_5_bar"], [50, "battery_4_bar"],
        [35, "battery_3_bar"], [20, "battery_2_bar"], [10, "battery_1_bar"]];
    for (var i = 0; i < steps.length; i++) {
        if (level >= steps[i][0])
            return steps[i][1];
    }
    return "battery_alert";
}

// What to say beside the battery's number: how long it lasts ("left"), until
// it is full ("full"), or only its state ("status").
function batteryLine(battery) {
    var seconds = Number(battery.seconds) || 0;
    if (seconds <= 0 || (battery.pluggedIn && !battery.charging))
        return { kind: "status", seconds: 0 };
    return { kind: battery.charging ? "full" : "left", seconds: seconds };
}

// The picture across the top gives up height before anything has to scroll:
// all of it where there is room, never less than its words need.
function coverHeight(full, least, available, rest) {
    if (!(available > 0))
        return full;
    return Math.max(least, Math.min(full, available - rest));
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { severity: severity, batteryGlyph: batteryGlyph, batteryLine: batteryLine,
        coverHeight: coverHeight };
