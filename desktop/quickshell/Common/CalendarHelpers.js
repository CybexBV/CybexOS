// Pure normalization, grouping and validation helpers for the EDS calendar
// bridge. Keep Qt APIs out of this file so the process/UI contract can be
// exercised by Node.

var DAY_MS = 24 * 60 * 60 * 1000;
var DEFAULT_COLOR = "#62a0ea";
var ISO_DATE_RE = /^(\d{4})-(\d{2})-(\d{2})$/;
var TIME_24_RE = /^(\d{1,2})[:.](\d{2})$/;
var TIME_COMPACT_RE = /^(\d{2})(\d{2})$/;
var TIME_12_RE = /^(\d{1,2})(?:[:.](\d{2}))?\s*([ap]\.?m\.?)$/i;
var HTTPS_URL_RE = /https:\/\/[^\s<>"')\]]+/i;
// Written out again: Qt escapes the slashes of a pattern's `source` twice.
var HTTPS_URLS_RE = /https:\/\/[^\s<>"')\]]+/gi;
// Sites whose links open a call. Any other link in an event is only a link.
var CALL_HOST_RE = /^(?:meet\.google\.com|(?:[\w-]+\.)*zoom\.us|(?:[\w-]+\.)*zoomgov\.com|teams\.(?:microsoft|live)\.com|(?:[\w-]+\.)*webex\.com|meet\.jit\.si|(?:[\w-]+\.)?whereby\.com|meet\.goto\.com|(?:[\w-]+\.)?gotomeeting\.com|facetime\.apple\.com|meet\.proton\.me)$/i;

function stringIn(value, fallback, limit) {
    var text = typeof value === "string" ? value : fallback;
    var max = limit === undefined ? 500 : limit;
    return text.slice(0, max);
}

function countIn(value) {
    return typeof value === "number" && Number.isFinite(value)
        ? Math.max(0, Math.floor(value)) : 0;
}

function colorIn(value) {
    return typeof value === "string" && /^#[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?$/.test(value)
        ? value : DEFAULT_COLOR;
}

function pad2(value) {
    return value < 10 ? "0" + value : String(value);
}

function normalizeAttendee(value) {
    if (!value || typeof value !== "object")
        return null;
    var name = stringIn(value.name, "", 160);
    var email = stringIn(value.email, "", 200);
    if (!name && !email)
        return null;
    return {
        name: name || email,
        email: email,
        status: stringIn(value.status, "", 32)
    };
}

function normalizeCalendar(value) {
    if (!value || typeof value !== "object")
        return null;
    return {
        uid: stringIn(value.uid, "", 300),
        name: stringIn(value.name, "Calendar", 160),
        color: colorIn(value.color),
        isOnline: value.isOnline === true,
        readonly: value.readonly === true,
        isDefault: value.isDefault === true,
        holidayLanguage: stringIn(value.holidayLanguage, "", 16),
        holidayRegion: stringIn(value.holidayRegion, "", 80)
    };
}

function normalizeEvent(value) {
    if (!value || typeof value !== "object")
        return null;
    var startMs = Number(value.startMs);
    var endMs = Number(value.endMs);
    if (!Number.isFinite(startMs) || !Number.isFinite(endMs) || endMs <= startMs)
        return null;
    var allDay = value.allDay === true;
    var rawAttendees = (Array.isArray(value.attendees) || value.attendees instanceof Array)
        ? value.attendees : [];
    var attendees = [];
    for (var i = 0; i < rawAttendees.length && attendees.length < 40; i++) {
        var attendee = normalizeAttendee(rawAttendees[i]);
        if (attendee)
            attendees.push(attendee);
    }
    var recurrenceId = stringIn(value.recurrenceId, "", 80);
    var occurrenceId = stringIn(value.occurrenceId, recurrenceId, 80);
    var recurrenceRule = stringIn(value.recurrenceRule, "", 240);
    return {
        id: stringIn(value.id, "", 700),
        uid: stringIn(value.uid, "", 300),
        calendarUid: stringIn(value.calendarUid, "", 300),
        calendar: stringIn(value.calendar, "Calendar", 160),
        color: colorIn(value.color),
        isOnline: value.isOnline === true,
        readonly: value.readonly === true,
        summary: stringIn(value.summary, "(Untitled event)", 500)
            || "(Untitled event)",
        location: stringIn(value.location, "", 500),
        description: stringIn(value.description, "", 4000),
        url: stringIn(value.url, "", 500),
        conference: stringIn(value.conference, "", 500),
        recurrenceId: recurrenceId,
        occurrenceId: occurrenceId,
        recurring: value.recurring === true || recurrenceId !== "" || recurrenceRule !== "",
        recurrenceRule: recurrenceRule,
        organizer: stringIn(value.organizer, "", 200),
        attendees: attendees,
        startMs: Math.floor(startMs),
        endMs: Math.floor(endMs),
        allDay: allDay
    };
}

function normalizePayload(value) {
    if (!value || typeof value !== "object" || (Array.isArray(value) || value instanceof Array))
        return null;

    var calendars = (Array.isArray(value.calendars) || value.calendars instanceof Array)
        ? value.calendars.map(normalizeCalendar).filter(function(item) { return item !== null; })
        : [];
    var seen = {};
    var events = [];
    if ((Array.isArray(value.events) || value.events instanceof Array)) {
        value.events.forEach(function(raw) {
            var event = normalizeEvent(raw);
            if (!event)
                return;
            var identity = "$" + (event.id || event.calendarUid + "\n" + event.uid
                + "\n" + event.summary + "\n" + event.startMs + "\n" + event.endMs);
            if (seen[identity])
                return;
            seen[identity] = true;
            events.push(event);
        });
    }
    events.sort(function(a, b) {
        return a.startMs - b.startMs || a.endMs - b.endMs
            || a.summary.localeCompare(b.summary);
    });

    var sourceErrors = (Array.isArray(value.sourceErrors) || value.sourceErrors instanceof Array)
        ? value.sourceErrors.filter(function(item) {
            return item && typeof item === "object";
        }).map(function(item) {
            return {
                calendar: stringIn(item.calendar, "Calendar", 160),
                message: stringIn(item.message, "calendar could not be read", 200)
            };
        }) : [];

    return {
        available: value.available !== false,
        error: stringIn(value.error, "", 300),
        goaError: stringIn(value.goaError, "", 300),
        onlineAccounts: countIn(value.onlineAccounts),
        onlineCalendarAccounts: countIn(value.onlineCalendarAccounts),
        calendars: calendars,
        events: events,
        sourceErrors: sourceErrors,
        rangeStartMs: Number.isFinite(Number(value.rangeStartMs))
            ? Number(value.rangeStartMs) : 0,
        rangeEndMs: Number.isFinite(Number(value.rangeEndMs))
            ? Number(value.rangeEndMs) : 0
    };
}

// Half-open ranges make adjacent all-day events unambiguous: an event ending
// at midnight does not also appear on the following day.
function overlaps(event, startMs, endMs) {
    return !!event && event.startMs < endMs && event.endMs > startMs;
}

function eventsInRange(events, startMs, endMs, limit) {
    if (!(Array.isArray(events) || events instanceof Array) || !Number.isFinite(startMs)
            || !Number.isFinite(endMs) || endMs <= startMs)
        return [];
    var out = [];
    var max = limit === undefined ? Number.MAX_SAFE_INTEGER : Math.max(0, limit);
    for (var i = 0; i < events.length && out.length < max; i++) {
        if (overlaps(events[i], startMs, endMs))
            out.push(events[i]);
    }
    return out;
}

function upcoming(events, nowMs, endMs, limit) {
    if (!(Array.isArray(events) || events instanceof Array) || !Number.isFinite(nowMs)
            || !Number.isFinite(endMs) || endMs <= nowMs)
        return [];
    var out = events.filter(function(event) {
        return event && event.endMs > nowMs && event.startMs < endMs;
    });
    // Ongoing items belong first, then future start time. The stable fields
    // settle ties so refreshes cannot reshuffle two meetings at one time.
    out.sort(function(a, b) {
        var aOrder = Math.max(a.startMs, nowMs);
        var bOrder = Math.max(b.startMs, nowMs);
        return aOrder - bOrder || a.endMs - b.endMs
            || a.summary.localeCompare(b.summary);
    });
    return out.slice(0, limit === undefined ? out.length : Math.max(0, limit));
}

function localDayStartMs(value) {
    var date = value instanceof Date ? value : new Date(value);
    if (!Number.isFinite(date.getTime()))
        return NaN;
    return new Date(date.getFullYear(), date.getMonth(), date.getDate()).getTime();
}

function formatDateIso(value) {
    var date = value instanceof Date ? value : new Date(value);
    if (!Number.isFinite(date.getTime()))
        return "";
    return date.getFullYear() + "-" + pad2(date.getMonth() + 1) + "-" + pad2(date.getDate());
}

function parseDateIso(value) {
    if (typeof value !== "string")
        return null;
    var match = ISO_DATE_RE.exec(value.trim());
    if (!match)
        return null;
    var year = Number(match[1]);
    var month = Number(match[2]);
    var day = Number(match[3]);
    var date = new Date(year, month - 1, day);
    if (date.getFullYear() !== year || date.getMonth() !== month - 1 || date.getDate() !== day)
        return null;
    return { year: year, month: month, day: day, ms: date.getTime() };
}

function parseTimeText(value) {
    if (typeof value !== "string")
        return null;
    var trimmed = value.trim();
    var m12 = TIME_12_RE.exec(trimmed);
    if (m12) {
        var h12 = Number(m12[1]);
        var min12 = m12[2] === undefined ? 0 : Number(m12[2]);
        var period = m12[3].toLowerCase().replace(/\./g, "");
        if (h12 < 1 || h12 > 12 || min12 < 0 || min12 > 59)
            return null;
        var h24 = period === "pm" ? (h12 % 12) + 12 : (h12 % 12);
        return { hours: h24, minutes: min12 };
    }
    var m24 = TIME_24_RE.exec(trimmed);
    if (m24) {
        var hours = Number(m24[1]);
        var minutes = Number(m24[2]);
        if (hours < 0 || hours > 23 || minutes < 0 || minutes > 59)
            return null;
        return { hours: hours, minutes: minutes };
    }
    var mCompact = TIME_COMPACT_RE.exec(trimmed);
    if (mCompact) {
        var ch = Number(mCompact[1]);
        var cm = Number(mCompact[2]);
        if (ch < 0 || ch > 23 || cm < 0 || cm > 59)
            return null;
        return { hours: ch, minutes: cm };
    }
    return null;
}

function formatHoursMinutes(hours, minutes, use24Hour) {
    var h = Math.max(0, Math.min(23, Math.floor(Number(hours) || 0)));
    var m = Math.max(0, Math.min(59, Math.floor(Number(minutes) || 0)));
    if (use24Hour)
        return pad2(h) + ":" + pad2(m);
    var suffix = h >= 12 ? "PM" : "AM";
    var hour12 = h % 12;
    if (hour12 === 0)
        hour12 = 12;
    return hour12 + ":" + pad2(m) + " " + suffix;
}

function formatTimeInput(value, use24Hour) {
    var date = value instanceof Date ? value : new Date(value);
    if (!Number.isFinite(date.getTime()))
        return "";
    return formatHoursMinutes(date.getHours(), date.getMinutes(), use24Hour);
}

function stepTimeMinutes(hours, minutes, deltaMinutes) {
    var base = (Math.floor(Number(hours) || 0) * 60) + Math.floor(Number(minutes) || 0);
    var wrapped = ((base + Math.floor(Number(deltaMinutes) || 0)) % 1440 + 1440) % 1440;
    return { hours: Math.floor(wrapped / 60), minutes: wrapped % 60 };
}

function timeSlots(stepMinutes) {
    var step = Math.max(5, Math.min(60, Math.floor(Number(stepMinutes) || 15)));
    var out = [];
    for (var total = 0; total < 1440; total += step) {
        out.push({
            hours: Math.floor(total / 60),
            minutes: total % 60,
            totalMinutes: total
        });
    }
    return out;
}

function dateFromIso(dateIso, fallbackDate) {
    var parsed = parseDateIso(dateIso);
    if (parsed)
        return new Date(parsed.year, parsed.month - 1, parsed.day);
    var fb = fallbackDate instanceof Date ? fallbackDate : new Date();
    return new Date(fb.getFullYear(), fb.getMonth(), fb.getDate());
}

function durationMinutesBetween(startDateIso, startTimeText, endDateIso, endTimeText) {
    var sDate = parseDateIso(startDateIso);
    var eDate = parseDateIso(endDateIso || startDateIso);
    var sTime = parseTimeText(startTimeText);
    var eTime = parseTimeText(endTimeText);
    if (!sDate || !eDate || !sTime || !eTime)
        return 0;
    var startMs = new Date(sDate.year, sDate.month - 1, sDate.day,
        sTime.hours, sTime.minutes, 0, 0).getTime();
    var endMs = new Date(eDate.year, eDate.month - 1, eDate.day,
        eTime.hours, eTime.minutes, 0, 0).getTime();
    if (endMs <= startMs)
        return 0;
    return Math.round((endMs - startMs) / 60000);
}

function applyDuration(startDateIso, startTimeText, durationMinutes, use24Hour) {
    var sDate = parseDateIso(startDateIso);
    var sTime = parseTimeText(startTimeText);
    var mins = Math.max(5, Math.floor(Number(durationMinutes) || 60));
    if (!sDate || !sTime)
        return null;
    var start = new Date(sDate.year, sDate.month - 1, sDate.day,
        sTime.hours, sTime.minutes, 0, 0);
    var end = new Date(start.getTime() + mins * 60000);
    return {
        endDate: formatDateIso(end),
        endTime: formatHoursMinutes(end.getHours(), end.getMinutes(), use24Hour)
    };
}

function shiftPreservingDuration(prevStartDate, prevStartTime, prevEndDate, prevEndTime,
        nextStartDate, nextStartTime, use24Hour) {
    var prevDuration = durationMinutesBetween(prevStartDate, prevStartTime,
        prevEndDate, prevEndTime);
    var keepMinutes = prevDuration > 0 ? prevDuration : 60;
    var shifted = applyDuration(nextStartDate, nextStartTime, keepMinutes, use24Hour);
    if (!shifted)
        return null;
    return {
        startDate: nextStartDate,
        startTime: nextStartTime,
        endDate: shifted.endDate,
        endTime: shifted.endTime
    };
}

function addDaysIso(dateIso, days) {
    var parsed = parseDateIso(dateIso);
    if (!parsed)
        return "";
    return formatDateIso(new Date(parsed.year, parsed.month - 1, parsed.day + days));
}

function inclusiveEndDateIso(event) {
    if (!event)
        return "";
    if (!event.allDay)
        return formatDateIso(event.endMs);
    var endDay = new Date(event.endMs);
    var startDayMs = localDayStartMs(event.startMs);
    var inclusive = new Date(endDay.getFullYear(), endDay.getMonth(), endDay.getDate() - 1);
    if (inclusive.getTime() < startDayMs)
        return formatDateIso(startDayMs);
    return formatDateIso(inclusive);
}

// Group events by local day across [windowStartMs, windowEndMs). Today (when
// inside the window) and an optional selected/anchor date always get a section
// so clicking an empty day on the month grid has a visible anchor to scroll to.
// Uses a single O(N + D) pass over the window days instead of D linear scans.
function dayGroups(events, windowStartMs, windowEndMs, todayMs, selectedMs) {
    var list = (Array.isArray(events) || events instanceof Array) ? events : [];
    var startDay = localDayStartMs(windowStartMs);
    var endDay = localDayStartMs(windowEndMs);
    if (!Number.isFinite(startDay) || !Number.isFinite(endDay) || endDay <= startDay)
        return [];

    var validMs = function(value) {
        return value !== null && value !== undefined && value !== ""
            && Number.isFinite(Number(value)) && Number(value) >= 0;
    };
    var todayDay = validMs(todayMs) ? localDayStartMs(todayMs) : NaN;
    var selectedDay = validMs(selectedMs) ? localDayStartMs(selectedMs) : NaN;

    var dayDates = [];
    var dayStarts = [];
    var cursor = new Date(startDay);
    var safety = 0;
    while (cursor.getTime() < endDay && safety < 400) {
        safety++;
        dayDates.push(cursor);
        dayStarts.push(cursor.getTime());
        cursor = new Date(cursor.getFullYear(), cursor.getMonth(), cursor.getDate() + 1);
    }
    var dayCount = dayDates.length;
    if (dayCount === 0)
        return [];
    dayStarts.push(cursor.getTime());
    var actualEnd = dayStarts[dayCount];

    var buckets = new Array(dayCount);
    for (var b = 0; b < dayCount; b++)
        buckets[b] = [];

    for (var i = 0; i < list.length; i++) {
        var ev = list[i];
        if (!ev || ev.endMs <= startDay || ev.startMs >= actualEnd)
            continue;
        var approx = Math.max(0, Math.floor((ev.startMs - startDay) / DAY_MS) - 1);
        while (approx < dayCount && dayStarts[approx + 1] <= ev.startMs)
            approx++;
        for (var idx = approx; idx < dayCount && dayStarts[idx] < ev.endMs; idx++) {
            if (ev.startMs < dayStarts[idx + 1])
                buckets[idx].push(ev);
        }
    }

    var groups = [];
    var seenSelected = false;
    for (var d = 0; d < dayCount; d++) {
        var dayStart = dayStarts[d];
        var matches = buckets[d];
        if (matches.length > 1) {
            matches.sort(function(a, b) {
                if (a.allDay !== b.allDay)
                    return a.allDay ? -1 : 1;
                return a.startMs - b.startMs || a.endMs - b.endMs
                    || a.summary.localeCompare(b.summary);
            });
        }
        var keep = matches.length > 0 || dayStart === todayDay || dayStart === selectedDay;
        if (keep) {
            if (dayStart === selectedDay)
                seenSelected = true;
            groups.push({
                dayStartMs: dayStart,
                dateIso: formatDateIso(dayDates[d]),
                events: matches
            });
        }
    }

    if (Number.isFinite(selectedDay) && !seenSelected) {
        var selDate = new Date(selectedDay);
        var selNext = new Date(selDate.getFullYear(), selDate.getMonth(), selDate.getDate() + 1);
        var selMatches = eventsInRange(list, selectedDay, selNext.getTime());
        if (selMatches.length > 1) {
            selMatches.sort(function(a, b) {
                if (a.allDay !== b.allDay)
                    return a.allDay ? -1 : 1;
                return a.startMs - b.startMs || a.endMs - b.endMs
                    || a.summary.localeCompare(b.summary);
            });
        }
        groups.push({
            dayStartMs: selectedDay,
            dateIso: formatDateIso(selDate),
            events: selMatches
        });
        groups.sort(function(a, b) { return a.dayStartMs - b.dayStartMs; });
    }
    return groups;
}

// Something done every day, or every working day, isn't news on any of them. A
// short run ("FREQ=DAILY;COUNT=3", a three-day course) still is.
function isHabit(event) {
    var kind = recurrenceKind(event.recurrenceRule);
    if (kind !== "daily" && kind !== "weekdays")
        return false;
    var count = /COUNT=(\d+)/i.exec(event.recurrenceRule);
    return !count || Number(count[1]) > 7;
}

// More than a day: the month draws it as a bar instead of a dot on each date.
// A day is 23 or 25 hours when the clocks change.
function isLong(event) {
    return !!event && event.endMs - event.startMs > (event.allDay ? 1.5 : 1) * DAY_MS;
}

// Google has the holidays of one country in a calendar per language. With two
// of them, each holiday showed twice. Keeps the calendar in this language, or
// else the English one, and drops from the others what that one has on the day.
function withoutTwinHolidays(events, calendars, language) {
    var list = (Array.isArray(events) || events instanceof Array) ? events : [];
    var sources = (Array.isArray(calendars) || calendars instanceof Array) ? calendars : [];
    var regions = {};
    sources.forEach(function(calendar) {
        if (calendar && calendar.holidayRegion)
            (regions[calendar.holidayRegion] = regions[calendar.holidayRegion] || []).push(calendar);
    });
    var twinOf = {};
    Object.keys(regions).forEach(function(region) {
        var speaking = function(wanted) {
            return regions[region].find(function(calendar) { return calendar.holidayLanguage === wanted; });
        };
        var kept = speaking(language) || speaking("en") || regions[region][0];
        regions[region].forEach(function(calendar) {
            if (calendar !== kept)
                twinOf[calendar.uid] = kept.uid;
        });
    });
    if (Object.keys(twinOf).length === 0)
        return list;

    var shown = {};
    list.forEach(function(event) {
        var key = event.calendarUid + " " + event.startMs;
        shown[key] = (shown[key] || 0) + 1;
    });
    var dropped = {};
    return list.filter(function(event) {
        var kept = twinOf[event.calendarUid];
        if (!kept)
            return true;
        var key = event.calendarUid + " " + event.startMs;
        dropped[key] = (dropped[key] || 0) + 1;
        return dropped[key] > (shown[kept + " " + event.startMs] || 0);
    });
}

// The weeks a month needs, from the Monday its first date falls in. A chosen
// date after them (the schedule reads on past the month's end) adds its week.
function monthWeeks(month, chosen) {
    var offset = (new Date(month.getFullYear(), month.getMonth(), 1).getDay() + 6) % 7;
    var days = new Date(month.getFullYear(), month.getMonth() + 1, 0).getDate();
    if (chosen instanceof Date) {
        var after = Math.round((Date.UTC(chosen.getFullYear(), chosen.getMonth(), chosen.getDate())
            - Date.UTC(month.getFullYear(), month.getMonth(), 1)) / DAY_MS) + 1;
        if (after > days && offset + after <= 42)
            days = after;
    }
    return Math.ceil((offset + days) / 7);
}

// What a month draws, in one pass over its events: up to three dots on each of
// its 42 dates, and a bar through the weeks for whatever is long. Bars that
// overlap take a lane each; without a free lane an event gets dots instead.
function monthMarks(events, firstOfMonth, laneLimit) {
    var marks = { dots: [], lanes: [], bars: [] };
    for (var i = 0; i < 42; i++) {
        marks.dots.push([]);
        marks.lanes.push(0);
    }
    var list = (Array.isArray(events) || events instanceof Array) ? events : [];
    var first = firstOfMonth instanceof Date ? firstOfMonth : new Date(firstOfMonth);
    if (list.length === 0 || !Number.isFinite(first.getTime()))
        return marks;

    var startOffset = (first.getDay() + 6) % 7;
    var starts = new Array(43);
    for (var d = 0; d <= 42; d++)
        starts[d] = new Date(first.getFullYear(), first.getMonth(), 1 - startOffset + d).getTime();

    var laneEnds = [];
    list.filter(function(event) {
        return event && event.endMs > starts[0] && event.startMs < starts[42] && !isHabit(event);
    }).sort(function(a, b) {
        return a.startMs - b.startMs || b.endMs - a.endMs;
    }).forEach(function(event) {
        var from = Math.max(0, Math.floor((event.startMs - starts[0]) / DAY_MS) - 1);
        while (starts[from + 1] <= event.startMs)
            from++;
        var to = from + 1;
        while (to < 42 && starts[to] < event.endMs)
            to++;

        var lane = 0;
        while (lane < laneLimit && laneEnds[lane] > starts[from])
            lane++;
        if (!isLong(event) || lane >= laneLimit) {
            for (var cell = from; cell < to; cell++) {
                if (marks.dots[cell].length < 3)
                    marks.dots[cell].push(event.color || DEFAULT_COLOR);
            }
            return;
        }
        laneEnds[lane] = starts[to];
        for (var day = from; day < to; day++)
            marks.lanes[day] = Math.max(marks.lanes[day], lane + 1);
        for (var week = Math.floor(from / 7); week * 7 < to; week++) {
            var left = Math.max(from, week * 7);
            var right = Math.min(to, week * 7 + 7);
            marks.bars.push({
                week: week, from: left % 7, days: right - left, lane: lane,
                color: event.color || DEFAULT_COLOR,
                begins: left === from && event.startMs >= starts[0],
                ends: right === to && event.endMs <= starts[42]
            });
        }
    });
    return marks;
}

// Flat row model for a virtualized ListView schedule. Only builds the visible
// viewport rows instead of instantiating every event across a 6-week window.
//
// A day is its heading, one row of chips for what has no time of its own that
// day (all-day events, and what began on an earlier day), then its timed
// events. Something long is listed today, on the anchor day and on its first
// and last date; the month's bar shows the days between, and `hidden` on the
// heading counts what a day leaves out.
function agendaRows(events, windowStartMs, windowEndMs, todayMs, anchorMs) {
    var groups = dayGroups(events, windowStartMs, windowEndMs, todayMs, anchorMs);
    var rows = [];
    groups.forEach(function(group) {
        var dayStart = group.dayStartMs;
        var date = new Date(dayStart);
        var dayEnd = new Date(date.getFullYear(), date.getMonth(), date.getDate() + 1).getTime();
        var focus = dayStart === todayMs || dayStart === anchorMs;
        var chips = [];
        var timed = [];
        var hidden = 0;
        group.events.forEach(function(event) {
            var begins = event.startMs >= dayStart;
            var ends = event.endMs <= dayEnd;
            if (begins && !event.allDay)
                timed.push(event);
            else if (begins || ends || focus)
                chips.push({ event: event, last: ends, spans: !begins || !ends });
            else
                hidden++;
        });
        if (chips.length + timed.length === 0 && !focus)
            return;

        var add = function(kind, key, more) {
            rows.push(Object.assign({ kind: kind, key: kind + ":" + group.dateIso + key,
                dayStartMs: dayStart, dateIso: group.dateIso }, more));
        };
        add("day", "", { hidden: hidden });
        if (chips.length > 0)
            add("chips", "", { chips: chips });
        // Each knows when the one before it starts, so it can tell by itself
        // whether now, or the countdown to the next event, belongs with it.
        var before = 0;
        var beforePlan = 0;
        timed.forEach(function(event, index) {
            var habit = isHabit(event);
            add("event", ":" + (event.id || event.uid || index), {
                event: event, habit: habit, previousMs: before,
                previousPlanMs: beforePlan, last: index === timed.length - 1
            });
            before = event.startMs;
            if (!habit)
                beforePlan = event.startMs;
        });
        if (chips.length + timed.length === 0)
            add("empty", "", {});
    });
    return rows;
}

function dayRowIndex(rows, targetDayMs) {
    if (!(Array.isArray(rows) || rows instanceof Array) || !Number.isFinite(Number(targetDayMs)))
        return -1;
    for (var i = 0; i < rows.length; i++) {
        if (rows[i] && rows[i].kind === "day" && rows[i].dayStartMs === targetDayMs)
            return i;
    }
    return -1;
}

function writableCalendars(calendars) {
    if (!(Array.isArray(calendars) || calendars instanceof Array))
        return [];
    return calendars.filter(function(cal) { return cal && cal.readonly !== true; });
}

function defaultCalendarUid(calendars) {
    var writable = writableCalendars(calendars);
    for (var i = 0; i < writable.length; i++) {
        if (writable[i].isDefault)
            return writable[i].uid;
    }
    return writable.length > 0 ? writable[0].uid : "";
}

function recurrenceKind(rrule) {
    if (typeof rrule !== "string" || rrule.trim() === "")
        return "none";
    var parts = {};
    rrule.toUpperCase().split(";").forEach(function(token) {
        var idx = token.indexOf("=");
        if (idx > 0)
            parts[token.slice(0, idx).trim()] = token.slice(idx + 1).trim();
    });
    var freq = parts.FREQ || "";
    var interval = Number(parts.INTERVAL || "1");
    if (!Number.isFinite(interval) || interval < 1)
        interval = 1;
    if (freq === "DAILY" && interval === 1)
        return "daily";
    if (freq === "WEEKLY" && interval === 1 && parts.BYDAY === "MO,TU,WE,TH,FR")
        return "weekdays";
    if (freq === "WEEKLY" && interval === 1)
        return "weekly";
    if (freq === "MONTHLY" && interval === 1)
        return "monthly";
    if (freq === "YEARLY" && interval === 1)
        return "yearly";
    return freq !== "" ? "custom" : "none";
}

function extractMeetingUrl(event) {
    if (!event || typeof event !== "object")
        return "";
    var fields = [event.conference, event.url, event.location, event.description];
    for (var i = 0; i < fields.length; i++) {
        if (typeof fields[i] !== "string" || fields[i] === "")
            continue;
        var match = HTTPS_URL_RE.exec(fields[i]);
        if (match)
            return match[0].replace(/[.,;:!?]+$/, "");
    }
    return "";
}

// The link that joins an event's video call, or "".
function videoCallUrl(event) {
    if (!event || typeof event !== "object")
        return "";
    var fields = [event.conference, event.url, event.location, event.description];
    for (var i = 0; i < fields.length; i++) {
        var found = (typeof fields[i] === "string" && fields[i].match(HTTPS_URLS_RE)) || [];
        for (var j = 0; j < found.length; j++) {
            if (CALL_HOST_RE.test(found[j].slice(8).split(/[\/?#:]/)[0]))
                return found[j].replace(/[.,;:!?]+$/, "");
        }
    }
    return "";
}

function validateDraft(draft) {
    if (!draft || typeof draft !== "object")
        return { ok: false, errorKey: "invalid" };
    var summary = stringIn(draft.summary, "", 500).trim();
    if (!summary)
        return { ok: false, errorKey: "missingTitle" };
    var calendarUid = stringIn(draft.calendarUid, "", 300).trim();
    if (!calendarUid)
        return { ok: false, errorKey: "missingCalendar" };

    var allDay = draft.allDay === true;
    var startDate = parseDateIso(draft.startDate);
    if (!startDate)
        return { ok: false, errorKey: "invalidDate" };

    var endDateText = typeof draft.endDate === "string" && draft.endDate.trim() !== ""
        ? draft.endDate.trim() : draft.startDate.trim();
    var endDate = parseDateIso(endDateText);
    if (!endDate)
        return { ok: false, errorKey: "invalidDate" };

    var startMs;
    var endMs;
    var startDateIso = formatDateIso(new Date(startDate.year, startDate.month - 1, startDate.day));
    var endDateIso;

    if (allDay) {
        if (endDate.ms < startDate.ms)
            return { ok: false, errorKey: "endBeforeStart" };
        startMs = startDate.ms;
        var exclusiveEnd = new Date(endDate.year, endDate.month - 1, endDate.day + 1);
        endMs = exclusiveEnd.getTime();
        endDateIso = formatDateIso(exclusiveEnd);
    } else {
        var startTime = parseTimeText(draft.startTime);
        var endTime = parseTimeText(draft.endTime);
        if (!startTime || !endTime)
            return { ok: false, errorKey: "invalidTime" };
        startMs = new Date(startDate.year, startDate.month - 1, startDate.day,
            startTime.hours, startTime.minutes, 0, 0).getTime();
        endMs = new Date(endDate.year, endDate.month - 1, endDate.day,
            endTime.hours, endTime.minutes, 0, 0).getTime();
        if (endMs <= startMs)
            return { ok: false, errorKey: "endBeforeStart" };
        endDateIso = formatDateIso(new Date(endDate.year, endDate.month - 1, endDate.day));
    }

    return {
        ok: true,
        payload: {
            calendarUid: calendarUid,
            summary: summary,
            location: stringIn(draft.location, "", 500).trim(),
            description: stringIn(draft.description, "", 4000).trim(),
            allDay: allDay,
            startMs: startMs,
            endMs: endMs,
            startDate: startDateIso,
            endDate: endDateIso
        }
    };
}

var exported = {
    DAY_MS: DAY_MS,
    DEFAULT_COLOR: DEFAULT_COLOR,
    normalizePayload: normalizePayload,
    overlaps: overlaps,
    eventsInRange: eventsInRange,
    upcoming: upcoming,
    localDayStartMs: localDayStartMs,
    formatDateIso: formatDateIso,
    parseDateIso: parseDateIso,
    parseTimeText: parseTimeText,
    formatHoursMinutes: formatHoursMinutes,
    formatTimeInput: formatTimeInput,
    stepTimeMinutes: stepTimeMinutes,
    timeSlots: timeSlots,
    dateFromIso: dateFromIso,
    durationMinutesBetween: durationMinutesBetween,
    applyDuration: applyDuration,
    shiftPreservingDuration: shiftPreservingDuration,
    addDaysIso: addDaysIso,
    inclusiveEndDateIso: inclusiveEndDateIso,
    dayGroups: dayGroups,
    isHabit: isHabit,
    isLong: isLong,
    withoutTwinHolidays: withoutTwinHolidays,
    monthWeeks: monthWeeks,
    monthMarks: monthMarks,
    agendaRows: agendaRows,
    dayRowIndex: dayRowIndex,
    writableCalendars: writableCalendars,
    defaultCalendarUid: defaultCalendarUid,
    recurrenceKind: recurrenceKind,
    extractMeetingUrl: extractMeetingUrl,
    videoCallUrl: videoCallUrl,
    validateDraft: validateDraft
};

if (typeof module !== "undefined" && module.exports)
    module.exports = exported;
