const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const { load, shellDir } = require("./shell.cjs");

// The 2026-11 notification work: the drawer collision rule (a toast never
// lands on the open Control Center; the drawer takes the arrival) and the
// card anatomy rules shared by toasts and the drawer list. The decisions
// live in NotifPolicy.js / NotifHelpers.js so they run here; the service
// half runs the real Notifs.qml functions against fake signals, as
// notification-policy.test.cjs does.

const P = load("NotifPolicy.js");
const H = load("NotifHelpers.js");
const S = load("NotifSmart.js");
const Holds = load("NotifHolds.js");

function read(rel) {
    return fs.readFileSync(path.join(shellDir, rel), "utf8");
}

const drawer = (changes = {}) => ({ open: true, tab: "overview", screen: "one", side: "right",
    ...changes });

test("the drawer takes an arrival only on its own output, on its side, with the tab available", () => {
    assert.equal(P.drawerRoute(drawer(), "one", "top-right", false), "strip");
    // The drawer is an edge column; its side is what collides, not the end.
    assert.equal(P.drawerRoute(drawer(), "one", "bottom-right", false), "strip");
    assert.equal(P.drawerRoute(drawer(), "one", "top-left", false), "toast");
    assert.equal(P.drawerRoute(drawer(), "one", "bottom-left", false), "toast");
    assert.equal(P.drawerRoute(drawer(), "two", "top-right", false), "toast", "another output");
    assert.equal(P.drawerRoute(drawer({ open: false }), "one", "top-right", false), "toast");
    assert.equal(P.drawerRoute(drawer({ tab: "" }), "one", "top-right", false), "toast");
    assert.equal(P.drawerRoute(drawer({ screen: "" }), "one", "top-right", false), "toast");
    assert.equal(P.drawerRoute(null, "one", "top-right", false), "toast");
    // A drawer opened from the bar's left section pins to the left edge.
    assert.equal(P.drawerRoute(drawer({ side: "left" }), "one", "top-left", false), "strip");
    assert.equal(P.drawerRoute(drawer({ side: "left" }), "one", "top-right", false), "toast");
});

test("a toast's corner has a side, whichever way it is written", () => {
    assert.equal(P.toastSide("top-left"), "left");
    assert.equal(P.toastSide("bottom-right"), "right");
    assert.equal(P.toastSide(undefined), "right");
});

test("unread and pinned marks name present entries, newest first and bounded", () => {
    const entries = [{ key: "c" }, { key: "b" }, { key: "a" }];
    assert.deepEqual(P.presentKeys(entries, ["a", "gone", "c"]), ["c", "a"]);
    assert.deepEqual(P.presentKeys([], ["a"]), []);
    let keys = [];
    for (let i = 0; i < 70; i++)
        keys = P.markKey(keys, "k" + i);
    assert.equal(keys.length, 64);
    assert.equal(keys[0], "k69");
    assert.deepEqual(P.markKey(["a", "b", "c"], "b"), ["b", "a", "c"], "no repeats; a repeat moves forward");
});

test("+n more counts what each output's stack kept off, once, while that stack lasts", () => {
    const entries = [{ key: "a" }, { key: "b" }, { key: "c" }, { key: "d" }];
    const toasts = [{ key: "a", screenName: "one" }, { key: "d", screenName: "two" }];
    const rows = [{ key: "b", screenName: "one" }, { key: "b", screenName: "one" },
        { key: "c", screenName: "one" }, { key: "gone", screenName: "one" },
        { key: "a", screenName: "one" }, { key: "c", screenName: "" }];
    assert.deepEqual({ ...P.overflowCounts(rows, entries, toasts) }, { one: 2 },
        "dismissed, showing, duplicate and screenless rows do not count");
    assert.deepEqual(P.liveOverflow(rows, [{ key: "d", screenName: "two" }]), [],
        "an output whose stack emptied starts over");
    assert.equal(P.liveOverflow(rows, toasts).length, 5);
});

// ---- the service, through the real Notifs.qml functions -------------------

function service() {
    const source = read("Common/Notifs.qml");
    const queue = [];
    const context = { Helpers: H, Policy: P, Smart: S, Format: load("Format.js"), console, Date,
        NotificationUrgency: { Normal: 1, Critical: 2 }, BrandIcons: { has: () => false },
        Settings: { notifHistoryCount: 50, notifDedupeSeconds: 10, notifBurstLimit: 5,
            notifPopupGroups: 3, notifPopupPerGroup: 3, notifFullscreen: "away", notifDuration: 8,
            notifPosition: "top-right", notifHistoryHours: 24 },
        Screens: { focused: { name: "one" } }, Quickshell: { screens: [{ name: "one" }, { name: "two" }] },
        Qt: { callLater: fn => { if (!queue.includes(fn)) queue.push(fn); } },
        entries: [], toasts: [], snoozes: [], burstEvents: [], heldGroups: {}, fullscreenOutputs: [], rings: 0,
        dnd: false, quietActive: false, localSerial: 0, historyGeneration: 0,
        historyProcess: { running: false }, historyWrite: { stop() {} }, fingerprintImage: () => "",
        I18n: { tr: s => s }, queue,
        drawerState: { open: false, tab: "", screen: "", side: "right" },
        unreadKeys: [], pinnedKeys: [], missedKeys: [], arrivalKey: "", overflow: [],
        NotificationCloseReason: { Expired: 1, Dismissed: 2, CloseRequested: 3 },
        arrivalLife: { restarts: 0, restart() { this.restarts++; }, stop() {} } };
    context.root = context;
    context.groupHoldQueue = Holds.create(context.Qt.callLater, groups => { context.heldGroups = groups; });
    context.historyRetention = { stop() {}, start() {} };
    context.snoozeTimer = { stop() {}, start() {} };
    context.dndTimer = { stop() {}, start() {} };
    vm.createContext(context);
    for (const name of ["describe", "remoteSource", "publish", "updateEntry", "removeEntry", "hideToast",
        "dismiss", "invoke", "defaultAction", "secondaryActions", "canActivate", "activate", "timeoutFor",
        "send", "queueHistory", "scheduleRetention", "routeToDrawer", "unpin", "noteOverflow",
        "updateNotice", "primaryAction", "holdGroup", "handled", "inIsland", "covers",
        "stays", "place", "pile", "answer", "offerReminders", "clearAll"]) {
        const match = source.match(new RegExp("^    function " + name + "\\([^]*?^    }", "m"));
        assert.ok(match, name);
        vm.runInContext(match[0], context);
    }
    context.replaceableSignals = ["appNameChanged", "appIconChanged", "desktopEntryChanged", "hintsChanged",
        "imageChanged", "summaryChanged", "bodyChanged", "urgencyChanged", "expireTimeoutChanged", "actionsChanged"];
    const start = source.indexOf("        onNotification: notif => {") + "        onNotification: ".length;
    const end = source.indexOf("\n        }\n    }", start) + "\n        }".length;
    context.receive = vm.runInContext("(" + source.slice(start, end) + ")", context);
    return context;
}

function sender(summary, extra = {}) {
    const value = { appName: "Chat", desktopEntry: "chat", summary, body: "Message", urgency: 1, actions: [],
        hints: {}, expireTimeout: -1, resident: false, ...extra };
    for (const name of ["closed", "appNameChanged", "appIconChanged", "desktopEntryChanged", "hintsChanged",
        "imageChanged", "summaryChanged", "bodyChanged", "urgencyChanged", "expireTimeoutChanged", "actionsChanged"]) {
        const handlers = [];
        value[name] = { connect: fn => handlers.push(fn),
            disconnect: fn => { const i = handlers.indexOf(fn); if (i >= 0) handlers.splice(i, 1); },
            emit: () => handlers.slice().forEach(fn => fn()) };
    }
    value.expired = 0;
    value.expire = () => { value.expired++; value.closed.emit(); };
    value.dismissed = 0;
    value.dismiss = () => { value.dismissed++; value.closed.emit(); };
    return value;
}

test("arrivals under the open drawer skip the toast, count as unread and flash the strip", () => {
    const c = service();
    c.drawerState = drawer();
    const notif = sender("Under the drawer");
    c.receive(notif);
    assert.equal(c.toasts.length, 0, "no toast over the drawer");
    assert.equal(c.entries.length, 1, "it is kept in the list");
    assert.deepEqual(c.unreadKeys, [c.entries[0].key]);
    assert.equal(c.arrivalKey, c.entries[0].key);
    assert.equal(c.arrivalLife.restarts, 1, "the strip's five seconds start");
    assert.equal(notif.expired, 0, "the sender is not told it expired: its actions keep working");

    const critical = sender("Battery critical", { appName: "Power", desktopEntry: "power", urgency: 2 });
    c.receive(critical);
    assert.equal(c.toasts.length, 0);
    assert.equal(c.pinnedKeys[0], c.entries[0].key, "critical pins a banner");
    assert.notEqual(c.arrivalKey, c.entries[0].key, "the banner replaces the strip for it");
    assert.equal(c.unreadKeys.length, 2);

    // Nothing replays once the drawer closes; the next arrival toasts again.
    c.drawerState = drawer({ open: false, tab: "" });
    assert.equal(c.toasts.length, 0);
    c.receive(sender("After closing", { appName: "Mail", desktopEntry: "mail" }));
    assert.equal(c.toasts.length, 1);
    assert.equal(c.unreadKeys.length, 2);
});

test("policy runs first: Focus, quiet hours and bursts never reach the drawer", () => {
    const c = service();
    c.drawerState = drawer();
    c.dnd = true;
    c.receive(sender("While focused"));
    c.dnd = false;
    c.quietActive = true;
    c.receive(sender("Quiet hours", { appName: "Two", desktopEntry: "two" }));
    c.quietActive = false;
    assert.equal(c.entries.length, 2);
    assert.deepEqual(c.unreadKeys, []);
    assert.equal(c.arrivalKey, "");
    c.Settings.notifBurstLimit = 1;
    c.receive(sender("First of a burst", { appName: "Burst", desktopEntry: "burst" }));
    c.receive(sender("Second of a burst", { appName: "Burst", desktopEntry: "burst" }));
    assert.equal(c.unreadKeys.length, 1, "the burst limit holds the second back silently");
});

test("acting on a pinned card handles it; activation runs the default and dismisses", () => {
    const c = service();
    c.drawerState = drawer();
    const reply = { identifier: "reply", text: "Reply", invoked: 0, invoke() { this.invoked++; } };
    const open = { identifier: "default", text: "Open", invoked: 0, invoke() { this.invoked++; } };
    const critical = sender("Disk full", { urgency: 2, actions: [open, reply] });
    c.receive(critical);
    const entry = c.entries[0];
    assert.deepEqual(c.pinnedKeys, [entry.key]);
    c.invoke(entry, reply);
    assert.equal(reply.invoked, 1);
    assert.deepEqual(c.pinnedKeys, []);

    c.drawerState = drawer({ open: false, tab: "" });
    const mail = sender("Mail", { appName: "Mail", desktopEntry: "mail", actions: [open] });
    c.receive(mail);
    const card = c.entries[0];
    c.activate(card);
    assert.equal(open.invoked, 1, "body click runs the default action");
    assert.equal(c.entries.some(item => item.key === card.key), false, "and the card is done with");
    assert.equal(mail.dismissed, 1);

    const keep = { identifier: "default", text: "Open", invoke() {} };
    const resident = sender("Resident", { appName: "Player", desktopEntry: "player", actions: [keep], resident: true });
    c.receive(resident);
    c.activate(c.entries[0]);
    assert.equal(c.entries[0].summary, "Resident", "a resident sender asked to stay listed");
});

test("the stack's group bound counts what it pushed out for +n more", () => {
    const c = service();
    for (const app of ["One", "Two", "Three", "Four"])
        c.receive(sender(app, { appName: app, desktopEntry: app.toLowerCase() }));
    assert.equal(c.toasts.length, 3);
    assert.deepEqual({ ...P.overflowCounts(c.overflow, c.entries, c.toasts) }, { one: 1 });
});

test("only a staged update's next step takes the accent", () => {
    const c = service();
    const restart = { identifier: "default", text: "Restart now", invoke() {} };
    const later = { identifier: "later", text: "Later", invoke() {} };
    const update = { appName: "Software", live: true, webOrigin: "", actions: [restart, later] };
    assert.equal(c.primaryAction(update), restart);
    assert.equal(c.primaryAction({ ...update, actions: [{ identifier: "default", text: "" }, later] }), later,
        "an unlabelled default cannot be a button; the update's first action leads");
    assert.equal(c.primaryAction({ ...update, appName: "Chat" }), null);
    assert.equal(c.primaryAction({ ...update, webOrigin: "updates.example" }), null);
    assert.equal(c.primaryAction({ ...update, live: false }), null);
    const plan = H.actionPlan(c.secondaryActions(update), c.primaryAction(update));
    assert.deepEqual(plan.buttons.map(action => action.text), ["Restart now", "Later"]);
    assert.equal(plan.primary, 0);
});

test("an update's next step is never shown twice", () => {
    const c = service();
    const whatsNew = { identifier: "default", text: "What\u2019s New", invoke() {} };
    const named = { identifier: "whats-new", text: "What\u2019s New", invoke() {} };
    const update = { appName: "Software", live: true, webOrigin: "", actions: [whatsNew, named] };
    const plan = H.actionPlan(c.secondaryActions(update), c.primaryAction(update));
    assert.deepEqual(plan.buttons, [whatsNew]);
    assert.ok(plan.more.every(action => action.text !== whatsNew.text));
});

// ---- card anatomy rules -----------------------------------------------------

test("every labelled sender action is offered; default and close never are", () => {
    const list = [{ identifier: "default", text: "Open" }, { identifier: "one", text: "One" },
        { identifier: "two", text: "Two" }, { identifier: "three", text: "Three" },
        { identifier: "close", text: "Close" }, { identifier: "blank", text: " " }];
    assert.deepEqual(H.senderActions(list).map(action => action.identifier), ["one", "two", "three"]);
    assert.deepEqual(H.secondaryActions(list).map(action => action.identifier), ["one", "two"]);
});

// ---- the surfaces ------------------------------------------------------------

test("toasts never take keyboard focus and point at the drawer's tab", () => {
    const toasts = read("NotificationToasts.qml");
    assert.match(toasts, /WlrLayershell\.keyboardFocus:\s*WlrKeyboardFocus\.None/);
    assert.match(toasts, /keyboardEnabled:\s*false/);
    assert.match(toasts, /overflowCount:\s*Notifs\.toastOverflow\[root\.screenName\] \|\| 0/);
    assert.match(toasts, /I18n\.format\("\+%1 more", \[root\.overflowCount\]\)/);
    assert.match(toasts, /Popouts\.openPanel\("notifications", undefined, undefined, root\.screenName\)/);
    assert.doesNotMatch(toasts.slice(toasts.indexOf("id: moreChip")), /activeFocusOnTab|forceActiveFocus/);
    assert.match(toasts, /onActivated:\s*if \(!Privacy\.masking\) Notifs\.activate\(slot\.modelData\)/);
    // Expiry pauses while the pointer is on the deck (that hover is `expanded`).
    assert.match(toasts, /readonly property bool expanded:\s*expandedByUser \|\| deckHover\.hovered/);
});

test("the arrival strip never takes focus; the critical banner can be handled from the keyboard", () => {
    const arrival = read("Popovers/Drawer/DrawerArrival.qml");
    const strip = arrival.slice(arrival.indexOf("id: stripReveal"));
    const banner = arrival.slice(arrival.indexOf("id: bannerReveal"), arrival.indexOf("id: stripReveal"));
    assert.doesNotMatch(strip, /activeFocusOnTab|forceActiveFocus/);
    assert.match(strip, /onClicked:\s*root\.open\(\)/);
    assert.match(banner, /activeFocusOnTab:\s*bannerReveal\.reveal/);
    assert.match(banner, /Notifs\.dismiss\(bannerCard\.entry\)/);
    assert.match(arrival, /readonly property bool listShown:\s*currentTab === "notifications"/);
    assert.match(arrival, /Popouts\.openPanel\(name, Popouts\.island\)/,
        "opening the tab goes through the panel name, so Notifs sees it read");
    const notifs = read("Common/Notifs.qml");
    assert.match(notifs, /interval:\s*5000\s*onTriggered:\s*root\.arrivalKey = ""/);
    assert.match(notifs, /onDrawerTabChanged:[\s\S]*?unreadKeys = \[\];[\s\S]*?pinnedKeys = \[\];/);
});

test("the list's cards are dismissed one by one, and focus goes on to the next", () => {
    const centre = read("Popovers/Drawer/DrawerNotifications.qml");
    assert.match(centre, /target:\s*Theme\.px\(24\)/);
    assert.match(centre, /closeAlways:\s*true/);
    assert.match(centre, /onCloseRequested:\s*root\.dismiss\(row\)/);
    assert.match(centre, /function dismiss\(row\)[\s\S]*?Qt\.callLater\(\(\) => root\.focusCardAt\(index\)\)/,
        "focus returns to the neighbouring card after a keyboard dismiss");
    assert.match(centre, /function shownCards\(\)[\s\S]*?if \(row && row\.visible && !row\.leave\)\s*cards\.push\(row\.card\)/,
        "the neighbour is a card on show, never a folded one or one on its way out");
    assert.match(centre, /property bool fresh:\s*!older && modelData\.arrived > root\.shownAt/);
});

test("the drawer folds repeated notifications from one app; critical ones stay out", () => {
    // 2026-11-24 review: the toast stack grouped by source while the
    // drawer's history listed every card.
    const chat = (key, extra = {}) => ({ key, appName: "Chat", desktopEntry: "chat", urgency: 1, ...extra });
    const mail = key => ({ key, appName: "Mail", desktopEntry: "mail", urgency: 1 });
    const entries = [chat("c3"), mail("m1"), chat("c2", { urgency: 2 }), chat("c1"), mail("m0")];

    let result = P.historyFold(entries, {}, 2);
    assert.deepEqual(result.entries.map(entry => entry.key), ["c3", "c1", "m1", "m0", "c2"],
        "each source's run follows its newest, where its newest arrived");
    const fold = result.fold;
    assert.equal(fold.c3.lead, true);
    assert.equal(fold.c3.count, 2);
    assert.deepEqual(fold.c3.members.map(entry => entry.key), ["c3", "c1"]);
    assert.equal(fold.c1.hidden, true, "a closed group shows only its newest");
    assert.equal(fold.m0.hidden, true);
    assert.equal(fold.c2.count, 1, "a critical notification keeps its own card");
    assert.equal(fold.c2.hidden, false);
    assert.equal(fold.c2.lead, true);

    const chatKey = P.sourceKey(entries[0]);
    result = P.historyFold(entries, { [chatKey]: true }, 2);
    assert.equal(result.fold.c1.hidden, false, "an opened group shows every card");
    assert.equal(result.fold.c3.open, true);
    assert.equal(result.fold.m0.hidden, true, "other groups stay closed");
    assert.deepEqual(P.historyFold([chat("solo")], { [chatKey]: true }, 2).fold.solo,
        { source: chatKey, lead: true, count: 1, hidden: false, open: false, members: [chat("solo")] },
        "one card is never a group, open or not");
    const empty = P.historyFold([], null, 2);
    assert.deepEqual(empty.entries, []);
    assert.deepEqual(Object.keys(empty.fold), []);

    // The tab: the models hold entries (so cards survive a refold), a closed
    // group's card carries the count and opens on activation, and its ×
    // clears the group.
    const centre = read("Popovers/Drawer/DrawerNotifications.qml");
    assert.match(centre, /recentFold: NotifPolicy\.historyFold\(recent, openGroups,\s*NotificationUrgency\.Critical\)/);
    assert.match(centre, /earlierFold: NotifPolicy\.historyFold\(earlier, openGroups,\s*NotificationUrgency\.Critical\)/);
    assert.match(centre, /onRecentFoldChanged: recentRows = follow\(recentRows, recentFold\)[\s\S]*?values: root\.recentRows/);
    assert.match(centre, /onEarlierFoldChanged: earlierRows = follow\(earlierRows, earlierFold\)[\s\S]*?values: root\.earlierRows/);
    assert.match(centre, /visible: !fold\.hidden/);
    assert.match(centre, /groupCount: row\.folded \? row\.fold\.count : 1/);
    assert.match(centre, /onActivated: \{\s*if \(row\.folded\)\s*root\.toggleGroup\(row\.fold\.source, null\);\s*else\s*Notifs\.activate\(rowCard\.entry\);/);
    assert.match(centre, /const members = \(row\.folded \? row\.fold\.members : \[row\.modelData\]\)\.slice\(\);/);
    assert.match(centre, /NotifButton \{[\s\S]{0,320}?text: I18n\.tr\("Show less"\)[\s\S]{0,80}?root\.toggleGroup\(row\.fold\.source, rowCard\)/,
        "an open group closes from its header, with focus back on its card");
    const card = read("Common/NotifCard.qml");
    assert.match(card, /I18n\.format\("Dismiss %1 notifications from %2"/, "the group's × says it clears them all");
});

// ---- the welcome guide -------------------------------------------------------

test("the full-screen guide sends ordinary toasts on its output to the centre", () => {
    const guide = { shown: true, screen: "one" };
    assert.equal(P.guideRoute(guide, "one", false), "centre");
    assert.equal(P.guideRoute(guide, "one", true), "toast", "a critical one still shows");
    assert.equal(P.guideRoute(guide, "two", false), "toast", "other outputs keep their toasts");
    assert.equal(P.guideRoute({ shown: false, screen: "one" }, "one", false), "toast",
        "a guide stepped aside covers nothing");
    assert.equal(P.guideRoute({ shown: true, screen: "" }, "", false), "toast");
    assert.equal(P.guideRoute(null, "one", false), "toast");
    // The drawer rule is untouched by it.
    assert.equal(P.drawerRoute(drawer(), "one", "top-right", false), "strip");
});

test("the toast overlay applies the guide rule and draws an edge over dark windows", () => {
    const toasts = read("NotificationToasts.qml");
    assert.match(toasts, /shown: Welcome\.open && !Welcome\.aside,\s*screen: Welcome\.screenName/);
    assert.match(toasts, /NotifPolicy\.guideRoute\(toasts\.guide, entry\.screenName, Notifs\.stays\(entry\)\) === "centre"/);
    // Never drawn, then retired into history with an unread mark.
    assert.match(toasts, /entry\.screenName === root\.modelData\.screen\.name\s*&& !toasts\.underGuide\(entry\)/);
    assert.match(toasts, /Notifs\.hideToast\(entry, false\);\s*Notifs\.unreadKeys = NotifPolicy\.markKey\(Notifs\.unreadKeys, entry\.key\);/);
    assert.match(toasts, /readonly property int edgeInset: root\.guideCovers \? root\.guideInset\s*: root\.barSameEdge \? Theme\.barTopMargin \+ Theme\.barHeight : 0/);
    assert.match(toasts, /start: root\.edgeInset \+ root\.listPad,/);
    // The surface reaches over a bar on its edge, and its list stays clear.
    assert.match(toasts, /margins\.top: root\.onTop \? root\.band\.start - root\.listPad - root\.headroom : 0/);
    assert.match(toasts, /margins\.bottom: !root\.onTop \? root\.band\.start - root\.listPad - root\.headroom : 0/);
    assert.match(toasts, /anchors\.topMargin: root\.listPad \+ root\.headroom/);
    assert.match(toasts, /anchors\.bottomMargin: root\.listPad \+ root\.headroom/);
    assert.match(toasts, /NotifPolicy\.guideInset\([\s\S]*?Guide\.Kiosk\.zoom, root\.onTop\)/);
    // A hairline at least, and the person's panel border when they set one.
    assert.match(toasts, /border\.width: Math\.max\(1, Theme\.surfaceBorderWidth\)/);
    assert.match(toasts, /Theme\.surfaceBorderWidth > 0 \? Theme\.surfaceBorderColor : Theme\.stroke/);
});

// ---- reminders -------------------------------------------------------

// Reminders.qml sends one whose time has come; it stays until it is answered.
function remind(c, id = "r1", summary = "Call the garage") {
    c.answers = c.answers || [];
    c.reminderAnswered = (which, minutes) => c.answers.push([which, minutes]);
    return c.send({ appName: "Reminder", summary, reminder: id });
}

test("nothing silences a reminder and nothing pushes it out", () => {
    const c = service();
    c.dnd = true;
    c.quietActive = true;
    c.Settings.notifBurstLimit = 0;
    const key = remind(c);
    assert.deepEqual([...c.toasts].map(item => item.key), [key], "Focus is for other people");
    assert.equal(c.toasts[0].screenName, "one");
    c.dnd = c.quietActive = false;
    c.Settings.notifBurstLimit = 5;
    c.Settings.notifPopupGroups = 1;
    for (const app of ["a", "b", "c"])
        c.receive(sender(app, { appName: app, desktopEntry: app }));
    assert.ok(c.toasts.some(item => item.key === key), "the bound on groups leaves it alone");
    c.Settings.notifHistoryCount = 2;
    c.receive(sender("d", { appName: "d", desktopEntry: "d" }));
    assert.ok(c.entries.some(item => item.key === key), "and so does the length of the history");
    c.clearAll();
    assert.deepEqual([...c.entries].map(item => item.key), [key], "Clear all is for messages");
    assert.deepEqual([...c.toasts].map(item => item.key), [key]);
});

test("Done and Snooze are the only ways out, and each says which", () => {
    const c = service();
    remind(c);
    const [done, later] = c.secondaryActions(c.toasts[0]);
    assert.deepEqual([done.kind, later.kind, later.minutes], ["reminder-done", "reminder-later", 10]);
    const plan = H.actionPlan(c.secondaryActions(c.toasts[0]), c.primaryAction(c.toasts[0]));
    assert.deepEqual([...plan.buttons].map(item => item.text), ["Done", "Snooze 10 minutes"]);
    assert.deepEqual([...plan.more].map(item => item.minutes), [30, 60]);
    c.invoke(c.toasts[0], later);
    assert.deepEqual(c.answers, [["r1", 10]]);
    assert.deepEqual([c.toasts.length, c.entries.length], [0, 0], "it isn't history");
    remind(c, "r2");
    c.invoke(c.toasts[0], done);
    remind(c, "r3");
    c.dismiss(c.toasts[0]);
    assert.deepEqual(c.answers, [["r1", 10], ["r2", 0], ["r3", 0]]);
});

test("two reminders are two cards, even with the same words", () => {
    const c = service();
    remind(c, "r1", "Tea");
    remind(c, "r2", "Tea");
    assert.equal(c.toasts.length, 2);
    assert.notEqual(c.toasts[0].sourceKey, c.toasts[1].sourceKey);
});

test("a reminder comes back after a full screen and after the panel over it", () => {
    const c = service();
    c.Settings.notifFullscreen = "away";
    c.fullscreenOutputs = c.Quickshell.screens.map(screen => screen.name);
    const key = remind(c);
    assert.equal(c.toasts.length, 0);
    c.fullscreenOutputs = [];
    c.offerReminders();
    assert.deepEqual([...c.toasts].map(item => item.key), [key]);
    c.toasts = [];
    c.drawerState = drawer();
    c.offerReminders();
    assert.equal(c.toasts.length, 0, "not over the open panel");
    assert.deepEqual([...c.unreadKeys], [], "nor a second time in it");
    c.drawerState = drawer({ open: false, tab: "" });
    c.offerReminders();
    assert.deepEqual([...c.toasts].map(item => item.key), [key]);
    c.offerReminders();
    assert.equal(c.toasts.length, 1);
});

// ---- the assistant panel ---------------------------------------------

// A 1920×1080 output "one"; the toast surface top-right, 414 wide, its list
// starting 58 px down (a 46 px bar and 12 of padding) and allowed to run to
// 1060; 20 px of padding and shadow room around the list.
const column = (over = {}) => Object.assign({ screen: "one", left: 1506, right: 1920, start: 58, end: 1060,
    height: 1080, atTop: true }, over);
const him = (area, over = {}) => Object.assign({ shown: true, screen: "one", area }, over);
const clear = (assistant, over) => P.assistantClearance(assistant, column(over), 20, 120);

test("toasts keep off the assistant panel on its output", () => {
    const corner = { x: 1790, y: 64, width: 100, height: 100 };   // his default top-right place
    const middle = { x: 1790, y: 500, width: 100, height: 100 };
    const rows = [
        // what, assistant, column changes, band
        ["no assistant", null, {}, { start: 58, end: 1060 }],
        ["hidden", him(corner, { shown: false }), {}, { start: 58, end: 1060 }],
        ["no place yet", him(null), {}, { start: 58, end: 1060 }],
        ["on another output", him(corner, { screen: "two" }), {}, { start: 58, end: 1060 }],
        ["toasts on the left", him(corner), { left: 0, right: 414 }, { start: 58, end: 1060 }],
        // In the corner: no room above him, so the stack starts below him.
        ["in the toasts' corner", him(corner), {}, { start: 184, end: 1060 }],
        // Faded he is still there and back in seconds: nothing moves.
        ["faded", him(corner, { faded: true }), {}, { start: 184, end: 1060 }],
        // Further down: the stack stays at the top and ends above him.
        ["lower down the column", him(middle), {}, { start: 58, end: 480 }],
        // Tucked behind the right edge, his strip at x 1880: the same rule.
        ["tucked right, near the top", him({ x: 1880, y: 70, width: 40, height: 122 }), {}, { start: 212, end: 1060 }],
        ["tucked right, lower", him({ x: 1880, y: 700, width: 40, height: 122 }), {}, { start: 58, end: 680 }],
        ["tucked left", him({ x: 0, y: 70, width: 40, height: 122 }), {}, { start: 58, end: 1060 }],
        // Below the stack's whole band, or just left of the surface.
        ["beside the surface", him({ x: 1400, y: 64, width: 100, height: 100 }), {}, { start: 58, end: 1060 }],
        // Bottom corners measure from the bottom edge.
        ["bottom corner", him({ x: 1790, y: 956, width: 100, height: 100 }),
            { atTop: false, start: 12, end: 1060 }, { start: 144, end: 1060 }],
        ["bottom stack, him near the top", him(corner), { atTop: false, start: 12, end: 1060 },
            { start: 12, end: 896 }],
        // No room for a card on either side of him: a readable toast wins.
        ["no room either side", him({ x: 1790, y: 100, width: 100, height: 900 }), {}, { start: 58, end: 1060 }],
    ];
    for (const [what, assistant, over, band] of rows)
        assert.deepEqual(clear(assistant, over), band, what);
});

test("the toast surface takes its band from the assistant rule", () => {
    const toasts = read("NotificationToasts.qml");
    assert.match(toasts, /shown: Assistant\.present && Assistant\.panelArea !== null,\s*screen: Assistant\.screenName,\s*area: Assistant\.panelArea/);
    assert.match(toasts, /NotifPolicy\.assistantClearance\(toasts\.assistant, \{[\s\S]*?\}, root\.listPad \+ root\.shadowRoom, Theme\.scaled\(NotifPolicy\.ASSISTANT_MIN_ROOM\)\)/);
    assert.match(toasts, /left: root\.onLeft \? 0 : root\.outputWidth - root\.implicitWidth,\s*right: root\.onLeft \? root\.implicitWidth : root\.outputWidth,/);
    assert.match(toasts, /band\.end - band\.start \+ listPad \* 2 \+ shadowRoom\)/, "the surface ends where the band does");
    const window = read("AssistantWindow.qml");
    assert.ok(window.includes('property: "panelArea"'));
    assert.ok(window.includes('root.visible ? Qt.rect(dock.x, dock.y, dock.width, dock.height) : null'));
});

test("notification close and group buttons answer to a 32 px target", () => {
    const card = read("Common/NotifCard.qml");
    const button = read("Common/NotifButton.qml");
    assert.match(card, /readonly property real hitInset: Math\.min\(0,\s*\(target - Theme\.inlineActionHeight\) \/ 2\)/);
    for (const id of ["closeMouse", "disclosureMouse"])
        assert.match(card, new RegExp(`id: ${id}\\s*anchors\\.fill: parent\\s*anchors\\.leftMargin:[^\\n]*\\s*anchors\\.rightMargin:[^\\n]*\\s*anchors\\.topMargin: trailing\\.hitInset\\s*anchors\\.bottomMargin: trailing\\.hitInset`), id);
    assert.match(button, /hitInsetY: Math\.min\(0, \(height - Theme\.inlineActionHeight\) \/ 2\)/);
    // The monogram well is the shared coloured tile.
    assert.match(read("Common/NotifIcon.qml"), /Monogram\.tile\(entry\.displayAppName \|\| entry\.appName \|\| "", Theme\.dark\)/);
});
