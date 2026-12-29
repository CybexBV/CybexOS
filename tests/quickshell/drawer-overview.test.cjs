const test = require("node:test");
const { untranslated } = require("./shell.cjs");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir, load } = require("./shell.cjs");

const read = rel => untranslated(fs.readFileSync(
    path.join(shellDir, "Popovers", "Drawer", rel), "utf8"));
const overview = read("DrawerOverview.qml");
const hero = read("DrawerSystemHero.qml");
const drawer = read("DrawerPopover.qml");
const footer = read("DrawerSessionFooter.qml");
const processes = read("DrawerProcesses.qml");
const drawerTile = read("DrawerTile.qml");
const menu = read("DrawerMenu.qml");
const viewState = read("DrawerViewState.qml");
const qmldir = fs.readFileSync(path.join(shellDir, "Popovers", "Drawer", "qmldir"), "utf8");

test("Overview puts everyday controls first and keeps every section setting", () => {
    // 2026-11 review: toggles > sliders > now playing > pending update >
    // system summary > processes, which is also the above-the-fold priority.
    const order = ["// ---- quick toggles", "// ---- sliders", "// ---- now playing",
        "// ---- pending update", "DrawerSystemHero {", "DrawerProcesses {"]
        .map(marker => overview.indexOf(marker));
    assert.ok(order.every(index => index >= 0), `missing section: ${order}`);
    assert.deepEqual([...order].sort((a, b) => a - b), order,
        "Overview sections are out of their agreed order");
    for (const key of ["tiles", "sliders", "media", "updates", "processes"])
        assert.match(overview, new RegExp(`Settings\\.drawerOverview\\.${key} === true`),
            `${key} must stay switchable`);
    assert.doesNotMatch(hero, /Settings\.drawerOverview/,
        "machine identity must not acquire another visibility setting");
    assert.match(overview,
        /Claim\s*\{[\s\S]{0,180}?active:\s*root\.visible[\s\S]{0,180}?SysInfo\.acquire\(\)[\s\S]{0,180}?SysInfo\.release\(\)/,
        "Overview must own the system sampler while it is visible");
});

test("the summary is one identity line, the machine, and three two-line meters", () => {
    assert.match(hero, /BrandIcon\s*\{[\s\S]{0,120}?name:\s*"cybexos"/);
    assert.match(hero, /name:\s*"computer"/,
        "unreadable OS metadata needs a generic-computer fallback");
    // The identity line is the one Settings Home writes.
    assert.match(hero, /path:\s*"\/etc\/cybexos\/release\.json"/);
    assert.match(hero, /"Cybex OS " \+ root\.releaseVersion/);
    assert.match(hero, /\[SysInfo\.osName, SysInfo\.osVersion\]\.filter\(Boolean\)\.join\(" "\)/);
    assert.match(hero, /DrawerFormat\.shortUptime\(SysInfo\.uptimeSecs\)/);

    for (const property of [
        "osName", "osVersion", "deviceVendor", "deviceModel", "kernelRelease",
        "uptimeSecs", "cpuModel", "cpuUsage", "cpuTemp", "memUsedBytes",
        "memTotalBytes", "swapUsedBytes", "swapTotalBytes", "rootFsUsedBytes",
        "rootFsTotalBytes", "rootFsAvailableBytes", "rootFsType",
    ])
        assert.match(hero, new RegExp(`SysInfo\\.${property}\\b`),
            `${property} is absent from the summary`);
    assert.doesNotMatch(hero, /SysInfo\.user\b/,
        "the summary must not expose the logged-in user");
    assert.doesNotMatch(hero, /SysInfo\.host\b/,
        "the summary must not expose the hostname");

    for (const label of ["CPU", "MEMORY", "DISK"])
        assert.ok(hero.includes(`label: "${label}"`), `${label} meter is missing`);
    assert.match(hero, /BlockMeter\s*\{/);
    assert.doesNotMatch(hero, /required property string detail\b/,
        "a meter is two lines: label and reading, then the meter");
    assert.match(hero, /reading:\s*root\.cpuReading/);
    assert.match(hero, /reading:\s*root\.memoryReading/);
    assert.match(hero, /reading:\s*root\.diskReading/);
    assert.match(hero, /status:\s*SysInfo\.cpuTempKnown \? SysInfo\.cpuTemp \+ " °C" : ""/,
        "temperature joins the CPU reading only when it is known");
    assert.match(hero, /SysInfo\.memUsage >= 95[\s\S]*SysInfo\.memUsage >= 85/);
    assert.match(hero, /SysInfo\.rootFsUsage >= 90[\s\S]*SysInfo\.rootFsUsage >= 80/);
    assert.match(hero, /SysInfo\.cpuTemp >= 80[\s\S]*SysInfo\.cpuTemp >= 65/);
    assert.match(hero,
        /color:\s*severity >= 2 \? Theme\.redBgSoft[\s\S]{0,120}?"transparent"/,
        "healthy metric rows must stay flat and warning-only rows may tint");
});

test("diagnostics wait behind one Show details, kept for the session", () => {
    // 2026-11 UI council: meters, facts and processes collapse behind the
    // system summary; the everyday controls lead.
    assert.match(viewState, /pragma Singleton/);
    assert.match(viewState, /property bool overviewDetails: false/);
    assert.match(qmldir, /^singleton DrawerViewState DrawerViewState\.qml$/m);
    assert.match(hero, /readonly property bool detailsOpen: DrawerViewState\.overviewDetails/);
    assert.match(hero, /DrawerViewState\.overviewDetails = !DrawerViewState\.overviewDetails/);
    const meters = hero.slice(hero.indexOf("visible: root.detailsOpen\n"), hero.indexOf("label: \"CPU\""));
    assert.ok(meters.length > 0 && meters.length < 200, "the meters are part of the details");
    assert.match(overview,
        /DrawerProcesses \{\s*visible: Settings\.drawerOverview\.processes === true\s*&& DrawerViewState\.overviewDetails/,
        "top processes are part of the details, and stop sampling while collapsed");
    // Collapsed, one plain line says how busy the machine is.
    assert.match(hero, /visible: !root\.detailsOpen && root\.summaryShown\.length > 0/);
    assert.match(hero, /model: \["cpu", "memory", "disk"\]/, "a fixed model: a sample updates readings in place");
    for (const key of ["CPU %1%", "Memory %1%", "Disk %1%", "Disk %1% · %2 free"])
        assert.ok(hero.includes(`"${key}"`), `summary reading ${key}`);
    assert.match(hero, /entry\.severity >= 2 \? Theme\.redText[\s\S]{0,80}?entry\.severity === 1 \? Theme\.amber : Theme\.textMid/);
    // The disclosure is a 32 px target in plain words.
    const toggle = hero.slice(hero.indexOf("id: detailsToggle"));
    assert.match(toggle, /height: Math\.max\(Theme\.inlineActionHeight/);
    assert.match(toggle, /root\.detailsOpen \? "Hide details" : "Show details"/);
    assert.doesNotMatch(hero, /"DISK \/"|Disk slash/, "no mount-point jargon");
});

test("unknown readings stay explicit and each metric has one accessible summary", () => {
    for (const known of ["cpuUsageKnown", "cpuTempKnown", "memKnown",
        "swapKnown", "rootFsKnown"])
        assert.match(hero, new RegExp(`SysInfo\\.${known}\\b`));
    assert.match(hero, /"Unavailable"/);
    assert.match(hero, /temperature unavailable/i);
    assert.match(hero, /Memory unavailable/);
    assert.match(hero, /Storage unavailable/);
    assert.match(hero, /Accessible\.role:\s*Accessible\.StaticText/);
    assert.match(hero, /Accessible\.name:\s*metric\.accessibleName/);
    assert.match(hero, /accessibleDescription:\s*SysInfo\.rootFsError/);
});

test("quick toggles say what they do and show on as a filled switch", () => {
    // 2026-11-24 review: "Dark", "Night" and "Awake" became full names, and
    // a 2 px accent outline for "on" read as a keyboard focus ring.
    for (const [glyph, label] of [["dark_mode", "Dark mode"], ["do_not_disturb_on", "Focus"],
        ["nightlight", "Night light"], ["coffee", "Stay awake"]])
        assert.match(overview, new RegExp(`glyph: "${glyph}"\\s*label: "${label}"`));
    assert.match(overview, /"Focus: silences notifications"/);
    assert.doesNotMatch(overview, /label: "(?:Dark|Night|Awake)"/);
    // A name that wraps grows every tile in the row, not just its own.
    assert.match(overview, /tileHeight: Math\.max\(darkTile\.naturalHeight,\s*focusTile\.naturalHeight, nightTile\.naturalHeight, awakeTile\.naturalHeight\)/);
    assert.equal((overview.match(/height: parent\.tileHeight/g) || []).length, 4);
    assert.match(drawerTile, /wrapMode: Text\.Wrap\s*maximumLineCount: 2\s*elide: Text\.ElideRight/);
    // On is a switch's accent fill with accentFg ink; off is the chip with
    // light mode's card edge.
    assert.match(drawerTile, /color:\s*round \? "transparent" : on \? Theme\.accent : Theme\.chip/);
    assert.match(drawerTile, /readonly property color ink:\s*on \? Theme\.accentFg : Theme\.textMid/);
    assert.match(drawerTile, /border\.width:\s*on \|\| round \? 0 : Theme\.cardEdgeWidth\s*border\.color:\s*Theme\.cardEdge/);
    assert.doesNotMatch(drawerTile, /Theme\.selectedMark|Theme\.selectedFill/, "an outline never means on");
    // An outline is keyboard focus alone: accentFg a step inside an on tile,
    // with a concentric corner.
    assert.match(drawerTile,
        /radius:\s*Theme\.concentricRadius\(root\.radius, inset\)[\s\S]{0,80}?border\.width:\s*Theme\.focusWidth\(root\.activeFocus\)\s*border\.color:\s*root\.on \? Theme\.accentFg : Theme\.focusRing/);
});

test("quick toggles show the actual state, a pending change and a failure", () => {
    // Night light and Stay awake run a process: the tile shows whether it
    // runs, what was asked for, whether a change is under way and its error.
    for (const [tile, effective, requested, pending, error] of [
        ["nightTile", "nightLightEffective", "nightLight", "nightLightPending", "nightLightError"],
        ["awakeTile", "idleInhibitEffective", "idleInhibited", "idleInhibitPending", "idleInhibitError"]]) {
        const body = overview.slice(overview.indexOf(`id: ${tile}`));
        assert.match(body, new RegExp(`on: SysInfo\\.${effective}\\s*requested: SysInfo\\.${requested}\\s*`
            + `pending: SysInfo\\.${pending}\\s*error: SysInfo\\.${error}`), tile);
    }
    // Dark mode follows the theme in effect; its tile takes effect at once.
    assert.match(overview, /on: Theme\.dark/);
    // The tile: phase and press target come from the tested pure rules.
    assert.match(drawerTile, /import "DrawerFormat\.js" as DrawerFormat/);
    assert.match(drawerTile, /property bool requested: on/);
    assert.match(drawerTile, /phase: DrawerFormat\.togglePhase\(on, requested,\s*pending, failureShown\)/);
    assert.match(drawerTile, /target: DrawerFormat\.toggleTarget\(on, requested, pending\)/);
    // Pending turns the glyph into the spinner, still under reduced motion,
    // which only stops it turning; a failure is a red mark and says so in
    // place of the name, on the resting chip.
    assert.match(drawerTile, /name: root\.pending \? "progress_activity"\s*: root\.failing \? "error" : root\.glyph/);
    assert.match(drawerTile, /RotationAnimator on rotation \{\s*running: root\.pending && root\.visible && !Theme\.reducedMotion/);
    // The word takes the name's place and room: the row never grows for it.
    assert.match(drawerTile, /text: root\.label[\s\S]{0,240}?color: root\.failing \? "transparent" : root\.labelInk/);
    assert.match(drawerTile,
        /visible: root\.failing[\s\S]{0,200}?maximumLineCount: Math\.max\(1, tileLabel\.lineCount\)[\s\S]{0,80}?text: "Failed"\s*font: tileLabel\.font/);
    assert.match(drawerTile, /color: root\.failing && !root\.on \? Theme\.redText : root\.ink/);
    assert.match(drawerTile, /color: root\.failing && \(!root\.on \|\| root\.round\) \? Theme\.redText : root\.labelInk/);
    for (const text of ["Turning on…", "Turning off…", "Didn't turn on: %1", "Didn't turn off: %1"])
        assert.ok(drawerTile.includes(`"${text}"`), text);
    // A failure shows for a few seconds after it arrives, then the actual
    // state returns; one present when the tile is made does not flash.
    assert.match(drawerTile, /property int failureShownMs: 4000/);
    assert.match(drawerTile,
        /onErrorChanged: \{\s*failureShown = settled && error !== "";\s*if \(failureShown\)\s*failureTimer\.restart\(\);\s*else\s*failureTimer\.stop\(\);/);
    assert.match(drawerTile, /property bool settled: false\s*Component\.onCompleted: settled = true/);
    assert.match(drawerTile, /id: failureTimer\s*interval: root\.failureShownMs\s*onTriggered: root\.failureShown = false/);
    // Assistive technology hears the actual state and, while there is one,
    // the change under way or the failure; so does the tooltip.
    assert.match(drawerTile, /Accessible\.checked: on/);
    assert.match(drawerTile, /Accessible\.description: stateDescription/);
    assert.match(drawerTile, /Controls\.ToolTip\.text: stateDescription/);
    assert.match(drawerTile,
        /stateDescription: pending \? statusText\s*: error !== "" \? \(requested \? I18n\.format\("Didn't turn on: %1", \[error\]\)\s*: I18n\.format\("Didn't turn off: %1", \[error\]\)\)\s*: description/);
    // The keyboard still toggles, and the outline is still focus alone.
    assert.match(drawerTile, /Qt\.Key_Return \|\| event\.key === Qt\.Key_Enter\s*\|\| event\.key === Qt\.Key_Space\) \{\s*root\.toggled\(\);/);
    assert.doesNotMatch(drawerTile, /Theme\.amber/, "pending is the spinner, not an outline");
});

test("drawer scrolls only its body between pinned tabs and a pinned session row", () => {
    const tabs = drawer.indexOf("DrawerTabs {");
    const arrival = drawer.indexOf("DrawerArrival {");
    const viewport = drawer.indexOf("id: bodyViewport");
    const session = drawer.indexOf("DrawerSessionFooter {");
    assert.ok(tabs >= 0 && arrival > tabs && viewport > arrival && session > viewport,
        "tabs, then the scrolling body, then the session row: layout and Tab order");
    assert.match(drawer,
        /bodyHeightLimit:[\s\S]{0,180}?availableHeight[\s\S]{0,180}?root\.headerItem\.height/);
    assert.match(drawer, /drawerArrival\.visible \? drawerArrival\.height \+ spacing : 0/);
    assert.match(drawer, /bodyHeightLimit:[\s\S]{0,320}?- sessionFooter\.height - spacing\)/,
        "the pinned row comes out of the body's height");
    assert.match(drawer, /Flickable\s*\{[\s\S]{0,100}?id:\s*bodyFlick/);
    assert.match(drawer, /contentHeight:\s*bodyLoader\.implicitHeight/);
    assert.match(drawer, /ScrollChrome\s*\{[\s\S]{0,100}?target:\s*bodyFlick[\s\S]{0,60}?edgeColor:\s*root\.surfaceColor/);
    assert.match(drawer, /scrollGutter:\s*bodyFlick\.interactive \? Theme\.scaled\(12\)/);
    assert.match(drawer, /width:\s*Math\.max\(0, bodyFlick\.width - root\.scrollGutter\)/);
    assert.match(drawer,
        /onTabChanged:[\s\S]{0,100}?bodyFlick\.contentY = 0/,
        "every tab switch must return its new body to the top");
    assert.match(drawer,
        /onActiveFocusItemChanged\(\)[\s\S]{0,180}?root\.revealFocus\(item\)/,
        "keyboard focus must be revealed inside an overflowed body");
    assert.match(drawer, /const margin = bodyChrome\.fadeSize \+ Theme\.scaled\(4\);/,
        "a revealed control must land clear of the edge fade");
    assert.match(drawer,
        /function handleEscape\(\): bool \{\s*if \(sessionFooter\.confirming\) \{\s*sessionFooter\.cancel\(\);\s*return true;/,
        "Escape answers a pending session question before it closes the drawer");
    assert.match(drawer, /onSessionConfirmRequested:[\s\S]{0,120}?sessionFooter\.ask\(action, origin, version\)/);
});

test("the session row labels Lock, groups the rest, and confirms what ends the session", () => {
    // 2026-11 UI council: three labelled buttons instead of eight bare icons.
    const buttons = [...footer.matchAll(/SessionButton \{\s*id: (\w+)\s*(?:glyph: "(\w+)"\s*)?label: "([^"]+)"/g)]
        .map(match => [match[1], match[2] || "", match[3]]);
    assert.deepEqual(buttons, [["lockButton", "lock", "Lock"], ["powerButton", "power_settings_new", "Power"],
        ["moreButton", "", "More"]]);
    assert.match(footer, /onClicked: \{ Popouts\.close\(\); Session\.lock\(\); \}/);
    assert.match(footer, /menu: powerMenu[\s\S]{0,160}?onClicked: powerMenu\.toggle\(\)/);
    assert.match(footer, /menu: moreMenu[\s\S]{0,160}?onClicked: moreMenu\.toggle\(\)/);
    const entries = name => [...footer.slice(footer.indexOf(`id: ${name}`)).split("onChosen")[0]
        .matchAll(/\{ id: "(\w+)", glyph: "(\w+)", label: "([^"]+)" \}/g)].map(match => match.slice(1));
    assert.deepEqual(entries("powerMenu"), [["sleep", "sleep", "Sleep"], ["reboot", "restart_alt", "Restart…"],
        ["shutdown", "power_settings_new", "Shut down…"], ["logout", "logout", "Log out…"]]);
    assert.deepEqual(entries("moreMenu"), [["settings", "settings", "Settings"],
        ["shortcuts", "keyboard", "Keyboard shortcuts"], ["screenshot", "photo_camera", "Screenshot"]]);
    const run = footer.slice(footer.indexOf("function run(action)"), footer.indexOf("component SessionButton"));
    assert.match(run, /"sleep"\) \{\s*Popouts\.close\(\);\s*Session\.suspend\(\);/, "Sleep acts at once");
    assert.match(run, /action === "reboot" \|\| action === "shutdown" \|\| action === "logout"\) \{\s*ask\(action, powerMenu\.opener\);/,
        "ending the session asks first, and Cancel returns to Power");
    assert.match(run, /Session\.toggleKeys\(\)/);
    assert.match(run, /Settings\.showPanel\(undefined, Popouts\.hostScreenName\)/);
    assert.match(run, /"screenshot region"/);
    // Buttons: secondary tier, 32 px, named; menus: keyboard, Escape, focus.
    const button = footer.slice(footer.indexOf("component SessionButton"));
    assert.match(button, /height: Math\.max\(Theme\.inlineActionHeight/);
    // Secondary means the quiet chip fill alone: no hairline outline, only
    // the focus ring (the popover rules, docs/shell-states.md).
    assert.match(button, /color: menuOpen \? Theme\.chipHover : Theme\.hoverFill\s*border\.width: Theme\.focusWidth\(activeFocus\)\s*border\.color: Theme\.focusRing/);
    assert.doesNotMatch(footer, /Theme\.hairline\b/, "no outline buttons in the session row");
    assert.match(button, /Accessible\.role: menu !== null \? Accessible\.ButtonMenu : Accessible\.Button/);
    assert.match(menu, /closePolicy: Controls\.Popup\.CloseOnEscape \| Controls\.Popup\.CloseOnPressOutsideParent/);
    assert.match(menu, /Qt\.Key_Down\) root\.focusEntry\(index \+ 1\)/);
    assert.match(menu, /Qt\.Key_Escape\) root\.dismiss\(\)/);
    assert.match(menu, /function dismiss\(\) \{\s*close\(\);\s*if \(opener && opener\.visible\)\s*opener\.forceActiveFocus\(\);/);
    assert.match(menu, /height: Math\.max\(Theme\.inlineActionHeight/);
    assert.match(drawer, /if \(sessionFooter\.menuOpen\) \{\s*sessionFooter\.dismissMenu\(\);\s*return true;/,
        "Escape closes an open menu before the drawer");

    const confirm = footer.slice(footer.indexOf("function confirm()"), footer.indexOf("function reset()"));
    assert.match(confirm, /Session\.logout\(\)/);
    assert.match(confirm, /Session\.shutdown\(\)/);
    assert.match(confirm, /Session\.reboot\(\)/);
    assert.match(footer, /cancelButton\.forceActiveFocus\(\)/, "focus moves to Cancel");
    assert.match(footer, /id: cancelButton[\s\S]{0,700}?Keys\.onReturnPressed: root\.confirm\(\)[\s\S]{0,60}?Keys\.onEnterPressed: root\.confirm\(\)[\s\S]{0,60}?onTriggered: root\.cancel\(\)/,
        "Return answers with the default; Cancel's own press cancels");
    assert.match(footer, /function onOpenChanged\(\) \{\s*if \(!Popouts\.open\)\s*root\.reset\(\);/,
        "closing the drawer drops a pending question");
    assert.match(footer, /function reset\(\) \{[\s\S]{0,80}?closeMenus\(\);/, "and an open menu");
    assert.match(footer, /Math\.max\(Theme\.scaled\(52\)/);
});

test("a pending update offers one action; restarting goes through the session row", () => {
    assert.match(overview, /objectName: "overviewUpdates"\s*visible: Settings\.drawerOverview\.updates === true && root\.updateCardShown/);
    // 2026-11-24 review: a failed check shows only once it is real — the
    // updater answered and a check ran and failed — never before anything
    // was checked ("Some update sources could not be checked · Not checked").
    assert.match(overview, /updateCardShown: updateService\.overviewVisible\s*&& \(!updateErrorOnly \|\| updateFailureReal\)/);
    assert.match(overview, /updateFailureReal: updateService\.statusLoaded\s*&& !updateService\.busy/);
    assert.match(overview,
        /updateErrorOnly: updateService\.error !== ""\s*&& !UpdatesHelpers\.overviewVisible\(updateService\.hasUpdates,\s*updateService\.nixosPending \? \{ request: updateService\.deployment\.request \}\s*: updateService\.deployment, ""\)/,
        "the same rule as Updates.overviewVisible, without the error");
    const helpers = load("UpdatesHelpers.js");
    assert.equal(helpers.overviewVisible(false, { state: "idle" }, "offline"), true);
    assert.equal(helpers.overviewVisible(false, { state: "idle" }, ""), false, "an error alone is what is held back");
    assert.equal(helpers.overviewVisible(true, { state: "idle" }, ""), true, "an update always shows");
    assert.doesNotMatch(overview, /checkedLabel/, "no untranslated \"Not checked\" under the title");
    assert.match(overview, /"Last checked %1", \[Qt\.formatTime\(updateService\.checkedAt,\s*Settings\.timeFormat\)\]/);
    assert.match(overview, /restartPending: updateService\.page === "restart"/,
        "Restart… appears exactly where Software Update offers Restart Now");
    assert.match(overview, /"Cybex OS %1 is ready"/);
    assert.match(overview,
        /objectName: "overviewUpdateRestart"[\s\S]{0,600}?enabled: !root\.updateService\.runActive && !root\.updateService\.requestPending[\s\S]{0,120}?onTriggered: root\.sessionConfirmRequested\(/);
    assert.doesNotMatch(overview, /Session\.reboot\(\)/,
        "Overview never restarts by itself");
    assert.match(overview,
        /objectName: "overviewUpdateReview"[\s\S]{0,900}?onTriggered: \{\s*Popouts\.close\(\);\s*root\.updateService\.show\(\);/);
    assert.match(footer, /"Restart to install Cybex OS %1\?"/);
});

test("Top processes shows five rows, three when short, and reveals × on demand", () => {
    assert.match(overview, /maxRows: DrawerFormat\.processRows\(root\.bodyHeightBudget/);
    assert.match(drawer, /bodyHeightBudget: availableHeight > 0 \? bodyHeightLimit : 0/,
        "the row count reads the body's envelope, never its own content");
    assert.match(processes, /model: Math\.min\(ProcessList\.limit, root\.maxRows\)/);
    assert.match(processes,
        /revealed: slotHover\.hovered \|\| endButton\.activeFocus \|\| selected/);
    assert.match(processes, /opacity: !slot\.revealed \? 0 : enabled \? 1 : 0\.4/);
    assert.match(processes,
        /selected: row !== null && root\.subject !== null\s*&& root\.subject\.pid === row\.pid && root\.subject\.start === row\.start/,
        "the selected row is the captured PID, not a rank");
    assert.match(processes, /function onConfirmingChanged\(\)[\s\S]{0,300}?cancelLink\.forceActiveFocus\(\)/,
        "a new question takes focus to its Cancel");
    assert.doesNotMatch(processes, /Show all/);
    assert.doesNotMatch(processes, /Timer\s*\{/, "revealing × needs no timer");
});

test("Now Playing clips cover art with MediaArt and gives Play a state layer", () => {
    assert.match(overview, /MediaArt\s*\{[\s\S]{0,350}?radius:\s*8[\s\S]{0,160}?player:\s*Media\.player/);
    const play = overview.slice(overview.indexOf("id: playButton"), overview.indexOf("id: playButton") + 1800);
    assert.match(play, /StateLayer\s*\{[\s\S]{0,240}?tint:\s*Theme\.accentFg/);
    const section = untranslated(fs.readFileSync(path.join(shellDir, "Popovers", "SectionLabel.qml"), "utf8"));
    assert.doesNotMatch(section, /root\.width \* 0\.4/,
        "section detail text uses the remaining width instead of truncating at 40%");
});
