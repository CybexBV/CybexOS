// Night light's "Sunset to sunrise" (Common/SunHelpers.js), checked against
// the times NOAA's calculator gives.
process.env.TZ = "UTC";
const test = require("node:test");
const assert = require("node:assert/strict");
const { load } = require("./shell.cjs");
const Sun = load("SunHelpers.js");
const near = (ms, iso) => Math.abs(ms - Date.parse(iso)) < 4 * 60000;

test("the sun rises and sets when it does", () => {
    const winter = Sun.sunTimes(Date.parse("2026-12-28T12:00:00Z"), 52.37, 4.9);
    assert.ok(near(winter.rise, "2026-12-28T07:50:00Z"), new Date(winter.rise).toISOString());
    assert.ok(near(winter.set, "2026-12-28T15:33:00Z"), new Date(winter.set).toISOString());
    const summer = Sun.sunTimes(Date.parse("2026-06-21T12:00:00Z"), 40.71, -74.01);
    assert.ok(near(summer.rise, "2026-06-21T09:25:00Z"), new Date(summer.rise).toISOString());
    assert.ok(near(summer.set, "2026-06-22T00:31:00Z"), new Date(summer.set).toISOString());
});

test("night is between setting and rising, and knows its own end", () => {
    const at = iso => Sun.nightAt(Date.parse(iso), 52.37, 4.9);
    assert.equal(at("2026-12-28T12:00:00Z").night, false);
    assert.ok(near(at("2026-12-28T12:00:00Z").until, "2026-12-28T15:33:00Z"));
    assert.equal(at("2026-12-28T20:00:00Z").night, true);
    assert.ok(near(at("2026-12-28T20:00:00Z").until, "2026-12-29T07:50:00Z"));
    assert.equal(at("2026-12-28T03:00:00Z").night, true, "after midnight it is still that night");
});

test("where the sun stays up or down all day, night follows it", () => {
    assert.deepEqual(Sun.nightAt(Date.parse("2026-12-28T12:00:00Z"), 78.2, 15.6), { night: true, until: 0 });
    assert.deepEqual(Sun.nightAt(Date.parse("2026-06-21T00:00:00Z"), 78.2, 15.6), { night: false, until: 0 });
});

test("without a place the evening starts at eight", () => {
    assert.equal(Sun.nightAt(Date.parse("2026-12-28T19:00:00Z"), null, null).night, false);
    assert.deepEqual(Sun.nightAt(Date.parse("2026-12-28T21:00:00Z"), null, null),
        { night: true, until: Date.parse("2026-12-29T07:00:00Z") });
});

test("the time zone table's places are read as written", () => {
    assert.deepEqual(Sun.coordinates("+5222+00454"), { lat: 52 + 22 / 60, lon: 4 + 54 / 60 });
    const london = Sun.coordinates("+513030-0000731\n");
    assert.ok(Math.abs(london.lat - 51.5083) < 0.001 && Math.abs(london.lon + 0.1253) < 0.001);
    for (const bad of ["", "5222+00454", "+52", null])
        assert.equal(Sun.coordinates(bad), null);
});
