pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "../Common"
import "../Common/CalendarHelpers.js" as CalendarHelpers

// Calendar popover opened by the clock pill: a Monday-first month grid on the
// left and a virtualized vertical schedule on the right. Event details and the
// create/edit form are lazy-loaded on demand so cold opens stay lightweight and
// warm-latched reopens are instant.
Surface {
    id: root

    focus: visible
    readonly property bool inIsland: Island.active
    padding: inIsland ? Theme.px(20) : Theme.scaled(18)
    spacing: Theme.scaled(10)
    readonly property real preferredWidth: inIsland ? Theme.px(730) : Theme.daySheetWidth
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
    // Only set when the user explicitly clicks a day that has no events (and is
    // not today), so clicking days with events never rebuilds agendaRows.
    property double emptyAnchorDayMs: -1

    // Right-pane state: "agenda" | "detail" | "edit" | "new"
    property string viewMode: "agenda"
    property var activeEvent: null
    property bool deleteConfirming: false
    property string recurScope: "this"
    property string formError: ""
    property bool pendingScrollToSelected: false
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
        ? CalendarHelpers.agendaRows(Calendar.events, monthBounds.start, monthBounds.end,
            todayDayMs, emptyAnchorDayMs)
        : []
    readonly property string activeMeetingUrl: activeEvent
        ? CalendarHelpers.extractMeetingUrl(activeEvent) : ""
    readonly property string effectiveFormError: formError !== ""
        ? formError : Calendar.mutationError
    readonly property real innerWidth: Math.max(Theme.scaled(300), width - padding * 2)
    readonly property real leftWidth: Math.min(Theme.scaled(266),
        Math.round(innerWidth * 0.43))
    readonly property real rightWidth: Math.max(Theme.scaled(220),
        innerWidth - leftWidth - 1 - Theme.scaled(16) * 2)
    readonly property real paneHeight: {
        const natural = inIsland && viewMode === "agenda" ? leftColumn.implicitHeight
            : Math.max(Theme.daySheetPaneHeight, leftColumn.implicitHeight);
        if (availableHeight <= 0)
            return natural;
        const reserve = padding * 2 + (partialWarningText.visible
            ? partialWarningText.implicitHeight + spacing : 0);
        return Math.max(Theme.scaled(240), Math.min(natural, availableHeight - reserve));
    }

    // Deterministic virtualized row metrics for agendaList.
    readonly property real agendaRowGap: inIsland ? 0 : Theme.scaled(6)
    readonly property real agendaDayTopGap: Theme.scaled(6)
    readonly property real agendaDayHeaderHeight: inIsland ? Theme.inlineActionHeight : Theme.scaled(24)
    readonly property real agendaEmptyCardHeight: Theme.scaled(42)
    readonly property real agendaEventCardHeight: inIsland ? Theme.px(78) : Theme.scaled(54)

    function agendaRowHeight(row, rowIndex) {
        if (!row)
            return agendaEventCardHeight + agendaRowGap;
        if (row.kind === "day")
            return (rowIndex > 0 ? agendaDayTopGap : 0) + agendaDayHeaderHeight + agendaRowGap;
        if (row.kind === "empty")
            return agendaEmptyCardHeight + agendaRowGap;
        return agendaEventCardHeight + agendaRowGap;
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
        pendingScrollToSelected = true;
        Qt.callLater(() => root.scrollToDay(root.todayDayMs, false));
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

    function turnMonth(direction) {
        monthOffset += direction;
    }

    function monthOffsetForDate(date) {
        return (date.getFullYear() - clock.date.getFullYear()) * 12
            + (date.getMonth() - clock.date.getMonth());
    }

    function updateEmptyAnchor(targetDayMs) {
        const existingIndex = CalendarHelpers.dayRowIndex(agendaRows, targetDayMs);
        if (existingIndex >= 0 && targetDayMs !== emptyAnchorDayMs) {
            if (emptyAnchorDayMs >= 0)
                emptyAnchorDayMs = -1;
        } else if (existingIndex < 0) {
            emptyAnchorDayMs = targetDayMs;
        }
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
        pendingScrollToSelected = true;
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
            pendingScrollToSelected = true;
            Qt.callLater(() => root.scrollToDay(root.todayDayMs, true));
        }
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
        const targetIndex = CalendarHelpers.dayRowIndex(agendaRows, targetDayMs);
        if (targetIndex < 0)
            return;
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

    function returnToAgenda() {
        deleteConfirming = false;
        viewMode = "agenda";
        Qt.callLater(() => root.scrollToDay(root.selectedDayMs, false));
    }

    function openDetail(event) {
        if (!event)
            return;
        activeEvent = event;
        const start = new Date(event.startMs);
        selectedDate = new Date(start.getFullYear(), start.getMonth(), start.getDate());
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
            Qt.callLater(() => root.scrollToDay(root.selectedDayMs, false));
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

    function dayHeading(dayStartMs) {
        const date = new Date(dayStartMs);
        const formatted = I18n.formatDate(date, "ddd d MMM");
        const tomorrowMs = Calendar.dayStart(new Date(clock.date.getFullYear(),
            clock.date.getMonth(), clock.date.getDate() + 1));
        if (dayStartMs === todayDayMs)
            return I18n.format("Today · %1", [formatted]);
        if (dayStartMs === tomorrowMs)
            return I18n.format("Tomorrow · %1", [formatted]);
        return formatted;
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
            if (root.pendingScrollToSelected && root.viewMode === "agenda") {
                Qt.callLater(() => root.scrollToDay(root.selectedDayMs, false));
                if (!Calendar.loading)
                    root.pendingScrollToSelected = false;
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
            root.pendingScrollToSelected = true;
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

    Component {
        id: repeatIconComp
        Sym {
            name: "repeat"
            size: Theme.iconTiny
            color: Theme.textFaint
        }
    }

    Component {
        id: lockIconComp
        Sym {
            name: "lock"
            size: Theme.iconTiny
            color: Theme.textFaint
        }
    }

    component AgendaDayRow: Item {
        id: dayRow
        required property var rowData
        required property int rowIndex
        readonly property bool isToday: rowData.dayStartMs === root.todayDayMs
        readonly property bool isSelected: rowData.dayStartMs === root.selectedDayMs

        Rectangle {
            y: dayRow.rowIndex > 0 ? root.agendaDayTopGap : 0
            width: parent.width
            height: root.agendaDayHeaderHeight
            radius: Theme.concentricRadius(Theme.cardRadius, 1)
            color: dayRow.isSelected && !root.inIsland ? Theme.accentBgSoft : "transparent"

            Text {
                anchors.left: parent.left
                anchors.leftMargin: !root.inIsland && dayRow.isSelected ? Theme.scaled(8) : Theme.scaled(2)
                anchors.right: dayCountLabel.left
                anchors.rightMargin: Theme.scaled(8)
                anchors.verticalCenter: parent.verticalCenter
                text: root.dayHeading(dayRow.rowData.dayStartMs)
                elide: Text.ElideRight
                font.family: root.inIsland ? Theme.fontMenu : Theme.fontLabel
                font.pixelSize: root.inIsland ? Theme.typography.heading : Theme.typography.metadata
                font.weight: Theme.weightSemibold
                font.capitalization: root.inIsland ? Font.MixedCase : Font.AllUppercase
                color: root.inIsland ? (dayRow.isSelected && !dayRow.isToday ? Island.ink : Theme.textHi)
                    : dayRow.isToday || dayRow.isSelected
                    ? Theme.accentText : Theme.textFaint
            }

            Text {
                id: dayCountLabel
                anchors.right: parent.right
                anchors.rightMargin: !root.inIsland && dayRow.isSelected ? Theme.scaled(8) : Theme.scaled(2)
                anchors.verticalCenter: parent.verticalCenter
                text: dayRow.rowData.count === 0
                    ? I18n.tr("Free")
                    : dayRow.rowData.count === 1
                        ? I18n.tr("1 event")
                        : I18n.format("%1 events", [dayRow.rowData.count])
                font.family: root.inIsland ? Theme.fontMenu : Theme.fontNumeric
                font.pixelSize: root.inIsland ? Theme.typography.secondary : Theme.typography.metadata
                font.features: Theme.tabularNumberFeatures
                color: Theme.textFaint
            }
        }
    }

    component AgendaEmptyRow: Item {
        id: emptyRow
        required property var rowData

        Rectangle {
            width: parent.width
            height: root.agendaEmptyCardHeight
            radius: Theme.cardRadius
            color: Theme.tile
            border.width: Theme.cardEdgeWidth
            border.color: Theme.cardEdge

            Text {
                anchors.left: parent.left
                anchors.leftMargin: Theme.scaled(12)
                anchors.right: quickAddButton.visible
                    ? quickAddButton.left : parent.right
                anchors.rightMargin: Theme.scaled(8)
                anchors.verticalCenter: parent.verticalCenter
                text: Calendar.loading && !Calendar.ready
                    ? I18n.tr("Loading events…")
                    : I18n.tr("No events on this day")
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textFaint
            }

            ActionButton {
                id: quickAddButton
                visible: Calendar.writableCalendars.length > 0
                    && !(Calendar.loading && !Calendar.ready)
                anchors.right: parent.right
                anchors.rightMargin: Theme.scaled(6)
                anchors.verticalCenter: parent.verticalCenter
                label: I18n.tr("Add")
                onTriggered: root.beginCreate(emptyRow.rowData.dayStartMs)
            }
        }
    }

    component AgendaEventRow: Item {
        id: eventRowShell
        required property var rowData
        readonly property var ev: rowData.event

        Rectangle {
            id: eventRow
            readonly property bool ongoing: {
                void clock.date;
                const now = Date.now();
                return eventRowShell.ev.startMs <= now && now < eventRowShell.ev.endMs;
            }
            readonly property string subtitle: {
                const parts = [];
                if (eventRowShell.ev.location !== "")
                    parts.push(eventRowShell.ev.location);
                if (eventRowShell.ev.calendar !== "")
                    parts.push(eventRowShell.ev.calendar);
                return parts.join(" · ");
            }

            width: parent.width
            height: root.agendaEventCardHeight
            radius: Theme.cardRadius
            color: eventMouse.containsMouse ? Theme.chipHover : root.inIsland ? "transparent" : Theme.chip
            border.width: Theme.focusWidth(activeFocus) > 0
                ? Theme.focusWidth(activeFocus) : root.inIsland ? 0 : Theme.cardEdgeWidth
            border.color: Theme.focusWidth(activeFocus) > 0
                ? Theme.focusRing : Theme.cardEdge
            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.name: eventRowShell.ev.summary
            Accessible.onPressAction: root.openDetail(eventRowShell.ev)

            Keys.onPressed: event => {
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                        || event.key === Qt.Key_Space) {
                    root.openDetail(eventRowShell.ev);
                    event.accepted = true;
                }
            }

            Rectangle {
                visible: root.inIsland && !eventMouse.containsMouse
                width: parent.width
                height: 1
                color: Theme.hairlineSoft
                anchors.bottom: parent.bottom
            }

            Rectangle {
                id: eventAccentBar
                anchors.left: parent.left
                anchors.leftMargin: root.inIsland ? eventTimeCol.width + Theme.px(16) : Theme.scaled(10)
                anchors.verticalCenter: parent.verticalCenter
                width: 3
                height: Theme.scaled(30)
                radius: 2
                color: eventRowShell.ev.color
            }

            Column {
                anchors.left: eventAccentBar.right
                anchors.leftMargin: Theme.scaled(10)
                anchors.right: root.inIsland ? parent.right : eventTimeCol.left
                anchors.rightMargin: Theme.scaled(8)
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2

                Row {
                    width: parent.width
                    spacing: Theme.scaled(5)

                    Text {
                        width: Math.min(implicitWidth,
                            parent.width
                            - (repeatIconLoader.active ? Theme.iconTiny + Theme.scaled(5) : 0)
                            - (lockIconLoader.active ? Theme.iconTiny + Theme.scaled(5) : 0))
                        text: eventRowShell.ev.summary
                        elide: Text.ElideRight
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.primary
                        font.weight: root.inIsland ? Theme.weightSemibold : Theme.weightMedium
                        color: Theme.textHi
                    }

                    Loader {
                        id: repeatIconLoader
                        active: eventRowShell.ev.recurring === true
                        visible: active
                        width: active ? Theme.iconTiny : 0
                        height: active ? Theme.iconTiny : 0
                        anchors.verticalCenter: parent.verticalCenter
                        sourceComponent: repeatIconComp
                    }

                    Loader {
                        id: lockIconLoader
                        active: eventRowShell.ev.readonly === true
                        visible: active
                        width: active ? Theme.iconTiny : 0
                        height: active ? Theme.iconTiny : 0
                        anchors.verticalCenter: parent.verticalCenter
                        sourceComponent: lockIconComp
                    }
                }

                Text {
                    width: parent.width
                    text: eventRow.subtitle
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    color: Theme.textFaint
                }
            }

            Column {
                id: eventTimeCol
                x: root.inIsland ? Theme.px(2) : parent.width - width - Theme.scaled(10)
                width: root.inIsland ? Math.min(parent.width * 0.38, Math.max(timeSample.advanceWidth, implicitWidth))
                    : implicitWidth
                TextMetrics {
                    id: timeSample
                    font: startTime.font
                    text: Settings.clock24 ? "00:00" : "00:00 PM"
                }
                anchors.verticalCenter: parent.verticalCenter
                spacing: 1

                Text {
                    visible: eventRow.ongoing
                    anchors.right: root.inIsland ? undefined : parent.right
                    text: I18n.tr("Now")
                    font.family: Theme.fontLabel
                    font.pixelSize: Theme.typography.metadata
                    font.weight: Theme.weightBold
                    font.capitalization: Font.AllUppercase
                    color: Theme.accentText
                }

                Text {
                    id: startTime
                    anchors.right: root.inIsland ? undefined : parent.right
                    text: eventRowShell.ev.allDay
                        ? I18n.tr("All day")
                        : Qt.formatDateTime(new Date(eventRowShell.ev.startMs),
                            Settings.timeFormat)
                    font.family: root.inIsland ? Theme.fontMenu : Theme.fontNumeric
                    font.pixelSize: root.inIsland ? Theme.typography.primary : Theme.typography.secondary
                    font.weight: Theme.weightSemibold
                    font.features: Theme.tabularNumberFeatures
                    color: eventRow.ongoing ? Theme.accentText : Theme.textHi
                }

                Text {
                    visible: !eventRowShell.ev.allDay
                    anchors.right: root.inIsland ? undefined : parent.right
                    text: Qt.formatDateTime(new Date(eventRowShell.ev.endMs),
                        Settings.timeFormat)
                    font.family: root.inIsland ? Theme.fontMenu : Theme.fontNumeric
                    font.pixelSize: root.inIsland ? Theme.typography.secondary : Theme.typography.metadata
                    font.features: Theme.tabularNumberFeatures
                    color: root.inIsland ? Theme.textMid : Theme.textFaint
                }
            }

            MouseArea {
                id: eventMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    eventRow.forceActiveFocus();
                    root.openDetail(eventRowShell.ev);
                }
            }
        }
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

                    IconButton {
                        visible: !root.isShowingToday
                        symbol: "today"
                        tint: Theme.textLow
                        controlSize: Theme.inlineActionHeight
                        accessibleName: I18n.tr("Today")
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
                height: monthGrid.height

                MonthGrid {
                    id: monthGrid
                    circular: root.inIsland
                    cellHeight: circular ? Math.max(32, Theme.px(33)) : Math.max(32, Theme.scaled(32))
                    width: parent.width
                    month: root.shownMonth
                    today: clock.date
                    selected: root.selectedDate
                    events: Calendar.enabled ? Calendar.events : []
                    onChosen: date => root.chooseDay(date)
                }

                Loader {
                    id: leftMonth
                    property var month: null
                    width: parent.width
                    active: month !== null
                    enabled: false
                    Accessible.ignored: true
                    sourceComponent: MonthGrid {
                        circular: root.inIsland
                        cellHeight: monthGrid.cellHeight
                        month: leftMonth.month
                        today: clock.date
                        events: Calendar.enabled ? Calendar.events : []
                    }
                }

                PageEnter { id: monthEnter; page: monthGrid }
                PageLeave {
                    id: monthLeave
                    page: leftMonth
                    onLeft: leftMonth.month = null
                }
            }

            HDivider {
                visible: !root.inIsland
                width: parent.width
            }

            Item {
                width: parent.width
                height: Theme.inlineActionHeight

                Row {
                    anchors.left: parent.left
                    anchors.right: openCalendarLink.left
                    anchors.rightMargin: Theme.scaled(8)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Theme.scaled(8)
                    clip: true

                    Repeater {
                        model: Calendar.calendars.slice(0, 3)

                        delegate: Row {
                            id: legendItem
                            required property var modelData
                            spacing: Theme.scaled(4)
                            anchors.verticalCenter: parent.verticalCenter

                            Rectangle {
                                width: Theme.scaled(7)
                                height: Theme.scaled(7)
                                radius: width / 2
                                color: legendItem.modelData.color
                                anchors.verticalCenter: parent.verticalCenter
                            }

                            Text {
                                text: legendItem.modelData.name
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.metadata
                                color: Theme.textFaint
                                elide: Text.ElideRight
                                width: Math.min(implicitWidth, Theme.scaled(64))
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }
                    }
                }

                ActionButton {
                    id: openCalendarLink
                    flat: root.inIsland
                    glyph: "open_in_new"
                    tint: root.inIsland ? Island.ink : Theme.textLow
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    label: I18n.tr("Calendar")
                    Accessible.name: I18n.tr("Open Calendar app")
                    onTriggered: {
                        Popouts.close();
                        Calendar.openCalendar(root.selectedDate);
                    }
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
                spacing: Theme.scaled(10)

                Item {
                    id: agendaHeader
                    visible: !root.inIsland || newEventButton.visible || !Calendar.enabled || !Calendar.available
                    width: parent.width
                    height: visible ? Theme.inlineActionHeight : 0

                    Text {
                        anchors.left: parent.left
                        anchors.right: newEventButton.left
                        anchors.rightMargin: Theme.scaled(8)
                        anchors.verticalCenter: parent.verticalCenter
                        text: I18n.tr("Schedule")
                        elide: Text.ElideRight
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.primary
                        font.weight: Theme.weightSemibold
                        color: Theme.textHi
                    }

                    ActionButton {
                        id: newEventButton
                        visible: Calendar.enabled && Calendar.writableCalendars.length > 0
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        label: I18n.tr("New event")
                        primary: true
                        glyph: "add"
                        enabled: !Calendar.mutating
                        onTriggered: root.beginCreate(root.selectedDate)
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
                    width: parent.width
                    height: Math.max(1, agendaView.height - (agendaHeader.visible ? agendaHeader.height + agendaView.spacing : 0))

                    ListView {
                        id: agendaList
                        objectName: "calendarAgendaList"
                        anchors.fill: parent
                        model: root.agendaRows
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        interactive: contentHeight > height
                        cacheBuffer: Theme.scaled(120)
                        bottomMargin: Theme.scaled(2)

                        delegate: Item {
                            id: agendaRowShell
                            required property var modelData
                            required property int index

                            width: Math.max(0, agendaList.width - Theme.scaled(10))
                            height: root.agendaRowHeight(modelData, index)

                            Loader {
                                anchors.fill: parent
                                sourceComponent: agendaRowShell.modelData.kind === "day"
                                    ? dayRowComp
                                    : agendaRowShell.modelData.kind === "empty"
                                        ? emptyRowComp
                                        : eventRowComp

                                Component {
                                    id: dayRowComp
                                    AgendaDayRow {
                                        rowData: agendaRowShell.modelData
                                        rowIndex: agendaRowShell.index
                                    }
                                }

                                Component {
                                    id: emptyRowComp
                                    AgendaEmptyRow {
                                        rowData: agendaRowShell.modelData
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
