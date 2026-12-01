// The Power tab's battery history: the last 24 hours, one column per hour.
//
// Two sources meet here. UPower's own charge record (scripts/battery-history.py)
// gives the levels and whether the laptop was on external power; it is kept
// across reboots, so the chart is full from the first day. The shell's own
// hourly tallies (BatteryHistory.qml) give the time the screen was on and the
// time the shell saw the laptop awake. Keep this file free of Qt APIs so the
// same edge cases run under Node.

var HOUR = 3600;
var HOURS = 24;
// UPower's charge states that mean external power: charging, fully charged,
// and pending charge (held at a charge limit).
var PLUGGED_STATES = [1, 4, 5];
// UPower adds a 0% row in the unknown state each time it starts (every
// boot), as a break in its own record, often at the same second as the
// first real reading. It never records a real reading in that state.
var UNKNOWN_STATE = 0;
// The tallies older than this are dropped when the next one is recorded.
var KEEP = 26 * HOUR;

// Qt 6.12 sequences are arrays to `instanceof` only.
function isList(value) {
    return Array.isArray(value) || value instanceof Array;
}

function finite(value) {
    return typeof value === "number" && isFinite(value);
}

// The local hour `seconds` falls in, as epoch seconds.
function hourStart(seconds) {
    var date = new Date(seconds * 1000);
    date.setMinutes(0, 0, 0);
    return Math.floor(date.getTime() / 1000);
}

// battery-history.py's output, or null when it is not that.
function parseHistory(text) {
    var parsed;
    try {
        parsed = JSON.parse(String(text));
    } catch (error) {
        return null;
    }
    if (!parsed || !isList(parsed.batteries))
        return null;
    var batteries = [];
    for (var i = 0; i < parsed.batteries.length; i++) {
        var battery = parsed.batteries[i] || {};
        var points = [];
        var rows = isList(battery.history) ? battery.history : [];
        for (var j = 0; j < rows.length; j++) {
            var row = rows[j];
            if (!isList(row) || !finite(row[0]) || !finite(row[1]) || !finite(row[2])
                    || row[2] === UNKNOWN_STATE)
                continue;
            points.push({ at: row[0], level: Math.max(0, Math.min(100, row[1])), state: row[2] });
        }
        points.sort(function (a, b) { return a.at - b.at; });
        batteries.push({ energyFull: finite(battery.energyFull) && battery.energyFull > 0 ? battery.energyFull : 0,
            points: points });
    }
    return batteries;
}

// One laptop-wide series, oldest first: { at, level, plugged }. Two packs
// weigh by their size, as UPower's display device does; a point is made once
// every pack with a record has a reading, and the laptop is on external
// power while any pack says so.
function mergeSeries(batteries) {
    var packs = (batteries || []).filter(function (battery) { return battery.points.length > 0; });
    if (packs.length === 0)
        return [];
    var sized = packs.every(function (battery) { return battery.energyFull > 0; });
    var events = [];
    for (var i = 0; i < packs.length; i++)
        for (var j = 0; j < packs[i].points.length; j++)
            events.push({ pack: i, point: packs[i].points[j] });
    events.sort(function (a, b) { return a.point.at - b.point.at || a.pack - b.pack; });

    var current = [];
    var series = [];
    for (var e = 0; e < events.length; e++) {
        current[events[e].pack] = events[e].point;
        var ready = true;
        var weight = 0;
        var sum = 0;
        var plugged = false;
        for (var p = 0; p < packs.length; p++) {
            var reading = current[p];
            if (!reading) {
                ready = false;
                break;
            }
            var w = sized ? packs[p].energyFull : 1;
            weight += w;
            sum += reading.level * w;
            plugged = plugged || PLUGGED_STATES.indexOf(reading.state) >= 0;
        }
        if (!ready)
            continue;
        var point = { at: events[e].point.at, level: sum / weight, plugged: plugged };
        if (series.length > 0 && series[series.length - 1].at === point.at)
            series[series.length - 1] = point;
        else
            series.push(point);
    }
    return series;
}

// The shell's saved tallies, or none when the file is missing or unreadable.
function parseTallies(text) {
    try {
        var parsed = JSON.parse(String(text));
        if (!parsed || typeof parsed !== "object" || isList(parsed))
            return {};
        var tallies = {};
        for (var key in parsed) {
            var hour = parsed[key];
            if (!/^\d+$/.test(key) || !hour || typeof hour !== "object")
                continue;
            tallies[key] = {
                screen: finite(hour.screen) ? Math.max(0, Math.min(HOUR, hour.screen)) : 0,
                awake: finite(hour.awake) ? Math.max(0, Math.min(HOUR, hour.awake)) : 0
            };
        }
        return tallies;
    } catch (error) {
        return {};
    }
}

// Adds the time since the last record to the hourly tallies, keyed by the
// hour's start in epoch seconds (whole UTC hours, independent of the time
// zone). `held` is what was true since the last record and `now` what is
// true at this one: { at, screenOn }. Records further apart than maxGap span
// a suspend, and nothing is counted for it.
function recordTally(tallies, held, now, maxGap) {
    var next = {};
    for (var key in tallies)
        if (Number(key) > now.at - KEEP && Number(key) <= now.at)
            next[key] = tallies[key];
    if (!held || !(now.at > held.at) || now.at - held.at > maxGap)
        return next;

    var end;
    for (var t = Math.max(held.at, now.at - KEEP); t < now.at; t = end) {
        var start = t - t % HOUR;
        end = Math.min(start + HOUR, now.at);
        var hour = next[start] || { screen: 0, awake: 0 };
        next[start] = {
            screen: Math.min(HOUR, hour.screen + (held.screenOn ? end - t : 0)),
            awake: Math.min(HOUR, hour.awake + (end - t))
        };
    }
    return next;
}

function overlap(from, to, start, end) {
    return Math.max(0, Math.min(to, end) - Math.max(from, start));
}

// How much of [start, end) the tallies record, for one field. A tally's hour
// only partly inside it (a time zone off the whole hour) adds its share; the
// current hour's tally covers only the time up to now.
function tallied(tallies, field, start, end, now) {
    var total = 0;
    for (var key in tallies) {
        var from = Number(key);
        var to = Math.min(from + HOUR, now);
        var part = overlap(from, to, start, end);
        if (part > 0)
            total += (tallies[key][field] || 0) * part / (to - from);
    }
    return total;
}

// The chart: 24 columns, oldest first, each
//   { start, level, measured, plugged, screen, change }
// `level` is the charge at the hour's end (-1 before the record begins).
// `measured` says the hour has a reading of its own or the shell saw the
// laptop awake in it (the level held, so the last reading stands). An hour
// with neither was asleep or switched off: its level is estimated on the
// line from the last reading before the gap to the first one after it,
// which a drain while asleep or a charge while off follows closely enough
// at an hour's scale. `plugged` and
// `screen` are seconds; `change` is the level against the hour before, or
// null when that hour has none. `live` is the battery now, { level,
// plugged }, the record's last point. `used` adds up every drop, so charge
// used and charged back within the day still counts.
function chart(series, tallies, nowSeconds, live) {
    var points = (series || []).filter(function (point) { return point.at <= nowSeconds; });
    if (live && finite(live.level) && live.level >= 0)
        points.push({ at: nowSeconds, level: Math.min(100, live.level), plugged: !!live.plugged });
    var counts = tallies || {};

    var starts = [hourStart(nowSeconds)];
    while (starts.length < HOURS)
        starts.unshift(hourStart(starts[0] - 1));

    var columns = [];
    for (var c = 0; c < HOURS; c++) {
        var start = starts[c];
        var end = c + 1 < HOURS ? starts[c + 1] : nowSeconds;
        var level = -1;
        var last = null;
        var next = null;
        var own = false;
        var plugged = 0;
        for (var i = 0; i < points.length; i++) {
            var point = points[i];
            // A reading on the hour belongs to the hour it starts; the
            // current hour ends at the battery now.
            var inside = point.at < end || (c + 1 === HOURS && point.at === end);
            if (inside) {
                level = point.level;
                last = point;
            } else if (!next) {
                next = point;
            }
            if (inside && point.at >= start)
                own = true;
            var until = i + 1 < points.length ? points[i + 1].at : nowSeconds;
            if (point.plugged)
                plugged += overlap(point.at, until, start, end);
        }
        var awake = tallied(counts, "awake", start, end, nowSeconds);
        var measured = level >= 0 && (own || awake >= 60);
        // Asleep or off: on the line between the readings either side.
        if (!measured && last && next)
            level = last.level + (next.level - last.level) * (end - last.at) / (next.at - last.at);
        columns.push({
            start: start,
            level: level,
            measured: measured,
            plugged: Math.min(HOUR, plugged),
            screen: Math.min(HOUR, tallied(counts, "screen", start, end, nowSeconds)),
            change: null
        });
    }

    var screen = 0;
    var any = false;
    for (var n = 0; n < HOURS; n++) {
        screen += columns[n].screen;
        any = any || columns[n].level >= 0;
        if (n > 0 && columns[n - 1].level >= 0 && columns[n].level >= 0)
            columns[n].change = columns[n].level - columns[n - 1].level;
    }

    var used = 0;
    for (var u = 1; u < points.length; u++)
        if (points[u - 1].at >= starts[0])
            used += Math.max(0, points[u - 1].level - points[u].level);

    return { columns: columns, screen: screen, used: used, hasData: any };
}

// A level change as the tooltip shows it: one decimal while it is small.
function roundChange(change) {
    return Math.abs(change) < 9.95 ? Math.round(change * 10) / 10 : Math.round(change);
}

var exported = {
    HOUR: HOUR,
    HOURS: HOURS,
    PLUGGED_STATES: PLUGGED_STATES,
    hourStart: hourStart,
    parseHistory: parseHistory,
    mergeSeries: mergeSeries,
    parseTallies: parseTallies,
    recordTally: recordTally,
    chart: chart,
    roundChange: roundChange
};

if (typeof module !== "undefined" && module.exports)
    module.exports = exported;
