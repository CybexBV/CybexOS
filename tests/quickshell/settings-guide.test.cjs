// Show in Settings: the ring Settings' guide draws around a row
// (Common/SettingsGuide.js), and how the pieces around it are wired: Ask
// Cybex's settings_show tool, the guide's state in Settings and the ring
// that marks the row.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { load, shellDir } = require("./shell.cjs");

const G = load("SettingsGuide.js");
const read = name => fs.readFileSync(path.join(shellDir, name), "utf8");

test("the ring stands just clear of the row on every side", () => {
    const row = { x: 120, y: 200, width: 640, height: 44 };
    const viewport = { x: 100, y: 60, width: 700, height: 500 };
    const ring = G.ring(row, viewport, 4, 44);
    assert.deepEqual([ring.x, ring.y, ring.width, ring.height], [116, 196, 648, 52]);
    assert.equal(ring.inView, true);
});

test("a row is in view while its control line is, however tall its hint", () => {
    const viewport = { x: 0, y: 100, width: 600, height: 400 };
    // A tall row whose first line is just inside the top edge: in view.
    assert.equal(G.ring({ x: 0, y: 80, width: 600, height: 120 }, viewport, 4, 44).inView, true);
    // Its first line above the top edge, the rest still showing: out of view.
    assert.equal(G.ring({ x: 0, y: 40, width: 600, height: 120 }, viewport, 4, 44).inView, false);
    // Below the bottom edge.
    assert.equal(G.ring({ x: 0, y: 490, width: 600, height: 44 }, viewport, 4, 44).inView, false);
    // A destination shorter than a line is read along its middle.
    assert.equal(G.ring({ x: 0, y: 95, width: 600, height: 20 }, viewport, 4, 44).inView, true);
    // No line height given: the whole destination's middle.
    assert.equal(G.ring({ x: 0, y: 0, width: 600, height: 300 }, viewport, 4, 0).inView, true);
});

test("nothing of the retired character is left in Settings", () => {
    const guide = read("Settings/SettingsGuide.qml");
    assert.doesNotMatch(guide, /Wiz|Whiz|Wand|WandArc|AssistantMagicArc|pose|\.\.\/Assistant/);
    assert.doesNotMatch(read("Common/SettingsGuide.js"), /Whiz|wand|tips|SPOTS/);
    assert.doesNotMatch(read("Settings/SettingsRow.qml"), /guideParts|Whiz/);
    for (const name of ["Settings/AssistantPage.qml", "Settings/SettingsView.qml", "Settings/HomePage.qml",
        "Settings/DictationPage.qml", "Common/Settings.qml", "Common/SettingsSearchData.js",
        "Common/SettingsHelpers.js"])
        assert.doesNotMatch(read(name), /\bWhiz\b|\bWiz\b/, name);
});

test("settings_show is a shell tool the assistant service lists and the shell carries out", () => {
    const service = fs.readFileSync(path.join(shellDir, "../assistant/cybexos_assistant/desktop.py"), "utf8");
    assert.match(service, /"settings_show": \{\s*"kind": ACT, "where": "shell"/);
    const tools = read("Common/AssistantTools.qml");
    assert.match(tools, /case "settings_show": return showSetting\(String\(args\.row \|\| ""\), respond, fail\);/);
    assert.match(tools, /function showSetting\(text, respond, fail\) \{[\s\S]*?Settings\.showGuide\(row, Assistant\.screenName\);/);
    // Nothing is written: no Settings.set or save on this path.
    const body = tools.match(/function showSetting[\s\S]*?\n    \}/)[0];
    assert.doesNotMatch(body, /Settings\.set\(|saveNow/);
});

// The assistant's view of the search index: settings_search's answer and the
// one string per row that settings_show takes.
const { ROWS } = load("SettingsSearchData.js");
const DEFAULTS = load("SettingsHelpers.js").defaults();
const TOOLS = read("Common/AssistantTools.qml");
// The assistant's own settings, as AssistantTools.blockedKey says.
const BLOCKED = new RegExp(TOOLS.match(/function blockedKey\(key\) \{\s*return \/(.*?)\/\.test\(key\);/)[1]);
const blocked = key => BLOCKED.test(key);
const searchFor = query => G.searchResult(ROWS, query, DEFAULTS, key => DEFAULTS[key], blocked).results;

test("every row of the index has one handle, and the handle finds it again", () => {
    const handles = ROWS.map(G.handle);
    assert.equal(new Set(handles).size, ROWS.length, "no two rows share a handle");
    for (const row of ROWS) {
        assert.equal(G.rowFor(ROWS, G.handle(row)), row, G.handle(row));
        if (row.key)
            assert.equal(G.handle(row), row.key);
        else if (row.anchor)
            assert.equal(G.handle(row), row.anchor);
        else
            assert.match(G.handle(row), new RegExp(`^${row.page}:[a-z0-9]+(-[a-z0-9]+)*$`));
    }
    assert.equal(G.handle(ROWS.find(row => row.label === "Keyboard layouts")), "keyboard:keyboard-layouts");
    assert.equal(G.rowFor(ROWS, ""), null);
    assert.equal(G.rowFor(ROWS, "glass"), null);
    assert.equal(G.rowFor(ROWS, "assistantSpeak").key, "assistantSpeak");
    assert.equal(G.rowFor(ROWS, "panelScreenName"), null, "a name no row shows names no row");
});

test("settings_search gives every row of the index a handle settings_show takes", () => {
    let pointing = 0, pageOnly = 0;
    for (const row of ROWS) {
        const hit = searchFor(row.label).find(entry => G.rowFor(ROWS, entry.row) === row);
        assert.ok(hit, `searching "${row.label}" finds ${G.handle(row)}`);
        assert.equal(hit.row, G.handle(row));
        assert.deepEqual([hit.label, hit.page, hit.group], [row.label, row.pageLabel, row.group || ""]);
        if (G.pointable(row))
            pointing++;
        else
            pageOnly++;
    }
    assert.equal(pointing + pageOnly, ROWS.length);
    assert.ok(pointing > 0 && pageOnly > 0);
    // Rows the old search hid: an anchor, the assistant's own and one with neither.
    for (const [query, row] of [["terminal", "applications-terminal"], ["speak replies", "assistantSpeak"],
        ["keyboard layouts", "keyboard:keyboard-layouts"], ["add shortcut", "shortcuts-add"]])
        assert.equal(searchFor(query)[0].row, row, query);
    assert.equal(searchFor("").length, 12, "no words: the index from the top");
    assert.deepEqual(searchFor("zzzz-nothing"), []);
});

test("only a known key that is not the assistant's own can be changed", () => {
    for (const row of ROWS) {
        const hit = searchFor(row.label).find(entry => entry.row === G.handle(row));
        const own = row.key !== "" && blocked(row.key);
        if (row.key && !own) {
            // The fields settings_search always gave, and the new ones.
            assert.deepEqual(Object.keys(hit), ["key", "label", "page", "group", "current", "default", "type",
                "row", "changeable"], row.key);
            assert.equal(hit.changeable, true);
            assert.equal(hit.key, row.key);
            assert.equal(hit.type, G.valueType(DEFAULTS[row.key]));
        } else {
            assert.deepEqual(Object.keys(hit), ["key", "label", "page", "group", "row", "changeable"], hit.row);
            assert.equal(hit.changeable, false, hit.row);
            // What settings_set would be handed for it is refused there: not a
            // known key, or the assistant's own.
            for (const name of [hit.key, hit.row].filter(Boolean))
                assert.ok(!Object.prototype.hasOwnProperty.call(DEFAULTS, name) || blocked(name), name);
        }
    }
    assert.ok(ROWS.some(row => row.key && blocked(row.key)), "the index holds some of the assistant's own");
    const answer = G.searchResult(ROWS, "glass", DEFAULTS, () => true, blocked);
    assert.match(answer.note, /Only a result with changeable true\s+can be changed, with settings_set/);
    assert.equal(answer.results[0].current, true, "current comes from the shell's settings");
    // settings_set itself refuses an unknown key and the assistant's own.
    const set = TOOLS.match(/function setValue\(key, value, respond, fail\) \{[\s\S]*?\n    \}/)[0];
    assert.match(set, /if \(!known\(key\)\)\s*return fail\(/);
    assert.match(set, /if \(blockedKey\(key\)\)\s*return fail\(/);
    assert.match(TOOLS, /return Guide\.searchResult\(SearchData\.ROWS, query, SettingsHelpers\.defaults\(\), key => Settings\[key\],\s*key => blockedKey\(key\)\);/);
});

test("a row the guide cannot mark opens its page and says so", () => {
    const show = TOOLS.match(/function showSetting\(text, respond, fail\) \{[\s\S]*?\n    \}/)[0];
    assert.match(show, /const row = Guide\.rowFor\(SearchData\.ROWS, text\);/);
    assert.match(show, /if \(!Guide\.pointable\(row\)\) \{\s*Settings\.showGuide\(row, Assistant\.screenName\);[\s\S]*?return respond\(Object\.assign\(place, \{ shown: false,\s*note: "Settings is open on " \+ page/);
    assert.doesNotMatch(show, /Whiz/);
    const guide = read("Common/Settings.qml").match(/function showGuide\(row, targetScreen\) \{[\s\S]*?\n    \}/)[0];
    // The page opens first, then a row with neither key nor anchor ends any guide and stops there.
    assert.match(guide, /showPanel\(row\.page, targetScreen \|\| "", key, row\.tab \|\| ""\);\s*\}\s*if \(key === ""\) \{\s*guideStarting = false;\s*endGuide\("other"\);\s*return false;/);
});

test("the guide opens the row's own tab, not the one the page would choose", () => {
    const settings = read("Common/Settings.qml");
    // showPanel takes the tab a caller knows; resolveTab only fills in for
    // callers that do not (a page's first tab for most keys).
    assert.match(settings, /function showPanel\(targetPage, targetScreenName, key, targetTab\) \{[\s\S]*?const tab = targetTab && tabsOf\(resolved\)\.some\(entry => entry\.id === targetTab\)\s*\? targetTab : resolveTab\(targetPage, key\);/);
    const guide = settings.match(/function showGuide\(row, targetScreen\) \{[\s\S]*?\n    \}/)[0];
    assert.match(guide, /showPanel\(row\.page, targetScreen \|\| "", key, row\.tab \|\| ""\);/);
    assert.doesNotMatch(guide, /setTab\(/, "no tab set before showPanel, which would set it again");
    // Every row on a tabbed page names one of its tabs, so the guide never
    // falls back to the first.
    const { ROWS } = load("SettingsSearchData.js");
    const tabbed = { keyboard: ["layouts", "shortcuts"], assistant: ["ask", "dictation"],
        backup: ["backups", "recovery", "storage"] };
    for (const entry of ROWS.filter(entry => !entry.widget && tabbed[entry.page]))
        assert.ok(tabbed[entry.page].includes(entry.tab), `${entry.label} names its tab`);
    for (const id of Object.keys(tabbed))
        assert.match(settings, new RegExp(`\\{ id: "${id}",[\\s\\S]*?tabs: \\[[\\s\\S]*?\\{ id: "${tabbed[id].join('"[\\s\\S]*?\\{ id: "')}"`));
});

test("a guide ends on a change, a page or tab left, Settings closed, another jump or its time", () => {
    const settings = read("Common/Settings.qml");
    assert.match(settings, /property int guideTimeout: 30000/);
    assert.match(settings, /onPageChanged: \{[\s\S]*?endGuide\("page"\);/);
    assert.match(settings, /onTabChanged: \{[\s\S]*?endGuide\("page"\);/);
    assert.match(settings, /onPanelOpenChanged: \{[\s\S]*?endGuide\("closed"\);/);
    assert.match(settings, /onRevisionChanged: \{[\s\S]*?endGuide\("changed"\);/);
    assert.match(settings, /onHighlightKeyChanged: \{[\s\S]*?endGuide\("other"\);/);
    assert.match(settings, /onTriggered: root\.endGuide\("time"\)/);
    // The row flashes as a search jump does; then only the ring marks it,
    // and only while a guide is.
    const row = read("Settings/SettingsRow.qml");
    assert.match(row, /highlighted: \(settingKey !== "" && Settings\.highlightKey === settingKey\)/);
    assert.doesNotMatch(row, /guideKey/);
    const settings2 = read("Common/Settings.qml").match(/function showGuide\(row, targetScreen\) \{[\s\S]*?\n    \}/)[0];
    assert.match(settings2, /highlightKey = "";\s*highlightKey = key;/, "the page scrolls to the row");
    const guide = read("Settings/SettingsGuide.qml");
    assert.match(guide, /visible: root\.shown && root\.ring !== null && root\.viewport !== null && root\.inView/);
    assert.match(guide, /border\.width: Theme\.focusRingWidth/);
    // It settles once, then holds still; reduced motion draws it at once.
    assert.match(guide, /if \(!root\.motion\) \{[\s\S]*?spread = 0;[\s\S]*?return;\s*\}\s*arriving\.restart\(\);/);
    // A keyboard user lands on the setting's own control.
    assert.match(guide, /if \(Theme\.focusVisible\) \{\s*const control = firstControl\(row\);\s*if \(control\) \{\s*control\.forceActiveFocus/);
});
