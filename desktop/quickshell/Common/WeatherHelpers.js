// Pure helpers for the Open-Meteo answer Common/Weather.qml asks for: reading
// it into the shell's shape, the next hours, the week's temperature scale and
// what they change. Keep this file free of Qt APIs so Node can test it.
//
// Every time in the answer is local to the place (`timezone=auto`), written
// "2026-12-17T13:00" without an offset. The machine running the shell may be
// in another time zone, so these strings are compared and cut as text and
// never turned into Date objects here.

var HOURS_SHOWN = 12;
// A chance this high makes an hour a wet one ("Rain until 12").
var RAIN_SUMMARY_AT = 40;
// Below these the hours and the days leave the chance out.
var HOUR_RAIN_SHOWN_AT = 30;
var DAY_RAIN_SHOWN_AT = 20;

var COMPASS = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"];

function finite(value) {
    return typeof value === "number" && isFinite(value);
}

function roundOr(value, fallback) {
    return finite(value) ? Math.round(value) : fallback;
}

// The array field `name` of `block`, or [] when the block or field is absent:
// an older or partial answer lacks the newer fields, and the views show what
// is there.
function column(block, name) {
    return block && (Array.isArray(block[name]) || block[name] instanceof Array) ? block[name] : [];
}

function compass(degrees) {
    if (!finite(degrees))
        return "";
    return COMPASS[((Math.round(degrees / 45) % 8) + 8) % 8];
}

// "08:46" from "2026-12-17T08:46", "" for anything else.
function clockPart(iso) {
    var match = /T(\d{2}):(\d{2})/.exec(String(iso || ""));
    return match ? match[1] + ":" + match[2] : "";
}

// { hours, minutes } from "08:46" or an ISO local time, or null.
function clockParts(text) {
    var match = /(?:^|T)(\d{1,2}):(\d{2})/.exec(String(text || ""));
    if (!match)
        return null;
    var hours = Number(match[1]);
    var minutes = Number(match[2]);
    return hours < 24 && minutes < 60 ? { hours: hours, minutes: minutes } : null;
}

// The hour an ISO local time falls in, as "2026-12-17T13".
function hourKey(iso) {
    var text = String(iso || "");
    return /^\d{4}-\d{2}-\d{2}T\d{2}/.test(text) ? text.slice(0, 13) : "";
}

// The index of the hourly slot holding `currentTime`: the last one that
// starts at or before it. -1 when there is no hourly block, no current time,
// or the answer's hours all lie after it.
function currentHourIndex(times, currentTime) {
    var key = hourKey(currentTime);
    if (key === "")
        return -1;
    var found = -1;
    for (var i = 0; i < times.length; i++) {
        var slot = hourKey(times[i]);
        if (slot === "")
            continue;
        if (slot <= key)
            found = i;
        else
            break;
    }
    return found;
}

// The next `count` hours from the one holding `current.time`, each
// { time: "13:00", hour: 13, code, temp, rain, isDay }. The first is "now":
// it takes the current reading's temperature, sky and day/night so the list
// agrees with the large reading above it. `rain` is null when the answer has
// no chance for that hour.
function hourWindow(answer, count) {
    var wanted = count === undefined ? HOURS_SHOWN : count;
    var hourly = answer ? answer.hourly : null;
    var cur = answer ? answer.current : null;
    var times = column(hourly, "time");
    var start = currentHourIndex(times, cur ? cur.time : "");
    if (start < 0)
        return [];
    var temps = column(hourly, "temperature_2m");
    var codes = column(hourly, "weather_code");
    var rains = column(hourly, "precipitation_probability");
    var days = column(hourly, "is_day");
    var out = [];
    for (var i = start; i < times.length && out.length < wanted; i++) {
        var parts = clockParts(times[i]);
        if (!parts)
            continue;
        var now = out.length === 0 && cur;
        var temp = now && finite(cur.temperature_2m) ? cur.temperature_2m : temps[i];
        var code = now && finite(cur.weather_code) ? cur.weather_code : codes[i];
        var isDay = now && finite(cur.is_day) ? cur.is_day : days[i];
        if (!finite(temp))
            continue;
        out.push({
            time: clockPart(times[i]),
            hour: parts.hours,
            code: finite(code) ? code : -1,
            temp: Math.round(temp),
            rain: roundOr(rains[i], null),
            isDay: finite(isDay) ? isDay === 1 : true
        });
    }
    return out;
}

// Today plus the days after it, each { date: "2026-12-17", code, lo, hi,
// rain, sunrise: "08:46", sunset: "16:29" }. `rain` is null and the two
// times are "" when the answer has no such field. A day missing its
// temperatures is left out rather than drawn as 0°.
function parseDays(answer) {
    var daily = answer ? answer.daily : null;
    var dates = column(daily, "time");
    var codes = column(daily, "weather_code");
    var highs = column(daily, "temperature_2m_max");
    var lows = column(daily, "temperature_2m_min");
    var rains = column(daily, "precipitation_probability_max");
    var rises = column(daily, "sunrise");
    var sets = column(daily, "sunset");
    var out = [];
    for (var i = 0; i < dates.length; i++) {
        if (!/^\d{4}-\d{2}-\d{2}$/.test(String(dates[i])) || !finite(highs[i]) || !finite(lows[i]))
            continue;
        out.push({
            date: dates[i],
            code: finite(codes[i]) ? codes[i] : -1,
            lo: Math.round(lows[i]),
            hi: Math.round(highs[i]),
            rain: roundOr(rains[i], null),
            sunrise: clockPart(rises[i]),
            sunset: clockPart(sets[i])
        });
    }
    return out;
}

// Everything the shell keeps from one answer. Throws when there is no current
// reading: without one there is nothing to show at all.
function parse(answer) {
    var cur = answer ? answer.current : null;
    if (!cur || !finite(cur.temperature_2m) || !finite(cur.weather_code))
        throw new Error("no current conditions");
    return {
        temp: Math.round(cur.temperature_2m),
        feels: roundOr(cur.apparent_temperature, Math.round(cur.temperature_2m)),
        humidity: roundOr(cur.relative_humidity_2m, -1),
        wind: roundOr(cur.wind_speed_10m, -1),
        windDir: compass(cur.wind_direction_10m),
        code: cur.weather_code,
        isDay: cur.is_day !== 0,
        hours: hourWindow(answer, HOURS_SHOWN),
        days: parseDays(answer)
    };
}

// One scale for the whole week's bars: the lowest low to the highest high,
// stretched to take in the current reading, and never narrower than one
// degree so a flat week still draws.
function weekRange(days, current) {
    var min = Infinity;
    var max = -Infinity;
    for (var i = 0; i < (days || []).length; i++) {
        if (finite(days[i].lo))
            min = Math.min(min, days[i].lo);
        if (finite(days[i].hi))
            max = Math.max(max, days[i].hi);
    }
    if (finite(current)) {
        min = Math.min(min, current);
        max = Math.max(max, current);
    }
    if (!isFinite(min) || !isFinite(max))
        return { min: 0, max: 1 };
    if (max - min < 1)
        max = min + 1;
    return { min: min, max: max };
}

// Where `value` sits on the week's scale, from 0 to 1.
function rangeFraction(range, value) {
    if (!range || !finite(value))
        return 0;
    var span = range.max - range.min;
    return span > 0 ? Math.max(0, Math.min(1, (value - range.min) / span)) : 0;
}

// Snow codes, so the summary says what will fall.
function snowy(code) {
    return (code >= 71 && code <= 77) || code === 85 || code === 86;
}

// A whole hour on a narrow row: "13" on a 24-hour clock, "1 PM" otherwise.
function hourLabel(hour, clock24) {
    return clock24 ? (hour < 10 ? "0" : "") + hour : (hour % 12 || 12) + (hour < 12 ? " AM" : " PM");
}

function wetCode(code) {
    return code >= 51 && code <= 99;
}

// What the next hours bring, for one line about them:
//   "until" it is wet now and dry from hour `index` on, "all" it stays wet,
//   "from" it is dry now and wet from hour `index`, "dry" it stays dry.
// `snow` says what falls. This hour counts as wet when it is falling now,
// the others when their chance reaches RAIN_SUMMARY_AT.
function turn(hours) {
    var list = hours || [];
    function wet(hour, now) {
        return now && wetCode(hour.code) || finite(hour.rain) && hour.rain >= RAIN_SUMMARY_AT;
    }
    if (list.length === 0)
        return { kind: "dry", index: -1, snow: false };
    var wetNow = wet(list[0], true);
    for (var i = 1; i < list.length; i++) {
        if (wet(list[i], false) !== wetNow)
            return { kind: wetNow ? "until" : "from", index: i, snow: snowy(list[wetNow ? 0 : i].code) };
    }
    return { kind: wetNow ? "all" : "dry", index: -1, snow: wetNow && snowy(list[0].code) };
}

// The sky a code is drawn as, numbered as Shaders/weather_sky.frag has them:
// clear, clouds, fog, rain, snow, thunder.
function skyKind(code) {
    if (code === 45 || code === 48)
        return 2;
    if (code >= 95)
        return 5;
    if (code >= 71 && code <= 77 || code === 85 || code === 86)
        return 4;
    return code >= 51 ? 3 : code >= 2 ? 1 : 0;
}

// The colours of the sky's tile from top to foot, by day and by night, each
// dark enough for white text (weather.test.cjs holds them to 4.5:1).
var SKIES = [
    { day: ["#1f5fa6", "#3271b3", "#42739f"], night: ["#0f1733", "#1d2a55", "#33416f"] },
    { day: ["#44566e", "#53667f", "#5b6f86"], night: ["#1a2233", "#2a3448", "#3f4b61"] },
    { day: ["#4f5b68", "#5b6773", "#646f7b"], night: ["#232a33", "#333c47", "#48525e"] },
    { day: ["#2f4666", "#47637f", "#5a7288"], night: ["#16202f", "#26384f", "#3b5066"] },
    { day: ["#4a617d", "#556d88", "#5f748a"], night: ["#1f2a40", "#33445e", "#4a5d78"] },
    { day: ["#2c2749", "#403a5f", "#565071"], night: ["#1a1730", "#2b2745", "#433e5e"] }
];

function skyColours(code, day) {
    var sky = SKIES[skyKind(code)];
    return day ? sky.day : sky.night;
}

var exported = {
    HOURS_SHOWN: HOURS_SHOWN,
    RAIN_SUMMARY_AT: RAIN_SUMMARY_AT,
    HOUR_RAIN_SHOWN_AT: HOUR_RAIN_SHOWN_AT,
    DAY_RAIN_SHOWN_AT: DAY_RAIN_SHOWN_AT,
    compass: compass,
    clockPart: clockPart,
    clockParts: clockParts,
    currentHourIndex: currentHourIndex,
    hourWindow: hourWindow,
    parseDays: parseDays,
    parse: parse,
    weekRange: weekRange,
    rangeFraction: rangeFraction,
    snowy: snowy,
    hourLabel: hourLabel,
    turn: turn,
    skyKind: skyKind,
    skyColours: skyColours,
    SKIES: SKIES
};

if (typeof module !== "undefined" && module.exports)
    module.exports = exported;
