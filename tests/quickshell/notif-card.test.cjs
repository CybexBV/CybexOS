const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir } = require("./shell.cjs");

// The toast overlay and the notification centre drew the same card anatomy
// twice, ~180 lines each, and the copies had drifted. Common/NotifCard.qml is
// now the only one: what it says and how is decided there, and a caller gives
// it only its surface, its padding and what it is allowed to show.

const CARD = path.join("Common", "NotifCard.qml");
const CENTRE = path.join("Popovers", "Drawer", "DrawerNotifications.qml");
const TOASTS = "NotificationToasts.qml";

function read(rel) {
    return fs.readFileSync(path.join(shellDir, rel), "utf8");
}

test("web notification icons resolve locally without sender-triggered lookup processes or network fetches", () => {
    const icon = read(path.join("Common", "NotifIcon.qml"));
    const notifs = read(path.join("Common", "Notifs.qml"));

    assert.doesNotMatch(icon, /Process|execDetached|XMLHttpRequest|https?:/);
    assert.match(notifs, /Smart\.localImageUrl\(value\)/);
    assert.match(icon, /status === Image\.Error[\s\S]*?root\.primaryFailed = true/,
        "an expired Chromium image-path must fall through to the monogram");
    assert.match(icon, /source: brand\.available \|\| root\.primaryFailed \? "" : root\.primarySource/);
    const webBranch = notifs.match(/if \(entry\.webOrigin\) \{([\s\S]*?)\n        \}/);
    assert.ok(webBranch, "Notifs.iconSource must have an explicit web-origin branch");
    assert.match(webBranch[1], /entry\.image/);
    assert.doesNotMatch(webBranch[1], /entry\.appIcon/,
        "a known web origin must never fall back to the browser's product logo");
});

test("both surfaces draw the one card, in the one shell face", () => {
    for (const rel of [TOASTS, CENTRE]) {
        assert.match(read(rel), /\bNotifCard \{/, rel);
        assert.doesNotMatch(read(rel), /displaySummary|displayBody/, `${rel} leaves the words to the card`);
    }
    const card = read(CARD);
    assert.doesNotMatch(card, /font\.family: (?!Theme\.fontMenu)/, "never the mono face");
    assert.doesNotMatch(card, /font\.pixelSize: (?!Theme\.typography\.)/, "sizes are the shell's own");
});

test("a card keeps its size under the pointer; More shows the whole text and every action", () => {
    const card = read(CARD);
    // What the pointer changes is what it covers: the time makes way.
    const uses = [...card.matchAll(/card\.(?:lit|hovered)\b/g)].map(match =>
        card.slice(card.lastIndexOf("\n", match.index) + 1, card.indexOf("\n", match.index)).trim());
    assert.deepEqual([...new Set(uses)].sort(), ["enabled: card.lit", "opacity: card.lit ? 0 : 1", "opacity: card.lit ? 1 : 0"]);
    assert.equal((card.match(/elide: card\.moreOpen \? Text\.ElideNone : Text\.ElideRight/g) || []).length, 2,
        "the title and the text both stop eliding");
    assert.match(card, /maximumLineCount: card\.moreOpen \? 2147483647 : Helpers\.TITLE_LINES/);
    assert.match(card, /maximumLineCount: card\.moreOpen \? 2147483647 : Math\.max\(1, card\.lines\)/,
        "the body line preference is only a collapsed-state limit");
    assert.match(card, /lines: Helpers\.bodyLineLimit\(bodyLines, actions\.hasButtons\)/,
        "a card with buttons gives a body line back (NotifHelpers.bodyLineLimit)");
    assert.match(card, /hasMore: moreOpen \|\| textTruncated \|\| actions\.shownMore\.length > 0/);
    assert.match(card, /moreOpen: card\.moreOpen/);
    assert.match(card, /onEntryKeyChanged: moreOpen = false/, "another message starts closed");
});

test("a verification code is the content, and only the toast shows a picture across the card", () => {
    const card = read(CARD);
    assert.match(card, /!entry\.restored && groupCount === 1 && \(entry\.codes \|\| \[\]\)\.length > 0/);
    assert.match(card, /visible: text !== "" && \(card\.moreOpen \|\| card\.lines > 0 && card\.code === ""\)/);
    assert.match(card, /property bool pictures: false/);
    assert.match(read(TOASTS), /pictures: true/);
    assert.doesNotMatch(read(CENTRE), /pictures:/);
    assert.match(card, /onFailed: card\.pictureFailed = true/, "a picture that is gone gives way to the icon");
});
