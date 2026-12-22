// How a toast leaves (NotificationToasts.qml): into the bell when its time was
// up, aside when it is dismissed.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir } = require("./shell.cjs");

const read = relative => fs.readFileSync(path.join(shellDir, relative), "utf8");
const toasts = read("NotificationToasts.qml");
const body = toasts.match(/function wayOut\(deck: var\): var \{([^]*?)\n {12}\}/)[1];

// A 380 by 80 card at the top right of a 1280 by 800 screen, its bar 38 high.
function wayOut(deck = {}, root = {}, bell = 1100, reducedMotion = false) {
    const surface = { screenName: "DP-1", onTop: true, onLeft: false, outputWidth: 1280, width: 406, height: 150,
        headroom: 38, listPad: 12, band: { start: 50 }, ...root };
    const card = { x: 0, y: 0, width: 380, height: 80, kept: true, push: 1,
        mapToItem: (_, x, y) => ({ x: 16 + x, y: 50 + y }), ...deck };
    return new Function("deck", "root", "Theme", "Notifs", body)(card, surface,
        { reducedMotion, leaveTravel: 44, brief: 140, quick: 90, calm: 320, barTopMargin: 0, barHeight: 38 },
        { bellOn: () => bell });
}

test("a toast whose time is up goes to the middle of the bell", () => {
    const way = wayOut();
    // Its own middle is at 1280 - 406 + 16 + 190 = 1080 from the left and 90 down.
    assert.deepEqual(way, { x: 20, y: -71, scale: 0.08, length: 320, fade: 90, flies: true });
    // A bar at the bottom: the bell is as far below.
    const below = wayOut({ mapToItem: (_, x, y) => ({ x: 16 + x, y: 20 + y }) }, { onTop: false });
    assert.equal(20 + 40 + below.y, 150 - 19);
});

test("it goes aside when it is dismissed, or when no bell is in reach", () => {
    const aside = { x: 44, y: 0, scale: 1, length: 140, fade: 140, flies: false };
    assert.deepEqual(wayOut({ kept: false }), aside);
    assert.deepEqual(wayOut({ kept: false, push: -1 }), { ...aside, x: -44 }, "the way it was pushed");
    assert.deepEqual(wayOut({}, {}, -1), aside, "no bell in view");
    assert.deepEqual(wayOut({}, {}, 300), aside, "a bell at the other end of the bar");
    assert.deepEqual(wayOut({}, { headroom: 0 }), aside, "a bar on the other edge");
    assert.deepEqual(wayOut({}, {}, 1100, true), { ...aside, x: 0 }, "Reduce motion only fades it");
});

test("a leaving toast keeps what it showed, takes no click and starts nothing", () => {
    assert.match(toasts, /onLiveGroupChanged: if \(liveGroup\) lastGroup = liveGroup/);
    assert.match(toasts, /readonly property bool leaving: liveGroup === null\s+enabled: !leaving/);
    assert.match(toasts, /running: !slot\.critical && !deck\.leaving/);
    assert.match(toasts, /deck\.kept = true;\s+Notifs\.hideToast\(slot\.modelData, true\);/);
    assert.match(toasts, /mask: Region \{\s+item: toastList\.contentItem/, "the strip over the bar takes no click");
    const bell = read("Bar/Modules/Notifications.qml"), notifs = read("Common/Notifs.qml");
    assert.match(bell, /Component\.onDestruction: if \(bellOf !== ""\) Notifs\.setBell\(bellOf, null, root\.host\)/);
    assert.match(notifs, /\|\| bell\.bar\.hidden\)\s+return -1;/);
});
