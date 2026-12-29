pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "Common" as Common
import "Common/SettingsHelpers.js" as SettingsHelpers
import "Settings" as SettingsUi
import "Popovers" as PopoversUi
import "Popovers/Drawer" as DrawerUi

// tests/qml-lifecycle.py (run by tests/shell-checks) overlays this file on an
// isolated copy of the production config and launches the real `qs` engine
// with a private home, runtime directory and session bus.
// Keeping dependencies inside the selected config root matches production and
// avoids Quickshell's intentional qrc:/qs-blackhole for out-of-root modules.
ShellRoot {
    id: root

    property bool failed: false
    property int toggles: 0
    property int actions: 0
    property Common.Revealer revealer: null
    property Common.Toggle toggle: null
    property SettingsUi.SettingsAction action: null
    property Common.StatusPlaceholder status: null

    function check(condition, message) {
        if (condition)
            return;
        failed = true;
        console.error("LIFECYCLE_FAIL " + message);
    }

    function descendants(item, predicate) {
        const found = [];
        for (const child of item.children) {
            if (predicate(child))
                found.push(child);
            found.push(...descendants(child, predicate));
        }
        return found;
    }

    // The Network page's VPN and Hotspot groups against a service whose
    // snapshot is set by hand: no helper runs, nothing reaches NetworkManager.
    function runNetworkGroups() {
        const service = networkServiceComponent.createObject(harness);
        service.snapshot = {
            vpns: [
                { uuid: "u-office", name: "Office", type: "vpn", label: "OpenVPN", state: "activated", timestamp: 2 },
                { uuid: "u-home", name: "home", type: "wireguard", label: "WireGuard", state: "", timestamp: 1 }
            ],
            hotspot: { available: true, supported: true, state: "", ssid: "Studio", uuid: "",
                dropsWifi: true, wifiConnection: "Home" }
        };
        service.loaded = true;
        const vpn = vpnGroupComponent.createObject(harness, { service: service });
        const hotspot = hotspotGroupComponent.createObject(harness, { service: service });
        root.check(vpn !== null, "VPN group did not construct");
        root.check(hotspot !== null, "hotspot group did not construct");
        if (vpn) {
            root.check(descendants(vpn, child => child.confirming !== undefined).length === 2,
                "VPN group did not list one row per profile");
            root.check(descendants(vpn, child => child.accessibleName === "Connect Office"
                && child.checked === true).length === 1, "a connected VPN's switch is not on");
        }
        if (hotspot) {
            root.check(hotspot.visible, "hotspot group hid on a computer with Wi-Fi");
            root.check(hotspot.name === "Studio", "hotspot name did not follow the saved name");
            service.snapshot = { vpns: [], hotspot: { available: true, supported: true, ssid: "Lab" } };
            root.check(hotspot.name === "Lab", "an untouched hotspot name did not follow a rename");
            service.snapshot = { vpns: [], hotspot: { available: false } };
            root.check(!hotspot.visible, "hotspot group shows without Wi-Fi");
            hotspot.destroy();
        }
        if (vpn)
            vpn.destroy();
        service.destroy();
    }

    Component {
        id: networkServiceComponent
        Common.SystemSettingsBackend { domain: "network" }
    }
    Component {
        id: vpnGroupComponent
        SettingsUi.VpnGroup { width: 560 }
    }
    Component {
        id: hotspotGroupComponent
        SettingsUi.HotspotGroup { width: 560 }
    }

    function runCalendarPopovers() {
        const now = new Date();
        const todayStart = new Date(now.getFullYear(), now.getMonth(), now.getDate(), 10, 0).getTime();
        const tomorrowStart = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1, 14, 0).getTime();
        Common.Calendar.calendars = [
            { uid: "work", name: "Work", color: "#60a5fa", isOnline: true, readonly: false, isDefault: true },
            { uid: "birthdays", name: "Birthdays", color: "#c084fc", isOnline: false, readonly: true, isDefault: false }
        ];
        const sampleEvents = [
            {
                id: "work:e1:" + todayStart, uid: "e1", calendarUid: "work",
                calendar: "Work", color: "#60a5fa", isOnline: true, readonly: false,
                summary: "Standup", location: "Room 4B", description: "Daily sync",
                url: "", recurrenceId: "", occurrenceId: "", recurring: false,
                recurrenceRule: "", organizer: "", attendees: [],
                startMs: todayStart, endMs: todayStart + 1800000, allDay: false
            },
            {
                id: "birthdays:e2:" + tomorrowStart, uid: "e2", calendarUid: "birthdays",
                calendar: "Birthdays", color: "#c084fc", isOnline: false, readonly: true,
                summary: "Emma's birthday", location: "", description: "",
                url: "", recurrenceId: "", occurrenceId: "", recurring: true,
                recurrenceRule: "FREQ=YEARLY", organizer: "", attendees: [],
                startMs: tomorrowStart, endMs: tomorrowStart + 86400000, allDay: true
            }
        ];
        const emptyDay = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 3);
        const todayDate = now.getDate();
        const tomorrowDate = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1).getDate();
        const emptyDate = emptyDay.getMonth() === now.getMonth() ? emptyDay.getDate() : -1;
        // Populate a busy month (15 days x 3 events = 45 events) inside the
        // current month so agendaRows always has > 50 rows regardless of date.
        for (let dayNum = 1; dayNum <= 25 && sampleEvents.length < 47; dayNum++) {
            if (dayNum === todayDate || dayNum === tomorrowDate || dayNum === emptyDate)
                continue;
            for (let slot = 0; slot < 3; slot++) {
                const startMs = new Date(now.getFullYear(), now.getMonth(),
                    dayNum, 9 + slot * 2, 0).getTime();
                sampleEvents.push({
                    id: "work:bulk-" + dayNum + "-" + slot, uid: "bulk-" + dayNum + "-" + slot,
                    calendarUid: "work", calendar: "Work", color: "#60a5fa",
                    isOnline: true, readonly: false,
                    summary: "Meeting " + dayNum + "." + slot, location: "", description: "",
                    url: "", recurrenceId: "", occurrenceId: "", recurring: false,
                    recurrenceRule: "", organizer: "", attendees: [],
                    startMs: startMs, endMs: startMs + 3600000, allDay: false
                });
            }
        }
        Common.Calendar.events = sampleEvents;
        Common.Calendar.available = true;
        Common.Calendar.ready = true;

        const cal = calendarPopoverComponent.createObject(harness, {
            availableWidth: 700, availableHeight: 520, visible: false
        });
        const wx = weatherPopoverComponent.createObject(harness, {
            availableWidth: 400, availableHeight: 400, visible: false
        });
        root.check(cal !== null, "DaySheetPopover did not construct");
        root.check(wx !== null, "WeatherPopover did not construct");
        if (cal) {
            const detailLoader = descendant(cal, "calendarDetailLoader");
            const editorLoader = descendant(cal, "calendarEditorLoader");
            const initialNodes = descendants(cal, () => true).length;
            root.check(cal.viewMode === "agenda", "calendar popover did not open in agenda mode");
            root.check(cal.agendaRows.length > 50,
                "calendar agendaRows missed busy-month rows: " + cal.agendaRows.length);
            root.check(detailLoader !== null && detailLoader.item === null,
                "calendar detail view should stay unloaded on open");
            root.check(editorLoader !== null && editorLoader.item === null,
                "calendar editor view should stay unloaded on open");
            root.check(initialNodes < 600,
                "calendar popover instantiated too many eager QML items: " + initialNodes);

            // Clicking a day that already has events does not rebuild agendaRows.
            const tomorrow = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1);
            cal.chooseDay(tomorrow);
            root.check(cal.emptyAnchorDayMs < 0,
                "clicking a day with events unnecessarily set emptyAnchorDayMs");

            // Clicking an empty day inserts its anchor row so scrolling lands cleanly.
            cal.chooseDay(emptyDay);
            root.check(cal.selectedDayMs === Common.Calendar.dayStart(emptyDay),
                "chooseDay did not select the clicked day");
            root.check(cal.agendaRows.some(r => r.kind === "empty" && r.dayStartMs === cal.selectedDayMs),
                "empty selected day is missing from agendaRows");

            // Open details -> edit -> lazy inline date/time pickers + Escape stepping.
            cal.openDetail(Common.Calendar.events[0]);
            root.check(cal.viewMode === "detail" && cal.activeEvent.uid === "e1"
                && detailLoader.item !== null,
                "openDetail did not lazy-load the detail view");
            cal.beginEdit(Common.Calendar.events[0]);
            root.check(cal.viewMode === "edit" && cal.draftSummary === "Standup"
                && editorLoader.item !== null && detailLoader.item === null,
                "beginEdit did not swap lazy detail view for editor");
            cal.togglePicker("startTime");
            root.check(cal.activePicker === "startTime", "togglePicker did not open startTime picker");
            cal.pickStartTime(14, 0, true);
            root.check(cal.activePicker === "" && cal.draftDurationMinutes === 30,
                "pickStartTime did not preserve 30m duration and close picker");
            cal.chooseDuration(45);
            root.check(cal.draftDurationMinutes === 45, "chooseDuration did not apply 45m preset");
            cal.togglePicker("endDate");
            root.check(cal.activePicker === "endDate", "togglePicker did not open endDate picker");
            root.check(cal.handleEscape() === true && cal.activePicker === "" && cal.viewMode === "edit",
                "Escape with an open picker did not close the picker before leaving edit mode");
            cal.chooseDay(emptyDay);
            root.check(cal.draftStartDate !== "", "clicking a day while editing did not update start date");
            root.check(cal.handleEscape() === true && cal.viewMode === "detail",
                "Escape in edit mode did not return to event details");
            root.check(cal.handleEscape() === true && cal.viewMode === "agenda",
                "Escape in detail mode did not return to agenda");
            root.check(cal.handleEscape() === false,
                "Escape in agenda mode should let the host dismiss");

            // Read-only events cannot enter edit mode.
            cal.openDetail(Common.Calendar.events[1]);
            cal.beginEdit(Common.Calendar.events[1]);
            root.check(cal.viewMode === "detail", "read-only event entered edit mode");

            // New event validation rejects blank titles without invoking EDS,
            // and hiding the popover tears down lazy subviews for warm latch.
            cal.beginCreate(emptyDay);
            root.check(cal.viewMode === "new" && cal.draftCalendarUid === "work",
                "beginCreate did not select default writable calendar");
            cal.saveForm();
            root.check(cal.formError !== "", "saveForm allowed an empty title");
            cal.visible = true;
            cal.beginCreate(emptyDay);
            root.check(editorLoader.item !== null, "editor did not load while visible");
            cal.visible = false;
            root.check(cal.viewMode === "agenda" && editorLoader.item === null
                && detailLoader.item === null && Common.Calendar.watchers === 0,
                "hiding calendar popover did not tear down lazy subviews and release claim");
            cal.destroy();
        }
        if (wx)
            wx.destroy();

        // The Island shows a single day first. Only Schedule has a month
        // of rows to scroll. Check the same first open on the full bar too.
        const island = calendarPopoverComponent.createObject(harness, {
            availableWidth: 700, availableHeight: 520
        });
        root.check(island !== null && island.compact && island.isShowingToday,
            "the Island did not open on today's compact calendar");
        if (island)
            island.showSchedule();
        Qt.callLater(() => {
            if (island) {
                const where = agendaOnToday(island);
                root.check(!island.compact && (where.top || where.end),
                    "Schedule did not scroll the Island's agenda to today");
                island.destroy();
            }
            Common.Settings.barStyle = "hug";
            root.runFullBarAgenda(now, sampleEvents);
        });
    }

    function runFullBarAgenda(now, sampleEvents) {
        // The first open after the host loads the panel: it is visible from
        // the start, so no visibility change runs the open-on-today reset.
        // The agenda must still be scrolled to today, not the month's start:
        // today's row at the top or, when the rest of the month has too few
        // rows to scroll that far (from about the 15th: the sample events
        // fill the month's first days), the list at its end with today in
        // view.
        const fresh = calendarPopoverComponent.createObject(harness, {
            availableWidth: 700, availableHeight: 520
        });
        root.check(fresh !== null, "visible DaySheetPopover did not construct");
        Qt.callLater(() => {
            if (fresh) {
                const where = agendaOnToday(fresh);
                root.check(where.top || where.end, "calendar's first open did not scroll the agenda to today");
                fresh.destroy();
            }
            // Nothing after today, as on a month's last day, whatever today
            // is: the list can't put today at the top and stops at its end.
            const tomorrowMs = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1).getTime();
            Common.Calendar.events = sampleEvents.filter(event => event.startMs < tomorrowMs);
            const lastDay = calendarPopoverComponent.createObject(harness, {
                availableWidth: 700, availableHeight: 520
            });
            Qt.callLater(() => {
                root.check(lastDay !== null && agendaOnToday(lastDay).end,
                    "with nothing after today, the agenda's first open did not end with today in view");
                if (lastDay)
                    lastDay.destroy();
                Common.Settings.barStyle = Common.Settings.defaults.barStyle;
                Common.Calendar.events = [];
                Common.Calendar.calendars = [];
            });
        });
    }

    // Where a popover's agenda stands: today's row at the top (top), or the
    // list at its end with today's row in view (end).
    function agendaOnToday(popover) {
        const list = descendant(popover, "calendarAgendaList");
        const todayIndex = popover.agendaRows.findIndex(row => row.kind === "day"
            && row.dayStartMs === popover.todayDayMs);
        if (list === null || todayIndex < 0)
            return { top: false, end: false };
        const todayRow = list.itemAtIndex(todayIndex);
        // Rows of different heights: the list only estimates its extent
        // (atYEnd), so its end is where its last row's bottom is in view.
        const lastRow = list.itemAtIndex(list.count - 1);
        const bottom = list.contentY + list.height;
        return {
            top: list.indexAt(10, list.contentY + 1) === todayIndex,
            end: todayRow !== null && lastRow !== null
                && lastRow.y + lastRow.height <= bottom + list.bottomMargin + 1
                && todayRow.y >= list.contentY && todayRow.y + todayRow.height <= bottom
        };
    }

    Component {
        id: calendarPopoverComponent
        PopoversUi.DaySheetPopover {}
    }
    Component {
        id: weatherPopoverComponent
        PopoversUi.WeatherPopover {}
    }

    function runWallClock() {
        const probe = wallClockProbeComponent.createObject(harness);
        root.check(probe !== null, "WallClock probe did not construct");
        if (!probe)
            return;
        const stale = new Date(2026, 0, 1, 3, 15, 0, 0);
        const fresh = new Date(2026, 5, 15, 14, 42, 37, 500);
        const expectedFresh = Qt.formatDateTime(fresh, "HH:mm");
        const revBefore = Common.WallClock.resyncRevision;
        let jumpedCount = 0;
        const observedSnapping = [];
        const onJump = () => { jumpedCount++; };
        const onDate = () => { observedSnapping.push(Common.WallClock.snapping); };
        Common.WallClock.jumped.connect(onJump);
        Common.WallClock.dateChanged.connect(onDate);

        Common.WallClock.date = stale;
        observedSnapping.length = 0;
        root.check(probe.labelText === "03:15",
            "WallClock probe did not reflect stale time: " + probe.labelText);

        // Going to sleep (PrepareForSleep true) must not fire a wake resync.
        Common.WallClock.handleSleepLine(
            "/org/freedesktop/login1: org.freedesktop.login1.Manager.PrepareForSleep (true,)");
        root.check(jumpedCount === 0 && probe.labelText === "03:15",
            "PrepareForSleep(true) unexpectedly triggered a wake refresh");

        // A timerfd jump event snaps AnimatedText immediately to the new minute.
        Common.WallClock.handleWatchLine("jump " + fresh.getTime());
        root.check(jumpedCount === 1
            && Common.WallClock.resyncRevision === revBefore + 1
            && probe.labelText === expectedFresh
            && Common.WallClock.date.getSeconds() === 0
            && observedSnapping.length === 1 && observedSnapping[0] === true
            && Common.WallClock.snapping === false,
            "WallClock jump did not snap immediately: " + probe.labelText);

        // An ordinary minute tick does not suppress AnimatedText's transition.
        const nextMinute = new Date(fresh.getTime() + 60000);
        observedSnapping.length = 0;
        Common.WallClock.handleWatchLine("tick " + nextMinute.getTime());
        root.check(jumpedCount === 1
            && probe.labelText === Qt.formatDateTime(nextMinute, "HH:mm")
            && observedSnapping.length === 1 && observedSnapping[0] === false,
            "WallClock regular tick did not preserve animated transitions: " + probe.labelText);

        // Waking from sleep via logind PrepareForSleep(false) refreshes a stale clock now.
        Common.WallClock.date = stale;
        observedSnapping.length = 0;
        const nowBeforeWake = new Date();
        Common.WallClock.handleSleepLine(
            "/org/freedesktop/login1: org.freedesktop.login1.Manager.PrepareForSleep (false,)");
        const nowAfterWake = new Date();
        const wakeText = probe.labelText;
        root.check(jumpedCount === 2
            && observedSnapping.length === 1 && observedSnapping[0] === true
            && (wakeText === Qt.formatDateTime(nowBeforeWake, "HH:mm")
                || wakeText === Qt.formatDateTime(nowAfterWake, "HH:mm")),
            "PrepareForSleep(false) did not refresh stale WallClock immediately: " + wakeText);

        // resync() toggles an enabled SystemClock and leaves a disabled one off.
        Common.WallClock.resync(probe.enabledClock);
        Common.WallClock.resync(probe.disabledClock);
        root.check(probe.enabledClock.enabled === true && probe.disabledClock.enabled === false,
            "WallClock.resync altered SystemClock enabled gates");

        Common.WallClock.dateChanged.disconnect(onDate);
        Common.WallClock.jumped.disconnect(onJump);
        Common.WallClock.refreshNow();
        probe.destroy();
    }

    Component {
        id: wallClockProbeComponent
        Item {
            readonly property string labelText: label.text
            readonly property alias enabledClock: activeClock
            readonly property alias disabledClock: pausedClock
            Common.AnimatedText {
                id: label
                animateChange: !Common.WallClock.snapping
                text: Qt.formatDateTime(Common.WallClock.date, "HH:mm")
            }
            SystemClock {
                id: activeClock
                precision: SystemClock.Minutes
                enabled: true
            }
            SystemClock {
                id: pausedClock
                precision: SystemClock.Minutes
                enabled: false
            }
        }
    }

    function runLifecycle() {
        runWallClock();
        runNetworkGroups();
        runCalendarPopovers();
        runPolkitLifecycle();
        root.revealer = revealerComponent.createObject(harness, { reveal: false });
        root.toggle = toggleComponent.createObject(harness);
        root.action = actionComponent.createObject(harness);
        root.status = statusComponent.createObject(harness,
            { kind: "loading", shown: true });
        root.check(root.revealer !== null, "Revealer did not construct");
        root.check(root.toggle !== null, "Toggle did not construct");
        root.check(root.action !== null, "SettingsAction did not construct");
        root.check(root.status !== null, "StatusPlaceholder did not construct");
        if (!root.failed) {
            root.check(root.revealer.implicitHeight === 0,
                "closed Revealer has non-zero height");
            root.toggle.toggled.connect(value => root.toggles += value ? 1 : 10);
            root.action.triggered.connect(() => root.actions++);
            root.revealer.reveal = true;
            root.toggle.toggled(true);
            root.action.triggered();
            root.status.kind = "error";
            root.check(root.revealer.implicitHeight === 28,
                "open Revealer did not adopt child height");
            root.check(root.toggles === 1, "Toggle signal was not delivered once");
            root.check(root.actions === 1, "Action signal was not delivered once");
            root.check(root.status.kind === "error", "Status state did not update");
            root.revealer.destroy();
            root.toggle.destroy();
            root.action.destroy();
            root.status.destroy();
        }
        runThemeLifecycle();
        runSettingsLifetime();
    }

    // Drive the production SettingsView and its actual asynchronous Loader.
    // The input backend is a fixture: no compositor/helper command runs.
    property var settingsFixture: null
    property var savedInputService: null
    property SettingsUi.SettingsView settingsView: null
    property int settingsStage: 0
    property int settingsPolls: 0

    function inputSnapshot(version, layout) {
        return {version: version, catalog: [{value: "us", label: "English", variants: []},
                {value: "nl", label: "Dutch", variants: []}],
            keyboard: {layouts: [{layout: layout, variant: ""}], shortcut: ""},
            touchpad: {tap: true, naturalScroll: true, workspaceSwipe: true, sensitivity: 0}};
    }
    function runSettingsLifetime() {
        savedInputService = SettingsUi.InputDrafts.service;
        settingsFixture = inputServiceComponent.createObject(harness);
        settingsFixture.snapshot = inputSnapshot("version-a", "us");
        SettingsUi.InputDrafts.service = settingsFixture;
        Common.Settings.page = "keyboard";
        Common.Settings.panelOpen = true;
        settingsView = settingsViewComponent.createObject(harness);
        settingsPoll.start();
    }
    function finishSettingsLifetime() {
        settingsPoll.stop();
        Common.Settings.closePanel();
        if (settingsView) settingsView.destroy();
        settingsView = null;
        Qt.callLater(() => {
            check(settingsFixture.watchers === 0, "input polling claim leaked on Settings teardown");
            SettingsUi.InputDrafts.service = savedInputService;
            settingsFixture.destroy();
            runRecoveryAnchor();
            runCommandLifecycle();
        });
    }
    function nextSettingsStage() {
        settingsPolls++;
        if (settingsPolls > 120) {
            check(false, "Settings draft lifecycle timed out at stage " + settingsStage);
            finishSettingsLifetime();
            return;
        }
        const loader = settingsView ? descendant(settingsView, "settingsPageLoader") : null;
        if (settingsView && (!loader || loader.status !== Loader.Ready)) return;
        const page = loader ? loader.item : null;
        const keyboard = SettingsUi.InputDrafts.keyboard;
        const touchpad = SettingsUi.InputDrafts.touchpad;
        if (settingsStage === 0) {
            page.editLayouts([{layout: "nl", variant: ""}]);
            check(page.dirty && keyboard.version === "version-a", "keyboard edit has no versioned draft");
            // Search is the palette over the page since the 2026-10 redesign;
            // it no longer replaces the page, so the page keeps its claim.
            settingsView.openPalette("network");
        } else if (settingsStage === 1) {
            const palette = descendant(settingsView, "settingsPalette");
            check(palette !== null && palette.open, "search did not open the palette");
            check(settingsView.handleEscape(), "Escape did not return from search");
            check(palette === null || !palette.open, "Escape left the search palette open");
        } else if (settingsStage === 2) {
            check(page.draft.layouts[0].layout === "nl" && page.dirty,
                "edit-search-Escape discarded the keyboard draft");
            Common.Settings.page = "touchpad";
        } else if (settingsStage === 3) {
            page.edit("workspaceSwipe", false);
            Common.Settings.page = "keyboard";
        } else if (settingsStage === 4) {
            check(page.draft.layouts[0].layout === "nl", "page switch discarded the keyboard draft");
            settingsFixture.snapshot = inputSnapshot("version-b", "us");
            keyboard.apply();
            check(settingsFixture.request.version === "version-a", "dirty draft lost stale-write protection");
            settingsFixture.busy = false;
            settingsFixture.completed({success: false, error: "Settings changed elsewhere"});
            check(keyboard.dirty && keyboard.original.layouts[0].layout === "us",
                "failed apply falsely settled the draft");
            Common.Settings.closePanel();
            settingsView.destroy();
            settingsView = null;
        } else if (settingsStage === 5) {
            check(settingsFixture.watchers === 0, "closed Settings kept an input claim");
            Common.Settings.panelOpen = true;
            settingsView = settingsViewComponent.createObject(harness);
        } else if (settingsStage === 6) {
            check(page.dirty && page.draft.layouts[0].layout === "nl", "close/reopen lost failed edits");
            keyboard.load();
            check(!keyboard.dirty && keyboard.version === "version-b", "Discard did not reload current input");
            page.editLayouts([{layout: "nl", variant: ""}]);
            keyboard.apply();
            check(settingsFixture.request.version === "version-b", "new draft did not use the current version");
            Common.Settings.closePanel();
            settingsView.destroy();
            settingsView = null;
        } else if (settingsStage === 7) {
            settingsFixture.busy = false;
            settingsFixture.completed({success: true, version: "version-c"});
            check(!keyboard.dirty && keyboard.version === "version-c",
                "apply completion after page destruction did not settle values and version");
            check(touchpad.dirty, "keyboard completion settled the unrelated touchpad draft");
            Common.Settings.panelOpen = true;
            settingsView = settingsViewComponent.createObject(harness);
        } else if (settingsStage === 8) {
            check(!page.dirty && page.draft.layouts[0].layout === "nl" && keyboard.version === "version-c",
                "reopen reloaded cached pre-Apply input");
            page.editLayouts([{layout: "us", variant: ""}]);
            settingsFixture.snapshot = inputSnapshot("version-c", "nl");
            check(page.dirty && page.draft.layouts[0].layout === "us", "refresh lost an edit after completion");
            keyboard.apply();
            check(settingsFixture.request.version === "version-c", "second Apply reused a pre-commit version");
            Common.Settings.closePanel();
            settingsView.destroy();
            settingsView = null;
        } else if (settingsStage === 9) {
            settingsFixture.snapshot = inputSnapshot("version-d", "us");
            keyboard.draft = Object.assign({}, keyboard.draft, {layouts: [{layout: "nl", variant: ""}]});
            settingsFixture.busy = false;
            settingsFixture.completed({success: true, version: "version-d"});
            check(keyboard.dirty && keyboard.original.layouts[0].layout === "us" && keyboard.version === "version-d",
                "snapshot before completion lost a later edit or the committed baseline");
            Common.Settings.panelOpen = true;
            settingsView = settingsViewComponent.createObject(harness);
        } else if (settingsStage === 10) {
            check(page.dirty && page.draft.layouts[0].layout === "nl", "reopen lost edits made during Apply");
            keyboard.apply();
            check(settingsFixture.request.version === "version-d", "later edits did not advance the committed version");
            settingsFixture.busy = false;
            settingsFixture.completed({success: true, version: "version-e"});
            settingsFixture.snapshot = inputSnapshot("version-e", "nl");
            check(!keyboard.dirty && keyboard.version === "version-e", "follow-up Apply did not settle");
            Common.Settings.page = "touchpad";
        } else if (settingsStage === 11) {
            check(page.dirty && !page.draft.workspaceSwipe, "reopen discarded the touchpad draft");
            const apply = descendants(page, item => item.pending !== undefined && item.reservedHeight !== undefined)[0];
            check(!!apply, "touchpad Apply/Discard bar is missing");
            if (apply) apply.discard();
            check(!page.dirty && page.draft.workspaceSwipe, "Discard did not settle the touchpad draft");
            finishSettingsLifetime();
        }
        settingsStage++;
    }
    Timer { id: settingsPoll; interval: 30; repeat: true; onTriggered: root.nextSettingsStage() }
    Component { id: settingsViewComponent; SettingsUi.SettingsView { width: 900; height: 664 } }
    Component {
        id: inputServiceComponent
        QtObject {
            property var snapshot: ({})
            property var request: ({})
            property bool loaded: true
            property bool busy: false
            property bool loading: false
            property int watchers: 0
            property string error: ""
            property string message: ""
            signal completed(var result)
            function acquire() { watchers++; }
            function release() { watchers--; }
            function refresh() {}
            function run(value) { request = value; busy = true; return true; }
        }
    }

    function runRecoveryAnchor() {
        const page = recoveryPageComponent.createObject(harness);
        Qt.callLater(() => {
            const group = page.rowForKey(page.contentItem, "recoveryPoints");
            check(group !== null, "Recovery points destination was not found");
            Common.Settings.highlightKey = "recoveryPoints";
            page.revealHighlight();
            check(page.contentY > 1000, "Recovery points did not scroll past long backup content");
            if (group) {
                const point = group.mapToItem(page, 0, 0);
                check(point.y >= -4 && point.y < page.height,
                    "Recovery points heading remained below the fold");
                // A long recovery list must keep its heading as the target,
                // rather than scrolling to the bottom of the whole group.
                group.height = 600;
                page.contentY = 0;
                page.revealHighlight();
                check(group.mapToItem(page, 0, 0).y >= -4,
                    "a tall Recovery points group scrolled past its heading");
            }
            Common.Settings.highlightKey = "";
            page.destroy();
        });
    }
    // The Recovery points destination is the real group on Backup &
    // storage's Recovery points tab, laid below long content the way an
    // embedded page sits in another page's scroll.
    Component {
        id: recoveryPageComponent
        SettingsUi.SettingsPage {
            width: 560; height: 260
            Column {
                width: parent.width
                Rectangle { width: parent.width; height: 1500 }
                SettingsUi.StoragePage {
                    width: parent.width; height: contentHeight
                    embedded: true; section: "recovery"
                }
            }
        }
    }

    // A named theme through the real Theme, Settings and Themes singletons:
    // `theme use` applies its palette with Undo, every floor holds, and the
    // Appearance page builds around the Theme row.
    function runThemeLifecycle() {
        const theme = Common.Theme;
        // The default look is the Obsidian Glass theme's palette, applied by nothing.
        check(theme.themePaletteActive && Qt.colorEqual(theme.background, "#0b0b0d"),
            "the default look is not Obsidian Glass's");
        const palette = { mode: "dark", background: "#2e3440", surface: "#3b4252",
            surfaceRaised: "#434c5e", text: "#eceff4", textMuted: "#d8dee9", textDim: "#4c566a",
            red: "#bf616a", amber: "#ebcb8b", green: "#a3be8c" };
        const answer = Common.Themes.use(JSON.stringify({ id: "nord", name: "Nord", patch: {
            theme: "nord", themeMode: "dark", paletteMode: "fixed", accent: "#88c0d0",
            barColorMode: "custom", barCustomHue: 220, barCustomSaturation: 16,
            barCustomLightness: 22, themePalette: palette } }));
        check(answer === "ok", "theme use refused a valid theme: " + answer);
        check(theme.themePaletteActive && Qt.colorEqual(theme.background, "#2e3440")
            && Qt.colorEqual(theme.menuBg, "#434c5e"), "the theme palette is not drawn");
        const reference = theme.copyReferenceBg.toString();
        check(SettingsHelpers.contrastRatio(theme.textHi.toString(), reference) >= 7,
            "themed primary text is below 7:1");
        for (const name of ["textMid", "textLow", "textDim", "textFaint", "redText", "amber", "ok",
                "accentText"])
            check(SettingsHelpers.contrastRatio(theme[name].toString(), reference) >= 4.5,
                "themed " + name + " is below 4.5:1");
        check(Common.Settings.undoAvailable && Common.Settings.resetLabel === "Theme",
            "applying a theme offered no Undo");
        check(Common.Themes.use("{\"id\": \"x\"}").indexOf("error:") === 0,
            "theme use accepted an invalid payload");
        const page = appearanceComponent.createObject(harness);
        check(page !== null, "Appearance did not construct");
        if (page) {
            check(!descendant(page, "settingsDesktopPreview"),
                "a closed Settings window started the desktop preview");
            check(Common.Settings.undoAvailable && Common.Settings.resetLabel === "Theme",
                "constructing Appearance discarded theme Undo");
            page.destroy();
        }
        Common.Settings.undoReset();
        check(theme.themePaletteActive && Qt.colorEqual(theme.background, "#0b0b0d"),
            "Undo did not restore the previous look");
    }

    property int commandStage: 0
    property int commandCompletions: 0
    property bool commandsFinished: false
    property Common.CommandRequest request: null

    function runCommandLifecycle() {
        request = requestComponent.createObject(harness);
        check(request !== null, "CommandRequest did not construct");
        if (!request) { finishLifecycle(); return; }
        request.available.connect(() => Qt.callLater(root.nextCommand));
        request.completed.connect((code, body, error) => {
            commandCompletions++;
            if (commandStage === 0) {
                check(code === 0 && body === "ready", "successful command lost stdout");
            } else if (commandStage === 1) {
                check(code === -1, "missing executable did not settle as launch failure");
            } else if (commandStage === 2) {
                check(code === 124 && body === "", "timeout published partial output or success");
            } else if (commandStage === 3) {
                check(code === 0 && body === "after-timeout", "request slot did not recover after timeout");
            } else if (commandStage === 4) {
                check(code === 0 && body === "payload", "stdin request was not delivered");
            }
            commandStage++;
            Qt.callLater(root.nextCommand);
        });
        nextCommand();
    }

    function nextCommand() {
        if (commandsFinished || request.running)
            return;
        if (commandStage >= 5) {
            commandsFinished = true;
            check(commandCompletions === 5, "a command completed more than once");
            request.destroy();
            runDesktopLifecycle();
            return;
        }
        request.timeoutMs = commandStage === 2 ? 80 : 1000;
        request.killGraceMs = 80;
        request.stdinEnabled = commandStage === 4;
        request.inputText = "payload\n";
        request.command = commandStage === 0 ? ["printf", "ready"]
            : commandStage === 1 ? ["/cybexos-test-executable-does-not-exist"]
            : commandStage === 2 ? ["sh", "-c", "trap '' TERM; printf partial; exec sleep 10"]
            : commandStage === 3 ? ["printf", "after-timeout"]
            : ["sh", "-c", "IFS= read -r value; printf '%s' \"$value\""];
        request.running = true;
    }

    Component { id: requestComponent; Common.CommandRequest {} }

    // The window overview's view under the real engine with no compositor:
    // its bindings must settle on an empty desktop (only the new-workspace
    // slot) without a TypeError, and it must tear down cleanly. Then the
    // Top processes sampler runs the shipped helper against this machine's
    // /proc for two samples, which is what yields CPU shares.
    property int processPolls: 0

    function runDesktopLifecycle() {
        const screen = Quickshell.screens.length > 0 ? Quickshell.screens[0] : null;
        // The offscreen platform always has one; never skip the overview.
        check(screen !== null, "no screen to lay the overview out on");
        if (screen !== null) {
            const view = overviewComponent.createObject(harness,
                { output: screen, width: 1280, height: 720 });
            check(view !== null, "OverviewView did not construct");
            if (view) {
                check(view.tiles.length === 1 && view.tiles[0].isNew === true,
                    "an empty desktop is not just the new-workspace slot");
                check(view.strip.cells.length === 1, "the overview's workspace strip did not lay out");
                check(view.preview.cards.length === 0, "an empty desktop previewed a window");
                check(view.selected === "", "an empty overview selected something");
                view.query = "anything";
                check(!view.anyMatch, "a filter matched windows that do not exist");
                view.destroy();
            }
        }
        const list = Common.ProcessList;
        list.acquire();
        check(list.watchers === 1, "ProcessList did not take the claim");
        processPoll.start();
    }

    function finishProcessLifecycle() {
        const list = Common.ProcessList;
        check(list.loaded && list.error === "", "the process list did not load: " + list.error);
        check(list.rows.length > 0 && list.rows.length <= list.limit, "the process list has no rows");
        check(list.rows.some(row => row.cpu !== null), "a second sample gave no CPU shares");
        list.setMode("memory");
        const memory = list.rows.map(row => row.memory);
        check(memory.every((value, index) => index === 0 || value <= memory[index - 1]),
            "memory ranking is not descending");
        list.setMode("cpu");
        const own = list.all.find(row => list.canEnd(row));
        if (own) {
            list.requestEnd(own);
            check(list.confirming !== null && list.confirming.pid === own.pid,
                "End process did not ask first");
            list.cancel();
            check(list.confirming === null, "Cancel left the question armed");
        }
        list.release();
        check(list.watchers === 0 && list.confirming === null && list.ending === null,
            "releasing the last claim left state behind");
        finishLifecycle();
    }

    Timer {
        id: processPoll
        interval: 100
        repeat: true
        onTriggered: {
            root.processPolls++;
            const list = Common.ProcessList;
            if (root.processPolls < 50 && !(list.loaded && list.rows.some(row => row.cpu !== null)))
                return;
            stop();
            root.finishProcessLifecycle();
        }
    }

    Component {
        id: overviewComponent
        OverviewView {}
    }

    function finishLifecycle() {
        // Warnings are mirrored to stderr by qs even without detailed-log
        // decoding, which makes the result observable to the shell driver.
        console.warn(root.failed ? "LIFECYCLE_RESULT fail" : "LIFECYCLE_RESULT pass");
        // A minimal ShellRoot has no production IPC object through which the
        // test driver can request shutdown. Terminate this exact test PID
        // after logging; timeout remains the outer leak guard.
        Quickshell.execDetached(["sh", "-c",
            "sleep 0.2; kill -TERM -- \"$1\"", "sh", String(Quickshell.processId)]);
    }

    function descendant(item, name) {
        if (item.objectName === name) return item;
        for (const child of item.children || []) {
            const result = descendant(child, name);
            if (result) return result;
        }
        return null;
    }

    // Drive the shipped view with a PAM-like conversation: these fixtures
    // never register an agent or authenticate against the host system.
    function runPolkitLifecycle() {
        const conversation = polkitFlow.createObject(harness);
        const next = polkitFlow.createObject(harness);
        const view = polkitView.createObject(harness, { flow: conversation });
        root.check(view !== null, "Polkit prompt did not construct");
        if (!view) return;
        const field = descendant(view, "polkitResponse");
        const reveal = descendant(view, "polkitReveal");
        root.check(field !== null && reveal !== null, "Polkit controls are missing");
        if (field && reveal) {
            view.focusResponse();
            root.check(field.focus, "Polkit did not focus the response field");
            root.check(field.echoMode === TextInput.Password, "secret prompt is not masked");
            field.text = "fixture response";
            reveal.triggered();
            root.check(field.echoMode === TextInput.Normal, "reveal does not show the response");
            view.submit();
            root.check(conversation.received === "fixture response", "response was not submitted intact");
            root.check(field.text === "" && !view.revealed, "submit retained a response or reveal state");
            view.submit();
            root.check(conversation.submissions === 1, "double submission was accepted while waiting");
            const submit = descendant(view, "polkitSubmit");
            root.check(view.checking && view.submitted === 16 && submit.text === "Checking…" && !submit.enabled,
                "a sent password is not shown as being checked");
            view.focusResponse();
            root.check(descendant(view, "polkitResting").focus, "a button takes Enter while the password is checked");

            conversation.authenticationFailed();
            conversation.isResponseRequired = true;
            root.check(view.hasError, "retry lacks an error indication");
            root.check(!view.checking && descendant(view, "polkitStatus").text === "That password isn't right. Try again.",
                "a wrong password is not said in words: " + descendant(view, "polkitStatus").text);
            conversation.supplementaryMessage = "Place your finger on the fingerprint reader";
            root.check(view.attemptFailed, "the next attempt's touch step hid the mistake");
            conversation.supplementaryMessage = "";
            root.check(field.echoMode === TextInput.Password, "retry reused reveal state");
            field.text = "discard on account switch";
            conversation.selectedIdentity = conversation.identities[1];
            root.check(field.text === "" && !view.attemptFailed, "account switch retained response or error");
            root.check(view.person === "Admin", "selected identity's name is incorrect");

            root.check(field.placeholderText === "Password", "an unknown session user is not taken as the person");
            view.user = "john";
            root.check(field.placeholderText === "Password of Admin", "someone else's password is not named");
            view.user = "";

            conversation.inputPrompt = "Verification code:";
            conversation.responseVisible = true;
            root.check(view.prompt === "Verification code", "PAM's own question is not shown");
            root.check(field.echoMode === TextInput.Normal && !reveal.visible,
                "visible PAM response is incorrectly treated as a password");
            field.text = "discard on prompt change";
            conversation.inputPrompt = "Password:";
            conversation.responseVisible = false;
            root.check(field.text === "", "new prompt retained the previous response");

            field.text = "discard on next request";
            view.detailsOpen = true;
            view.flow = next;
            root.check(field.text === "" && !view.detailsOpen, "next request retained conversation state");
            field.text = "discard on cancellation";
            view.cancel();
            root.check(next.isCancelled && field.text === "", "cancel did not clear and abort the request");

            view.flow = conversation;
            field.text = "discard on remote cancellation";
            conversation.isCancelled = true;
            root.check(field.text === "" && !field.enabled, "remote cancellation retained an enabled input");
            conversation.isCancelled = false;
            field.text = "discard on success";
            conversation.isCompleted = true;
            root.check(field.text === "" && !field.enabled, "completed flow retained an enabled input");
            view.flow = null;
            root.check(view.finished, "removed flow is still actionable");
        }
        // pam_fprintd and pam_u2f announce their step without an input
        // request; the dialog names it and hides it once the password is due.
        const status = descendant(view, "polkitStatus");
        root.check(status !== null, "Polkit status line is missing");
        if (status) {
            const cue = polkitFlow.createObject(harness);
            view.flow = cue;
            cue.isResponseRequired = false;
            cue.supplementaryMessage = "Place your finger on the fingerprint reader";
            const touch = descendant(view, "polkitCue");
            root.check(touch.text === "Touch the fingerprint reader" && !descendant(view, "polkitResponse").visible,
                "the fingerprint step is not described: " + touch.text);
            cue.supplementaryIsError = true;
            cue.supplementaryMessage = "Failed to match fingerprint";
            root.check(touch.text === "Not recognised. Touch the reader again.", "a fingerprint mismatch is hidden");
            cue.isResponseRequired = true;
            root.check(status.text === "Fingerprint not recognised. Enter your password." && !view.hasError,
                "giving up on the finger is not explained: " + status.text);
            cue.isResponseRequired = false;
            cue.supplementaryIsError = false;
            cue.supplementaryMessage = "Place your finger on the fingerprint reader";
            cue.isResponseRequired = true;
            root.check(status.text === "", "a finished fingerprint step speaks over the password field");
            cue.isResponseRequired = false;
            cue.supplementaryMessage = "Touch your security key";
            root.check(touch.text === "Touch your security key", "the security-key step is not described: " + touch.text);
            cue.supplementaryMessage = "The account is locked due to 3 failed logins.";
            root.check(status.text === "The account is locked due to 3 failed logins.", "PAM's own news is hidden");
            cue.actionId = "org.cybexos.request.apply";
            view.changeKind = "update";
            root.check(view.title === "Install the update", "installing an update is not named: " + view.title);
            view.flow = null;
            cue.destroy();
        }
        view.destroy();
        conversation.destroy();
        next.destroy();
    }

    Component {
        id: polkitView
        PolkitPrompt { width: 392 }
    }
    Component {
        id: polkitFlow
        QtObject {
            property string message: "Authenticate to unlock the fixture"
            property string actionId: "org.cybexos.fixture"
            property var identities: [
                { string: "john", displayName: "John Example" },
                { string: "admin", displayName: "Admin" }
            ]
            property var selectedIdentity: identities[0]
            property bool isResponseRequired: true
            property bool isCompleted: false
            property bool isCancelled: false
            property bool responseVisible: false
            property string inputPrompt: "Password:"
            property string supplementaryMessage: ""
            property bool supplementaryIsError: false
            property string received: ""
            property int submissions: 0
            signal authenticationFailed()
            function submit(value) {
                received = value;
                submissions++;
                isResponseRequired = false;
            }
            function cancelAuthenticationRequest() { isCancelled = true; }
        }
    }

    Component {
        id: appearanceComponent
        SettingsUi.AppearancePage { width: 640; height: 1200 }
    }
    // Construct the real Flickable-derived page: a JavaScript-only draft test
    // cannot detect declarations that override Qt's final Item properties.
    Component {
        id: storageComponent
        SettingsUi.StoragePage { width: 640; height: 720 }
    }
    Component {
        id: revealerComponent
        Common.Revealer {
            Rectangle { width: 96; height: 28 }
        }
    }
    Component {
        id: toggleComponent
        Common.Toggle { accessibleName: "Lifecycle switch" }
    }
    Component {
        id: actionComponent
        SettingsUi.SettingsAction { text: "Refresh"; glyph: "refresh" }
    }
    Component {
        id: statusComponent
        Common.StatusPlaceholder {
            width: 360
            title: "Nothing here"
            detail: "A stable empty state"
        }
    }

    Item {
        id: harness
        width: 640
        height: 480
    }

    // Exercise production positioners after polish, not a duplicate formula.
    function checkLayouts() {
        const storage = storageComponent.createObject(harness);
        root.check(storage !== null, "storage page did not construct");
        if (storage) {
            // The retention draft moved to the RetentionDraft singleton
            // (2026-10 redesign); the page shows it as `draft`.
            root.check(storage.draft.automatic === true
                && SettingsUi.RetentionDraft.policyBaseline.automatic === true,
                "storage page lost the enabled cleanup default");
            storage.destroy();
        }
        const rows = [];
        for (const size of [320, 540, 700]) {
            rows.push(pickerComponent.createObject(harness, { width: size }));
        }
        const choices = [160, 320, 400].map(size =>
            choiceComponent.createObject(harness, { width: size }));
        const fieldRow = fieldComponent.createObject(harness);
        const collapsibleGroup = groupComponent.createObject(harness);
        const subsection = subsectionComponent.createObject(harness);
        const heading = headingComponent.createObject(harness);
        Qt.callLater(() => {
            for (const row of rows) {
                root.check(row !== null, "picker did not construct");
                if (!row)
                    continue;
                const pills = row.children.find(child => child.model !== undefined);
                root.check(pills && pills.x >= Common.Theme.settingsMarkInset,
                    "picker lost the label gutter");
                if (pills) {
                    root.check(pills.y + pills.height <= row.height + 1,
                        "wrapped picker paints over the next row at " + row.width);
                    root.check(pills.x + pills.width <= row.contentRight + 1,
                        "picker paints under the reset lane at " + row.width);
                }
                row.destroy();
            }
            root.check(subsection !== null && subsection.height > 40,
                "subsection failed to include header and content");
            root.check(heading !== null && heading.height > Common.Theme.sectionHeaderHeight,
                "long section heading did not grow");
            for (const choice of choices) {
                root.check(choice !== null, "segmented choice did not construct");
                if (!choice) continue;
                const grid = choice.children.find(child => child.columns !== undefined);
                root.check(grid !== undefined, "segmented choice grid missing");
                if (grid) {
                    const segments = grid.children.filter(item => item.modelData !== undefined);
                    root.check(segments.length === 3 && segments.every(item => item.width >= 0
                        && grid.x + item.x + item.width <= choice.width + 1),
                        "segments exceed their choice at " + choice.width);
                }
                choice.destroy();
            }
            root.check(fieldRow !== null, "settings field row did not construct");
            const field = fieldRow ? fieldRow.children.find(child =>
                child.placeholderText !== undefined) : null;
            root.check(field !== null && field !== undefined, "shared settings field missing");
            if (field) {
                field.text = "  renamed  ";
                field.editingFinished();
                root.check(fieldRow.value === "renamed", "field commit/normalization regressed");
            }
            if (subsection) subsection.destroy();
            if (heading) heading.destroy();
            const groupColumn = collapsibleGroup.children.find(child =>
                typeof child.forceLayout === "function");
            groupColumn.forceLayout();
            const expandedHeight = collapsibleGroup.height;
            collapsibleGroup.extraVisible = false;
            groupColumn.forceLayout();
            Qt.callLater(() => {
                root.check(collapsibleGroup.height < expandedHeight - 30,
                    "hidden trailing group content leaves stale whitespace: " + expandedHeight + " -> " + collapsibleGroup.height);
                collapsibleGroup.destroy();
                if (field) root.check(field.text === "renamed", "field did not reflect normalized value");
                if (fieldRow) fieldRow.destroy();
                root.runLifecycle();
            });
        });
    }

    Component {
        id: pickerComponent
        SettingsUi.PickerRow {
            label: "Wrapping options"
            caption: "A caption"
            model: [
                { value: "a", label: "First long option" },
                { value: "b", label: "Second long option" },
                { value: "c", label: "Third long option" }
            ]
        }
    }
    Component {
        id: subsectionComponent
        SettingsUi.SettingsSubsection {
            width: 320
            title: "Palette preview"
            insetContent: true
            Rectangle { width: parent.width; height: 40 }
        }
    }
    Component {
        id: headingComponent
        SettingsUi.SectionHeader {
            width: 260
            label: "A LONG SECTION HEADING THAT MUST WRAP"
        }
    }
    Component {
        id: choiceComponent
        DrawerUi.PanelSegments {
            current: 1
            model: [{ value: 0, label: "Saver" }, { value: 1, label: "Balanced" }, { value: 2, label: "Performance" }]
        }
    }
    Component {
        id: fieldComponent
        SettingsUi.SettingsTextRow {
            width: 400
            label: "Test field"
            value: "original"
            onCommitted: text => value = text.trim()
        }
    }
    Component {
        id: groupComponent
        SettingsUi.SettingsGroup {
            id: group
            property bool extraVisible: true
            width: 400
            title: "Conditional content"
            Rectangle { width: parent.width; height: 28 }
            Rectangle { width: parent.width; height: 40; visible: group.extraVisible }
        }
    }
    Component.onCompleted: checkLayouts()
}
