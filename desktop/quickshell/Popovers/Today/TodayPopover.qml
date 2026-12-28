pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "../../Common/DayHelpers.js" as DayHelpers
import "../Drawer"
import ".."

// Today (owner's design, 2026-12-28, docs/shell-states.md): the calendar, the
// weather and the reminders in one panel, because all three are about the
// day. The month and the sky on the left, the day hour by hour on the right,
// and one line to add anything. An event's details, the form and the forecast
// open in a tray under both.
//
// The clock, the weather and the reminders on the menubar each open it on
// their own part: the panel names "calendar", "weather" and "reminders" all
// present this one instance (PanelRegistryData), so changing between them
// never changes the panel.
Surface {
    id: root

    focus: visible
    padding: Theme.scaled(11)
    spacing: 0
    cornerRadius: Theme.controlPanelRadius
    implicitWidth: availableWidth > 0 ? Math.min(Theme.todayWidth, availableWidth) : Theme.todayWidth
    implicitHeight: padding * 2 + head.height + bodyHeight

    // "", "weather", "event" or "form".
    property string tray: ""
    property bool closedSinceShown: true
    property var day: today
    property var event: null
    // Which end of the event a day chosen in the month is for.
    property string picking: ""
    property string formError: ""
    // Where the event on its way to the calendar was made: "line" or "form".
    property string saving: ""
    readonly property alias draft: pending
    // What the line under the hours says happened, and its way back.
    property string said: ""
    property string saidAction: ""
    property var saidUndo: null

    // Objects in the scrolling body that are read from outside it
    // (tests/quickshell/scroll-held-objects.test.cjs).
    readonly property var held: [columns, month, sky, dayTile, quickAdd, trays]

    readonly property double nowMs: WallClock.date.getTime()
    readonly property var today: new Date(WallClock.date.getFullYear(), WallClock.date.getMonth(), WallClock.date.getDate())
    readonly property double todayMs: today.getTime()
    readonly property double dayMs: day.getTime()
    readonly property bool showsToday: dayMs === todayMs
    readonly property var events: Calendar.enabled ? Calendar.events : []
    readonly property bool known: Calendar.enabled && Calendar.available && Calendar.ready && Calendar.calendars.length > 0
    readonly property bool canPlan: Calendar.enabled && Calendar.available && Calendar.writableCalendars.length > 0

    // The calendar holds one stretch of time, and browsing to another month
    // takes today and the day on show out of it: both are kept from when they
    // were in it.
    property var todaysEvents: []
    property var dayEvents: []
    readonly property double tomorrowMs: new Date(today.getFullYear(), today.getMonth(), today.getDate() + 1).getTime()
    readonly property bool dayRead: Calendar.rangeStartMs <= dayMs && Calendar.rangeEndMs > dayMs

    function eventsOn(date) {
        const start = date.getTime();
        const end = new Date(date.getFullYear(), date.getMonth(), date.getDate() + 1).getTime();
        return Calendar.events.filter(event => event.startMs < end && event.endMs > start);
    }

    function keepDays() {
        if (Calendar.rangeStartMs <= todayMs && Calendar.rangeEndMs >= tomorrowMs)
            todaysEvents = eventsOn(today);
        if (dayRead)
            dayEvents = eventsOn(day);
    }

    onDayMsChanged: dayEvents = dayRead ? eventsOn(day) : showsToday ? todaysEvents : []

    readonly property var outlook: DayHelpers.outlook(Calendar.enabled ? todaysEvents : [], Reminders.records, nowMs, todayMs, tomorrowMs)
    readonly property string dateText: I18n.formatDate(today, "dddd d MMMM")
    readonly property string headline: !known ? I18n.formatDate(today, "dddd")
        : outlook.kind === "during" ? I18n.format("%1, until %2", [outlook.event.summary, clock(outlook.event.endMs)])
        : outlook.kind === "until" ? I18n.format("Free until %1", [clock(outlook.event.startMs)])
        : outlook.kind === "after" ? I18n.tr("Nothing more today") : I18n.tr("The day is yours")
    readonly property string toGo: {
        const parts = [];
        if (outlook.events > 0)
            parts.push(outlook.events === 1 ? I18n.tr("1 event") : I18n.format("%1 events", [outlook.events]));
        if (outlook.reminders > 0)
            parts.push(outlook.reminders === 1 ? I18n.tr("1 reminder") : I18n.format("%1 reminders", [outlook.reminders]));
        return parts.length === 2 ? I18n.format("%1 and %2 to go", parts) : parts.length === 1 ? I18n.format("%1 to go", parts)
            : outlook.whole.length > 0 ? outlook.whole.map(event => event.summary).join(", ")
            : known && outlook.kind === "open" ? I18n.tr("nothing planned") : "";
    }

    function clock(ms) {
        return Qt.formatTime(new Date(ms), Settings.timeFormat);
    }

    readonly property var notice: {
        if (!Calendar.enabled)
            return { text: I18n.tr("Calendar events are turned off."), action: I18n.tr("Clock settings"), kind: "off" };
        if (!Calendar.available || !Calendar.ready && Calendar.fetchError !== "")
            return { text: unavailableText(Calendar.fetchError), detail: Calendar.fetchError, action: I18n.tr("Online accounts"), kind: "down", bad: true };
        if (Calendar.ready && Calendar.calendars.length === 0)
            return { text: I18n.tr("Connect a calendar to see your events here."), action: I18n.tr("Add account"), kind: "none" };
        if (Calendar.partialWarning !== "" && Calendar.ready)
            return { text: Calendar.partialWarning, kind: "part", bad: true };
        if (Reminders.error !== "")
            return { text: Reminders.error, kind: "reminders", bad: true };
        return { text: "", kind: "" };
    }

    // Calendar.fetchError is the helper's technical reason; it is shown under
    // this, never instead of it.
    function unavailableText(reason: string): string {
        if (/not installed/i.test(reason))
            return I18n.tr("Calendar events can't be shown. Calendar support isn't installed.");
        if (/could not be opened|could not be started/i.test(reason))
            return I18n.tr("Calendar events can't be shown. The calendar service didn't start.");
        if (/timed out/i.test(reason))
            return I18n.tr("Calendar events can't be shown. The calendar service didn't answer in time.");
        return I18n.tr("Calendar events can't be shown right now.");
    }

    // ---- the parts of it -------------------------------------------------------
    // The forecast is a panel of its own to the bar while its widget is there,
    // so that widget lights and closes it like any other.
    function showTray(name) {
        if (tray === "form" && name !== "form") {
            picking = "";
            formError = "";
        }
        tray = name;
        const panel = name === "weather" && Weather.widgetOn ? "weather" : "calendar";
        if (Popouts.open && mine(Popouts.currentName) && Popouts.currentName !== panel && (panel === "weather" || Popouts.currentName === "weather"))
            Popouts.openPanel(panel, "center");
        if (name !== "")
            following.restart();
    }

    function mine(name) {
        return name === "calendar" || name === "weather" || name === "reminders";
    }

    function openEvent(target) {
        if (tray === "event" && event && target.id === event.id && target.startMs === event.startMs) {
            showTray("");
            return;
        }
        Calendar.clearMutationError();
        event = target;
        showTray("event");
    }

    function goTo(date, minutes) {
        day = new Date(date.getFullYear(), date.getMonth(), date.getDate());
        if (month.offsetOf(day) !== month.offset)
            month.show(day, true);
        Qt.callLater(() => dayTile.timeline.show(minutes === undefined ? -1 : minutes, showsToday && minutes !== undefined));
    }

    function chooseDay(date) {
        if (tray === "form") {
            if (picking === "end")
                pending.setEndDay(date);
            else
                pending.setStartDay(date);
            picking = "";
        } else if (tray === "event") {
            showTray("");
        }
        goTo(date);
    }

    function plan(entry) {
        Calendar.clearMutationError();
        pending.start(entry.startMs, entry.endMs, entry.allDay, entry.title);
        formError = "";
        picking = "";
        showTray("form");
        goTo(new Date(entry.startMs), entry.allDay ? -1 : minutesOf(entry.startMs));
    }

    function minutesOf(ms) {
        return Math.round(DayHelpers.hourOf(ms) * 60);
    }

    function closeForm() {
        if (Calendar.mutating)
            return;
        Calendar.clearMutationError();
        showTray(pending.existing && event ? "event" : "");
    }

    function add(kind, entry) {
        said = "";
        if (kind === "event") {
            pending.start(entry.startMs, entry.endMs, entry.allDay, entry.title);
            saving = "line";
            quickAdd.error = pending.save();
            return;
        }
        if (kind === "reminder") {
            Reminders.addAt(entry.dueMs, entry.title || I18n.tr("Reminder"));
            quickAdd.clear();
            showTray("");
            goTo(new Date(entry.dueMs), minutesOf(entry.dueMs));
            return;
        }
        if (Notes.add(entry.title, "") === "") {
            quickAdd.error = Notes.error !== "" ? Notes.error : I18n.tr("The note couldn't be kept.");
            return;
        }
        Notes.flush();
        quickAdd.clear();
        tell(I18n.tr("Kept in Notes"), I18n.tr("Open"), () => Popouts.openPanel("notes"));
    }

    function cancelReminder(reminder) {
        Reminders.cancel(reminder.id);
        const due = Number(reminder.due) * 1000;
        tell(I18n.format("%1 removed", [reminder.message || I18n.tr("Reminder")]), I18n.tr("Undo"), () => {
            if (due > Date.now())
                Reminders.addAt(due, reminder.message);
        });
    }

    function tell(text, action, undo) {
        said = text;
        saidAction = action;
        saidUndo = undo;
        saidFor.restart();
    }

    Timer {
        id: saidFor
        interval: 8000
        onTriggered: root.said = ""
    }

    // ---- opening, and changing part ------------------------------------------------
    function openFresh() {
        said = "";
        formError = "";
        picking = "";
        event = null;
        quickAdd.error = "";
        Calendar.clearMutationError();
        trays.animated = false;
        tray = Popouts.currentName === "weather" ? "weather" : "";
        trays.animated = true;
        day = today;
        month.show(today, false);
        bodyFlick.contentY = 0;
        Qt.callLater(() => {
            dayTile.timeline.show(-1, false);
            if (tray !== "")
                revealTray();
            if (Popouts.currentName === "reminders")
                quickAdd.focusField();
            else
                rest.forceActiveFocus();
        });
    }

    function syncTarget(name: string): void {
        if (!Popouts.open || !mine(Popouts.currentName)) {
            closedSinceShown = true;
            return;
        }
        if (name !== "" && name !== Popouts.currentName)
            return;
        if (closedSinceShown) {
            closedSinceShown = false;
            openFresh();
        } else if (Popouts.currentName === "weather" && tray !== "weather") {
            showTray("weather");
        } else if (Popouts.currentName === "calendar" && tray === "weather" && Weather.widgetOn) {
            showTray("");
        } else if (Popouts.currentName === "reminders") {
            quickAdd.focusField();
        }
    }

    Connections {
        target: Popouts
        function onChanged() {
            root.syncTarget(Popouts.currentName);
        }
    }

    Component.onCompleted: {
        keepDays();
        if (visible)
            syncTarget(Popouts.currentName);
    }

    // The day changed while it was open, or since it was: today stays today.
    onTodayMsChanged: {
        keepDays();
        if (visible && dayMs < todayMs && todayMs - dayMs <= 90000000)
            goTo(today);
    }

    // Escape takes back the last step first: a question, a day being chosen,
    // the tray, the line, and then the panel (PopoutPanel.handleEscape).
    function handleEscape(): bool {
        if (tray !== "" && trayItem !== null && trayItem.dismiss && trayItem.dismiss())
            return true;
        if (picking !== "") {
            picking = "";
            return true;
        }
        if (tray === "form") {
            closeForm();
            return true;
        }
        if (tray !== "") {
            showTray("");
            return true;
        }
        if (quickAdd.found !== null) {
            quickAdd.clear();
            rest.forceActiveFocus();
            return true;
        }
        return false;
    }

    // Typing starts the line and the arrows turn the days, wherever the
    // keyboard is that has no use for them itself.
    Item {
        id: rest
        focus: true
    }

    Keys.onPressed: event => {
        const plain = !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier));
        if (plain && root.tray !== "form" && !quickAdd.activeFocus && (event.key === Qt.Key_Left || event.key === Qt.Key_Right)) {
            root.goTo(new Date(root.day.getFullYear(), root.day.getMonth(), root.day.getDate() + (event.key === Qt.Key_Left ? -1 : 1)));
        } else if (plain && root.tray !== "form" && event.text.length > 0 && event.text.trim() !== "" && event.text.charCodeAt(0) > 31 && event.key !== Qt.Key_Delete) {
            quickAdd.begin(event.text);
        } else {
            return;
        }
        event.accepted = true;
    }

    Claim {
        active: root.visible
        onClaimed: {
            Calendar.acquire();
            Weather.acquire();
        }
        onReleased: {
            Calendar.release();
            Weather.release();
        }
    }

    Connections {
        target: Calendar

        // Set last of what an answer brings (Calendar.settle).
        function onUpdatedAtChanged() {
            root.keepDays();
        }

        // The details follow the event as it is read again.
        function onEventsChanged() {
            if (!root.event)
                return;
            const held = root.event;
            const found = Calendar.events.find(item => item.id === held.id && item.startMs === held.startMs)
                || Calendar.events.find(item => item.calendarUid === held.calendarUid && item.uid === held.uid && !item.recurring);
            if (found)
                root.event = found;
        }

        function onMutationSucceeded(action, uid, calendarUid) {
            if (root.saving === "line")
                quickAdd.clear();
            root.saving = "";
            root.formError = "";
            root.picking = "";
            root.showTray("");
            if (action !== "delete")
                root.goTo(pending.startDay, pending.allDay ? -1 : pending.startMinutes);
            root.event = null;
        }

        function onMutationFailed(reason) {
            if (root.saving === "line")
                quickAdd.error = reason;
            root.saving = "";
        }
    }

    EventDraft { id: pending }

    // ---- scrolling, when the screen is too short ----------------------------------
    readonly property real bodyLimit: availableHeight > 0 ? Math.max(1, availableHeight - padding * 2 - head.height) : Infinity
    // Before it scrolls, the hours and the sky give up what they can spare.
    readonly property real naturalColumns: Math.max(dayTile.natural, month.implicitHeight + Theme.controlGap + Theme.scaled(150))
    readonly property real leastColumns: Math.max(dayTile.least, month.implicitHeight + Theme.controlGap + sky.implicitHeight)
    readonly property real spared: Math.max(0, Math.min(naturalColumns - leastColumns,
        Theme.controlGap + naturalColumns + trays.full - bodyLimit))
    property real sparing: spared
    Behavior on sparing {
        enabled: trays.animated && root.visible && !Theme.reducedMotion
        NumberAnimation { duration: Theme.popoutMorphDuration; easing.type: Easing.OutCubic }
    }
    readonly property real bodyFull: Theme.controlGap + naturalColumns - spared + trays.full
    readonly property real bodyHeight: Math.min(bodyFull, bodyLimit)

    function revealTray() {
        if (trays.open && bodyFull > bodyHeight)
            bodyFlick.contentY = bodyFull - bodyHeight;
    }

    Timer {
        id: following
        interval: 1500
    }
    onBodyFullChanged: if (following.running) Qt.callLater(revealTray)

    function revealFocus(item) {
        if (!item || !bodyFlick.interactive || !FocusModality.keyboard)
            return;
        for (let cursor = item; cursor; cursor = cursor.parent) {
            if (cursor !== bodyFlick.contentItem)
                continue;
            const top = item.mapToItem(body, 0, 0).y;
            const room = Theme.scaled(20);
            if (top + item.height + room > bodyFlick.contentY + bodyHeight)
                bodyFlick.contentY = Math.min(bodyFull - bodyHeight, top + item.height + room - bodyHeight);
            else if (top - room < bodyFlick.contentY)
                bodyFlick.contentY = Math.max(0, top - room);
            return;
        }
    }

    Connections {
        target: root.Window.window
        enabled: target !== null
        function onActiveFocusItemChanged() {
            if (root.Window.window)
                root.revealFocus(root.Window.window.activeFocusItem);
        }
    }

    // ---- the first line --------------------------------------------------------------
    Item {
        id: head
        width: parent.width
        height: Math.max(Theme.scaled(41), copy.height + Theme.scaled(8))

        Column {
            id: copy
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(6)
            anchors.right: buttons.left
            anchors.rightMargin: Theme.scaled(8)
            anchors.verticalCenter: parent.verticalCenter

            Text {
                objectName: "todayHeadline"
                width: parent.width
                text: root.headline
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.heading
                font.weight: Theme.weightSemibold
                font.letterSpacing: -0.2
                color: Theme.textHi
                Accessible.role: Accessible.Heading
                Accessible.name: text
            }
            Text {
                objectName: "todayDetail"
                width: parent.width
                text: [root.dateText, root.toGo].filter(Boolean).join(" · ")
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textMid
                Accessible.role: Accessible.StaticText
                Accessible.name: text
            }
        }

        Row {
            id: buttons
            anchors.right: parent.right
            height: parent.height
            spacing: Theme.scaled(5)

            HeadButton {
                objectName: "todayBack"
                visible: !root.showsToday || month.offset !== 0
                glyph: "history"
                accessibleName: I18n.tr("Back to today")
                onClicked: root.chooseDay(root.today)
            }
            HeadButton {
                glyph: "open_in_new"
                accessibleName: I18n.tr("Open Calendar app")
                onClicked: {
                    const at = root.day;
                    Popouts.close();
                    Calendar.openCalendar(at);
                }
            }
        }
    }

    // ---- everything else -----------------------------------------------------------------
    Item {
        width: parent.width
        height: root.bodyHeight

        Flickable {
            id: bodyFlick
            objectName: "todayBody"
            anchors.fill: parent
            contentWidth: width
            contentHeight: body.height
            interactive: contentHeight > height + 1
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.VerticalFlick
            clip: true

            Item {
                id: body
                width: bodyFlick.width - (root.bodyFull > root.bodyLimit + 1 ? Theme.scaled(6) : 0)
                height: columns.y + columns.height + trays.height

                Item {
                    id: columns
                    readonly property real side: Math.round(Math.min(Theme.scaled(216), width * 0.36))
                    y: Theme.controlGap
                    width: parent.width
                    height: Math.round(root.naturalColumns - root.sparing)

                    MonthTile {
                        id: month
                        width: columns.side
                        height: implicitHeight
                        today: root.today
                        selected: root.tray !== "form" ? root.day : root.picking === "end" ? pending.endDay : pending.startDay
                        events: root.events
                        picking: root.picking !== ""
                        onChosen: date => root.chooseDay(date)
                        onBrowsed: shown => Calendar.ensureMonth(shown, false)
                    }

                    SkyTile {
                        id: sky
                        objectName: "todaySky"
                        y: month.height + Theme.controlGap
                        width: columns.side
                        height: parent.height - y
                        open: root.tray === "weather"
                        onPressed: root.showTray(root.tray === "weather" ? "" : "weather")
                    }

                    DayTile {
                        id: dayTile
                        x: columns.side + Theme.controlGap
                        width: parent.width - x
                        height: parent.height
                        title: root.showsToday ? I18n.tr("Today")
                            : root.dayMs === root.tomorrowMs ? I18n.tr("Tomorrow") : I18n.formatDate(root.day, root.day.getFullYear() === root.today.getFullYear() ? "dddd d MMMM" : "ddd d MMMM yyyy")
                        whole: timeline.spread.whole
                        notice: root.notice.text
                        noticeDetail: root.notice.detail || ""
                        noticeAction: root.notice.action || ""
                        noticeBad: root.notice.bad === true
                        onOpened: event => root.openEvent(event)
                        onNoticeClicked: {
                            if (root.notice.kind === "off") {
                                Settings.openWidgetSettings("clock");
                                Settings.showPanel("bar", Popouts.hostScreenName);
                            } else if (root.notice.kind === "none") {
                                Calendar.addAccount();
                            } else {
                                Calendar.manageAccounts();
                            }
                        }

                        timeline.dayMs: root.dayMs
                        timeline.todayMs: root.todayMs
                        timeline.nowMs: root.nowMs
                        timeline.events: Calendar.enabled ? root.dayEvents : []
                        timeline.reminders: Reminders.records
                        timeline.chosen: root.tray === "event" ? root.event : null
                        timeline.canAdd: root.canPlan
                        timeline.emptyText: !root.known ? "" : !root.dayRead && !root.showsToday ? (Calendar.loading ? I18n.tr("Loading events…") : "")
                            : timeline.spread.whole.length > 0 ? "" : I18n.tr("Nothing planned")
                        timeline.onRemoved: reminder => root.cancelReminder(reminder)
                        timeline.onJoined: url => {
                            Popouts.close();
                            AppEnvironment.openDefault(url);
                        }
                        timeline.onPicked: minutes => {
                            const start = new Date(root.day.getFullYear(), root.day.getMonth(), root.day.getDate(), 0, minutes).getTime();
                            root.plan({ startMs: start, endMs: start + 3600000, allDay: false, title: "" });
                        }

                        QuickAdd {
                            id: quickAdd
                            nowMs: root.nowMs
                            canPlan: root.canPlan
                            busy: Calendar.mutating && root.saving === "line"
                            said: root.said
                            saidAction: root.saidAction
                            onAdded: (kind, entry) => root.add(kind, entry)
                            onDetailed: entry => {
                                clear();
                                root.plan(entry);
                            }
                            onEdited: {
                                error = "";
                                root.said = "";
                            }
                            onSaidClicked: {
                                const undo = root.saidUndo;
                                root.said = "";
                                if (undo)
                                    undo();
                            }
                        }
                    }
                }

                ControlTray {
                    id: trays
                    y: columns.y + columns.height
                    current: root.tray
                    trays: [
                        { name: "weather", content: weatherTray },
                        { name: "event", content: eventTray },
                        { name: "form", content: formTray }
                    ]
                }
            }
        }

        ScrollChrome {
            anchors.fill: parent
            target: bodyFlick
            edgeColor: root.surfaceColor
        }
    }

    // ---- the trays ---------------------------------------------------------------------------
    property Item weatherItem: null
    property Item eventItem: null
    readonly property var trayItem: tray === "weather" ? weatherItem : tray === "event" ? eventItem : null

    Component {
        id: weatherTray
        ForecastTray {
            id: forecast
            Component.onCompleted: root.weatherItem = forecast
            Component.onDestruction: root.weatherItem = null
        }
    }
    Component {
        id: eventTray
        EventTray {
            id: details
            event: root.event
            onEditRequested: {
                pending.change(root.event);
                root.formError = "";
                root.showTray("form");
            }
            onDeleteRequested: scope => Calendar.deleteEvent(root.event.calendarUid, root.event.uid,
                root.event.occurrenceId || root.event.recurrenceId || "", scope)
            Component.onCompleted: root.eventItem = details
            Component.onDestruction: root.eventItem = null
        }
    }
    Component {
        id: formTray
        EventForm {
            draft: pending
            picking: root.picking
            error: root.formError
            onPickRequested: which => root.picking = root.picking === which ? "" : which
            onCancelled: root.closeForm()
            onSaveRequested: {
                Calendar.clearMutationError();
                root.saving = "form";
                root.formError = pending.save();
                if (root.formError !== "")
                    root.saving = "";
            }
        }
    }
}
