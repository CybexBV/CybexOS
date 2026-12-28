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
        isDefault: value.isDefault === true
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

// Single O(N) pass that buckets event colours into all 42 cells of a
// Monday-first month grid (at most `limit` marks per cell). Replaces 42
// per-cell eventsInRange() scans and 42 nested dot Repeaters.
function monthDayDots(events, firstOfMonth, limit) {
    var max = limit === undefined ? 3 : Math.max(0, Math.floor(limit));
    var buckets = new Array(42);
    for (var i = 0; i < 42; i++)
        buckets[i] = [];
    var list = (Array.isArray(events) || events instanceof Array) ? events : [];
    var first = firstOfMonth instanceof Date ? firstOfMonth : new Date(firstOfMonth);
    if (list.length === 0 || max === 0 || !Number.isFinite(first.getTime()))
        return buckets;

    var startOffset = (first.getDay() + 6) % 7;
    var starts = new Array(43);
    for (var d = 0; d <= 42; d++)
        starts[d] = new Date(first.getFullYear(), first.getMonth(), 1 - startOffset + d).getTime();
    var gridStart = starts[0];
    var gridEnd = starts[42];

    for (var e = 0; e < list.length; e++) {
        var ev = list[e];
        if (!ev || ev.endMs <= gridStart || ev.startMs >= gridEnd)
            continue;
        var approx = Math.max(0, Math.floor((ev.startMs - gridStart) / DAY_MS) - 1);
        while (approx < 42 && starts[approx + 1] <= ev.startMs)
            approx++;
        for (var idx = approx; idx < 42 && starts[idx] < ev.endMs; idx++) {
            if (ev.startMs < starts[idx + 1] && buckets[idx].length < max)
                buckets[idx].push(ev.color || DEFAULT_COLOR);
        }
    }
    return buckets;
}

// Flat row model for a virtualized ListView schedule. Only builds the visible
// viewport rows instead of instantiating every event across a 6-week window.
function agendaRows(events, windowStartMs, windowEndMs, todayMs, emptyAnchorMs) {
    var groups = dayGroups(events, windowStartMs, windowEndMs, todayMs, emptyAnchorMs);
    var rows = [];
    for (var i = 0; i < groups.length; i++) {
        var group = groups[i];
        rows.push({
            kind: "day",
            key: "day:" + group.dateIso,
            dayStartMs: group.dayStartMs,
            dateIso: group.dateIso,
            count: group.events.length,
            event: null
        });
        if (group.events.length === 0) {
            rows.push({
                kind: "empty",
                key: "empty:" + group.dateIso,
                dayStartMs: group.dayStartMs,
                dateIso: group.dateIso,
                count: 0,
                event: null
            });
        } else {
            for (var j = 0; j < group.events.length; j++) {
                var ev = group.events[j];
                rows.push({
                    kind: "event",
                    key: "ev:" + group.dateIso + ":" + (ev.id || ev.uid || j),
                    dayStartMs: group.dayStartMs,
                    dateIso: group.dateIso,
                    count: group.events.length,
                    event: ev
                });
            }
        }
    }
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
    var fields = [event.url, event.location, event.description];
    for (var i = 0; i < fields.length; i++) {
        if (typeof fields[i] !== "string" || fields[i] === "")
            continue;
        var match = HTTPS_URL_RE.exec(fields[i]);
        if (match)
            return match[0].replace(/[.,;:!?]+$/, "");
    }
    return "";
}

// The places people meet online. Any other link in an event is only a link.
var MEETING_HOSTS = ["meet.google.com", "zoom.us", "zoomgov.com", "teams.microsoft.com", "teams.live.com", "teams.cloud.microsoft",
    "webex.com", "whereby.com", "meet.jit.si", "bluejeans.com", "gotomeeting.com", "gotomeet.me", "chime.aws", "join.skype.com",
    "facetime.apple.com"];

function meetingHost(link) {
    var host = link.slice("https://".length).split(/[\/?#:]/)[0].toLowerCase();
    return MEETING_HOSTS.some(function(known) {
        return host === known || host.slice(-known.length - 1) === "." + known;
    });
}

// The event's link to an online meeting, or "".
function meetingUrl(event) {
    if (!event || typeof event !== "object")
        return "";
    var words = [event.url, event.location, event.description].join(" ").split(/[\s<>"')\]]+/);
    for (var i = 0; i < words.length; i++) {
        var at = words[i].toLowerCase().indexOf("https://");
        if (at >= 0 && meetingHost(words[i].slice(at)))
            return words[i].slice(at).replace(/[.,;:!?]+$/, "");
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
    monthDayDots: monthDayDots,
    agendaRows: agendaRows,
    dayRowIndex: dayRowIndex,
    writableCalendars: writableCalendars,
    defaultCalendarUid: defaultCalendarUid,
    recurrenceKind: recurrenceKind,
    extractMeetingUrl: extractMeetingUrl,
    meetingUrl: meetingUrl,
    validateDraft: validateDraft
};

if (typeof module !== "undefined" && module.exports)
    module.exports = exported;
