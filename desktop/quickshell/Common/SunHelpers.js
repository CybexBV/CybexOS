// When the sun rises and sets somewhere, worked out from the date and the
// place alone, so Night light's "Sunset to sunrise" never asks a server. The
// method is NOAA's sunrise equation; it is right to within a minute or two.
// Keep this file free of Qt APIs so tests/quickshell/sun-helpers.test.cjs
// runs it under Node.

var DAY_MS = 86400000;

function sin(degrees) { return Math.sin(degrees * Math.PI / 180); }
function cos(degrees) { return Math.cos(degrees * Math.PI / 180); }

// { rise, set } in milliseconds for the calendar day of `dayMs` in the
// computer's own time zone; where the sun stays up or down all day, rise and
// set are 0 and `up` says which.
function sunTimes(dayMs, lat, lon) {
    var date = new Date(dayMs);
    var noon = new Date(date.getFullYear(), date.getMonth(), date.getDate(), 12, 0, 0, 0).getTime();
    // Days since 1 January 2000, at this place's own noon.
    var n = Math.round(noon / DAY_MS + 2440587.5 - 2451545.0 + 0.0008 + lon / 360) - lon / 360;
    var anomaly = (357.5291 + 0.98560028 * n) % 360;
    var centre = 1.9148 * sin(anomaly) + 0.02 * sin(2 * anomaly) + 0.0003 * sin(3 * anomaly);
    var ecliptic = (anomaly + centre + 180 + 102.9372) % 360;
    var transit = 2451545.0 + n + 0.0053 * sin(anomaly) - 0.0069 * sin(2 * ecliptic);
    var sinDeclination = sin(ecliptic) * sin(23.4397);
    var cosDeclination = Math.cos(Math.asin(sinDeclination));
    // The sun's upper edge touches the horizon, bent by the air: -0.833°.
    var angle = (sin(-0.833) - sin(lat) * sinDeclination) / (cos(lat) * cosDeclination);
    if (angle >= 1)
        return { rise: 0, set: 0, up: false };
    if (angle <= -1)
        return { rise: 0, set: 0, up: true };
    var half = Math.acos(angle) * 180 / Math.PI / 360;
    var ms = function(julian) { return Math.round((julian - 2440587.5) * DAY_MS); };
    return { rise: ms(transit - half), set: ms(transit + half), up: true };
}

// Whether it is night now, and when that changes: { night, until }. `until`
// is 0 where it does not change for a day. Without a place (`lat` null) the
// evening starts at eight and the morning at seven.
function nightAt(nowMs, lat, lon) {
    var turns = [];
    for (var offset = -1; offset <= 1; offset++) {
        var now = new Date(nowMs);
        var day = new Date(now.getFullYear(), now.getMonth(), now.getDate() + offset, 12);
        if (lat === null || lat === undefined || !isFinite(lat) || !isFinite(lon)) {
            turns.push([new Date(day.getFullYear(), day.getMonth(), day.getDate(), 7).getTime(), false]);
            turns.push([new Date(day.getFullYear(), day.getMonth(), day.getDate(), 20).getTime(), true]);
            continue;
        }
        var sun = sunTimes(day.getTime(), lat, lon);
        if (sun.rise === 0) {
            if (offset === 0)
                return { night: !sun.up, until: 0 };
            continue;
        }
        turns.push([sun.rise, false]);
        turns.push([sun.set, true]);
    }
    turns.sort(function(a, b) { return a[0] - b[0]; });
    for (var i = 0; i < turns.length; i++) {
        if (turns[i][0] > nowMs)
            return { night: !turns[i][1], until: turns[i][0] };
    }
    return { night: turns.length > 0 && turns[turns.length - 1][1], until: 0 };
}

// "+5222+00454" or "+513030-0000731", as the time zone tables write a place
// (ISO 6709): { lat, lon }, or null.
function coordinates(text) {
    var match = /^([+-])(\d{2})(\d{2})(\d{2})?([+-])(\d{3})(\d{2})(\d{2})?$/.exec(String(text || "").trim());
    if (!match)
        return null;
    var value = function(sign, degrees, minutes, seconds) {
        return (sign === "-" ? -1 : 1) * (Number(degrees) + Number(minutes) / 60 + Number(seconds || 0) / 3600);
    };
    return { lat: value(match[1], match[2], match[3], match[4]),
        lon: value(match[5], match[6], match[7], match[8]) };
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { sunTimes: sunTimes, nightAt: nightAt, coordinates: coordinates };
