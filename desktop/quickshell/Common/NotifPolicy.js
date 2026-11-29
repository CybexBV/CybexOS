// Bounded, deterministic notification admission shared by QML and Node tests.
function sourceKey(row) {
    // webSourceIdentity is canonicalized by the admission/restore boundary.
    // Legacy hostname-only history never acquires an invented HTTP(S) origin.
    if (row.webOrigin) {
        var identity = typeof row.webSourceIdentity === "string" && row.webSourceIdentity.length <= 320
            ? row.webSourceIdentity : "";
        return "web:" + (identity || "unqualified:" + String(row.webOrigin).slice(0, 253).toLowerCase());
    }
    // Keep punctuation and case: lossy slugs alias unrelated native senders.
    return "app:" + JSON.stringify([row.desktopEntry || "", row.appName || "Notification"]);
}

function isQsImage(source) {
    return typeof source === "string" && source.length <= 64
        && /^image:\/\/qsimage\/[0-9]{1,20}\/[0-9]{1,20}$/.test(source)
        && !/[\r\n]/.test(source);
}

function imageIdentity(source, fingerprint) {
    // Quickshell allocates a different provider handle for each notification,
    // even when the attached pixels match. Never equate unresolved handles.
    if (String(source || "").indexOf("image://qsimage") === 0) {
        return isQsImage(source) && typeof fingerprint === "string" && fingerprint.length === 71
            && /^sha256:[0-9a-f]{64}$/.test(fingerprint) ? "pixels:" + fingerprint : null;
    }
    return "uri:" + (source || "");
}

function signature(row) {
    // null marks action data that cannot be compared in full within bounds.
    // Keep its source identity intact for grouping, snoozes and burst limits.
    if (row.actionSignature === null) return null;
    var image = imageIdentity(row.image, row.imageFingerprint);
    var icon = imageIdentity(row.appIcon, row.appIconFingerprint);
    if (image === null || icon === null) return null;
    // Compare full bounded content, not a hash or title alone. Action changes
    // are semantically different; progress is never an occurrence.
    return JSON.stringify([sourceKey(row), row.summary, row.body, row.urgency,
        icon, image, row.actionSignature || ""]);
}

function duplicate(entries, row, now, seconds) {
    if (!(seconds > 0) || row.progress || row.oversized)
        return null;
    var sig = signature(row);
    if (sig === null) return null;
    for (var i = 0; i < entries.length; i++) {
        var old = entries[i];
        // Window anchored to the first occurrence: a flood cannot extend it.
        if (!old.restored && !old.progress && !old.oversized && now >= old.arrived
                && now - old.arrived <= seconds * 1000 && signature(old) === sig)
            return old;
    }
    return null;
}

function activeSnoozes(snoozes, now) {
    return snoozes.filter(function(item) { return item.until > now; }).slice(0, 64);
}

function quietReason(dnd, quiet, snoozes, key, now) {
    if (dnd) return "dnd";
    if (quiet) return "quiet";
    return activeSnoozes(snoozes, now).some(function(item) { return item.key === key; })
        ? "snoozed" : "";
}

function burst(events, key, now, limit) {
    var recent = events.filter(function(item) { return now >= item.at && now - item.at < 10000; });
    var allowed = recent.filter(function(item) { return item.key === key; }).length < limit;
    if (allowed) recent.push({ key: key, at: now });
    // Limits total bookkeeping even with many hostile source identities.
    return { allowed: allowed && recent.length <= 256, events: recent.slice(-256) };
}

function groups(entries) {
    var map = Object.create(null), result = [];
    for (var i = 0; i < entries.length; i++) {
        var row = entries[i], key = row.sourceKey || sourceKey(row);
        if (!map[key]) {
            map[key] = { key: key, app: row.displayAppName, items: [] };
            result.push(map[key]);
        }
        map[key].items.push(row);
    }
    return result;
}

// The drawer's history folds repeated notifications from one source into one
// row (2026-11-24 review), as the stack and the notification centre group
// them. Entries arrive newest first. Each source's notifications follow its
// newest, so an opened group reads as one block, and a source sits where its
// newest arrived. A critical notification never folds away: it keeps its own
// card where it fell. `open` maps source keys to true for opened groups.
// Returns the entries in that order and, by entry key, what each card shows:
// { source, lead, count, hidden, open, members } (members on the lead only).
function historyFold(entries, open, criticalUrgency) {
    var order = [], bySource = Object.create(null);
    for (var i = 0; i < entries.length; i++) {
        var row = entries[i];
        if (row.urgency === criticalUrgency) {
            order.push({ source: "", items: [row] });
            continue;
        }
        var key = row.sourceKey || sourceKey(row);
        if (!bySource[key]) {
            bySource[key] = { source: key, items: [] };
            order.push(bySource[key]);
        }
        bySource[key].items.push(row);
    }
    var list = [], fold = Object.create(null);
    for (var j = 0; j < order.length; j++) {
        var group = order[j], count = group.items.length;
        var opened = count > 1 && !!open && open[group.source] === true;
        for (var k = 0; k < count; k++) {
            list.push(group.items[k]);
            fold[group.items[k].key] = { source: group.source, lead: k === 0, count: count,
                hidden: k > 0 && !opened, open: opened, members: k === 0 ? group.items : null };
        }
    }
    return { entries: list, fold: fold };
}

function popupPlan(toasts, row, groupLimit, perGroup) {
    var current = toasts.filter(function(item) { return item.key !== row.key; });
    var list = [row].concat(current), bySource = Object.create(null), accepted = [];
    var order = [];
    for (var i = 0; i < list.length; i++) {
        var item = list[i], key = item.sourceKey;
        if (!bySource[key]) {
            if (order.length >= groupLimit) continue;
            order.push(key);
            bySource[key] = 0;
        }
        if (bySource[key] >= perGroup) continue;
        bySource[key]++;
        accepted.push(item);
    }
    return accepted;
}

function targetScreen(focused, screens, fullscreen, policy) {
    var names = screens.map(function(screen) { return screen.name; });
    var name = names.indexOf(focused) >= 0 ? focused : (names[0] || "");
    if (policy === "show" || fullscreen.indexOf(name) < 0) return name;
    return names.find(function(candidate) { return fullscreen.indexOf(candidate) < 0; }) || "";
}

// ---- the drawer collision rule (2026-11) ------------------------------------
// A toast drawn over the open Control Center hides the drawer it lands on. So
// while the drawer is open on the output a toast would use, on the side of
// the screen its corner is on, and it can show the Notifications tab, a new
// arrival goes to the drawer instead: a persistent unread count on the tab
// and a short strip under the tabs, or a pinned banner when it is critical.
// The drawer is an edge column that can run the output's full height, so
// only the side matters, not whether the toasts sit at its top or bottom.
// Admission policy (Focus, quiet hours, snoozes, bursts, fullscreen) runs
// before this; nothing it held back is replayed when the drawer closes.
//
// `drawer` is { open, tab, screen, side, tabEnabled }: whether a drawer tab is
// presented, which one, its output name, the screen edge it is pinned to
// ("left"/"right") and whether the person keeps the Notifications tab in the
// strip (Settings.drawerTabs).

function toastSide(position) {
    return String(position || "").indexOf("left") !== -1 ? "left" : "right";
}

function notificationsTabEnabled(tabs) {
    var list = (Array.isArray(tabs) || tabs instanceof Array) ? tabs : [];
    return list.some(function(tab) { return !!tab && tab.id === "notifications" && tab.on === true; });
}

function drawerCovers(drawer, screen, position) {
    if (!drawer || !drawer.open || !drawer.tab || !drawer.screen || drawer.screen !== screen)
        return false;
    if (toastSide(position) !== (drawer.side === "left" ? "left" : "right"))
        return false;
    // A tab switched off in settings still presents when opened by name, and
    // then it is the list itself.
    return drawer.tab === "notifications" || drawer.tabEnabled === true;
}

// Where an admitted arrival is shown: "toast", or in the covering drawer as
// "list" (the Notifications tab is showing: it lands at the top of the list),
// "banner" (critical: pinned under the tabs until handled) or "strip".
function drawerRoute(drawer, screen, position, critical) {
    if (!drawerCovers(drawer, screen, position))
        return "toast";
    if (drawer.tab === "notifications")
        return "list";
    return critical ? "banner" : "strip";
}

// ---- the welcome guide (2026-11) ---------------------------------------------
// The full-screen guide (WelcomeWindow) keeps Offline, the language and its
// close button in a top bar exactly where toasts appear, and Back/Continue
// in a footer at the bottom. While it covers an output, an ordinary toast
// there goes quietly to the notification centre (history, and the drawer
// tab's unread count) instead; a critical one still shows, clear of both.
// This sits beside the drawer rule above and changes nothing in it.
//
// `guide` is { shown, screen }: whether the guide is up (not stepped aside)
// and the name of the output it covers.

function guideCovers(guide, screen) {
    return !!guide && guide.shown === true && typeof guide.screen === "string"
        && guide.screen !== "" && guide.screen === screen;
}

// "centre" (history only) or "toast".
function guideRoute(guide, screen, critical) {
    return guideCovers(guide, screen) && !critical ? "centre" : "toast";
}

// The guide centres its 1280×800 design canvas, zoomed by Kiosk.zoom; its
// top bar is the canvas's first 72 design pixels and its footer the last 88
// (Welcome/KioskTopBar.qml, Welcome/KioskFooter.qml). How far a toast stack
// on the top or bottom edge moves in to clear them, in logical pixels.
var GUIDE_CANVAS_HEIGHT = 800;
var GUIDE_HEADER_HEIGHT = 72;
var GUIDE_FOOTER_HEIGHT = 88;

function guideInset(screenHeight, zoom, atTop) {
    var scale = Number(zoom) > 0 ? Number(zoom) : 1;
    var height = Math.max(0, Number(screenHeight) || 0);
    var margin = Math.max(0, Math.round((height - GUIDE_CANVAS_HEIGHT * scale) / 2));
    return Math.ceil(margin + (atTop ? GUIDE_HEADER_HEIGHT : GUIDE_FOOTER_HEIGHT) * scale);
}

// ---- the assistant (2026-11) -------------------------------------------------
// The assistant's character rests in the top-right corner by default, where
// the toasts appear, and both are overlay surfaces: a toast drew over him and
// took the clicks meant for him while it showed. So on his output the toast
// surface keeps off the rectangle he takes the pointer in, where he rests,
// tucked or not (Assistant.restingArea). With at least `minRoom` before him
// the stack stays at its edge and ends short of him; a longer stack scrolls,
// as one taller than the screen does. Otherwise it starts past him, given
// that much room there; with room on neither side it stays where it was, as
// a toast that cannot be read is worse. Fading changes nothing: he is back
// within seconds, and a stack that jumped each time would be worse. A drag
// moves the stack once he lands. This sits beside the drawer and guide rules.
//
// `assistant` is { shown, screen, area }: whether he is out, his output's
// name, and his rectangle { x, y, width, height } in output coordinates.
// `column` is { screen, left, right, start, end, height, atTop }: the toast
// surface's output and horizontal extent, the band its list may use as
// distances from the edge it is anchored to (`atTop`: the top edge, else
// the bottom), and the output's height. `gap` is what the surface adds past
// the list (padding and shadow room), so the surface itself stays off him.
// Returns the band { start, end } the list uses.
var ASSISTANT_MIN_ROOM = 120;

function assistantClearance(assistant, column, gap, minRoom) {
    var band = { start: column.start, end: column.end };
    var area = assistant && assistant.shown === true ? assistant.area : null;
    if (!area || !column.screen || assistant.screen !== column.screen || !(area.width > 0) || !(area.height > 0))
        return band;
    if (area.x >= column.right || area.x + area.width <= column.left)
        return band;
    var g = Math.max(0, Number(gap) || 0);
    var least = typeof minRoom === "number" ? minRoom : ASSISTANT_MIN_ROOM;
    var near = column.atTop ? area.y : column.height - (area.y + area.height);
    var far = column.atTop ? area.y + area.height : column.height - area.y;
    if (far + g <= band.start || near - g >= band.end)
        return band;
    if (near - g - band.start >= least)
        return { start: band.start, end: Math.round(near - g) };
    if (band.end - (far + g) >= least)
        return { start: Math.round(far + g), end: band.end };
    return band;
}

// Keys still present in `entries`, in entry order. Unread and pinned marks
// name entries by key; a dismissed or evicted entry drops out on its own.
function presentKeys(entries, keys) {
    var wanted = Object.create(null), result = [];
    for (var i = 0; i < keys.length; i++)
        wanted[keys[i]] = true;
    for (var j = 0; j < entries.length; j++) {
        if (wanted[entries[j].key])
            result.push(entries[j].key);
    }
    return result;
}

// Remember up to 64 keys, newest first, without repeats.
function markKey(keys, key) {
    return [key].concat(keys.filter(function(item) { return item !== key; })).slice(0, 64);
}

// The stack's "+n more" count per output: notifications the group bounds,
// a burst or a held deck kept off that output's stack, still in history and
// not showing. Rows are { key, screenName }.
function overflowCounts(rows, entries, toasts) {
    var kept = Object.create(null), shown = Object.create(null), seen = Object.create(null);
    var counts = Object.create(null);
    for (var i = 0; i < entries.length; i++)
        kept[entries[i].key] = true;
    for (var j = 0; j < toasts.length; j++)
        shown[toasts[j].key] = true;
    for (var k = 0; k < rows.length; k++) {
        var row = rows[k], id = row.screenName + "\u0000" + row.key;
        if (!row.screenName || !kept[row.key] || shown[row.key] || seen[id])
            continue;
        seen[id] = true;
        counts[row.screenName] = (counts[row.screenName] || 0) + 1;
    }
    return counts;
}

// An output's count starts over once its stack has emptied.
function liveOverflow(rows, toasts) {
    var live = Object.create(null);
    for (var i = 0; i < toasts.length; i++)
        live[toasts[i].screenName] = true;
    return rows.filter(function(row) { return !!live[row.screenName]; }).slice(-256);
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { sourceKey: sourceKey, isQsImage: isQsImage, imageIdentity: imageIdentity,
        signature: signature, duplicate: duplicate,
        activeSnoozes: activeSnoozes, quietReason: quietReason, burst: burst,
        groups: groups, historyFold: historyFold, popupPlan: popupPlan, targetScreen: targetScreen,
        toastSide: toastSide, notificationsTabEnabled: notificationsTabEnabled,
        drawerCovers: drawerCovers, drawerRoute: drawerRoute,
        guideCovers: guideCovers, guideRoute: guideRoute, guideInset: guideInset,
        ASSISTANT_MIN_ROOM: ASSISTANT_MIN_ROOM, assistantClearance: assistantClearance,
        presentKeys: presentKeys, markKey: markKey,
        overflowCounts: overflowCounts, liveOverflow: liveOverflow };
