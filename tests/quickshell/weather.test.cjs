// The weather's data: what Common/Weather.qml asks Open-Meteo for, how
// WeatherHelpers.js reads the answer, and what the Today panel says of it.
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

test("a full answer becomes the reading, twelve hours and seven days", () => {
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
        ["12:00", "13:00", "14:00", "15:00", "16:00", "17:00", "18:00", "19:00", "20:00", "21:00", "22:00", "23:00"]);
    assert.deepEqual(forecast.hours.slice(0, 8).map(h => h.temp), [8, 9, 10, 9, 8, 7, 6, 5]);
    assert.deepEqual(forecast.hours.slice(0, 8).map(h => h.rain), [0, 0, 0, 40, 60, 50, 10, 10]);
    assert.deepEqual(forecast.hours.slice(0, 8).map(h => h.isDay),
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
        ["21:00", "22:00", "23:00", "00:00", "01:00", "02:00", "03:00", "04:00", "05:00", "06:00", "07:00", "08:00"]);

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
    assert.equal(partial.hours.length, 12);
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

test("one line says what the next hours change", () => {
    const hour = (h, rain, code = 3) => ({ hour: h, rain, code });
    const turn = hours => { const { kind, index, snow } = W.turn(hours); return [kind, index, snow]; };
    assert.deepEqual(turn([hour(10, 80, 61), hour(11, 65, 61), hour(12, 30)]), ["until", 2, false]);
    assert.deepEqual(turn([hour(10, 10), hour(11, 20), hour(12, 40, 61)]), ["from", 2, false]);
    assert.deepEqual(turn([hour(10, 10), hour(11, 70, 73)]), ["from", 1, true]);
    assert.deepEqual(turn([hour(10, 80, 61), hour(11, 90, 61)]), ["all", -1, false]);
    assert.deepEqual(turn([hour(10, 0), hour(11, 39)]), ["dry", -1, false]);
    // It is raining now, whatever the hour's chance says or leaves out.
    assert.deepEqual(turn([hour(10, null, 63), hour(11, null)]), ["until", 1, false]);
    assert.deepEqual(turn([]), ["dry", -1, false]);
    assert.deepEqual(turn(undefined), ["dry", -1, false]);
    assert.deepEqual([W.hourLabel(9, true), W.hourLabel(0, false), W.hourLabel(12, false), W.hourLabel(15, false)], ["09", "12 AM", "12 PM", "3 PM"]);
});

test("each sky has its own colours, dark enough for white text", () => {
    const { contrastRatio } = load("SettingsHelpers.js");
    assert.deepEqual([0, 1, 2, 3, 45, 61, 73, 80, 86, 95].map(W.skyKind), [0, 0, 1, 1, 2, 3, 4, 3, 4, 5]);
    assert.notDeepEqual(W.skyColours(61, true), W.skyColours(61, false));
    for (const sky of W.SKIES)
        for (const colour of [...sky.day, ...sky.night])
            assert.ok(contrastRatio("#ffffff", colour) >= 4.5, `${colour}: ${contrastRatio("#ffffff", colour).toFixed(2)}`);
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

test("Weather.qml asks for the hours and the week in the place's time", () => {
    const weather = read("Common/Weather.qml");
    assert.match(weather, /import "WeatherHelpers\.js" as WeatherHelpers/);
    assert.match(weather,
        /"&hourly=temperature_2m,weather_code,precipitation_probability,is_day"/);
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

test("the forecast reads out loud, in the place's own time", () => {
    const tray = read("Popovers/Today/ForecastTray.qml");
    assert.match(tray, /model: Weather\.hours[\s\S]*?Accessible\.name: \[index === 0 \? name : root\.placeClock\(modelData\.time\)/);
    assert.match(tray, /model: root\.week[\s\S]*?Accessible\.name: \[I18n\.formatDate\(date, "dddd"\)/);
    // Open-Meteo asks to be named beside what it gives.
    assert.match(tray, /"Open-Meteo"/);
    assert.match(tray, /"Offline · updated %1"/);
    assert.equal(W.HOUR_RAIN_SHOWN_AT, 30);
    assert.equal(W.DAY_RAIN_SHOWN_AT, 20);
    assert.equal(W.RAIN_SUMMARY_AT, 40);
    assert.doesNotMatch(tray, /SystemClock|WallClock/);
});
