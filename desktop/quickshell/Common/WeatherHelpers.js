// Pure helpers for the Open-Meteo answer Common/Weather.qml asks for: reading
// it into the shell's shape, the next hours, the week's temperature scale and
// the rain summary. Keep this file free of Qt APIs so Node can test it.
//
// Every time in the answer is local to the place (`timezone=auto`), written
// "2026-12-17T13:00" without an offset. The machine running the shell may be
// in another time zone, so these strings are compared and cut as text and
// never turned into Date objects here.

var HOURS_SHOWN = 8;
// A chance this high in the next hours earns the "Rain from 14:00" summary.
var RAIN_SUMMARY_AT = 40;
// The hourly chart shows even a zero. The summary calls out a drop below
// 30%, and the compact week leaves out chances below 20%.
var HOUR_RAIN_SHOWN_AT = 30;
var DAY_RAIN_SHOWN_AT = 20;

var COMPASS = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"];

function finite(value) {
    return typeof value === "number" && isFinite(value);
}

function roundOr(value, fallback) {
    return finite(value) ? Math.round(value) : fallback;
}

// Keep the minus and degree signs together with the value in every view.
function degrees(value) {
    if (!finite(value))
        return "—";
    return (value < 0 ? "\u2212" : "") + Math.abs(value) + "\u00b0";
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
function forecastHours(answer, count) {
    var wanted = count === undefined ? HOURS_SHOWN : count;
    var hourly = answer ? answer.hourly : null;
    var cur = answer ? answer.current : null;
    var times = column(hourly, "time");
    var start = currentHourIndex(times, cur ? cur.time : "");
    var temps = column(hourly, "temperature_2m");
    var codes = column(hourly, "weather_code");
    var rains = column(hourly, "precipitation_probability");
    var days = column(hourly, "is_day");
    var feels = column(hourly, "apparent_temperature");
    var humidity = column(hourly, "relative_humidity_2m");
    var wind = column(hourly, "wind_speed_10m");
    var directions = column(hourly, "wind_direction_10m");
    var out = [];
    var byDate = {};
    for (var i = 0; i < times.length; i++) {
        var parts = clockParts(times[i]);
        if (!parts || !hourKey(times[i]))
            continue;
        var upcoming = start >= 0 && i >= start && out.length < wanted;
        var sample = parts.hours % 3 === 0;
        if (!upcoming && !sample)
            continue;
        var now = i === start;
        var temp = now && finite(cur.temperature_2m) ? cur.temperature_2m : temps[i];
        var code = now && finite(cur.weather_code) ? cur.weather_code : codes[i];
        var isDay = now && finite(cur.is_day) ? cur.is_day : days[i];
        if (!finite(temp))
            continue;
        var date = times[i].slice(0, 10);
        var reading = {
            date: date,
            now: now,
            time: clockPart(times[i]),
            hour: parts.hours,
            code: finite(code) ? code : -1,
            temp: Math.round(temp),
            rain: roundOr(rains[i], null),
            isDay: finite(isDay) ? isDay === 1 : true,
            feels: roundOr(now ? cur.apparent_temperature : feels[i], null),
            humidity: roundOr(now ? cur.relative_humidity_2m : humidity[i], -1),
            wind: roundOr(now ? cur.wind_speed_10m : wind[i], -1),
            windDir: compass(now ? cur.wind_direction_10m : directions[i])
        };
        if (upcoming)
            out.push(reading);
        if (sample) {
            var group = byDate[date] || (byDate[date] = []);
            if (!group.length || group[group.length - 1].hour !== parts.hours)
                group.push(reading);
        }
    }
    return { next: out, byDate: byDate };
}

function hourWindow(answer, count) {
    return forecastHours(answer, count).next;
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
    var hours = forecastHours(answer);
    return {
        currentTime: String(cur.time || ""),
        temp: Math.round(cur.temperature_2m),
        feels: roundOr(cur.apparent_temperature, Math.round(cur.temperature_2m)),
        humidity: roundOr(cur.relative_humidity_2m, -1),
        wind: roundOr(cur.wind_speed_10m, -1),
        windDir: compass(cur.wind_direction_10m),
        code: cur.weather_code,
        isDay: cur.is_day !== 0,
        hours: hours.next,
        byDate: hours.byDate,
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

// The first hour in the window whose chance reaches `threshold`, as
// { index, time, hour, snow }, or null when none does.
function rainSummary(hours, threshold) {
    var at = threshold === undefined ? RAIN_SUMMARY_AT : threshold;
    for (var i = 0; i < (hours || []).length; i++) {
        var hour = hours[i];
        if (finite(hour.rain) && hour.rain >= at)
            return { index: i, time: hour.time, hour: hour.hour, snow: snowy(hour.code) };
    }
    return null;
}

// Normalized vertical positions and monotone cubic tangents. The curve
// stays between readings, including at a flat peak or a missing value.
function chartPoints(hours, temperature) {
    var values = hours.map(h => temperature ? h.temp : h.rain);
    var lo = 0, hi = 100;
    if (temperature && values.length) {
        lo = Math.min.apply(null, values);
        hi = Math.max.apply(null, values);
        var pad = Math.max(0, (4 - (hi - lo)) / 2);
        lo -= pad;
        hi += pad;
    }
    var ys = values.map(v => finite(v) ? 1 - (v - lo) / (hi - lo) : null);
    var start = 0;
    return ys.map(function(y, i) {
        if (y === null)
            return null;
        var left = finite(ys[i - 1]);
        var right = finite(ys[i + 1]);
        if (!left)
            start = i;
        var a = left ? y - ys[i - 1] : 0;
        var b = right ? ys[i + 1] - y : 0;
        var slope = !left ? b : !right ? a : a * b > 0 ? 2 * a * b / (a + b) : 0;
        return { y: y, start: start, slope: slope };
    });
}

// A single lull, a gap or the end of the window isn't enough evidence.
function easing(hours) {
    if (!hours.length || !finite(hours[0].rain) || hours[0].rain < RAIN_SUMMARY_AT)
        return null;
    for (var i = 1; i < hours.length - 1; i++) {
        var a = hours[i], b = hours[i + 1];
        if (finite(a.rain) && finite(b.rain) && a.rain < HOUR_RAIN_SHOWN_AT
                && b.rain < HOUR_RAIN_SHOWN_AT && (a.hour + 1) % 24 === b.hour)
            return a.time;
    }
    return null;
}

function landscape(code, isDay, time, day) {
    var clock = clockParts(time);
    var rise = clockParts(day && day.sunrise);
    var set = clockParts(day && day.sunset);
    function distance(other) {
        return clock && other ? Math.abs((clock.hours - other.hours) * 60
            + clock.minutes - other.minutes) : Infinity;
    }
    var near = Math.min(distance(rise), distance(set));
    if (near <= 75)
        return code <= 2 && code >= 0 ? "sunrise" : "twilight";
    return !isDay ? "night" : code >= 0 && code <= 2 ? "sunny" : "overcast";
}

var exported = {
    chartPoints: chartPoints,
    degrees: degrees,
    easing: easing,
    landscape: landscape,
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
    rainSummary: rainSummary
};

if (typeof module !== "undefined" && module.exports)
    module.exports = exported;
