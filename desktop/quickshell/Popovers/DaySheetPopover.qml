pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "../Common"
import "../Common/CalendarHelpers.js" as CalendarHelpers

// Calendar popover opened by the clock pill: a Monday-first month grid on the
// left and a vertically scrollable schedule on the right. Choosing a day
// scrolls the schedule to that day; choosing an event reveals its full details
// with inline edit and delete actions; New event creates one directly in
// Evolution Data Server.
Surface {
    id: root

    focus: visible
    padding: Theme.scaled(18)
    spacing: Theme.scaled(10)
    implicitWidth: availableWidth > 0
        ? Math.min(Theme.daySheetWidth, availableWidth) : Theme.daySheetWidth

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
        enabled: root.visible
    }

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

    // Right-pane state: "agenda" | "detail" | "edit" | "new"
    property string viewMode: "agenda"
    property var activeEvent: null
    property bool deleteConfirming: false
    property string recurScope: "this"
    property string formError: ""
    property bool pendingScrollToSelected: false

    // Draft fields for create/edit; stored on root so form views stay stateless
    // and Escape/Cancel never writes partial edits back to EDS.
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
    readonly property bool isShowingToday: monthOffset === 0 && selectedDayMs === todayDayMs
    readonly property var dayGroups: Calendar.enabled
        ? CalendarHelpers.dayGroups(Calendar.events, monthBounds.start, monthBounds.end,
            todayDayMs, selectedDayMs)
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
        const natural = Math.max(Theme.scaled(356), leftColumn.implicitHeight);
        if (availableHeight <= 0)
            return natural;
        const reserve = padding * 2 + (partialWarningText.visible
            ? partialWarningText.implicitHeight + spacing : 0);
        return Math.max(Theme.scaled(240), Math.min(natural, availableHeight - reserve));
    }

    onVisibleChanged: {
        if (visible) {
            monthOffset = 0;
            selectedDate = new Date(clock.date.getFullYear(),
                clock.date.getMonth(), clock.date.getDate());
            viewMode = "agenda";
            activeEvent = null;
            deleteConfirming = false;
            formError = "";
            Calendar.clearMutationError();
            pendingScrollToSelected = true;
            Qt.callLater(() => root.scrollToDay(root.todayDayMs, false));
        }
    }

    onShownMonthChanged: {
        if (visible && monthOffset !== 0)
            Calendar.ensureMonth(shownMonth, false);
    }

    function monthOffsetForDate(date) {
        return (date.getFullYear() - clock.date.getFullYear()) * 12
            + (date.getMonth() - clock.date.getMonth());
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
            const newStartIso = CalendarHelpers.formatDateIso(normalized);
            const prevStart = CalendarHelpers.parseDateIso(draftStartDate);
            const prevEnd = CalendarHelpers.parseDateIso(draftEndDate);
            if (prevStart && prevEnd && prevEnd.ms >= prevStart.ms) {
                const spanDays = Math.round((prevEnd.ms - prevStart.ms) / CalendarHelpers.DAY_MS);
                draftEndDate = CalendarHelpers.addDaysIso(newStartIso, spanDays);
            } else {
                draftEndDate = newStartIso;
            }
            draftStartDate = newStartIso;
            startDateInput.text = draftStartDate;
            endDateInput.text = draftEndDate;
            formError = "";
            return;
        }

        viewMode = "agenda";
        deleteConfirming = false;
        pendingScrollToSelected = true;
        Qt.callLater(() => root.scrollToDay(Calendar.dayStart(normalized), true));
    }

    function jumpToToday() {
        const today = new Date(clock.date.getFullYear(),
            clock.date.getMonth(), clock.date.getDate());
        monthOffset = 0;
        selectedDate = today;
        if (!editing) {
            viewMode = "agenda";
            deleteConfirming = false;
            pendingScrollToSelected = true;
            Qt.callLater(() => root.scrollToDay(root.todayDayMs, true));
        }
    }

    function scrollToDay(targetDayMs, animate) {
        if (viewMode !== "agenda" || !agendaFlick.visible)
            return;
        let targetIndex = -1;
        for (let i = 0; i < dayGroups.length; i++) {
            if (dayGroups[i].dayStartMs === targetDayMs) {
                targetIndex = i;
                break;
            }
        }
        const targetItem = targetIndex >= 0 && targetIndex < groupRepeater.count
            ? groupRepeater.itemAt(targetIndex) : null;
        if (!targetItem)
            return;
        const maxY = Math.max(0, agendaFlick.contentHeight - agendaFlick.height);
        const targetY = Math.max(0, Math.min(maxY, targetItem.y));
        agendaScrollAnim.stop();
        if (animate && !Theme.reducedMotion && Math.abs(agendaFlick.contentY - targetY) > 1) {
            agendaScrollAnim.to = targetY;
            agendaScrollAnim.start();
        } else {
            agendaFlick.contentY = targetY;
        }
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
        detailFlick.contentY = 0;
    }

    function syncFormInputs() {
        titleInput.text = draftSummary;
        startDateInput.text = draftStartDate;
        endDateInput.text = draftEndDate;
        startTimeInput.text = draftStartTime;
        endTimeInput.text = draftEndTime;
        locationInput.text = draftLocation;
        notesEdit.syncing = true;
        notesEdit.text = draftDescription;
        notesEdit.syncing = false;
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
        formError = "";
        Calendar.clearMutationError();
        syncFormInputs();
        viewMode = "new";
        formFlick.contentY = 0;
        Qt.callLater(() => {
            if (root.visible && root.editing)
                titleInput.forceActiveFocus();
        });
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
        formError = "";
        Calendar.clearMutationError();
        syncFormInputs();
        viewMode = "edit";
        formFlick.contentY = 0;
        Qt.callLater(() => {
            if (root.visible && root.editing)
                titleInput.forceActiveFocus();
        });
    }

    function cancelForm() {
        if (Calendar.mutating)
            return;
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

    function handleEscape(): bool {
        if (deleteConfirming) {
            deleteConfirming = false;
            return true;
        }
        if (editing) {
            cancelForm();
            return true;
        }
        if (viewMode === "detail") {
            viewMode = "agenda";
            Qt.callLater(() => root.scrollToDay(root.selectedDayMs, false));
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
            root.formError = "";
            if (action === "create" || action === "update") {
                const parsed = CalendarHelpers.parseDateIso(root.draftStartDate);
                if (parsed) {
                    const target = new Date(parsed.year, parsed.month - 1, parsed.day);
                    root.selectedDate = target;
                    const offset = root.monthOffsetForDate(target);
                    if (offset !== root.monthOffset)
                        root.monthOffset = offset;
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
        target: agendaFlick
        property: "contentY"
        duration: Theme.pressDuration * 2
        easing.type: Easing.OutCubic
    }

    // ---- main two-column body ---------------------------------------------
    Row {
        id: bodyRow
        width: parent.width
        spacing: Theme.scaled(16)

        // ---- left column: month calendar ----------------------------------
        Column {
            id: leftColumn
            width: root.leftWidth
            spacing: Theme.scaled(8)

            Item {
                width: parent.width
                height: Theme.inlineActionHeight

                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: 4
                    anchors.right: monthActions.left
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: I18n.formatDate(root.shownMonth, "MMMM yyyy")
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    font.weight: Theme.weightSemibold
                    color: Theme.textHi
                }

                Row {
                    id: monthActions
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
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
                        onTriggered: root.monthOffset--
                    }

                    IconButton {
                        symbol: "chevron_right"
                        tint: Theme.textLow
                        controlSize: Theme.inlineActionHeight
                        accessibleName: I18n.tr("Next month")
                        onTriggered: root.monthOffset++
                    }
                }
            }

            MonthGrid {
                width: parent.width
                month: root.shownMonth
                today: clock.date
                selected: root.selectedDate
                events: Calendar.enabled ? Calendar.events : []
                onChosen: date => root.chooseDay(date)
            }

            HDivider {
                width: parent.width
            }

            Item {
                width: parent.width
                height: Theme.scaled(28)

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

                Rectangle {
                    id: openCalendarLink
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: openCalRow.implicitWidth + Theme.scaled(12)
                    height: Theme.scaled(28)
                    radius: Theme.chipRadius
                    color: openCalMouse.containsMouse || activeFocus
                        ? Theme.hoverFillStrong : "transparent"
                    border.width: Theme.focusWidth(activeFocus)
                    border.color: Theme.focusRing
                    activeFocusOnTab: true
                    Accessible.role: Accessible.Button
                    Accessible.name: I18n.tr("Open Calendar app")
                    Accessible.onPressAction: {
                        Popouts.close();
                        Calendar.openCalendar(root.selectedDate);
                    }

                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                                || event.key === Qt.Key_Space) {
                            Popouts.close();
                            Calendar.openCalendar(root.selectedDate);
                            event.accepted = true;
                        }
                    }

                    Row {
                        id: openCalRow
                        anchors.centerIn: parent
                        spacing: Theme.scaled(4)

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: I18n.tr("Calendar")
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.metadata
                            font.weight: Theme.weightMedium
                            color: Theme.textLow
                        }

                        Sym {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "open_in_new"
                            size: Theme.iconTiny
                            color: Theme.textLow
                        }
                    }

                    MouseArea {
                        id: openCalMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            Popouts.close();
                            Calendar.openCalendar(root.selectedDate);
                        }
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

        // ---- right column: vertical schedule / details / editor -----------
        Item {
            id: rightPane
            width: root.rightWidth
            height: root.paneHeight

            // ================================================================
            // VIEW 1: VERTICAL SCROLLABLE SCHEDULE
            // ================================================================
            Column {
                id: agendaView
                visible: root.viewMode === "agenda"
                anchors.fill: parent
                spacing: Theme.scaled(10)

                Item {
                    id: agendaHeader
                    width: parent.width
                    height: Theme.inlineActionHeight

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
                        hPadding: 16
                        tint: Theme.accentText
                        fill: Theme.accentBgSoft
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
                            hPadding: 18
                            tint: Theme.accentText
                            fill: Theme.accentBgSoft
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

                        Text {
                            width: parent.width
                            text: Calendar.fetchError !== ""
                                ? Calendar.fetchError
                                : I18n.tr("Calendar support is unavailable.")
                            wrapMode: Text.Wrap
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.secondary
                            color: Theme.textMid
                        }

                        ActionButton {
                            label: I18n.tr("Online accounts")
                            hPadding: 18
                            tint: Theme.accentText
                            fill: Theme.accentBgSoft
                            onTriggered: Calendar.manageAccounts()
                        }
                    }
                }

                // Scrollable day-grouped vertical schedule
                Item {
                    visible: Calendar.enabled && Calendar.available
                    width: parent.width
                    height: Math.max(1, agendaView.height - agendaHeader.height - agendaView.spacing)

                    Flickable {
                        id: agendaFlick
                        anchors.fill: parent
                        contentWidth: width
                        contentHeight: agendaColumn.implicitHeight + Theme.scaled(8)
                        flickableDirection: Flickable.VerticalFlick
                        boundsBehavior: Flickable.StopAtBounds
                        interactive: contentHeight > height
                        clip: true

                        Column {
                            id: agendaColumn
                            width: Math.max(0, agendaFlick.width - Theme.scaled(10))
                            spacing: Theme.scaled(12)

                            Repeater {
                                id: groupRepeater
                                model: root.dayGroups

                                delegate: Column {
                                    id: daySection

                                    required property var modelData
                                    readonly property double dayStartMs: modelData.dayStartMs
                                    readonly property bool isToday: dayStartMs === root.todayDayMs
                                    readonly property bool isSelected: dayStartMs === root.selectedDayMs
                                    readonly property var dayEvents: modelData.events

                                    width: agendaColumn.width
                                    spacing: Theme.scaled(6)

                                    Rectangle {
                                        width: parent.width
                                        height: Theme.scaled(24)
                                        radius: Theme.concentricRadius(Theme.cardRadius, 1)
                                        color: daySection.isSelected ? Theme.accentBgSoft : "transparent"

                                        Text {
                                            anchors.left: parent.left
                                            anchors.leftMargin: daySection.isSelected ? Theme.scaled(8) : Theme.scaled(2)
                                            anchors.right: dayCountLabel.left
                                            anchors.rightMargin: Theme.scaled(8)
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: root.dayHeading(daySection.dayStartMs)
                                            elide: Text.ElideRight
                                            font.family: Theme.fontLabel
                                            font.pixelSize: Theme.typography.metadata
                                            font.weight: Theme.weightSemibold
                                            font.capitalization: Font.AllUppercase
                                            color: daySection.isToday || daySection.isSelected
                                                ? Theme.accentText : Theme.textFaint
                                        }

                                        Text {
                                            id: dayCountLabel
                                            anchors.right: parent.right
                                            anchors.rightMargin: daySection.isSelected ? Theme.scaled(8) : Theme.scaled(2)
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: daySection.dayEvents.length === 0
                                                ? I18n.tr("Free")
                                                : daySection.dayEvents.length === 1
                                                    ? I18n.tr("1 event")
                                                    : I18n.format("%1 events", [daySection.dayEvents.length])
                                            font.family: Theme.fontNumeric
                                            font.pixelSize: Theme.typography.metadata
                                            font.features: Theme.tabularNumberFeatures
                                            color: Theme.textFaint
                                        }
                                    }

                                    // Empty day card with quick "+ Add" action
                                    Rectangle {
                                        visible: daySection.dayEvents.length === 0
                                        width: parent.width
                                        height: Theme.scaled(42)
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
                                            hPadding: 14
                                            tint: Theme.accentText
                                            fill: Theme.accentBgSoft
                                            onTriggered: root.beginCreate(daySection.dayStartMs)
                                        }
                                    }

                                    // Vertical list of event rows for this day
                                    Repeater {
                                        model: daySection.dayEvents

                                        delegate: Rectangle {
                                            id: eventRow

                                            required property var modelData
                                            readonly property bool ongoing: {
                                                void clock.date;
                                                const now = Date.now();
                                                return modelData.startMs <= now && now < modelData.endMs;
                                            }
                                            readonly property string subtitle: {
                                                const parts = [];
                                                if (modelData.location !== "")
                                                    parts.push(modelData.location);
                                                if (modelData.calendar !== "")
                                                    parts.push(modelData.calendar);
                                                return parts.join(" · ");
                                            }

                                            width: daySection.width
                                            height: Theme.scaled(54)
                                            radius: Theme.cardRadius
                                            color: eventMouse.containsMouse
                                                ? Theme.chipHover : Theme.chip
                                            border.width: Theme.focusWidth(activeFocus) > 0
                                                ? Theme.focusWidth(activeFocus) : Theme.cardEdgeWidth
                                            border.color: Theme.focusWidth(activeFocus) > 0
                                                ? Theme.focusRing : Theme.cardEdge
                                            activeFocusOnTab: true
                                            Accessible.role: Accessible.Button
                                            Accessible.name: modelData.summary
                                            Accessible.onPressAction: root.openDetail(eventRow.modelData)

                                            Keys.onPressed: event => {
                                                if (event.key === Qt.Key_Return
                                                        || event.key === Qt.Key_Enter
                                                        || event.key === Qt.Key_Space) {
                                                    root.openDetail(eventRow.modelData);
                                                    event.accepted = true;
                                                }
                                            }

                                            Rectangle {
                                                id: eventAccentBar
                                                anchors.left: parent.left
                                                anchors.leftMargin: Theme.scaled(10)
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: 3
                                                height: Theme.scaled(30)
                                                radius: 2
                                                color: eventRow.modelData.color
                                            }

                                            Column {
                                                anchors.left: eventAccentBar.right
                                                anchors.leftMargin: Theme.scaled(10)
                                                anchors.right: eventTimeCol.left
                                                anchors.rightMargin: Theme.scaled(8)
                                                anchors.verticalCenter: parent.verticalCenter
                                                spacing: 2

                                                Row {
                                                    width: parent.width
                                                    spacing: Theme.scaled(5)

                                                    Text {
                                                        width: Math.min(implicitWidth,
                                                            parent.width
                                                            - (repeatIcon.visible ? repeatIcon.width + Theme.scaled(5) : 0)
                                                            - (lockIcon.visible ? lockIcon.width + Theme.scaled(5) : 0))
                                                        text: eventRow.modelData.summary
                                                        elide: Text.ElideRight
                                                        font.family: Theme.fontMenu
                                                        font.pixelSize: Theme.typography.primary
                                                        font.weight: Theme.weightMedium
                                                        color: Theme.textHi
                                                    }

                                                    Sym {
                                                        id: repeatIcon
                                                        visible: eventRow.modelData.recurring
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        name: "repeat"
                                                        size: Theme.iconTiny
                                                        color: Theme.textFaint
                                                    }

                                                    Sym {
                                                        id: lockIcon
                                                        visible: eventRow.modelData.readonly
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        name: "lock"
                                                        size: Theme.iconTiny
                                                        color: Theme.textFaint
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
                                                anchors.right: parent.right
                                                anchors.rightMargin: Theme.scaled(10)
                                                anchors.verticalCenter: parent.verticalCenter
                                                spacing: 1

                                                Text {
                                                    visible: eventRow.ongoing
                                                    anchors.right: parent.right
                                                    text: I18n.tr("Now")
                                                    font.family: Theme.fontLabel
                                                    font.pixelSize: Theme.typography.metadata
                                                    font.weight: Theme.weightBold
                                                    font.capitalization: Font.AllUppercase
                                                    color: Theme.accentText
                                                }

                                                Text {
                                                    anchors.right: parent.right
                                                    text: eventRow.modelData.allDay
                                                        ? I18n.tr("All day")
                                                        : Qt.formatDateTime(new Date(eventRow.modelData.startMs),
                                                            Settings.timeFormat)
                                                    font.family: Theme.fontNumeric
                                                    font.pixelSize: Theme.typography.secondary
                                                    font.weight: Theme.weightSemibold
                                                    font.features: Theme.tabularNumberFeatures
                                                    color: eventRow.ongoing ? Theme.accentText : Theme.textHi
                                                }

                                                Text {
                                                    visible: !eventRow.modelData.allDay
                                                    anchors.right: parent.right
                                                    text: Qt.formatDateTime(new Date(eventRow.modelData.endMs),
                                                        Settings.timeFormat)
                                                    font.family: Theme.fontNumeric
                                                    font.pixelSize: Theme.typography.metadata
                                                    font.features: Theme.tabularNumberFeatures
                                                    color: Theme.textFaint
                                                }
                                            }

                                            MouseArea {
                                                id: eventMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    eventRow.forceActiveFocus();
                                                    root.openDetail(eventRow.modelData);
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    ScrollChrome {
                        anchors.fill: agendaFlick
                        target: agendaFlick
                        edgeColor: root.surfaceColor
                        thumbColor: Theme.accent
                    }
                }
            }

            // ================================================================
            // VIEW 2: EVENT DETAILS
            // ================================================================
            Column {
                id: detailView
                visible: root.viewMode === "detail" && root.activeEvent !== null
                anchors.fill: parent
                spacing: Theme.scaled(10)

                Item {
                    id: detailHeader
                    width: parent.width
                    height: Theme.inlineActionHeight

                    ActionButton {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        label: I18n.tr("Back")
                        hPadding: 14
                        fill: "transparent"
                        tint: Theme.textMid
                        onTriggered: {
                            root.deleteConfirming = false;
                            root.viewMode = "agenda";
                            Qt.callLater(() => root.scrollToDay(root.selectedDayMs, false));
                        }
                    }

                    Row {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Theme.scaled(6)

                        Rectangle {
                            visible: root.activeEvent !== null && root.activeEvent.readonly
                            height: Theme.scaled(26)
                            width: roLabel.implicitWidth + Theme.scaled(16)
                            radius: Theme.chipRadius
                            color: Theme.tile
                            anchors.verticalCenter: parent.verticalCenter

                            Text {
                                id: roLabel
                                anchors.centerIn: parent
                                text: I18n.tr("Read-only")
                                font.family: Theme.fontLabel
                                font.pixelSize: Theme.typography.metadata
                                font.weight: Theme.weightMedium
                                color: Theme.textFaint
                            }
                        }

                        ActionButton {
                            visible: root.activeEvent !== null && !root.activeEvent.readonly
                            label: I18n.tr("Edit")
                            hPadding: 16
                            tint: Theme.accentText
                            fill: Theme.accentBgSoft
                            enabled: !Calendar.mutating
                            onTriggered: root.beginEdit(root.activeEvent)
                        }

                        ActionButton {
                            visible: root.activeEvent !== null && !root.activeEvent.readonly
                            label: I18n.tr("Delete")
                            hPadding: 14
                            tint: Theme.redText
                            fill: Theme.redBgSoft
                            enabled: !Calendar.mutating
                            onTriggered: {
                                Calendar.clearMutationError();
                                root.deleteConfirming = !root.deleteConfirming;
                            }
                        }
                    }
                }

                Item {
                    width: parent.width
                    height: Math.max(1, detailView.height - detailHeader.height
                        - detailFooter.height - detailView.spacing * 2)

                    Flickable {
                        id: detailFlick
                        anchors.fill: parent
                        contentWidth: width
                        contentHeight: detailColumn.implicitHeight + Theme.scaled(6)
                        flickableDirection: Flickable.VerticalFlick
                        boundsBehavior: Flickable.StopAtBounds
                        interactive: contentHeight > height
                        clip: true

                        Column {
                            id: detailColumn
                            width: Math.max(0, detailFlick.width - Theme.scaled(10))
                            spacing: Theme.scaled(12)

                            // Title and calendar badge
                            Row {
                                width: parent.width
                                spacing: Theme.scaled(10)

                                Rectangle {
                                    width: 4
                                    height: Math.max(Theme.scaled(36), detailHeroCol.implicitHeight)
                                    radius: 2
                                    color: root.activeEvent ? root.activeEvent.color : Theme.accent
                                }

                                Column {
                                    id: detailHeroCol
                                    width: Math.max(0, parent.width - Theme.scaled(14))
                                    spacing: Theme.scaled(6)

                                    Text {
                                        width: parent.width
                                        text: root.activeEvent ? root.activeEvent.summary : ""
                                        wrapMode: Text.Wrap
                                        font.family: Theme.fontMenu
                                        font.pixelSize: Theme.typography.heading
                                        font.weight: Theme.weightBold
                                        color: Theme.textHi
                                    }

                                    Rectangle {
                                        height: Theme.scaled(24)
                                        width: calPillRow.implicitWidth + Theme.scaled(14)
                                        radius: Theme.pillRadius
                                        color: Theme.chip

                                        Row {
                                            id: calPillRow
                                            anchors.centerIn: parent
                                            spacing: Theme.scaled(6)

                                            Rectangle {
                                                width: Theme.scaled(7)
                                                height: Theme.scaled(7)
                                                radius: width / 2
                                                color: root.activeEvent
                                                    ? root.activeEvent.color : Theme.accent
                                                anchors.verticalCenter: parent.verticalCenter
                                            }

                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: root.activeEvent ? root.activeEvent.calendar : ""
                                                font.family: Theme.fontMenu
                                                font.pixelSize: Theme.typography.metadata
                                                font.weight: Theme.weightMedium
                                                color: Theme.textMid
                                            }
                                        }
                                    }
                                }
                            }

                            // Inline delete confirmation
                            Rectangle {
                                visible: root.deleteConfirming && root.activeEvent !== null
                                width: parent.width
                                height: deleteConfirmCol.implicitHeight + Theme.scaled(20)
                                radius: Theme.cardRadius
                                color: Theme.redBgSoft
                                border.width: 1
                                border.color: Theme.redBorder

                                Column {
                                    id: deleteConfirmCol
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.margins: Theme.scaled(10)
                                    spacing: Theme.scaled(8)

                                    Text {
                                        width: parent.width
                                        text: root.activeEvent && root.activeEvent.recurring
                                            ? I18n.tr("Delete recurring event?")
                                            : I18n.tr("Delete this event?")
                                        wrapMode: Text.Wrap
                                        font.family: Theme.fontMenu
                                        font.pixelSize: Theme.typography.secondary
                                        font.weight: Theme.weightSemibold
                                        color: Theme.redText
                                    }

                                    Flow {
                                        width: parent.width
                                        spacing: Theme.scaled(6)

                                        ActionButton {
                                            visible: root.activeEvent !== null && root.activeEvent.recurring
                                            label: Calendar.mutating
                                                ? I18n.tr("Deleting…") : I18n.tr("This event")
                                            hPadding: 14
                                            tint: Theme.redText
                                            fill: Theme.redBg
                                            enabled: !Calendar.mutating
                                            onTriggered: root.confirmDelete("this")
                                        }

                                        ActionButton {
                                            visible: root.activeEvent !== null && root.activeEvent.recurring
                                            label: I18n.tr("All events")
                                            hPadding: 14
                                            tint: Theme.redText
                                            fill: Theme.redBg
                                            enabled: !Calendar.mutating
                                            onTriggered: root.confirmDelete("all")
                                        }

                                        ActionButton {
                                            visible: root.activeEvent !== null && !root.activeEvent.recurring
                                            label: Calendar.mutating
                                                ? I18n.tr("Deleting…") : I18n.tr("Confirm delete")
                                            hPadding: 16
                                            tint: Theme.redText
                                            fill: Theme.redBg
                                            enabled: !Calendar.mutating
                                            onTriggered: root.confirmDelete("all")
                                        }

                                        ActionButton {
                                            label: I18n.tr("Cancel")
                                            hPadding: 14
                                            tint: Theme.textMid
                                            fill: Theme.chip
                                            enabled: !Calendar.mutating
                                            onTriggered: root.deleteConfirming = false
                                        }
                                    }
                                }
                            }

                            // Mutation error
                            Text {
                                visible: Calendar.mutationError !== ""
                                width: parent.width
                                text: Calendar.mutationError
                                wrapMode: Text.Wrap
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.secondary
                                color: Theme.redText
                            }

                            // Date & time metadata
                            Row {
                                width: parent.width
                                spacing: Theme.scaled(9)

                                Sym {
                                    name: "schedule"
                                    size: Theme.iconSmall + 2
                                    color: Theme.textFaint
                                    y: Theme.scaled(2)
                                }

                                Column {
                                    width: Math.max(0, parent.width - Theme.scaled(26))
                                    spacing: 2

                                    Text {
                                        width: parent.width
                                        text: root.formatEventTimeRange(root.activeEvent)
                                        wrapMode: Text.Wrap
                                        font.family: Theme.fontMenu
                                        font.pixelSize: Theme.typography.secondary
                                        font.weight: Theme.weightMedium
                                        color: Theme.textHi
                                    }

                                    Text {
                                        visible: root.activeEvent !== null && root.activeEvent.recurring
                                        width: parent.width
                                        text: root.recurrenceLabel(root.activeEvent)
                                        font.family: Theme.fontMenu
                                        font.pixelSize: Theme.typography.metadata
                                        color: Theme.textFaint
                                    }
                                }
                            }

                            // Location
                            Row {
                                visible: root.activeEvent !== null && root.activeEvent.location !== ""
                                width: parent.width
                                spacing: Theme.scaled(9)

                                Sym {
                                    name: "place"
                                    size: Theme.iconSmall + 2
                                    color: Theme.textFaint
                                    y: Theme.scaled(2)
                                }

                                Text {
                                    width: Math.max(0, parent.width - Theme.scaled(26))
                                    text: root.activeEvent ? root.activeEvent.location : ""
                                    wrapMode: Text.Wrap
                                    font.family: Theme.fontMenu
                                    font.pixelSize: Theme.typography.secondary
                                    color: Theme.textMid
                                }
                            }

                            // Safe https:// meeting link
                            Row {
                                visible: root.activeMeetingUrl !== ""
                                width: parent.width
                                spacing: Theme.scaled(9)

                                Sym {
                                    name: "link"
                                    size: Theme.iconSmall + 2
                                    color: Theme.textFaint
                                    anchors.verticalCenter: parent.verticalCenter
                                }

                                ActionButton {
                                    label: I18n.tr("Open link")
                                    hPadding: 14
                                    tint: Theme.accentText
                                    fill: Theme.accentBgSoft
                                    onTriggered: {
                                        Popouts.close();
                                        AppEnvironment.run(["xdg-open", root.activeMeetingUrl]);
                                    }
                                }
                            }

                            // Attendees
                            Row {
                                visible: root.attendeesSummary(root.activeEvent) !== ""
                                width: parent.width
                                spacing: Theme.scaled(9)

                                Sym {
                                    name: "group"
                                    size: Theme.iconSmall + 2
                                    color: Theme.textFaint
                                    y: Theme.scaled(2)
                                }

                                Text {
                                    width: Math.max(0, parent.width - Theme.scaled(26))
                                    text: root.attendeesSummary(root.activeEvent)
                                    wrapMode: Text.Wrap
                                    font.family: Theme.fontMenu
                                    font.pixelSize: Theme.typography.secondary
                                    color: Theme.textMid
                                }
                            }

                            // Description / Notes
                            Rectangle {
                                visible: root.activeEvent !== null && root.activeEvent.description !== ""
                                width: parent.width
                                height: detailNotesText.implicitHeight + Theme.scaled(20)
                                radius: Theme.cardRadius
                                color: Theme.tile

                                Text {
                                    id: detailNotesText
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: Theme.scaled(10)
                                    text: root.activeEvent ? root.activeEvent.description : ""
                                    wrapMode: Text.Wrap
                                    lineHeight: Theme.proseLineHeight
                                    font.family: Theme.fontMenu
                                    font.pixelSize: Theme.typography.secondary
                                    color: Theme.textMid
                                }
                            }
                        }
                    }

                    ScrollChrome {
                        anchors.fill: detailFlick
                        target: detailFlick
                        edgeColor: root.surfaceColor
                        thumbColor: Theme.accent
                    }
                }

                Item {
                    id: detailFooter
                    width: parent.width
                    height: Theme.scaled(30)

                    HDivider {
                        anchors.top: parent.top
                        width: parent.width
                    }

                    ActionButton {
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        label: I18n.tr("Open in Calendar")
                        hPadding: 14
                        fill: "transparent"
                        tint: Theme.textLow
                        onTriggered: {
                            Popouts.close();
                            if (root.activeEvent)
                                Calendar.openCalendar(root.activeEvent.startMs);
                        }
                    }
                }
            }

            // ================================================================
            // VIEW 3: EDIT / NEW EVENT FORM (THEMED SCROLLCHROME SCROLLBAR)
            // ================================================================
            FocusScope {
                id: editorView
                visible: root.editing
                anchors.fill: parent

                Keys.onPressed: event => {
                    if ((event.modifiers & Qt.ControlModifier)
                            && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                        root.saveForm();
                        event.accepted = true;
                    }
                }

                Column {
                    id: editorShell
                    anchors.fill: parent
                    spacing: Theme.scaled(10)

                    Item {
                        id: editorHeader
                        width: parent.width
                        height: Theme.inlineActionHeight

                        ActionButton {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            label: I18n.tr("Cancel")
                            hPadding: 14
                            fill: "transparent"
                            tint: Theme.textMid
                            enabled: !Calendar.mutating
                            onTriggered: root.cancelForm()
                        }

                        Text {
                            anchors.centerIn: parent
                            text: root.viewMode === "edit"
                                ? I18n.tr("Edit event") : I18n.tr("New event")
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.primary
                            font.weight: Theme.weightSemibold
                            color: Theme.textHi
                        }

                        ActionButton {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            label: Calendar.mutating ? I18n.tr("Saving…") : I18n.tr("Save")
                            hPadding: 16
                            tint: Theme.accentFg
                            fill: Theme.accent
                            enabled: !Calendar.mutating && Calendar.writableCalendars.length > 0
                            onTriggered: root.saveForm()
                        }
                    }

                    Item {
                        width: parent.width
                        height: Math.max(1, editorShell.height - editorHeader.height
                            - editorShell.spacing)

                        Flickable {
                            id: formFlick
                            anchors.fill: parent
                            contentWidth: width
                            contentHeight: formColumn.implicitHeight + Theme.scaled(8)
                            flickableDirection: Flickable.VerticalFlick
                            boundsBehavior: Flickable.StopAtBounds
                            interactive: contentHeight > height
                            clip: true

                            Column {
                                id: formColumn
                                width: Math.max(0, formFlick.width - Theme.scaled(10))
                                spacing: Theme.scaled(10)

                                // Validation / backend error
                                Rectangle {
                                    visible: root.effectiveFormError !== ""
                                    width: parent.width
                                    height: formErrorText.implicitHeight + Theme.scaled(14)
                                    radius: Theme.cardRadius
                                    color: Theme.redBgSoft
                                    border.width: 1
                                    border.color: Theme.redBorder

                                    Text {
                                        id: formErrorText
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.margins: Theme.scaled(8)
                                        text: root.effectiveFormError
                                        wrapMode: Text.Wrap
                                        font.family: Theme.fontMenu
                                        font.pixelSize: Theme.typography.secondary
                                        color: Theme.redText
                                    }
                                }

                                // Title
                                Column {
                                    width: parent.width
                                    spacing: Theme.scaled(4)

                                    Text {
                                        text: I18n.tr("Title")
                                        font.family: Theme.fontLabel
                                        font.pixelSize: Theme.typography.metadata
                                        font.weight: Theme.weightSemibold
                                        font.capitalization: Font.AllUppercase
                                        color: Theme.textFaint
                                    }

                                    Rectangle {
                                        width: parent.width
                                        height: Theme.scaled(34)
                                        radius: Theme.rowRadius
                                        color: titleInput.activeFocus ? Theme.chipHover : Theme.tile
                                        border.width: titleInput.activeFocus ? 1 : Theme.cardEdgeWidth
                                        border.color: titleInput.activeFocus
                                            ? Theme.accentText : Theme.cardEdge

                                        TextInput {
                                            id: titleInput
                                            anchors.fill: parent
                                            anchors.leftMargin: Theme.scaled(10)
                                            anchors.rightMargin: Theme.scaled(10)
                                            verticalAlignment: TextInput.AlignVCenter
                                            onTextEdited: {
                                                root.draftSummary = text;
                                                root.formError = "";
                                            }
                                            font.family: Theme.fontMenu
                                            font.pixelSize: Theme.typography.control
                                            color: Theme.textHi
                                            selectionColor: Theme.accentBg
                                            selectByMouse: true
                                            activeFocusOnTab: true
                                            clip: true
                                            Accessible.role: Accessible.EditableText
                                            Accessible.name: I18n.tr("Event title")

                                            Text {
                                                visible: titleInput.text === ""
                                                anchors.fill: parent
                                                verticalAlignment: Text.AlignVCenter
                                                text: I18n.tr("Event title")
                                                font: titleInput.font
                                                color: Theme.textFaint
                                            }
                                        }
                                    }
                                }

                                // Writable calendar picker
                                Column {
                                    width: parent.width
                                    spacing: Theme.scaled(4)

                                    Text {
                                        text: I18n.tr("Calendar")
                                        font.family: Theme.fontLabel
                                        font.pixelSize: Theme.typography.metadata
                                        font.weight: Theme.weightSemibold
                                        font.capitalization: Font.AllUppercase
                                        color: Theme.textFaint
                                    }

                                    Flow {
                                        width: parent.width
                                        spacing: Theme.scaled(6)

                                        Repeater {
                                            model: Calendar.writableCalendars

                                            delegate: Rectangle {
                                                id: calChip
                                                required property var modelData
                                                readonly property bool chosen:
                                                    root.draftCalendarUid === modelData.uid

                                                height: Theme.scaled(30)
                                                width: calChipRow.implicitWidth + Theme.scaled(18)
                                                radius: Theme.chipRadius
                                                color: chosen ? Theme.selectedFill
                                                    : calChipMouse.containsMouse
                                                        ? Theme.chipHover : Theme.tile
                                                border.width: Theme.focusWidth(activeFocus) > 0
                                                    ? Theme.focusWidth(activeFocus)
                                                    : chosen ? Theme.selectedBorderWidth
                                                    : Theme.cardEdgeWidth
                                                border.color: Theme.focusWidth(activeFocus) > 0
                                                    ? Theme.focusRing
                                                    : chosen ? Theme.selectedMark
                                                    : Theme.cardEdge
                                                activeFocusOnTab: true
                                                Accessible.role: Accessible.RadioButton
                                                Accessible.checked: chosen
                                                Accessible.name: modelData.name
                                                Accessible.onPressAction:
                                                    root.draftCalendarUid = calChip.modelData.uid

                                                Keys.onPressed: event => {
                                                    if (event.key === Qt.Key_Return
                                                            || event.key === Qt.Key_Enter
                                                            || event.key === Qt.Key_Space) {
                                                        root.draftCalendarUid = calChip.modelData.uid;
                                                        event.accepted = true;
                                                    }
                                                }

                                                Row {
                                                    id: calChipRow
                                                    anchors.centerIn: parent
                                                    spacing: Theme.scaled(6)

                                                    Rectangle {
                                                        width: Theme.scaled(7)
                                                        height: Theme.scaled(7)
                                                        radius: width / 2
                                                        color: calChip.modelData.color
                                                        anchors.verticalCenter: parent.verticalCenter
                                                    }

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: calChip.modelData.name
                                                        font.family: Theme.fontMenu
                                                        font.pixelSize: Theme.typography.secondary
                                                        font.weight: calChip.chosen
                                                            ? Theme.weightSemibold : Theme.weightMedium
                                                        color: calChip.chosen ? Theme.textHi : Theme.textMid
                                                    }
                                                }

                                                MouseArea {
                                                    id: calChipMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: {
                                                        calChip.forceActiveFocus();
                                                        root.draftCalendarUid = calChip.modelData.uid;
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                // All day toggle
                                Item {
                                    width: parent.width
                                    height: Theme.scaled(32)

                                    Text {
                                        anchors.left: parent.left
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: I18n.tr("All day")
                                        font.family: Theme.fontMenu
                                        font.pixelSize: Theme.typography.primary
                                        font.weight: Theme.weightMedium
                                        color: Theme.textHi
                                    }

                                    Toggle {
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        checked: root.draftAllDay
                                        accessibleName: I18n.tr("All day")
                                        onToggled: value => {
                                            root.draftAllDay = value;
                                            root.formError = "";
                                        }
                                    }
                                }

                                // Start date & time
                                Column {
                                    width: parent.width
                                    spacing: Theme.scaled(4)

                                    Text {
                                        text: I18n.tr("Starts")
                                        font.family: Theme.fontLabel
                                        font.pixelSize: Theme.typography.metadata
                                        font.weight: Theme.weightSemibold
                                        font.capitalization: Font.AllUppercase
                                        color: Theme.textFaint
                                    }

                                    Row {
                                        width: parent.width
                                        spacing: Theme.scaled(6)

                                        Rectangle {
                                            width: root.draftAllDay
                                                ? parent.width
                                                : Math.max(Theme.scaled(110),
                                                    parent.width - Theme.scaled(98) - parent.spacing)
                                            height: Theme.scaled(34)
                                            radius: Theme.rowRadius
                                            color: startDateInput.activeFocus
                                                ? Theme.chipHover : Theme.tile
                                            border.width: startDateInput.activeFocus
                                                ? 1 : Theme.cardEdgeWidth
                                            border.color: startDateInput.activeFocus
                                                ? Theme.accentText : Theme.cardEdge

                                            TextInput {
                                                id: startDateInput
                                                anchors.fill: parent
                                                anchors.leftMargin: Theme.scaled(10)
                                                anchors.rightMargin: Theme.scaled(10)
                                                verticalAlignment: TextInput.AlignVCenter
                                                onTextEdited: {
                                                    const keepSameEnd = root.draftEndDate === root.draftStartDate;
                                                    root.draftStartDate = text;
                                                    if (keepSameEnd) {
                                                        root.draftEndDate = text;
                                                        endDateInput.text = text;
                                                    }
                                                    root.formError = "";
                                                }
                                                font.family: Theme.fontNumeric
                                                font.pixelSize: Theme.typography.secondary
                                                font.features: Theme.tabularNumberFeatures
                                                color: Theme.textHi
                                                selectionColor: Theme.accentBg
                                                selectByMouse: true
                                                activeFocusOnTab: true
                                                clip: true
                                                Accessible.role: Accessible.EditableText
                                                Accessible.name: I18n.tr("Start date")
                                            }
                                        }

                                        Rectangle {
                                            visible: !root.draftAllDay
                                            width: Theme.scaled(98)
                                            height: Theme.scaled(34)
                                            radius: Theme.rowRadius
                                            color: startTimeInput.activeFocus
                                                ? Theme.chipHover : Theme.tile
                                            border.width: startTimeInput.activeFocus
                                                ? 1 : Theme.cardEdgeWidth
                                            border.color: startTimeInput.activeFocus
                                                ? Theme.accentText : Theme.cardEdge

                                            TextInput {
                                                id: startTimeInput
                                                anchors.fill: parent
                                                anchors.leftMargin: Theme.scaled(8)
                                                anchors.rightMargin: Theme.scaled(8)
                                                horizontalAlignment: TextInput.AlignHCenter
                                                verticalAlignment: TextInput.AlignVCenter
                                                onTextEdited: {
                                                    root.draftStartTime = text;
                                                    root.formError = "";
                                                }
                                                font.family: Theme.fontNumeric
                                                font.pixelSize: Theme.typography.secondary
                                                font.features: Theme.tabularNumberFeatures
                                                color: Theme.textHi
                                                selectionColor: Theme.accentBg
                                                selectByMouse: true
                                                activeFocusOnTab: !root.draftAllDay
                                                clip: true
                                                Accessible.role: Accessible.EditableText
                                                Accessible.name: I18n.tr("Start time")
                                            }
                                        }
                                    }
                                }

                                // End date & time
                                Column {
                                    width: parent.width
                                    spacing: Theme.scaled(4)

                                    Text {
                                        text: I18n.tr("Ends")
                                        font.family: Theme.fontLabel
                                        font.pixelSize: Theme.typography.metadata
                                        font.weight: Theme.weightSemibold
                                        font.capitalization: Font.AllUppercase
                                        color: Theme.textFaint
                                    }

                                    Row {
                                        width: parent.width
                                        spacing: Theme.scaled(6)

                                        Rectangle {
                                            width: root.draftAllDay
                                                ? parent.width
                                                : Math.max(Theme.scaled(110),
                                                    parent.width - Theme.scaled(98) - parent.spacing)
                                            height: Theme.scaled(34)
                                            radius: Theme.rowRadius
                                            color: endDateInput.activeFocus
                                                ? Theme.chipHover : Theme.tile
                                            border.width: endDateInput.activeFocus
                                                ? 1 : Theme.cardEdgeWidth
                                            border.color: endDateInput.activeFocus
                                                ? Theme.accentText : Theme.cardEdge

                                            TextInput {
                                                id: endDateInput
                                                anchors.fill: parent
                                                anchors.leftMargin: Theme.scaled(10)
                                                anchors.rightMargin: Theme.scaled(10)
                                                verticalAlignment: TextInput.AlignVCenter
                                                onTextEdited: {
                                                    root.draftEndDate = text;
                                                    root.formError = "";
                                                }
                                                font.family: Theme.fontNumeric
                                                font.pixelSize: Theme.typography.secondary
                                                font.features: Theme.tabularNumberFeatures
                                                color: Theme.textHi
                                                selectionColor: Theme.accentBg
                                                selectByMouse: true
                                                activeFocusOnTab: true
                                                clip: true
                                                Accessible.role: Accessible.EditableText
                                                Accessible.name: I18n.tr("End date")
                                            }
                                        }

                                        Rectangle {
                                            visible: !root.draftAllDay
                                            width: Theme.scaled(98)
                                            height: Theme.scaled(34)
                                            radius: Theme.rowRadius
                                            color: endTimeInput.activeFocus
                                                ? Theme.chipHover : Theme.tile
                                            border.width: endTimeInput.activeFocus
                                                ? 1 : Theme.cardEdgeWidth
                                            border.color: endTimeInput.activeFocus
                                                ? Theme.accentText : Theme.cardEdge

                                            TextInput {
                                                id: endTimeInput
                                                anchors.fill: parent
                                                anchors.leftMargin: Theme.scaled(8)
                                                anchors.rightMargin: Theme.scaled(8)
                                                horizontalAlignment: TextInput.AlignHCenter
                                                verticalAlignment: TextInput.AlignVCenter
                                                onTextEdited: {
                                                    root.draftEndTime = text;
                                                    root.formError = "";
                                                }
                                                font.family: Theme.fontNumeric
                                                font.pixelSize: Theme.typography.secondary
                                                font.features: Theme.tabularNumberFeatures
                                                color: Theme.textHi
                                                selectionColor: Theme.accentBg
                                                selectByMouse: true
                                                activeFocusOnTab: !root.draftAllDay
                                                clip: true
                                                Accessible.role: Accessible.EditableText
                                                Accessible.name: I18n.tr("End time")
                                            }
                                        }
                                    }
                                }

                                // Recurring scope when modifying a repeating event
                                Rectangle {
                                    visible: root.viewMode === "edit" && root.draftRecurring
                                    width: parent.width
                                    height: Theme.scaled(36)
                                    radius: Theme.cardRadius
                                    color: Theme.tile

                                    Text {
                                        anchors.left: parent.left
                                        anchors.leftMargin: Theme.scaled(10)
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: I18n.tr("Apply to")
                                        font.family: Theme.fontLabel
                                        font.pixelSize: Theme.typography.metadata
                                        font.weight: Theme.weightSemibold
                                        font.capitalization: Font.AllUppercase
                                        color: Theme.textFaint
                                    }

                                    Row {
                                        anchors.right: parent.right
                                        anchors.rightMargin: Theme.scaled(4)
                                        anchors.verticalCenter: parent.verticalCenter
                                        spacing: Theme.scaled(4)

                                        Repeater {
                                            model: [
                                                { value: "this", label: I18n.tr("This event") },
                                                { value: "all", label: I18n.tr("All events") }
                                            ]

                                            delegate: Rectangle {
                                                id: scopeChip
                                                required property var modelData
                                                readonly property bool chosen:
                                                    root.recurScope === modelData.value

                                                height: Theme.scaled(28)
                                                width: scopeText.implicitWidth + Theme.scaled(16)
                                                radius: Theme.concentricRadius(Theme.cardRadius, 2)
                                                color: chosen ? Theme.segmentSelected : "transparent"
                                                border.width: Theme.focusWidth(activeFocus)
                                                border.color: Theme.focusRing
                                                activeFocusOnTab: true
                                                Accessible.role: Accessible.RadioButton
                                                Accessible.checked: chosen
                                                Accessible.name: modelData.label
                                                Accessible.onPressAction:
                                                    root.recurScope = scopeChip.modelData.value

                                                Keys.onPressed: event => {
                                                    if (event.key === Qt.Key_Return
                                                            || event.key === Qt.Key_Enter
                                                            || event.key === Qt.Key_Space) {
                                                        root.recurScope = scopeChip.modelData.value;
                                                        event.accepted = true;
                                                    }
                                                }

                                                Text {
                                                    id: scopeText
                                                    anchors.centerIn: parent
                                                    text: scopeChip.modelData.label
                                                    font.family: Theme.fontMenu
                                                    font.pixelSize: Theme.typography.metadata
                                                    font.weight: scopeChip.chosen
                                                        ? Theme.weightSemibold : Theme.weightMedium
                                                    color: scopeChip.chosen ? Theme.textHi : Theme.textFaint
                                                }

                                                MouseArea {
                                                    anchors.fill: parent
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: {
                                                        scopeChip.forceActiveFocus();
                                                        root.recurScope = scopeChip.modelData.value;
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                // Location
                                Column {
                                    width: parent.width
                                    spacing: Theme.scaled(4)

                                    Text {
                                        text: I18n.tr("Location")
                                        font.family: Theme.fontLabel
                                        font.pixelSize: Theme.typography.metadata
                                        font.weight: Theme.weightSemibold
                                        font.capitalization: Font.AllUppercase
                                        color: Theme.textFaint
                                    }

                                    Rectangle {
                                        width: parent.width
                                        height: Theme.scaled(34)
                                        radius: Theme.rowRadius
                                        color: locationInput.activeFocus ? Theme.chipHover : Theme.tile
                                        border.width: locationInput.activeFocus
                                            ? 1 : Theme.cardEdgeWidth
                                        border.color: locationInput.activeFocus
                                            ? Theme.accentText : Theme.cardEdge

                                        TextInput {
                                            id: locationInput
                                            anchors.fill: parent
                                            anchors.leftMargin: Theme.scaled(10)
                                            anchors.rightMargin: Theme.scaled(10)
                                            verticalAlignment: TextInput.AlignVCenter
                                            onTextEdited: root.draftLocation = text
                                            font.family: Theme.fontMenu
                                            font.pixelSize: Theme.typography.control
                                            color: Theme.textHi
                                            selectionColor: Theme.accentBg
                                            selectByMouse: true
                                            activeFocusOnTab: true
                                            clip: true
                                            Accessible.role: Accessible.EditableText
                                            Accessible.name: I18n.tr("Location")

                                            Text {
                                                visible: locationInput.text === ""
                                                anchors.fill: parent
                                                verticalAlignment: Text.AlignVCenter
                                                text: I18n.tr("Add location or link")
                                                font: locationInput.font
                                                color: Theme.textFaint
                                            }
                                        }
                                    }
                                }

                                // Notes (auto-growing inside formFlick so only the themed
                                // ScrollChrome scrollbar appears)
                                Column {
                                    width: parent.width
                                    spacing: Theme.scaled(4)

                                    Text {
                                        text: I18n.tr("Notes")
                                        font.family: Theme.fontLabel
                                        font.pixelSize: Theme.typography.metadata
                                        font.weight: Theme.weightSemibold
                                        font.capitalization: Font.AllUppercase
                                        color: Theme.textFaint
                                    }

                                    Rectangle {
                                        id: notesBox
                                        width: parent.width
                                        height: Math.max(Theme.scaled(72),
                                            notesEdit.contentHeight + Theme.scaled(16))
                                        radius: Theme.rowRadius
                                        color: notesEdit.activeFocus ? Theme.chipHover : Theme.tile
                                        border.width: notesEdit.activeFocus
                                            ? 1 : Theme.cardEdgeWidth
                                        border.color: notesEdit.activeFocus
                                            ? Theme.accentText : Theme.cardEdge

                                        TextEdit {
                                            id: notesEdit
                                            property bool syncing: false
                                            anchors.fill: parent
                                            anchors.margins: Theme.scaled(8)
                                            onTextChanged: {
                                                if (!syncing)
                                                    root.draftDescription = text;
                                            }
                                            wrapMode: TextEdit.Wrap
                                            font.family: Theme.fontMenu
                                            font.pixelSize: Theme.typography.secondary
                                            color: Theme.textHi
                                            selectionColor: Theme.accentBg
                                            selectByMouse: true
                                            activeFocusOnTab: true
                                            Accessible.role: Accessible.EditableText
                                            Accessible.name: I18n.tr("Notes")

                                            onCursorRectangleChanged: {
                                                if (!activeFocus)
                                                    return;
                                                const top = notesBox.parent.y + notesBox.y
                                                    + cursorRectangle.y + Theme.scaled(8);
                                                const bottom = top + cursorRectangle.height
                                                    + Theme.scaled(12);
                                                if (top < formFlick.contentY)
                                                    formFlick.contentY = Math.max(0, top);
                                                else if (bottom > formFlick.contentY + formFlick.height) {
                                                    const maxY = Math.max(0,
                                                        formFlick.contentHeight - formFlick.height);
                                                    formFlick.contentY = Math.min(maxY,
                                                        bottom - formFlick.height);
                                                }
                                            }

                                            Text {
                                                visible: notesEdit.text === ""
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                anchors.top: parent.top
                                                text: I18n.tr("Add details…")
                                                font: notesEdit.font
                                                color: Theme.textFaint
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        ScrollChrome {
                            anchors.fill: formFlick
                            target: formFlick
                            edgeColor: root.surfaceColor
                            thumbColor: Theme.accent
                        }
                    }
                }
            }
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
