// The weather popover's data: what Common/Weather.qml asks Open-Meteo for,
// how WeatherHelpers.js reads the answer, and the popover's layout contract.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir, load, untranslated } = require("./shell.cjs");

const W = load("WeatherHelpers.js");

function read(relative) {
    return untranslated(fs.readFileSync(path.join(shellDir, relative), "utf8"));
}

function pad(n) {
    return String(n).padStart(2, "0");
}

// An answer shaped like the one Weather.qml asks for: 48 hours from the
// place's midnight and seven days, all in the place's own clock. The same
// numbers the screenshot harness serves.
function answer(day = "2026-12-17", currentTime = day + "T12:00") {
    const start = new Date(day + "T00:00:00Z");
    const iso = (date, withTime) => date.toISOString().slice(0, withTime ? 16 : 10);
    const hours = Array.from({ length: 48 }, (_, h) => new Date(start.getTime() + h * 3600000));
    const days = Array.from({ length: 7 }, (_, d) => new Date(start.getTime() + d * 86400000));
    const temps = [3, 3, 2, 2, 2, 2, 3, 3, 4, 5, 6, 7, 8, 9, 10, 9, 8, 7, 6, 5, 5, 4, 4, 4,
        4, 4, 3, 3, 3, 3, 3, 3, 4, 4, 5, 6, 6, 6, 6, 5, 5, 4, 4, 3, 3, 3, 2, 2];
    const codes = [...Array(8).fill(3), 2, 2, 2, 2, 2, 0, 0, 61, 61, 61, 3, 3, 3, 3, 3, 3,
        ...Array(12).fill(61), ...Array(12).fill(3)];
    const rain = [...Array(15).fill(0), 40, 60, 50, ...Array(6).fill(10),
        ...Array(12).fill(80), ...Array(12).fill(20)];
    return {
        latitude: 52.37, longitude: 4.89, timezone: "Europe/Amsterdam",
        current: { time: currentTime, interval: 900, temperature_2m: 8.4, apparent_temperature: 5.9,
            relative_humidity_2m: 81, weather_code: 2, wind_speed_10m: 18.2, wind_direction_10m: 238,
            is_day: 1 },
        hourly: {
            time: hours.map(h => iso(h, true)),
            temperature_2m: temps.map(t => t + 0.3),
            weather_code: codes,
            precipitation_probability: rain,
            is_day: hours.map(h => h.getUTCHours() >= 9 && h.getUTCHours() < 17 ? 1 : 0)
        },
        daily: {
            time: days.map(d => iso(d, false)),
            weather_code: [2, 61, 3, 0, 3, 61, 3],
            temperature_2m_max: [10.2, 6.4, 7.1, 5.2, 6.0, 9.3, 8.1],
            temperature_2m_min: [2.8, 2.2, 1.1, -0.6, 2.0, 5.1, 4.2],
            precipitation_probability_max: [60, 80, 10, 0, 20, 60, 10],
            sunrise: days.map(d => iso(d, false) + "T08:46"),
            sunset: days.map(d => iso(d, false) + "T16:29")
        }
    };
}

test("a full answer becomes the reading, eight hours and seven days", () => {
    const forecast = W.parse(answer());
    assert.equal(forecast.temp, 8);
    assert.equal(forecast.feels, 6);
    assert.equal(forecast.humidity, 81);
    assert.equal(forecast.wind, 18);
    assert.equal(forecast.windDir, "SW");
    assert.equal(forecast.code, 2);
    assert.equal(forecast.isDay, true);

    assert.equal(forecast.hours.length, W.HOURS_SHOWN);
    assert.deepEqual(forecast.hours.map(h => h.time),
        ["12:00", "13:00", "14:00", "15:00", "16:00", "17:00", "18:00", "19:00"]);
    assert.deepEqual(forecast.hours.map(h => h.temp), [8, 9, 10, 9, 8, 7, 6, 5]);
    assert.deepEqual(forecast.hours.map(h => h.rain), [0, 0, 0, 40, 60, 50, 10, 10]);
    assert.deepEqual(forecast.hours.map(h => h.isDay),
        [true, true, true, true, true, false, false, false]);
    assert.equal(forecast.hours[3].hour, 15);

    assert.equal(forecast.days.length, 7);
    assert.deepEqual(forecast.days[0], { date: "2026-12-17", code: 2, lo: 3, hi: 10, rain: 60,
        sunrise: "08:46", sunset: "16:29" });
    assert.deepEqual(forecast.days.map(d => d.lo), [3, 2, 1, -1, 2, 5, 4]);
});

test("the hours start at the place's current hour, whatever the machine's clock says", () => {
    // Open-Meteo's current reading is a quarter-hour slot; the hour holding
    // it is "now". Only the answer's strings decide, never Date.now().
    const quarter = W.parse(answer("2026-12-17", "2026-12-17T21:45"));
    assert.equal(quarter.hours[0].time, "21:00");
    assert.equal(quarter.hours[0].temp, 8, "now takes the current reading, not the hourly one");
    assert.equal(quarter.hours[0].code, 2);
    assert.equal(quarter.hours[1].time, "22:00");
    assert.equal(quarter.hours[1].temp, 4);
    // Crossing midnight keeps going into the next day's hours.
    assert.deepEqual(quarter.hours.map(h => h.time),
        ["21:00", "22:00", "23:00", "00:00", "01:00", "02:00", "03:00", "04:00"]);

    // Near the end of the answer, the window shortens rather than wrapping.
    const late = W.parse(answer("2026-12-17", "2026-12-18T20:00"));
    assert.deepEqual(late.hours.map(h => h.time), ["20:00", "21:00", "22:00", "23:00"]);

    // A current time outside the hourly block has no hours to show.
    assert.deepEqual(W.parse(answer("2026-12-17", "2026-12-16T23:00")).hours, []);
    assert.equal(W.currentHourIndex(["2026-12-17T00:00", "2026-12-17T01:00"], ""), -1);
    assert.equal(W.currentHourIndex(["2026-12-17T00:00", "2026-12-17T01:00"], "2026-12-17T01:59"), 1);
});

test("an older or partial answer shows what it has", () => {
    // The answer the shell used to ask for: no hourly block, five days, no
    // rain chance, sunrise or sunset.
    const old = answer();
    delete old.hourly;
    for (const field of ["precipitation_probability_max", "sunrise", "sunset"])
        delete old.daily[field];
    for (const field of Object.keys(old.daily))
        old.daily[field] = old.daily[field].slice(0, 5);
    const forecast = W.parse(old);
    assert.deepEqual(forecast.hours, []);
    assert.equal(forecast.days.length, 5);
    assert.deepEqual(forecast.days[1], { date: "2026-12-18", code: 61, lo: 2, hi: 6, rain: null,
        sunrise: "", sunset: "" });

    // No daily block at all, a missing hourly chance, a day without
    // temperatures, and current readings without humidity or wind.
    const thin = answer();
    delete thin.daily;
    delete thin.hourly.precipitation_probability;
    delete thin.current.relative_humidity_2m;
    delete thin.current.wind_speed_10m;
    delete thin.current.wind_direction_10m;
    const partial = W.parse(thin);
    assert.deepEqual(partial.days, []);
    assert.equal(partial.hours.length, 8);
    assert.equal(partial.hours[4].rain, null);
    assert.equal(partial.humidity, -1);
    assert.equal(partial.wind, -1);
    assert.equal(partial.windDir, "");

    const gap = answer();
    gap.daily.temperature_2m_max[2] = null;
    assert.deepEqual(W.parse(gap).days.map(d => d.date).slice(0, 3),
        ["2026-12-17", "2026-12-18", "2026-12-20"], "a day without temperatures is left out");

    // Nothing current is nothing to show.
    assert.throws(() => W.parse({ daily: answer().daily }));
    assert.throws(() => W.parse(null));
});

test("the week's bars share one scale and the rain summary finds the first wet hour", () => {
    const forecast = W.parse(answer());
    const range = W.weekRange(forecast.days, forecast.temp);
    assert.deepEqual(range, { min: -1, max: 10 });
    assert.equal(W.rangeFraction(range, -1), 0);
    assert.equal(W.rangeFraction(range, 10), 1);
    assert.equal(W.rangeFraction(range, 4.5), 0.5);
    assert.equal(W.rangeFraction(range, 40), 1, "clamped to the bar");
    // The current reading stretches the scale; a flat week still draws.
    assert.deepEqual(W.weekRange([{ lo: 3, hi: 5 }], 9), { min: 3, max: 9 });
    assert.deepEqual(W.weekRange([{ lo: 4, hi: 4 }]), { min: 4, max: 5 });
    assert.deepEqual(W.weekRange([]), { min: 0, max: 1 });

    assert.deepEqual(W.rainSummary(forecast.hours), { index: 3, time: "15:00", hour: 15, snow: false });
    assert.equal(W.rainSummary(forecast.hours.slice(0, 3)), null);
    assert.equal(W.rainSummary([{ time: "09:00", hour: 9, code: 3, rain: null }]), null);
    assert.deepEqual(W.rainSummary([{ time: "09:00", hour: 9, code: 73, rain: 70 }]),
        { index: 0, time: "09:00", hour: 9, snow: true });
});

test("compass points and clock times", () => {
    assert.equal(W.compass(0), "N");
    assert.equal(W.compass(238), "SW");
    assert.equal(W.compass(359), "N");
    assert.equal(W.compass(-90), "W");
    assert.equal(W.compass(undefined), "");
    assert.equal(W.clockPart("2026-12-17T08:46"), "08:46");
    assert.equal(W.clockPart(""), "");
    assert.deepEqual(W.clockParts("08:46"), { hours: 8, minutes: 46 });
    assert.deepEqual(W.clockParts("2026-12-17T16:29"), { hours: 16, minutes: 29 });
    assert.equal(W.clockParts("25:00"), null);
    assert.equal(W.clockParts(""), null);
});

test("the week samples local dates every three hours, even across a skipped hour", () => {
    const data = answer();
    const hourly = data.hourly;
    hourly.apparent_temperature = Array(48).fill(-2.2);
    hourly.relative_humidity_2m = Array(48).fill(91);
    hourly.wind_speed_10m = Array(48).fill(12);
    hourly.wind_direction_10m = Array(48).fill(113);
    const parsed = W.parse(data);
    assert.equal(parsed.currentTime, data.current.time);
    assert.equal(parsed.hours[0].feels, 6);
    assert.equal(parsed.hours[1].feels, -2);
    assert.equal(parsed.hours[1].windDir, "SE");
    const tomorrow = parsed.byDate["2026-12-18"];
    assert.deepEqual(tomorrow.map(h => h.hour), [0, 3, 6, 9, 12, 15, 18, 21]);
    assert.equal(tomorrow[4].humidity, 91);
    assert.equal(tomorrow[4].wind, 12);
    assert.equal(tomorrow[4].now, false);
    hourly.time.splice(26, 1);
    assert.deepEqual(W.parse(data).byDate["2026-12-18"].map(h => h.hour), tomorrow.map(h => h.hour));
    delete data.hourly;
    assert.deepEqual(W.parse(data).byDate, {});
});

test("the summary needs a sustained drop and never treats missing data as dry", () => {
    const hours = chances => chances.map((rain, i) => ({ hour: (22 + i) % 24, rain, time: pad((22 + i) % 24) + ":00" }));
    assert.equal(W.easing(hours([90, 40, 29, 15])), "00:00");
    assert.equal(W.easing(hours([90, 29, 15, 50])), "23:00");
    for (const p of [[90, 30, 25], [90, 20, null], [86, 20, 70], [0, 1, 0], [null, 0, 0], []])
        assert.equal(W.easing(hours(p)), null);
    const gap = hours([90, 10, 10, 10]);
    gap.splice(2, 1);
    assert.equal(W.easing(gap), null);
});

test("weather readings have one minus and one degree sign, with a real zero", () => {
    assert.equal(W.degrees(-2), "−2°");
    assert.equal(W.degrees(-0), "0°");
    assert.equal(W.degrees(12), "12°");
    assert.equal(W.degrees(null), "—");
    const day = { sunrise: "08:44", sunset: "16:26" };
    assert.equal(W.landscape(51, false, "2026-12-31T07:30", day), "twilight");
    assert.equal(W.landscape(0, true, "16:00", day), "sunrise");
    assert.equal(W.landscape(0, true, "13:00", day), "sunny");
    assert.equal(W.landscape(3, false, "22:00", null), "night");
    assert.equal(W.landscape(3, true, "12:00", day), "overcast");
});

test("Weather.qml asks for the hours and the week in the place's time", () => {
    const weather = read("Common/Weather.qml");
    assert.match(weather, /import "WeatherHelpers\.js" as WeatherHelpers/);
    assert.match(weather,
        /"&hourly=temperature_2m,weather_code,precipitation_probability,is_day"/);
    assert.match(weather, /",apparent_temperature,relative_humidity_2m,wind_speed_10m,wind_direction_10m"/);
    assert.match(weather,
        /"&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset"/);
    assert.match(weather, /"&timezone=auto&forecast_days=7"/);
    // Fahrenheit readers get their wind in mph, and a unit switch is a new request.
    assert.match(weather, /\(imperial \? "&temperature_unit=fahrenheit&wind_speed_unit=mph" : ""\)/);
    assert.match(weather, /readonly property string windUnit: imperial \? "mph" : "km\/h"/);
    assert.match(weather, /const forecast = WeatherHelpers\.parse\(JSON\.parse\(text\)\);/);
    assert.match(weather, /hours = forecast\.hours;/);
    // `days` keeps the bar-facing { day, code, lo, hi } and adds the rest.
    assert.match(weather, /days = forecast\.days\.map\(day => Object\.assign\(\{\s*day: I18n\.formatDate\(new Date\(day\.date \+ "T12:00:00"\), "ddd"\)/);
    assert.match(weather, /onLocationSetChanged: \{[\s\S]{0,400}?hours = \[\];\s*days = \[\];/);
    assert.match(weather, /function describe\(code\) \{[\s\S]{0,80}return "Clear sky";/);
});

test("the weather popover takes the calendar's size and the design's two panes", () => {
    const sheet = read("Popovers/WeatherPopover.qml");
    const day = read("Popovers/DaySheetPopover.qml");

    // Two panes at the Day sheet's width, its pane floor and divider
    // geometry; one column at the popover width with no location.
    assert.match(sheet, /readonly property real preferredWidth: Weather\.locationSet \? Theme\.daySheetWidth : Theme\.popWidth/);
    assert.match(sheet, /readonly property real leftWidth: Math\.min\(Theme\.scaled\(266\), Math\.round\(innerWidth \* 0\.43\)\)/);
    assert.match(day, /readonly property real leftWidth: Math\.min\(Theme\.scaled\(266\),\s*Math\.round\(innerWidth \* 0\.43\)\)/,
        "the two panels split their panes alike");
    assert.match(sheet, /paneHeight: Math\.max\(Theme\.daySheetPaneHeight,\s*nowPane\.naturalHeight/,
        "the weather pane has the shared height floor");
    assert.match(day, /Math\.max\(Theme\.daySheetPaneHeight, leftColumn\.implicitHeight\)/,
        "the Day sheet has the shared height floor");
    assert.match(sheet, /Rectangle \{\s*width: 1\s*height: root\.paneHeight\s*color: Theme\.stroke/);

    // One header, a large reading with the degree drawn against the
    // number's ink, six tiles and a secondary "Change place".
    assert.match(sheet, /PopoverHeader \{\s*glyph: "place"\s*title: Weather\.place !== "" \? Weather\.place : "Weather"\s*detail: root\.freshness/);
    assert.match(sheet, /"Offline · updated %1"/);
    assert.match(sheet, /font\.pixelSize: Theme\.typography\.clock/);
    assert.match(sheet, /TextMetrics \{\s*id: numberInk[\s\S]*?TextMetrics \{\s*id: degreeInk/);
    for (const glyph of ["temperature", "droplet", "wind", "umbrella", "sunrise", "sunset"])
        assert.match(sheet, new RegExp(`DetailTile \\{[^}]*glyph: "${glyph}"`), glyph);
    assert.match(sheet, /ActionButton \{\s*id: changePlace[\s\S]{0,200}?glyph: "place"\s*label: "Change place"[\s\S]{0,80}?onTriggered: root\.setLocation\(\)/);
    assert.doesNotMatch(sheet, /ActionButton \{\s*id: changePlace[\s\S]{0,200}?primary: true/,
        "Change place is a secondary action");

    // Hours and days read out loud, at the thresholds the design shows.
    assert.match(sheet, /model: hoursTile\.empty[\s\S]*?Accessible\.name: \(now \? "Now"/);
    assert.match(sheet, /model: root\.week[\s\S]*?Accessible\.name: I18n\.formatDate\(date, "dddd"\)/);
    assert.equal(W.HOUR_RAIN_SHOWN_AT, 30);
    assert.equal(W.DAY_RAIN_SHOWN_AT, 20);
    assert.equal(W.RAIN_SUMMARY_AT, 40);

    // The no-location prompt sits under the header with the primary button.
    assert.match(sheet, /id: locationPrompt[\s\S]{0,300}?PopoverHeader \{[\s\S]{0,800}?ActionButton \{\s*primary: true\s*label: "Set location"/);

    // Every time shown is the forecast's own; nothing ticks while it is open.
    assert.doesNotMatch(sheet, /SystemClock|WallClock/);
});
