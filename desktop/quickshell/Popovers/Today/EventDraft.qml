import QtQuick
import "../../Common"
import "../../Common/CalendarHelpers.js" as CalendarHelpers

// The event being made or changed. It holds what the form shows, moves the
// end along with the start, and hands Calendar a whole event or says what is
// missing. The form keeps nothing of its own, so closing it writes nothing.
QtObject {
    id: root

    // Whether it changes one that exists.
    property bool existing: false
    property string uid: ""
    property string sourceCalendarUid: ""
    property string recurrenceId: ""
    property bool recurring: false
    property double originalStartMs: 0

    property string title: ""
    property string calendarUid: ""
    property bool allDay: false
    property string startDate: ""
    property string endDate: ""
    property string startTime: ""
    property string endTime: ""
    property string location: ""
    property string description: ""
    // For a repeating event: "this" one or "all" of them.
    property string scope: "all"
    // Rises with every new draft, for the fields to take it over.
    property int generation: 0

    readonly property var startDay: CalendarHelpers.dateFromIso(startDate, new Date())
    readonly property var endDay: CalendarHelpers.dateFromIso(endDate, startDay)
    readonly property bool severalDays: endDate !== startDate
    readonly property int startMinutes: {
        const time = CalendarHelpers.parseTimeText(startTime);
        return time ? time.hours * 60 + time.minutes : 0;
    }

    function start(startMs, endMs, whole, name) {
        existing = false;
        uid = "";
        sourceCalendarUid = "";
        recurrenceId = "";
        recurring = false;
        originalStartMs = 0;
        title = name || "";
        calendarUid = Calendar.defaultCalendarUid;
        allDay = whole;
        startDate = CalendarHelpers.formatDateIso(startMs);
        endDate = CalendarHelpers.formatDateIso(whole ? endMs - 1 : endMs);
        startTime = CalendarHelpers.formatTimeInput(whole ? startMs + 9 * 3600000 : startMs, Settings.clock24);
        endTime = CalendarHelpers.formatTimeInput(whole ? startMs + 10 * 3600000 : endMs, Settings.clock24);
        location = "";
        description = "";
        scope = "all";
        generation++;
    }

    function change(event) {
        existing = true;
        uid = event.uid;
        sourceCalendarUid = event.calendarUid;
        recurrenceId = event.occurrenceId || event.recurrenceId || "";
        recurring = event.recurring === true;
        originalStartMs = event.startMs;
        title = event.summary;
        calendarUid = event.calendarUid;
        allDay = event.allDay === true;
        startDate = CalendarHelpers.formatDateIso(event.startMs);
        endDate = CalendarHelpers.inclusiveEndDateIso(event);
        startTime = CalendarHelpers.formatTimeInput(allDay ? event.startMs + 9 * 3600000 : event.startMs, Settings.clock24);
        endTime = CalendarHelpers.formatTimeInput(allDay ? event.startMs + 10 * 3600000 : event.endMs, Settings.clock24);
        location = event.location || "";
        description = event.description || "";
        scope = "this";
        generation++;
    }

    function setStartDay(date) {
        const next = CalendarHelpers.formatDateIso(date);
        const days = Math.max(0, Math.round((endDay - startDay) / CalendarHelpers.DAY_MS));
        startDate = next;
        endDate = CalendarHelpers.addDaysIso(next, days);
    }

    function setEndDay(date) {
        const next = CalendarHelpers.formatDateIso(date);
        if (date < startDay)
            startDate = next;
        endDate = next;
    }

    // The end keeps its distance.
    function setStartTime(text) {
        const parsed = CalendarHelpers.parseTimeText(text);
        if (!parsed)
            return false;
        const next = CalendarHelpers.formatHoursMinutes(parsed.hours, parsed.minutes, Settings.clock24);
        const moved = CalendarHelpers.shiftPreservingDuration(startDate, startTime, endDate, endTime, startDate, next, Settings.clock24);
        startTime = next;
        if (moved) {
            endDate = moved.endDate;
            endTime = moved.endTime;
        }
        return true;
    }

    function setEndTime(text) {
        const parsed = CalendarHelpers.parseTimeText(text);
        if (!parsed)
            return false;
        endTime = CalendarHelpers.formatHoursMinutes(parsed.hours, parsed.minutes, Settings.clock24);
        return true;
    }

    function stepped(text, minutes) {
        const parsed = CalendarHelpers.parseTimeText(text) || { hours: 9, minutes: 0 };
        const next = CalendarHelpers.stepTimeMinutes(parsed.hours, parsed.minutes, minutes);
        return CalendarHelpers.formatHoursMinutes(next.hours, next.minutes, Settings.clock24);
    }

    function complaint(key) {
        switch (key) {
        case "missingTitle": return I18n.tr("Add a title before saving.");
        case "missingCalendar": return I18n.tr("Choose a writable calendar.");
        case "invalidTime": return I18n.tr("Enter a valid time, such as 09:30.");
        case "endBeforeStart": return I18n.tr("End time must be after start time.");
        default: return I18n.tr("Check the event details and try again.");
        }
    }

    // "" once it is on its way, otherwise what is wrong with it.
    function save(): string {
        const checked = CalendarHelpers.validateDraft({
            calendarUid: calendarUid, summary: title, allDay: allDay, startDate: startDate, endDate: endDate,
            startTime: startTime, endTime: endTime, location: location, description: description
        });
        if (!checked.ok)
            return complaint(checked.errorKey);
        if (!existing) {
            Calendar.createEvent(checked.payload);
            return "";
        }
        Calendar.updateEvent(Object.assign({}, checked.payload, {
            calendarUid: sourceCalendarUid,
            targetCalendarUid: calendarUid,
            uid: uid,
            recurrenceId: recurrenceId,
            recurring: recurring,
            originalStartMs: originalStartMs,
            scope: recurring ? scope : "all"
        }));
        return "";
    }
}
