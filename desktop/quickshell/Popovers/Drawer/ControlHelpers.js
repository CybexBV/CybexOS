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

// The battery's last day as lines over a chart of this size, oldest on the left
// (BatteryHistoryModel's columns: a level per hour, below zero for none, and
// whether it was read or lies between two readings). `read` and `guessed` are
// runs of points to draw a line through, `areas` what lies under them.
function chargeLine(columns, width, height) {
    var hours = columns || [], slot = width / Math.max(1, hours.length);
    var out = { read: [], guessed: [], areas: [] };
    function at(index) {
        var hour = hours[index];
        return hour && hour.level >= 0
            ? { x: (index + 0.5) * slot, y: 1 + (height - 2) * (1 - hour.level / 100), read: !!hour.measured } : null;
    }
    var area = null, run = null, kind = "";
    function close() {
        if (area)
            out.areas.push(area.concat([[area[area.length - 1][0], height]]));
        area = run = null;
        kind = "";
    }
    for (var i = 0; i < hours.length; i++) {
        var from = at(i), to = at(i + 1);
        if (!from) {
            close();
            continue;
        }
        // The first hour reaches back to the edge, the last one on to it.
        var start = i === 0 ? 0 : from.x;
        if (!area)
            area = [[start, height], [start, from.y]];
        if (start !== from.x)
            area.push([from.x, from.y]);
        var end = to ? [to.x, to.y] : [i === hours.length - 1 ? width : from.x, from.y];
        area.push(end);
        var next = from.read && (!to || to.read) ? "read" : "guessed";
        if (next !== kind) {
            run = [[start, from.y]];
            if (start !== from.x)
                run.push([from.x, from.y]);
            out[next].push(run);
            kind = next;
        }
        run.push(end);
    }
    close();
    return out;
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
        chargeLine: chargeLine, coverHeight: coverHeight };
