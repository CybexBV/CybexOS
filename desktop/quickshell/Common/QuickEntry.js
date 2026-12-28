// Reads one typed line on the Today panel: "bread in 15 min", "Lunch with Eva
// tomorrow at 1", "tandarts dinsdag om half 3". It takes the day and the time
// out of the line and keeps the rest as the title. English and Dutch are read
// whichever language the session speaks: people write as they think.
//
// Nothing is added from a guess alone. The panel shows what the line becomes
// before Enter, so an odd reading costs a look and not an appointment.
//
// Keep this file free of Qt APIs so the tests can run under Node.

var MINUTE_MS = 60000;
var DAY_MINUTES = 1440;

var NUMBERS = {
    a: 1, an: 1, one: 1, two: 2, three: 3, four: 4, five: 5, six: 6, seven: 7, eight: 8, nine: 9, ten: 10, eleven: 11,
    twelve: 12, fifteen: 15, twenty: 20, thirty: 30,
    een: 1, "één": 1, twee: 2, drie: 3, vier: 4, vijf: 5, zes: 6, zeven: 7, acht: 8, negen: 9, tien: 10, elf: 11,
    twaalf: 12, vijftien: 15, twintig: 20, dertig: 30
};
var WEEKDAYS = [["sunday", "zondag"], ["monday", "maandag"], ["tuesday", "dinsdag"], ["wednesday", "woensdag"],
    ["thursday", "donderdag"], ["friday", "vrijdag"], ["saturday", "zaterdag"]];
// Short names are also words ("do", "za", "sun"), so they count only after a
// word that leads to a day, or right before a time.
var SHORT_WEEKDAYS = [["sun", "zo"], ["mon", "ma"], ["tue", "tues", "di"], ["wed", "wo"], ["thu", "thur", "thurs", "do"],
    ["fri", "vr"], ["sat", "za"]];
var MONTHS = [["january", "januari", "jan"], ["february", "februari", "feb"], ["march", "maart", "mar", "mrt"], ["april", "apr"],
    ["may", "mei"], ["june", "juni", "jun"], ["july", "juli", "jul"], ["august", "augustus", "aug"],
    ["september", "sept", "sep"], ["october", "oktober", "oct", "okt"], ["november", "nov"], ["december", "dec"]];
// Where a part of the day starts when no time is given, in minutes.
var PARTS = { morning: 9 * 60, afternoon: 14 * 60, evening: 20 * 60 };
var PART_WORDS = {
    morning: "morning", ochtend: "morning", ochtends: "morning", morgens: "morning",
    afternoon: "afternoon", middag: "afternoon", middags: "afternoon",
    evening: "evening", night: "evening", avond: "evening", avonds: "evening"
};

function alternatives(groups) {
    var all = [];
    groups.forEach(function(group) { all = all.concat(group); });
    // Longest first, or "jan" would end "january" early.
    return all.sort(function(a, b) { return b.length - a.length; }).join("|");
}

function indexIn(groups, word) {
    var wanted = word.toLowerCase();
    for (var i = 0; i < groups.length; i++) {
        if (groups[i].indexOf(wanted) >= 0)
            return i;
    }
    return -1;
}

var NUM = "\\d{1,3}(?:[.,]\\d)?|" + alternatives([Object.keys(NUMBERS)]);
var MINUTES = "minutes?|minuten|minuutjes?|minuut|mins?|m";
var HOURS = "hours?|uurtjes?|uur|hrs?|h|u";
var END = "(?=[\\s,.!?]|$)";
// One time of day: hour, minutes (after ":", "." or "15u30"), am or pm, or a
// word that says it is a time.
var TIME = "(\\d{1,2})(?:[:.](\\d{2})|\\s?[uh](\\d{2}))?(?:\\s?(am|pm|a\\.m\\.|p\\.m\\.|uur|u|h|o'clock))?";
var AT = "(?:at|om|@|around|rond|tegen|vanaf|from|van)";

function rx(source) {
    return new RegExp("\\s" + source + END, "i");
}

var RELATIVE = [
    // "in half an hour", "over een half uur"
    [rx("(?:in|over)\\s+(?:half\\s+an?\\s+hour|an?\\s+half\\s+hour|(?:een\\s+)?half\\s?uur(?:tje)?)"), function() { return 30; }],
    [rx("(?:in|over)\\s+(?:a\\s+quarter\\s+of\\s+an\\s+hour|(?:een\\s+)?kwartier(?:tje)?)"), function() { return 15; }],
    [rx("(?:in|over)\\s+(?:an\\s+hour\\s+and\\s+a\\s+half|anderhalf\\s+uur)"), function() { return 90; }],
    [rx("(?:in|over)\\s+(" + NUM + ")\\s*(?:" + HOURS + ")\\s*(?:and|en)?\\s*(" + NUM + ")\\s*(?:" + MINUTES + ")?"), function(m) {
        return amount(m[1]) * 60 + amount(m[2]);
    }],
    [rx("(?:in|over)\\s+(" + NUM + ")\\s*(?:" + HOURS + ")"), function(m) { return Math.round(amount(m[1]) * 60); }],
    [rx("(?:in|over)\\s+(" + NUM + ")\\s*(?:" + MINUTES + ")"), function(m) { return Math.round(amount(m[1])); }]
];

function amount(text) {
    var word = String(text).toLowerCase();
    return NUMBERS[word] !== undefined ? NUMBERS[word] : Number(word.replace(",", "."));
}

function startOfDay(ms) {
    var date = new Date(ms);
    return new Date(date.getFullYear(), date.getMonth(), date.getDate());
}

function isoOf(date) {
    var pad = function(value) { return (value < 10 ? "0" : "") + value; };
    return date.getFullYear() + "-" + pad(date.getMonth() + 1) + "-" + pad(date.getDate());
}

function daysFrom(today, count) {
    return new Date(today.getFullYear(), today.getMonth(), today.getDate() + count);
}

// Minutes from local midnight at which that clock time falls on that day.
function msAt(iso, minutes) {
    var parts = iso.split("-").map(Number);
    return new Date(parts[0], parts[1] - 1, parts[2], 0, minutes).getTime();
}

function read(text, nowMs) {
    var typed = String(text || "").replace(/\s+/g, " ").trim();
    var rest = " " + typed.replace(/[’‘]/g, "'") + " ";
    var today = startOfDay(nowMs);
    var nowMinutes = new Date(nowMs).getHours() * 60 + new Date(nowMs).getMinutes();
    var found = { kind: "note", title: typed, date: "", start: -1, end: -1, due: 0 };
    if (/^\s(?:note|notitie)\s*:/i.test(rest)) {
        found.title = typed.replace(/^\S+?\s*:\s*/, "");
        return found;
    }

    function take(pattern) {
        var match = pattern.exec(rest);
        if (match)
            rest = rest.slice(0, match.index) + " " + rest.slice(match.index + match[0].length);
        return match;
    }

    // ---- from now ---------------------------------------------------------
    for (var i = 0; i < RELATIVE.length && found.due === 0; i++) {
        var ahead = take(RELATIVE[i][0]);
        if (ahead)
            found.due = nowMs + RELATIVE[i][1](ahead) * MINUTE_MS;
    }

    // ---- the day ----------------------------------------------------------
    var day = null;
    var part = "";
    var saidToday = false;
    function partOf(word) {
        return word ? PART_WORDS[word.trim().toLowerCase()] || "" : "";
    }
    var hit;
    var partAfter = "(\\s+(?:morning|afternoon|evening|night))?";
    if (found.due === 0) {
        if ((hit = take(rx("(?:(?:the\\s+)?day\\s+after\\s+tomorrow|overmorgen)" + partAfter)))) {
            day = daysFrom(today, 2);
            part = partOf(hit[1]);
        } else if ((hit = take(rx("morgen(ochtend|middag|avond)")))) {
            day = daysFrom(today, 1);
            part = partOf(hit[1]);
        } else if ((hit = take(rx("(?:tomorrow|morgen)" + partAfter)))) {
            day = daysFrom(today, 1);
            part = partOf(hit[1]);
        } else if ((hit = take(rx("(tonight|vanavond|vannacht|this\\s+evening|vanmiddag|this\\s+afternoon|vanochtend|vanmorgen|this\\s+morning|today|vandaag)")))) {
            day = today;
            saidToday = true;
            part = /night|evening|avond|nacht/i.test(hit[1]) ? "evening" : /middag|afternoon/i.test(hit[1]) ? "afternoon"
                : /ochtend|vanmorgen|morning/i.test(hit[1]) ? "morning" : "";
        } else if ((hit = take(rx("(?:in|over)\\s+(" + NUM + ")\\s*(days?|dagen|dag|weeks?|weken)")))) {
            day = daysFrom(today, Math.round(amount(hit[1])) * (/^w/i.test(hit[2]) ? 7 : 1));
        } else if ((hit = take(rx("(?:(?:on|op|next|volgende|komende|aanstaande|this|deze)\\s+)?(" + alternatives(WEEKDAYS) + ")(ochtend|middag|avond)?" + partAfter)))) {
            day = nextWeekday(today, indexIn(WEEKDAYS, hit[1]));
            part = partOf(hit[2] || hit[3]);
        } else if ((hit = take(rx("(?:on|op|next|volgende|komende)\\s+(" + alternatives(SHORT_WEEKDAYS) + ")" + partAfter)))) {
            day = nextWeekday(today, indexIn(SHORT_WEEKDAYS, hit[1]));
            part = partOf(hit[2]);
        } else if ((hit = take(new RegExp("\\s(mon|tue|tues|wed|thu|thurs|fri|sat|sun)(?=\\s+(?:at\\s+)?\\d)", "i")))) {
            day = nextWeekday(today, indexIn(SHORT_WEEKDAYS, hit[1]));
        } else if ((hit = take(rx("(?:(?:on|op)\\s+)?(\\d{4})-(\\d{2})-(\\d{2})")))) {
            day = dateFrom(today, Number(hit[3]), Number(hit[2]) - 1, Number(hit[1]));
        } else if ((hit = take(rx("(?:(?:on|op)\\s+)?(?:(?:the|de)\\s+)?(\\d{1,2})(?:st|nd|rd|th|e|ste|de)?\\s+(?:of\\s+)?(" + alternatives(MONTHS) + ")\\.?(?:\\s+(\\d{4}))?")))) {
            day = dateFrom(today, Number(hit[1]), indexIn(MONTHS, hit[2]), hit[3] ? Number(hit[3]) : 0);
        } else if ((hit = take(rx("(?:(?:on|op)\\s+)?(" + alternatives(MONTHS) + ")\\s+(\\d{1,2})(?:st|nd|rd|th)?(?:,?\\s+(\\d{4}))?")))) {
            day = dateFrom(today, Number(hit[2]), indexIn(MONTHS, hit[1]), hit[3] ? Number(hit[3]) : 0);
        } else if ((hit = take(rx("(?:on\\s+the|op\\s+de)\\s+(\\d{1,2})(?:st|nd|rd|th|e|ste|de)")))) {
            day = dayOfMonth(today, Number(hit[1]));
        }
        if (day && part === "" && (hit = take(rx("(?:in\\s+the\\s+|'s\\s+)(morning|afternoon|evening|ochtends|morgens|middags|avonds)"))))
            part = partOf(hit[1]);
    }

    // ---- the time ---------------------------------------------------------
    var lasting = 0;
    if ((hit = take(rx("(?:for|gedurende)\\s+(" + NUM + ")\\s*(" + HOURS + "|" + MINUTES + ")")))
            || (hit = take(rx("(" + NUM + ")\\s*(" + HOURS + "|" + MINUTES + ")\\s+lang"))))
        lasting = Math.round(amount(hit[1]) * (/^[hu]/i.test(hit[2]) ? 60 : 1));

    function clock(hour, minutes, joined, suffix) {
        var h = Number(hour);
        var m = Number(minutes || joined || 0);
        if (h > 24 || m > 59 || h === 24 && m > 0)
            return -1;
        var half = String(suffix || "").toLowerCase().replace(/\./g, "");
        if (half === "am" || half === "pm")
            return h < 1 || h > 12 ? -1 : (h % 12 + (half === "pm" ? 12 : 0)) * 60 + m;
        // "08:30" and "13" say which half of the day they mean; "1" does not.
        if (h > 12 || h === 0 || String(hour).length === 2 && String(hour)[0] === "0")
            return h * 60 + m;
        return guess(h, m);
    }
    // The half of the day a bare hour most likely means: the one the day's
    // part says, else daytime, else what is still to come today.
    function guess(h, m) {
        if (part === "morning")
            return h * 60 + m;
        if (part === "evening" && h < 12 && h >= 4 || part === "afternoon" && h < 7 || part === "" && h < 7)
            return (h + 12) * 60 + m;
        var minutes = h * 60 + m;
        if (part === "" && h < 12 && minutes <= nowMinutes && (day === null || saidToday) && minutes + 720 > nowMinutes)
            return minutes + 720;
        return minutes;
    }
    if (found.due === 0) {
        if ((hit = take(rx("(?:from|van|at|om)\\s+" + TIME + "\\s*(?:-|–|to|till?|until|tot)\\s*" + TIME)))
                || (hit = take(rx("(?:between|tussen)\\s+" + TIME + "\\s*(?:and|en)\\s*" + TIME)))
                || (hit = take(rx("(\\d{1,2})([:.]\\d{2})()()\\s*(?:-|–|to|till?|until|tot)\\s*" + TIME)))
                || (hit = take(rx("(\\d{1,2})()()()\\s*(?:-|–|to)\\s*(\\d{1,2})(?:[:.](\\d{2}))?()\\s?(am|pm)")))) {
            // "1-3pm": the first takes the half the second names.
            found.start = clock(hit[1], String(hit[2] || "").replace(/^[:.]/, ""), hit[3],
                hit[4] || (/^[ap]/i.test(hit[8] || "") && Number(hit[1]) <= Number(hit[5]) ? hit[8] : ""));
            found.end = clock(hit[5], hit[6], hit[7], hit[8]);
            if (found.end >= 0 && found.end <= found.start && found.end + 720 > found.start && found.end + 720 <= DAY_MINUTES)
                found.end += 720;
        } else if ((hit = take(rx("(?:(at|om|rond|around)\\s+)?(half|kwart|quarter)\\s+(?:(past|over|to|voor)\\s+)?(" + NUM + ")(?:\\s+uur)?")))) {
            var hour = amount(hit[4]);
            var quarter = hit[2].toLowerCase() !== "half";
            var before = /^(?:to|voor)$/i.test(hit[3] || "");
            // "half 3" is 2:30 in Dutch and 3:30 after an English "at".
            if (hour >= 1 && hour <= 12 && (!quarter || hit[3]))
                found.start = quarter ? (before ? guess(hour === 1 ? 12 : hour - 1, 45) : guess(hour, 15))
                    : hit[3] || /^at$/i.test(hit[1] || "") ? guess(hour, 30) : guess(hour === 1 ? 12 : hour - 1, 30);
        } else if ((hit = take(rx("(?:(?:at|om)\\s+)?(noon|midday|midnight|middernacht)")))) {
            found.start = /^mid(?:night|dernacht)/i.test(hit[1]) ? 0 : 720;
            if (found.start === 0)
                day = daysFrom(day || today, 1);
        } else if ((hit = take(rx(AT + "\\s*" + TIME)))
                || (hit = take(rx("(\\d{1,2}):(\\d{2})()(?:\\s?(am|pm|uur))?")))
                || (hit = take(rx("(\\d{1,2})(?:[.](\\d{2}))?()\\s?(am|pm|uur|o'clock)")))
                || (hit = take(rx("(\\d{1,2})()[uh](\\d{2})()")))) {
            found.start = clock(hit[1], hit[2], hit[3], hit[4]);
        }
        if (found.start >= 0 && found.end < 0 && (hit = take(rx("(?:until|till?|tot)\\s+" + TIME)))) {
            found.end = clock(hit[1], hit[2], hit[3], hit[4]);
            if (found.end <= found.start && found.end + 720 > found.start)
                found.end += 720;
        }
        if (found.start >= DAY_MINUTES)
            found.start = -1;
        if (found.start < 0 && part !== "")
            found.start = PARTS[part];
        if (found.start >= 0 && lasting > 0)
            found.end = found.start + lasting;
        if (found.end <= found.start || found.end > DAY_MINUTES)
            found.end = -1;
        // A time that has passed means tomorrow, unless today was said.
        if (day === null && found.start >= 0)
            day = daysFrom(today, found.start <= nowMinutes ? 1 : 0);
        if (day !== null)
            found.date = isoOf(day);
    }

    // ---- what is left -----------------------------------------------------
    var asked = take(/^\s+(?:remind\s+me\s+(?:to|about|that|of)|remind\s+me|reminder(?:\s+to)?|herinner\s+me(?:\s+eraan)?(?:\s+(?:aan|dat|om))?|herinnering)\s*:?(?=\s)/i) !== null;
    var title = rest.replace(/\s+/g, " ").replace(/\s+([,.!?])/g, "$1").replace(/^[\s,.;:–-]+|[\s,;:–-]+$/g, "");
    found.kind = asked || found.due > 0 ? "reminder" : found.date !== "" ? "event" : "note";
    if (found.kind !== "note")
        found.title = title === "" ? "" : title.charAt(0).toUpperCase() + title.slice(1);
    return found;
}

// The next such weekday; the name of today means the one a week from now.
function nextWeekday(today, weekday) {
    var ahead = (weekday - today.getDay() + 7) % 7;
    return daysFrom(today, ahead === 0 ? 7 : ahead);
}

function dateFrom(today, day, month, year) {
    var date = new Date(year || today.getFullYear(), month, day);
    if (day < 1 || date.getMonth() !== month)
        return null;
    return !year && date < today ? new Date(today.getFullYear() + 1, month, day) : date;
}

function dayOfMonth(today, day) {
    for (var ahead = 0; ahead < 3; ahead++) {
        var date = new Date(today.getFullYear(), today.getMonth() + ahead, day);
        if (day >= 1 && date.getDate() === day && date >= today)
            return date;
    }
    return null;
}

// When a reminder rings, in ms. One without a time comes after the length
// the settings give reminders, or in the morning of the day it names.
function dueFor(found, nowMs, reminderMinutes) {
    if (found.due > 0)
        return found.due;
    if (found.date !== "" && found.start >= 0)
        return msAt(found.date, found.start);
    if (found.date !== "" && found.date !== isoOf(new Date(nowMs)))
        return msAt(found.date, PARTS.morning);
    return nowMs + reminderMinutes * MINUTE_MS;
}

// The event it becomes: { allDay, startMs, endMs }. A day without a time is
// the whole day; nothing at all is the next whole hour.
function eventFor(found, nowMs) {
    var hour = 60 * MINUTE_MS;
    if (found.due > 0) {
        var step = 5 * MINUTE_MS;
        var soon = Math.ceil(found.due / step) * step;
        return { allDay: false, startMs: soon, endMs: soon + hour };
    }
    if (found.date === "") {
        var next = Math.ceil((nowMs + 1) / hour) * hour;
        return { allDay: false, startMs: next, endMs: next + hour };
    }
    if (found.start < 0)
        return { allDay: true, startMs: msAt(found.date, 0), endMs: msAt(found.date, DAY_MINUTES) };
    return {
        allDay: false,
        startMs: msAt(found.date, found.start),
        endMs: msAt(found.date, found.end > found.start ? found.end : found.start + 60)
    };
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { read: read, dueFor: dueFor, eventFor: eventFor };
