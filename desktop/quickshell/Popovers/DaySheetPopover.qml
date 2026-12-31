pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "../Common"
import "../Common/CalendarHelpers.js" as CalendarHelpers

// Calendar popover opened by the clock pill: a Monday-first month grid on the
// left and a virtualized vertical schedule on the right, which move together:
// a chosen date scrolls the schedule, and scrolling the schedule moves the ring
// in the month and the name above it. Event details and the create/edit form
// are lazy-loaded on demand so cold opens stay lightweight and warm-latched
// reopens are instant.
Surface {
    id: root

    focus: visible
    blockHoverSwitch: editing || deleteConfirming
    readonly property bool inIsland: Island.active
    padding: inIsland ? Theme.px(20) : Theme.scaled(18)
    spacing: Theme.scaled(10)
    readonly property real preferredWidth: inIsland ? (availableWidth || Theme.px(730)) : Theme.daySheetWidth
    readonly property real sceneHeight: inIsland && viewMode === "agenda" && !Settings.highContrast
        ? Math.min(Theme.px(139), Math.max(0, availableHeight - Theme.px(384))) : 0
    implicitWidth: availableWidth > 0 ? Math.min(preferredWidth, availableWidth) : preferredWidth

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
        enabled: root.visible
    }

    Connections {
        target: WallClock
        enabled: root.visible

        function onJumped() {
            WallClock.resync(clock);
        }
    }

    readonly property var clockDate: clock.date
    readonly property color ink: inIsland ? Island.ink : Theme.accentText
    readonly property var events: Calendar.enabled
        ? CalendarHelpers.withoutTwinHolidays(Calendar.events, Calendar.calendars, I18n.language) : []

    // The month shown, as an offset from this one. Every open starts on
    // today's month; browsing asks the calendar for that month's events.
    property int monthOffset: 0
    readonly property var shownMonth: new Date(clock.date.getFullYear(),
        clock.date.getMonth() + monthOffset, 1)
    readonly property double todayDayMs: Calendar.dayStart(clock.date)
    property var selectedDate: new Date(clock.date.getFullYear(),
        clock.date.getMonth(), clock.date.getDate())
    readonly property double selectedDayMs: Calendar.dayStart(selectedDate)
    readonly property var monthBounds: Calendar.monthWindow(shownMonth)
    // A clicked day the schedule has no row for, or lists only in part (the
    // middle of something long). Clicking any other day never rebuilds agendaRows.
    property double emptyAnchorDayMs: -1

    // Right-pane state: "agenda" | "detail" | "edit" | "new"
    property string viewMode: "agenda"
    property var activeEvent: null
    property bool deleteConfirming: false
    property string recurScope: "this"
    property string formError: ""
    // Which inline editor picker is expanded: "" | "startDate" | "startTime" | "endDate" | "endTime"
    property string activePicker: ""
    // Incremented whenever a new create/edit draft starts so a live editor
    // resyncs its text inputs.
    property int draftGeneration: 0

    // Draft fields for create/edit; stored on root so lazy form views stay
    // stateless and Escape/Cancel never writes partial edits back to EDS.
    property string draftUid: ""
    property string draftSourceCalendarUid: ""
    property string draftCalendarUid: ""
    property string draftRecurrenceId: ""
    property bool draftRecurring: false
    property double draftOriginalStartMs: 0
    property string draftSummary: ""
    property bool draftAllDay: false
    property string draftStartDate: ""
    property string draftEndDate: ""
    property string draftStartTime: ""
    property string draftEndTime: ""
    property string draftLocation: ""
    property string draftDescription: ""

    readonly property bool editing: viewMode === "edit" || viewMode === "new"
    readonly property var draftStartDateObj: CalendarHelpers.dateFromIso(draftStartDate, clock.date)
    readonly property var draftEndDateObj: CalendarHelpers.dateFromIso(draftEndDate, draftStartDateObj)
    readonly property int draftDurationMinutes: draftAllDay ? 0
        : CalendarHelpers.durationMinutesBetween(draftStartDate, draftStartTime,
            draftEndDate, draftEndTime)
    readonly property int sameDayEndReferenceMinutes: {
        if (draftAllDay || draftStartDate === "" || draftEndDate !== draftStartDate)
            return -1;
        const parsed = CalendarHelpers.parseTimeText(draftStartTime);
        return parsed ? parsed.hours * 60 + parsed.minutes : -1;
    }
    readonly property bool isShowingToday: monthOffset === 0 && selectedDayMs === todayDayMs
    readonly property var agendaRows: Calendar.enabled
        ? CalendarHelpers.agendaRows(events, monthBounds.start, monthBounds.end,
            todayDayMs, emptyAnchorDayMs)
        : []
    // New rows put the list back at its start.
    onAgendaRowsChanged: Qt.callLater(root.scrollToSelected)
    readonly property string activeMeetingUrl: activeEvent
        ? CalendarHelpers.extractMeetingUrl(activeEvent) : ""
    readonly property string effectiveFormError: formError !== ""
        ? formError : Calendar.mutationError
    readonly property real innerWidth: Math.max(Theme.scaled(300), width - padding * 2)
    readonly property real leftWidth: inIsland ? Math.round(innerWidth * 0.44)
        : Math.min(Theme.scaled(266), Math.round(innerWidth * 0.43))
    readonly property real rightWidth: Math.max(Theme.scaled(220),
        innerWidth - leftWidth - 1 - Theme.scaled(16) * 2)
    // The month and the schedule are equally tall. Details and the form take
    // more where there is room; the month then keeps its own height.
    function fitHeight(natural) {
        if (availableHeight <= 0)
            return natural;
        const reserve = padding * 2 + (scene.visible ? scene.height + spacing : 0) + (partialWarningText.visible
            ? partialWarningText.implicitHeight + spacing : 0);
        return Math.max(Theme.scaled(240), Math.min(natural, availableHeight - reserve));
    }
    readonly property real monthHeight: fitHeight(Theme.px(inIsland ? 307 : 344))
    readonly property real paneHeight: viewMode === "agenda" ? monthHeight
        : fitHeight(Math.max(Theme.daySheetPaneHeight, Theme.px(344)))

    // Deterministic virtualized row metrics for agendaList. A row's own fill
    // reaches a little past the text on both sides.
    readonly property real rowInset: Theme.px(8)
    readonly property real chipHeight: Theme.px(28)
    readonly property real chipGap: Theme.px(6)

    FontMetrics {
        id: chipTitleFont
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        font.weight: Theme.weightSemibold
    }
    FontMetrics {
        id: chipNoteFont
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
    }
    TextMetrics {
        id: timeSample
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.primary
        font.weight: Theme.weightSemibold
        font.features: Theme.tabularNumberFeatures
        text: Settings.clock24 ? "00:00" : "00:00 PM"
    }
    readonly property real timeWidth: Math.ceil(timeSample.advanceWidth)

    function chipWidth(chip) {
        const note = chipNote(chip);
        return Math.min(rightWidth, Math.ceil(Theme.px(34) + chipTitleFont.advanceWidth(chip.event.summary)
            + (note !== "" ? Theme.px(7) + chipNoteFont.advanceWidth(note) : 0)));
    }

    function chipLines(chips) {
        let lines = 1;
        let used = 0;
        for (const chip of chips) {
            const wide = chipWidth(chip);
            if (used > 0 && used + chipGap + wide > rightWidth) {
                lines++;
                used = 0;
            }
            used += (used > 0 ? chipGap : 0) + wide;
        }
        return lines;
    }

    function agendaRowHeight(row, rowIndex) {
        switch (row ? row.kind : "") {
        // The first day's name is in the header alone.
        case "day": return rowIndex > 0 ? Theme.px(40) : 0;
        case "chips": return chipLines(row.chips) * (chipHeight + chipGap);
        case "empty": return Theme.px(34);
        default: return row && row.habit ? Theme.px(30) : Theme.px(46);
        }
    }

    // Room under the last day, so that one can be scrolled to the top as well.
    readonly property real agendaTail: {
        let day = 0;
        for (let i = agendaRows.length - 1; i >= 0 && agendaRows[i].kind !== "day"; i--)
            day += agendaRowHeight(agendaRows[i], i);
        return Math.max(0, agendaList.height - day);
    }

    // Every open starts on today: this month, today selected and the agenda
    // scrolled to today. A warm reopen arrives through onVisibleChanged; the
    // first open after the host loads the panel does not, because the panel
    // is already visible when it finishes loading.
    function openOnToday() {
        monthTurns = false;
        monthOffset = 0;
        monthTurns = true;
        const now = new Date();
        selectedDate = new Date(now.getFullYear(), now.getMonth(), now.getDate());
        emptyAnchorDayMs = -1;
        viewMode = "agenda";
        activeEvent = null;
        deleteConfirming = false;
        activePicker = "";
        formError = "";
        Calendar.clearMutationError();
        Qt.callLater(root.scrollToSelected);
    }

    Component.onCompleted: {
        if (visible)
            openOnToday();
    }

    onVisibleChanged: {
        if (visible) {
            openOnToday();
        } else {
            agendaScrollAnim.stop();
            viewMode = "agenda";
            activeEvent = null;
            deleteConfirming = false;
            activePicker = "";
            formError = "";
        }
    }

    // Opening on today is no turn of the page.
    property bool monthTurns: false
    property int turnedFrom: 0
    onMonthOffsetChanged: {
        const way = Math.sign(monthOffset - turnedFrom);
        if (monthTurns && visible && !Theme.reducedMotion && way !== 0) {
            leftMonth.month = new Date(clock.date.getFullYear(), clock.date.getMonth() + turnedFrom, 1);
            monthLeave.play(way);
            monthEnter.play(way);
        }
        turnedFrom = monthOffset;
    }

    onShownMonthChanged: {
        if (visible && monthOffset !== 0)
            Calendar.ensureMonth(shownMonth, false);
    }

    // Another month starts on its first date, this one on today.
    function turnMonth(direction) {
        monthOffset += direction;
        if (viewMode === "agenda")
            chooseDay(monthOffset === 0 ? clock.date : shownMonth);
    }

    function monthOffsetForDate(date) {
        return (date.getFullYear() - clock.date.getFullYear()) * 12
            + (date.getMonth() - clock.date.getMonth());
    }

    function updateEmptyAnchor(targetDayMs) {
        if (targetDayMs === emptyAnchorDayMs)
            return;
        const row = agendaRows[CalendarHelpers.dayRowIndex(agendaRows, targetDayMs)];
        emptyAnchorDayMs = row && row.hidden === 0 ? -1 : targetDayMs;
    }

    function chooseDay(date) {
        if (!date)
            return;
        const normalized = new Date(date.getFullYear(), date.getMonth(), date.getDate());
        selectedDate = normalized;
        const nextOffset = monthOffsetForDate(normalized);
        if (nextOffset !== monthOffset)
            monthOffset = nextOffset;

        if (editing) {
            if (activePicker === "endDate")
                pickEndDate(normalized);
            else
                pickStartDate(normalized);
            return;
        }

        const targetMs = Calendar.dayStart(normalized);
        updateEmptyAnchor(targetMs);
        viewMode = "agenda";
        deleteConfirming = false;
        Qt.callLater(() => root.scrollToDay(targetMs, true));
    }

    function jumpToToday() {
        const now = new Date();
        const today = new Date(now.getFullYear(), now.getMonth(), now.getDate());
        monthOffset = 0;
        selectedDate = today;
        emptyAnchorDayMs = -1;
        if (!editing) {
            viewMode = "agenda";
            deleteConfirming = false;
            Qt.callLater(() => root.scrollToDay(root.todayDayMs, true));
        }
    }

    // The day being read is the one whose events are at the top.
    function followList() {
        const at = agendaList.indexAt(rowInset * 2, agendaList.contentY + Theme.px(6));
        if (at < 0)
            return;
        const row = agendaRows[at].kind === "day" && at > 0 ? agendaRows[at - 1] : agendaRows[at];
        if (row.dayStartMs !== selectedDayMs)
            selectedDate = new Date(row.dayStartMs);
    }

    // The rows differ in height, so the list only estimates where rows it
    // hasn't made yet sit: the first call makes the rows around the target,
    // the second puts the target exactly at the top. The first alone left
    // today a little low, the day before it still showing (seen from the
    // middle of a month, with few rows after today).
    function placeAtTop(index) {
        agendaList.positionViewAtIndex(index, ListView.Beginning);
        agendaList.positionViewAtIndex(index, ListView.Beginning);
    }

    function scrollToDay(targetDayMs, animate) {
        if (viewMode !== "agenda" || !agendaList.visible)
            return;
        const dayIndex = CalendarHelpers.dayRowIndex(agendaRows, targetDayMs);
        if (dayIndex < 0)
            return;
        // Its name is in the header, so its first row goes to the top.
        const targetIndex = dayIndex + 1;
        agendaScrollAnim.stop();
        if (!animate || Theme.reducedMotion) {
            placeAtTop(targetIndex);
            return;
        }
        const fromY = agendaList.contentY;
        const originBefore = agendaList.originY;
        placeAtTop(targetIndex);
        const toY = agendaList.contentY;
        if (agendaList.originY !== originBefore || Math.abs(toY - fromY) <= 1
                || Math.abs(toY - fromY) > agendaList.height * 4)
            return;
        agendaList.contentY = fromY;
        agendaScrollAnim.from = fromY;
        agendaScrollAnim.to = toY;
        agendaScrollAnim.start();
    }

    function scrollToSelected() {
        scrollToDay(selectedDayMs, false);
    }

    function returnToAgenda() {
        deleteConfirming = false;
        viewMode = "agenda";
        Qt.callLater(root.scrollToSelected);
    }

    // From the day it was opened on: something long starts on another one.
    function openDetail(event, dayStartMs) {
        if (!event)
            return;
        activeEvent = event;
        selectedDate = new Date(dayStartMs || Calendar.dayStart(event.startMs));
        deleteConfirming = false;
        formError = "";
        Calendar.clearMutationError();
        viewMode = "detail";
    }

    function formatPickerDate(dateIso) {
        const parsed = CalendarHelpers.parseDateIso(dateIso);
        if (!parsed)
            return dateIso;
        return I18n.formatDate(new Date(parsed.ms), "ddd d MMM yyyy");
    }

    function togglePicker(which) {
        activePicker = activePicker === which ? "" : which;
        formError = "";
    }

    function pickStartDate(date) {
        if (!date)
            return;
        const normalized = new Date(date.getFullYear(), date.getMonth(), date.getDate());
        const nextStartIso = CalendarHelpers.formatDateIso(normalized);
        if (draftAllDay) {
            const prevStart = CalendarHelpers.parseDateIso(draftStartDate);
            const prevEnd = CalendarHelpers.parseDateIso(draftEndDate);
            if (prevStart && prevEnd && prevEnd.ms >= prevStart.ms) {
                const spanDays = Math.round((prevEnd.ms - prevStart.ms) / CalendarHelpers.DAY_MS);
                draftEndDate = CalendarHelpers.addDaysIso(nextStartIso, spanDays);
            } else {
                draftEndDate = nextStartIso;
            }
            draftStartDate = nextStartIso;
        } else {
            const shifted = CalendarHelpers.shiftPreservingDuration(
                draftStartDate, draftStartTime, draftEndDate, draftEndTime,
                nextStartIso, draftStartTime, Settings.clock24);
            if (shifted) {
                draftStartDate = shifted.startDate;
                draftEndDate = shifted.endDate;
                draftEndTime = shifted.endTime;
            } else {
                draftStartDate = nextStartIso;
                draftEndDate = nextStartIso;
            }
        }
        selectedDate = normalized;
        const nextOffset = monthOffsetForDate(normalized);
        if (nextOffset !== monthOffset)
            monthOffset = nextOffset;
        activePicker = "";
        formError = "";
    }

    function pickEndDate(date) {
        if (!date)
            return;
        const normalized = new Date(date.getFullYear(), date.getMonth(), date.getDate());
        const nextEndIso = CalendarHelpers.formatDateIso(normalized);
        const startParsed = CalendarHelpers.parseDateIso(draftStartDate);
        if (startParsed && normalized.getTime() < startParsed.ms)
            draftStartDate = nextEndIso;
        draftEndDate = nextEndIso;
        activePicker = "";
        formError = "";
    }

    function pickStartTime(hours, minutes, closePicker) {
        const nextStartTime = CalendarHelpers.formatHoursMinutes(hours, minutes, Settings.clock24);
        const shifted = CalendarHelpers.shiftPreservingDuration(
            draftStartDate, draftStartTime, draftEndDate, draftEndTime,
            draftStartDate, nextStartTime, Settings.clock24);
        if (shifted) {
            draftStartTime = shifted.startTime;
            draftEndDate = shifted.endDate;
            draftEndTime = shifted.endTime;
        } else {
            draftStartTime = nextStartTime;
        }
        if (closePicker)
            activePicker = "";
        formError = "";
    }

    function pickEndTime(hours, minutes, closePicker) {
        draftEndTime = CalendarHelpers.formatHoursMinutes(hours, minutes, Settings.clock24);
        if (closePicker)
            activePicker = "";
        formError = "";
    }

    function chooseDuration(minutes) {
        const applied = CalendarHelpers.applyDuration(
            draftStartDate, draftStartTime, minutes, Settings.clock24);
        if (!applied)
            return;
        draftEndDate = applied.endDate;
        draftEndTime = applied.endTime;
        activePicker = "";
        formError = "";
    }

    function beginCreate(dateValue) {
        const base = dateValue instanceof Date ? dateValue
            : new Date(dateValue || selectedDayMs);
        const dayIso = CalendarHelpers.formatDateIso(base);
        const now = clock.date;
        const isBaseToday = Calendar.dayStart(base) === todayDayMs;
        const startHour = isBaseToday ? Math.min(22, now.getHours() + 1) : 9;
        const startTimeDate = new Date(base.getFullYear(), base.getMonth(),
            base.getDate(), startHour, 0, 0, 0);
        const endTimeDate = new Date(startTimeDate.getTime() + 3600000);

        draftUid = "";
        draftSourceCalendarUid = "";
        draftCalendarUid = Calendar.defaultCalendarUid;
        draftRecurrenceId = "";
        draftRecurring = false;
        draftOriginalStartMs = 0;
        draftSummary = "";
        draftAllDay = false;
        draftStartDate = dayIso;
        draftEndDate = dayIso;
        draftStartTime = CalendarHelpers.formatTimeInput(startTimeDate, Settings.clock24);
        draftEndTime = CalendarHelpers.formatTimeInput(endTimeDate, Settings.clock24);
        draftLocation = "";
        draftDescription = "";
        recurScope = "all";
        deleteConfirming = false;
        activePicker = "";
        formError = "";
        Calendar.clearMutationError();
        draftGeneration++;
        viewMode = "new";
    }

    function beginEdit(event) {
        if (!event || event.readonly)
            return;
        draftUid = event.uid;
        draftSourceCalendarUid = event.calendarUid;
        draftCalendarUid = event.calendarUid;
        draftRecurrenceId = event.occurrenceId || event.recurrenceId || "";
        draftRecurring = event.recurring === true;
        draftOriginalStartMs = event.startMs;
        draftSummary = event.summary;
        draftAllDay = event.allDay === true;
        draftStartDate = CalendarHelpers.formatDateIso(event.startMs);
        draftEndDate = CalendarHelpers.inclusiveEndDateIso(event);
        draftStartTime = CalendarHelpers.formatTimeInput(event.startMs, Settings.clock24);
        draftEndTime = CalendarHelpers.formatTimeInput(event.endMs, Settings.clock24);
        draftLocation = event.location || "";
        draftDescription = event.description || "";
        recurScope = "this";
        deleteConfirming = false;
        activePicker = "";
        formError = "";
        Calendar.clearMutationError();
        draftGeneration++;
        viewMode = "edit";
    }

    function cancelForm() {
        if (Calendar.mutating)
            return;
        activePicker = "";
        formError = "";
        Calendar.clearMutationError();
        viewMode = viewMode === "edit" && activeEvent ? "detail" : "agenda";
        if (viewMode === "agenda")
            Qt.callLater(root.scrollToSelected);
    }

    function validationMessage(key) {
        switch (key) {
        case "missingTitle": return I18n.tr("Add a title before saving.");
        case "missingCalendar": return I18n.tr("Choose a writable calendar.");
        case "invalidDate": return I18n.tr("Use YYYY-MM-DD for dates.");
        case "invalidTime": return I18n.tr("Enter a valid time, such as 09:30.");
        case "endBeforeStart": return I18n.tr("End time must be after start time.");
        default: return I18n.tr("Check the event details and try again.");
        }
    }

    function saveForm() {
        if (Calendar.mutating)
            return;
        formError = "";
        Calendar.clearMutationError();
        const checked = CalendarHelpers.validateDraft({
            calendarUid: draftCalendarUid,
            summary: draftSummary,
            allDay: draftAllDay,
            startDate: draftStartDate,
            endDate: draftEndDate,
            startTime: draftStartTime,
            endTime: draftEndTime,
            location: draftLocation,
            description: draftDescription
        });
        if (!checked.ok) {
            formError = validationMessage(checked.errorKey);
            return;
        }
        if (viewMode === "new") {
            Calendar.createEvent(checked.payload);
        } else {
            Calendar.updateEvent(Object.assign({}, checked.payload, {
                calendarUid: draftSourceCalendarUid,
                targetCalendarUid: draftCalendarUid,
                uid: draftUid,
                recurrenceId: draftRecurrenceId,
                recurring: draftRecurring,
                originalStartMs: draftOriginalStartMs,
                scope: draftRecurring ? recurScope : "all"
            }));
        }
    }

    function confirmDelete(scope) {
        if (!activeEvent || activeEvent.readonly || Calendar.mutating)
            return;
        Calendar.deleteEvent(
            activeEvent.calendarUid,
            activeEvent.uid,
            activeEvent.occurrenceId || activeEvent.recurrenceId || "",
            scope
        );
    }

    // "Today" and "Tomorrow" have their date beside them; any other day is it.
    function dayName(dayStartMs) {
        const tomorrowMs = Calendar.dayStart(new Date(clock.date.getFullYear(),
            clock.date.getMonth(), clock.date.getDate() + 1));
        return dayStartMs === todayDayMs ? I18n.tr("Today")
            : dayStartMs === tomorrowMs ? I18n.tr("Tomorrow")
            : I18n.formatDate(new Date(dayStartMs), "ddd d MMM");
    }

    function dayDate(dayStartMs) {
        const date = I18n.formatDate(new Date(dayStartMs), "ddd d MMM");
        return dayName(dayStartMs) === date ? "" : date;
    }

    function timeText(ms) {
        return Qt.formatDateTime(new Date(ms), Settings.timeFormat);
    }

    // When something that isn't over this day ends.
    function chipNote(chip) {
        if (!chip.spans)
            return "";
        if (!chip.event.allDay && chip.last)
            return I18n.format("ends at %1", [timeText(chip.event.endMs)]);
        return chip.last ? I18n.tr("last day")
            : I18n.format("until %1", [I18n.formatDate(new Date(chip.event.endMs - 1), "d MMM")]);
    }

    // An end more than a day later is a date, not a time.
    function endText(event) {
        return CalendarHelpers.isLong(event) ? I18n.formatDate(new Date(event.endMs), "d MMM")
            : timeText(event.endMs);
    }

    function countdown(startMs) {
        const minutes = Math.max(1, Math.round((startMs - clock.date.getTime()) / 60000));
        const hours = Math.floor(minutes / 60);
        return hours === 0 ? I18n.format("in %1 min", [minutes])
            : minutes % 60 === 0 ? I18n.format("in %1 h", [hours])
            : I18n.format("in %1 h %2 min", [hours, minutes % 60]);
    }

    function recurrenceLabel(event) {
        if (!event || !event.recurring)
            return "";
        switch (CalendarHelpers.recurrenceKind(event.recurrenceRule)) {
        case "daily": return I18n.tr("Repeats daily");
        case "weekdays": return I18n.tr("Repeats on weekdays");
        case "weekly": return I18n.tr("Repeats weekly");
        case "monthly": return I18n.tr("Repeats monthly");
        case "yearly": return I18n.tr("Repeats yearly");
        default: return I18n.tr("Repeating event");
        }
    }

    function attendeesSummary(event) {
        if (!event || !(Array.isArray(event.attendees) || event.attendees instanceof Array)
                || event.attendees.length === 0)
            return "";
        const count = event.attendees.length;
        const names = event.attendees.slice(0, 3).map(item => item.name).join(", ");
        const countLabel = count === 1
            ? I18n.tr("1 guest")
            : I18n.format("%1 guests", [count]);
        return names !== "" ? countLabel + " · " + names : countLabel;
    }

    function formatEventTimeRange(event) {
        if (!event)
            return "";
        if (event.allDay) {
            const startIso = CalendarHelpers.formatDateIso(event.startMs);
            const endIso = CalendarHelpers.inclusiveEndDateIso(event);
            if (endIso !== "" && endIso !== startIso) {
                const startDate = CalendarHelpers.parseDateIso(startIso);
                const endDate = CalendarHelpers.parseDateIso(endIso);
                if (startDate && endDate) {
                    return I18n.formatDate(new Date(startDate.ms), "ddd d MMM") + " – "
                        + I18n.formatDate(new Date(endDate.ms), "ddd d MMM")
                        + " · " + I18n.tr("All day");
                }
            }
            return I18n.formatDate(new Date(event.startMs), "dddd d MMMM")
                + " · " + I18n.tr("All day");
        }
        const startStr = Qt.formatDateTime(new Date(event.startMs), Settings.timeFormat);
        const endStr = Qt.formatDateTime(new Date(event.endMs), Settings.timeFormat);
        const sameDay = Calendar.dayStart(event.startMs) === Calendar.dayStart(event.endMs);
        if (sameDay) {
            return I18n.formatDate(new Date(event.startMs), "dddd d MMMM")
                + " · " + startStr + " – " + endStr;
        }
        return I18n.formatDate(new Date(event.startMs), "ddd d MMM") + " " + startStr
            + " – " + I18n.formatDate(new Date(event.endMs), "ddd d MMM") + " " + endStr;
    }

    // The unavailable schedule's first line, by cause. Calendar.fetchError
    // is the helper's technical reason (calendar-events.py, Calendar.qml);
    // it is shown after this, never instead of it.
    function unavailableMessage(error: string): string {
        const reason = String(error || "");
        if (/not installed/i.test(reason))
            return I18n.tr("Calendar events can't be shown. Calendar support isn't installed.");
        if (/could not be opened|could not be started/i.test(reason))
            return I18n.tr("Calendar events can't be shown. The calendar service didn't start.");
        if (/timed out/i.test(reason))
            return I18n.tr("Calendar events can't be shown. The calendar service didn't answer in time.");
        return I18n.tr("Calendar events can't be shown right now.");
    }

    function handleEscape(): bool {
        if (deleteConfirming) {
            deleteConfirming = false;
            return true;
        }
        if (activePicker !== "") {
            activePicker = "";
            return true;
        }
        if (editing) {
            cancelForm();
            return true;
        }
        if (viewMode === "detail") {
            returnToAgenda();
            return true;
        }
        return false;
    }

    Claim {
        active: root.visible
        onClaimed: {
            Calendar.acquire();
        }
        onReleased: {
            Calendar.release();
        }
    }

    Connections {
        target: Calendar

        function onEventsChanged() {
            if (root.viewMode === "detail" && root.activeEvent) {
                const match = Calendar.events.find(item => item.id === root.activeEvent.id
                    || (item.calendarUid === root.activeEvent.calendarUid
                        && item.uid === root.activeEvent.uid
                        && item.startMs === root.activeEvent.startMs));
                if (match)
                    root.activeEvent = match;
            }
        }

        function onMutationSucceeded(action, uid, calendarUid) {
            root.deleteConfirming = false;
            root.activePicker = "";
            root.formError = "";
            if (action === "create" || action === "update") {
                const parsed = CalendarHelpers.parseDateIso(root.draftStartDate);
                if (parsed) {
                    const target = new Date(parsed.year, parsed.month - 1, parsed.day);
                    root.selectedDate = target;
                    const offset = root.monthOffsetForDate(target);
                    if (offset !== root.monthOffset)
                        root.monthOffset = offset;
                    root.updateEmptyAnchor(Calendar.dayStart(target));
                }
            } else if (action === "delete") {
                root.activeEvent = null;
            }
            root.viewMode = "agenda";
            Qt.callLater(() => root.scrollToDay(root.selectedDayMs, true));
        }
    }

    NumberAnimation {
        id: agendaScrollAnim
        target: agendaList
        property: "contentY"
        duration: Theme.reducedMotion ? 0 : Theme.calm
        easing.type: Easing.OutCubic
    }

    component AgendaDayRow: Item {
        id: dayRow
        required property var rowData
        required property int rowIndex

        Row {
            visible: dayRow.rowIndex > 0
            x: root.rowInset
            y: Theme.px(14)
            spacing: Theme.px(7)

            Text {
                text: root.dayName(dayRow.rowData.dayStartMs)
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightBold
                color: Theme.textHi
                Accessible.role: Accessible.Heading
                Accessible.name: text
            }

            Text {
                text: root.dayDate(dayRow.rowData.dayStartMs)
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                color: Theme.textFaint
            }
        }
    }

    component AgendaEmptyRow: Text {
        x: root.rowInset
        verticalAlignment: Text.AlignVCenter
        text: Calendar.loading && !Calendar.ready
            ? I18n.tr("Loading events…")
            : I18n.tr("No events on this day")
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.primary
        color: Theme.textFaint
    }

    // What has no time of its own on this day.
    component AgendaChipsRow: Flow {
        id: chipsRow
        required property var rowData
        x: root.rowInset
        width: root.rightWidth
        spacing: root.chipGap

        Repeater {
            model: chipsRow.rowData.chips

            delegate: Rectangle {
                id: chip
                required property var modelData
                readonly property var ev: modelData.event
                readonly property bool over: ev.endMs <= clock.date.getTime()
                readonly property string note: root.chipNote(modelData)

                objectName: "calendarChip"
                width: root.chipWidth(modelData)
                height: root.chipHeight
                radius: Theme.chipRadius
                color: Qt.alpha(ev.color, chipMouse.containsMouse ? 0.27 : 0.17)
                border.width: Theme.focusWidth(activeFocus)
                border.color: Theme.focusRing
                activeFocusOnTab: true
                Accessible.role: Accessible.Button
                Accessible.name: note !== "" ? ev.summary + ", " + note : ev.summary
                Accessible.onPressAction: root.openDetail(ev, chipsRow.rowData.dayStartMs)
                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                            || event.key === Qt.Key_Space) {
                        root.openDetail(chip.ev, chipsRow.rowData.dayStartMs);
                        event.accepted = true;
                    }
                }

                Rectangle {
                    id: chipDot
                    x: Theme.px(10)
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.px(7)
                    height: width
                    radius: width / 2
                    color: chip.ev.color
                }

                Text {
                    id: chipTitle
                    anchors.left: chipDot.right
                    anchors.leftMargin: Theme.px(7)
                    anchors.right: chipNoteText.left
                    anchors.rightMargin: chip.note !== "" ? Theme.px(7) : 0
                    anchors.verticalCenter: parent.verticalCenter
                    text: chip.ev.summary
                    elide: Text.ElideRight
                    font: chipTitleFont.font
                    color: chip.over ? Theme.textFaint : Theme.textHi
                }

                Text {
                    id: chipNoteText
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.px(10)
                    anchors.verticalCenter: parent.verticalCenter
                    text: chip.note
                    font: chipNoteFont.font
                    color: chip.over ? Theme.textFaint : Theme.textMid
                }

                MouseArea {
                    id: chipMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        chip.forceActiveFocus();
                        root.openDetail(chip.ev, chipsRow.rowData.dayStartMs);
                    }
                }
            }
        }
    }

    component AgendaEventRow: Rectangle {
        id: eventRow
        required property var rowData
        readonly property var ev: rowData.event
        readonly property bool habit: rowData.habit
        readonly property double now: clock.date.getTime()
        readonly property bool isToday: rowData.dayStartMs === root.todayDayMs
        readonly property bool over: ev.endMs <= now
        // Between what has begun and what hasn't.
        readonly property bool nowAbove: isToday && rowData.previousMs <= now && now < ev.startMs
        readonly property bool nowBelow: isToday && rowData.last && ev.startMs <= now
        readonly property bool isNext: isToday && !habit
            && rowData.previousPlanMs <= now && now < ev.startMs
        readonly property string callUrl: isToday && !over ? CalendarHelpers.videoCallUrl(ev) : ""
        readonly property string place: {
            const link = /^https?:\/\//i.test(ev.location);
            return callUrl !== "" && (link || ev.location === "") ? I18n.tr("Video call")
                : link || ev.location === "" ? ev.calendar : ev.location;
        }

        function open() {
            forceActiveFocus();
            root.openDetail(ev, rowData.dayStartMs);
        }

        radius: Theme.rowRadius
        color: rowHover.hovered ? Theme.hoverFill : "transparent"
        border.width: Theme.focusWidth(activeFocus)
        border.color: Theme.focusRing
        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: ev.summary + ", " + root.timeText(ev.startMs)
        Accessible.onPressAction: open()
        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                    || event.key === Qt.Key_Space) {
                open();
                event.accepted = true;
            }
        }

        HoverHandler {
            id: rowHover
            cursorShape: Qt.PointingHandCursor
        }
        MouseArea {
            anchors.fill: parent
            onClicked: eventRow.open()
        }

        Column {
            x: root.rowInset
            anchors.verticalCenter: parent.verticalCenter
            width: root.timeWidth

            Text {
                text: root.timeText(eventRow.ev.startMs)
                font: timeSample.font
                color: eventRow.over ? Theme.textFaint : Theme.textHi
            }

            Text {
                visible: !eventRow.habit
                text: root.endText(eventRow.ev)
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.features: Theme.tabularNumberFeatures
                color: Theme.textFaint
            }
        }

        Rectangle {
            id: colorBar
            x: root.rowInset + root.timeWidth + Theme.px(11)
            anchors.verticalCenter: parent.verticalCenter
            width: 3
            height: eventRow.habit ? Theme.px(16) : Theme.px(32)
            radius: 2
            color: eventRow.ev.color
            opacity: eventRow.over ? 0.5 : 1
        }

        Column {
            anchors.left: colorBar.right
            anchors.leftMargin: Theme.px(11)
            anchors.right: side.left
            anchors.rightMargin: side.width > 0 ? Theme.px(10) : 0
            anchors.verticalCenter: parent.verticalCenter

            Row {
                width: parent.width
                spacing: Theme.px(7)

                Text {
                    width: Math.min(implicitWidth, parent.width
                        - (eventRow.habit ? Theme.iconSmall + parent.spacing : 0))
                    text: eventRow.ev.summary
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    font.weight: eventRow.habit ? Theme.weightMedium : Theme.weightSemibold
                    color: eventRow.over ? Theme.textFaint : Theme.textHi
                }

                Sym {
                    visible: eventRow.habit
                    anchors.verticalCenter: parent.verticalCenter
                    name: "repeat"
                    size: Theme.iconSmall
                    color: Theme.textFaint
                }
            }

            Row {
                visible: !eventRow.habit
                width: parent.width
                spacing: Theme.px(6)

                // Beside a Join button there is no room for it at the end.
                Text {
                    id: joinCountdown
                    visible: eventRow.isNext && eventRow.callUrl !== ""
                    text: visible ? root.countdown(eventRow.ev.startMs) : ""
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    color: root.ink
                }

                Text {
                    width: parent.width - (joinCountdown.visible ? joinCountdown.width + parent.spacing : 0)
                    text: eventRow.place
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    color: Theme.textFaint
                }
            }
        }

        Row {
            id: side
            anchors.right: parent.right
            anchors.rightMargin: root.rowInset
            anchors.verticalCenter: parent.verticalCenter

            Text {
                objectName: "calendarCountdown"
                visible: eventRow.isNext && eventRow.callUrl === ""
                text: visible ? root.countdown(eventRow.ev.startMs) : ""
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.weight: Theme.weightMedium
                color: root.ink
            }

            ActionButton {
                objectName: "calendarJoin"
                visible: eventRow.callUrl !== ""
                height: Theme.px(28)
                label: I18n.tr("Join")
                glyph: "videocam"
                tint: root.ink
                fill: Qt.alpha(root.ink, 0.17)
                onTriggered: {
                    Popouts.close();
                    AppEnvironment.openDefault(eventRow.callUrl);
                }
            }
        }

        Rectangle {
            objectName: "calendarNow"
            visible: eventRow.nowAbove || eventRow.nowBelow
            x: root.rowInset
            y: eventRow.nowAbove ? 0 : parent.height - height
            width: root.rightWidth
            height: 1.5
            color: root.ink
            Accessible.role: Accessible.Separator
            Accessible.name: I18n.tr("Now")

            Rectangle {
                x: -Theme.px(3)
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.px(7)
                height: width
                radius: width / 2
                color: parent.color
            }
        }
    }

    CalendarScene {
        id: scene
        visible: root.sceneHeight >= Theme.px(95)
        x: -root.padding
        width: root.width
        height: root.sceneHeight - root.padding
        date: root.selectedDate
        events: root.events
        inset: root.padding
    }

    // ---- main two-column body ---------------------------------------------
    Grid {
        id: bodyRow
        columns: 3
        width: parent.width
        spacing: Theme.scaled(16)

        // ---- left column: month calendar ----------------------------------
        Column {
            id: leftColumn
            width: root.leftWidth
            spacing: Theme.scaled(8)

            // The popover's header: the month, with the arrows as its
            // actions. A long month ("September 2026") falls back to its
            // short name while Today is showing, rather than elide.
            PopoverHeader {
                id: monthHeader
                glyph: root.inIsland ? "" : "calendar"
                title: monthTitleMetrics.advanceWidth <= monthHeader.titleRoom
                    ? monthTitleMetrics.text
                    : I18n.formatDate(root.shownMonth, "MMM yyyy")
                readonly property real titleRoom: width - titleItem.x
                    - monthActions.width - Theme.controlSpacing

                TextMetrics {
                    id: monthTitleMetrics
                    text: I18n.formatDate(root.shownMonth, "MMMM yyyy")
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.heading
                    font.weight: Theme.weightBold
                }

                Row {
                    id: monthActions
                    spacing: 2

                    ActionButton {
                        objectName: "calendarToday"
                        visible: !root.isShowingToday
                        flat: true
                        tint: root.ink
                        label: I18n.tr("Today")
                        onTriggered: root.jumpToToday()
                    }

                    IconButton {
                        symbol: "chevron_left"
                        tint: Theme.textLow
                        controlSize: Theme.inlineActionHeight
                        accessibleName: I18n.tr("Previous month")
                        onTriggered: root.turnMonth(-1)
                    }

                    IconButton {
                        objectName: "calendarNextMonth"
                        symbol: "chevron_right"
                        tint: Theme.textLow
                        controlSize: Theme.inlineActionHeight
                        accessibleName: I18n.tr("Next month")
                        onTriggered: root.turnMonth(1)
                    }
                }
            }

            // The next month comes in from the right, an earlier one from
            // the left, as the one before it leaves (Common/PageEnter.qml).
            Item {
                width: parent.width
                height: root.monthHeight - monthHeader.height - leftColumn.spacing

                MonthGrid {
                    id: monthGrid
                    width: parent.width
                    height: parent.height
                    month: root.shownMonth
                    today: clock.date
                    selected: root.selectedDate
                    events: root.events
                    onChosen: date => root.chooseDay(date)
                }

                Loader {
                    id: leftMonth
                    property var month: null
                    anchors.fill: parent
                    active: month !== null
                    enabled: false
                    Accessible.ignored: true
                    sourceComponent: MonthGrid {
                        month: leftMonth.month
                        today: clock.date
                        events: root.events
                    }
                }

                PageEnter { id: monthEnter; page: monthGrid }
                PageLeave {
                    id: monthLeave
                    page: leftMonth
                    onLeft: leftMonth.month = null
                }
            }
        }

        // ---- vertical hairline divider ------------------------------------
        Rectangle {
            width: 1
            height: root.paneHeight
            color: Theme.hairlineSoft
        }

        // ---- right column: virtualized schedule / lazy detail / lazy editor
        Item {
            id: rightPane
            width: root.rightWidth
            height: root.paneHeight

            // ================================================================
            // VIEW 1: VIRTUALIZED VERTICAL SCHEDULE
            // ================================================================
            Column {
                id: agendaView
                visible: root.viewMode === "agenda"
                anchors.fill: parent
                spacing: Theme.px(8)

                // The day at the top of the schedule, and what can be done here.
                Item {
                    id: agendaHeader
                    width: parent.width
                    height: monthHeader.height

                    Text {
                        id: dayNameText
                        objectName: "calendarDayName"
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(implicitWidth, agendaActions.x - Theme.controlSpacing)
                        text: root.dayName(root.selectedDayMs)
                        elide: Text.ElideRight
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.heading
                        font.weight: Theme.weightBold
                        color: Theme.textHi
                        Accessible.role: Accessible.Heading
                        Accessible.name: text
                    }

                    Text {
                        anchors.left: dayNameText.right
                        anchors.leftMargin: Theme.px(8)
                        anchors.right: agendaActions.left
                        anchors.rightMargin: Theme.controlSpacing
                        anchors.baseline: dayNameText.baseline
                        // Half a date is worse than none.
                        visible: !scene.visible && implicitWidth <= width
                        text: root.dayDate(root.selectedDayMs)
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.primary
                        color: Theme.textFaint
                    }

                    Row {
                        id: agendaActions
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Theme.px(4)

                        IconButton {
                            id: openCalendarButton
                            objectName: "calendarOpenApp"
                            symbol: "open_in_new"
                            tint: Theme.textLow
                            controlSize: Theme.inlineActionHeight
                            accessibleName: I18n.tr("Open Calendar app")
                            onTriggered: {
                                Popouts.close();
                                Calendar.openCalendar(root.selectedDate);
                            }
                        }

                        ActionButton {
                            objectName: "calendarNewEvent"
                            visible: Calendar.enabled && Calendar.writableCalendars.length > 0
                            label: I18n.tr("New event")
                            glyph: "add"
                            tint: Theme.textHi
                            glyphTint: root.ink
                            enabled: !Calendar.mutating
                            onTriggered: root.beginCreate(root.selectedDate)
                        }
                    }
                }

                // Events disabled in Settings -> Clock
                Rectangle {
                    visible: !Calendar.enabled
                    width: parent.width
                    height: disabledCol.implicitHeight + Theme.scaled(24)
                    radius: Theme.cardRadius
                    color: Theme.tile

                    Column {
                        id: disabledCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.margins: Theme.scaled(12)
                        spacing: Theme.scaled(8)

                        Text {
                            width: parent.width
                            text: I18n.tr("Calendar events are turned off.")
                            wrapMode: Text.Wrap
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.secondary
                            color: Theme.textMid
                        }

                        ActionButton {
                            label: I18n.tr("Clock settings")
                            primary: true
                            onTriggered: {
                                Settings.openWidgetSettings("clock");
                                Settings.showPanel("bar", Popouts.hostScreenName);
                            }
                        }
                    }
                }

                // Calendar backend error or unavailable
                Rectangle {
                    visible: Calendar.enabled && !Calendar.available
                    width: parent.width
                    height: unavailableCol.implicitHeight + Theme.scaled(24)
                    radius: Theme.cardRadius
                    color: Theme.tile

                    Column {
                        id: unavailableCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.margins: Theme.scaled(12)
                        spacing: Theme.scaled(8)

                        // What happened in plain words, then the service's own
                        // reason, smaller and quieter, for whoever reports it.
                        Text {
                            id: unavailableSummary
                            width: parent.width
                            text: root.unavailableMessage(Calendar.fetchError)
                            wrapMode: Text.Wrap
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.secondary
                            color: Theme.textMid
                            Accessible.role: Accessible.AlertMessage
                            Accessible.name: text
                        }

                        Text {
                            id: unavailableReason
                            visible: text !== ""
                            width: parent.width
                            text: Calendar.fetchError
                            wrapMode: Text.Wrap
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.metadata
                            color: Theme.textFaint
                        }

                        ActionButton {
                            label: I18n.tr("Online accounts")
                            primary: true
                            onTriggered: Calendar.manageAccounts()
                        }
                    }
                }

                // Virtualized day-grouped vertical schedule
                Item {
                    visible: Calendar.enabled && Calendar.available
                    x: -root.rowInset
                    width: parent.width + root.rowInset + Theme.px(14)
                    height: Math.max(1, agendaView.height - agendaHeader.height - agendaView.spacing)

                    ListView {
                        id: agendaList
                        objectName: "calendarAgendaList"
                        anchors.fill: parent
                        model: root.agendaRows
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        interactive: contentHeight > height
                        cacheBuffer: Theme.scaled(120)
                        // A day read by scrolling, not one the list is taken to.
                        onContentYChanged: {
                            if (moving)
                                root.followList();
                        }
                        footer: Item {
                            width: 1
                            height: root.agendaTail
                        }

                        delegate: Item {
                            id: agendaRowShell
                            required property var modelData
                            required property int index

                            width: root.rightWidth + root.rowInset * 2
                            height: root.agendaRowHeight(modelData, index)

                            Loader {
                                anchors.fill: parent
                                sourceComponent: {
                                    switch (agendaRowShell.modelData.kind) {
                                    case "day": return dayRowComp;
                                    case "chips": return chipsRowComp;
                                    case "empty": return emptyRowComp;
                                    default: return eventRowComp;
                                    }
                                }

                                Component {
                                    id: dayRowComp
                                    AgendaDayRow {
                                        rowData: agendaRowShell.modelData
                                        rowIndex: agendaRowShell.index
                                    }
                                }

                                Component {
                                    id: chipsRowComp
                                    Item {
                                        AgendaChipsRow {
                                            rowData: agendaRowShell.modelData
                                        }
                                    }
                                }

                                Component {
                                    id: emptyRowComp
                                    Item {
                                        AgendaEmptyRow {
                                            height: parent.height
                                        }
                                    }
                                }

                                Component {
                                    id: eventRowComp
                                    AgendaEventRow {
                                        rowData: agendaRowShell.modelData
                                    }
                                }
                            }
                        }
                    }

                    ScrollChrome {
                        anchors.fill: agendaList
                        target: agendaList
                        fadeStart: false
                        edgeColor: root.surfaceColor
                        thumbColor: Theme.accent
                    }
                }
            }

            // ================================================================
            // VIEW 2: LAZY-LOADED EVENT DETAILS
            // ================================================================
            Loader {
                id: detailLoader
                objectName: "calendarDetailLoader"
                anchors.fill: parent
                active: root.viewMode === "detail" && root.activeEvent !== null
                visible: active
                sourceComponent: detailViewComponent
            }

            // ================================================================
            // VIEW 3: LAZY-LOADED CREATE / EDIT EVENT FORM
            // ================================================================
            Loader {
                id: editorLoader
                objectName: "calendarEditorLoader"
                anchors.fill: parent
                active: root.editing
                visible: active
                focus: active
                sourceComponent: editorViewComponent
            }
        }
    }

    Component {
        id: detailViewComponent
        CalendarEventDetail {
            sheet: root
        }
    }

    Component {
        id: editorViewComponent
        CalendarEventEditor {
            sheet: root
        }
    }

    // A calendar that timed out still leaves the others' events here; say
    // that some are missing rather than let the schedule look complete.
    Text {
        id: partialWarningText
        visible: Calendar.partialWarning !== "" && Calendar.ready
        width: parent.width
        text: Calendar.partialWarning
        elide: Text.ElideRight
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        color: Theme.textFaint
    }
}
