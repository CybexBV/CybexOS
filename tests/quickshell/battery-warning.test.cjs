// When an emptying battery says so, and in which words (Common/BatteryWarning.js).
const test = require("node:test");
const assert = require("node:assert/strict");
const { load } = require("./shell.cjs");

const W = load("BatteryWarning.js");
const at = W.DEFAULTS;

// Plays a battery's readings and returns what was said at which level.
function play(readings, told = "") {
    const said = [];
    for (const [percent, plugged] of readings) {
        const next = W.step(told, { laptop: true, percent, plugged: plugged === true }, at);
        told = next.told;
        if (next.raise)
            said.push(`${next.raise} ${percent}`);
        if (next.clear && plugged)
            said.push("gone");
    }
    return said;
}

test("each level is said once until the battery has charged", () => {
    assert.deepEqual(play([[40], [21], [20], [19], [18]]), ["low 20"]);
    assert.deepEqual(play([[20], [12], [6], [5], [4], [3]]), ["low 20", "critical 5"]);
    assert.deepEqual(play([[5], [6], [5]]), ["critical 5"], "a reading that wavers says nothing new");
    assert.deepEqual(play([[30], [4]]), ["critical 4"], "after sleep only the one that matters");
    assert.deepEqual(play([[19], [19, true], [22, true], [19]]), ["low 19", "gone", "gone"], "a minute at the charger is not charging");
    assert.deepEqual(play([[19], [30, true], [30], [20]]), ["low 19", "gone", "low 20"]);
});

test("the charger takes the message away, and a nearly empty battery says it again without one", () => {
    assert.deepEqual(play([[5], [5, true], [5]]), ["critical 5", "gone", "critical 5"]);
    assert.deepEqual(play([[15, true], [15]]), ["gone", "low 15"], "unplugged below the level");
});

test("nothing is said without a battery, or before its first reading", () => {
    assert.deepEqual(W.step("", { laptop: false, percent: 3, plugged: false }, at), { told: "", raise: "", clear: true });
    assert.deepEqual(play([[0], [80]]), []);
});

test("the levels are UPower's own, or all of its defaults when they can't be", () => {
    assert.deepEqual(W.levels("[UPower]\nPercentageLow=25.0\nPercentageCritical = 10\nPercentageAction=4\n"), { low: 25, critical: 10, action: 4 });
    for (const conf of ["", null, "PercentageLow=20\nPercentageCritical=30\nPercentageAction=2", "#PercentageLow=50\nPercentageCritical=10\nPercentageAction=3"])
        assert.deepEqual(W.levels(conf), W.DEFAULTS);
});

test("it says how long there is until the computer is put away, and what really happens then", () => {
    const text = (...args) => W.sentences(...args, at).map(([said, values]) =>
        values.reduce((all, value, index) => all.replace("%" + (index + 1), value), said)).join(" ");
    // Of the 15 minutes until it is empty, 9 are left before 2%.
    assert.equal(text("critical", 5, 900, "HybridSleep"), "About 9 minutes. After that the computer goes to sleep.");
    assert.equal(text("critical", 5, 900, "PowerOff"), "About 9 minutes. After that the computer turns off.");
    assert.equal(text("critical", 5, 900, "Hibernate"), "About 9 minutes. After that the computer keeps what is open and turns off.");
    assert.equal(text("critical", 5, 900, "Ignore"), "About 9 minutes.", "nothing is promised that won't happen");
    assert.equal(text("critical", 5, 900, ""), "About 9 minutes.", "nor before UPower has answered");
    assert.equal(text("critical", 5, 0, "PowerOff"), "Plug in the charger. At 2% the computer turns off.");
    assert.equal(text("critical", 2, 60, "PowerOff"), "Less than a minute. After that the computer turns off.");
    assert.equal(text("critical", 4, 120, "PowerOff"), "About a minute. After that the computer turns off.");
    assert.equal(text("low", 20, 2900, "PowerOff"), "About 45 minutes.", "with time to spare it only says how much");
    assert.equal(text("low", 20, 5300, "PowerOff"), "About 1 h 20 min.");
    assert.equal(text("low", 20, 4000, "PowerOff"), "About 1 h.");
});

test("every sentence it can say is in the catalogs' list", () => {
    const listed = new Set(W.texts());
    for (const action of ["PowerOff", "Hibernate", "HybridSleep", "Suspend", "Ignore", ""])
        for (const seconds of [0, 20, 100, 900, 4000, 6000])
            for (const level of ["low", "critical"])
                for (const [said] of W.sentences(level, 5, seconds, action, at))
                    assert.ok(listed.has(said), said);
});
