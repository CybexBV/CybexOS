// When an emptying battery says so, and in which words (BatteryWarning.qml).
.pragma library

// UPower's own levels where its settings don't say (UPower.conf(5)): "low",
// "critical", and the one at which it puts the computer away.
var DEFAULTS = { low: 20, critical: 5, action: 2 };
// How far above "low" the battery has to charge before it may say so again.
var CHARGED = 3;

// The levels in UPower.conf. As UPower does, all of them fall back together
// when they don't go down from one to the next. The warning leaves room to act.
function levels(conf) {
    var read = function(name) {
        var line = new RegExp("^\\s*Percentage" + name + "\\s*=\\s*([0-9]+(?:\\.[0-9]+)?)\\s*$", "m").exec(String(conf || ""));
        return line ? Number(line[1]) : NaN;
    };
    var found = { low: read("Low"), critical: read("Critical"), action: read("Action") };
    if (!(found.low <= 100 && found.low > found.critical && found.critical > found.action && found.action >= 0))
        found = DEFAULTS;
    return { low: found.low, critical: found.critical, action: found.action };
}

// What there is to say now: `told` is what was said since the battery last
// charged ("", "low" or "critical"), `raise` the card to put up, and `clear`
// says that the cards are no longer true.
function step(told, now, at) {
    if (!now.laptop || !(now.percent > 0))
        return { told: told, raise: "", clear: !now.laptop };
    var full = now.percent > at.low + CHARGED;
    if (now.plugged)
        return { told: full || told === "" ? "" : "low", raise: "", clear: true };
    if (now.percent <= at.critical)
        return { told: "critical", raise: told === "critical" ? "" : "critical", clear: false };
    if (now.percent <= at.low && told === "")
        return { told: "low", raise: "low", clear: false };
    return { told: full ? "" : told, raise: "", clear: full };
}

// UPower.GetCriticalAction() answers what it can really do here: sleeping
// needs swap on a disk, so without it "HybridSleep" becomes "PowerOff".
var ENDS = {
    PowerOff: ["After that the computer turns off.", "At %1% the computer turns off."],
    Hibernate: ["After that the computer keeps what is open and turns off.", "At %1% the computer keeps what is open and turns off."],
    HybridSleep: ["After that the computer goes to sleep.", "At %1% the computer goes to sleep."],
    Suspend: ["After that the computer goes to sleep.", "At %1% the computer goes to sleep."]
};

// How long there is until then, in minutes; -1 when nothing says so.
function minutesLeft(percent, seconds, at) {
    if (!(seconds > 0) || !(percent > 0))
        return -1;
    return Math.max(0, seconds * (percent - at.action) / percent / 60);
}

function timeText(minutes) {
    var whole = minutes >= 20 ? Math.round(minutes / 5) * 5 : Math.round(minutes);
    if (whole < 1)
        return ["Less than a minute.", []];
    if (whole === 1)
        return ["About a minute.", []];
    if (whole < 60)
        return ["About %1 minutes.", [whole]];
    return whole % 60 === 0 ? ["About %1 h.", [whole / 60]] : ["About %1 h %2 min.", [Math.floor(whole / 60), whole % 60]];
}

// The sentences under the title, each as its English text and what goes in it.
function sentences(level, percent, seconds, action, at) {
    var minutes = minutesLeft(percent, seconds, at);
    var end = level === "critical" && Object.prototype.hasOwnProperty.call(ENDS, action) ? ENDS[action] : null;
    if (minutes >= 0)
        return [timeText(minutes)].concat(end ? [[end[0], []]] : []);
    return [["Plug in the charger.", []]].concat(end ? [[end[1], [at.action]]] : []);
}

// All of them, for the catalogs (tests/quickshell/i18n-keys.cjs).
function texts() {
    var all = ["Plug in the charger."].concat([0, 1, 9, 60, 80].map(function(minutes) { return timeText(minutes)[0]; }));
    for (var action in ENDS)
        all = all.concat(ENDS[action]);
    return all;
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { DEFAULTS: DEFAULTS, levels: levels, step: step, minutesLeft: minutesLeft, sentences: sentences, texts: texts };
