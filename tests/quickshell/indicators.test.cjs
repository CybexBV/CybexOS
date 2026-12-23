const test = require("node:test");
const { untranslated } = require("./shell.cjs");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir, load } = require("./shell.cjs");

function read(relative) {
    return untranslated(fs.readFileSync(path.join(shellDir, relative), "utf8"));
}

const indicators = read("Bar/Modules/Indicators.qml");

test("open views preserve disclosure through hover loss and pending collapse", () => {
    const vm = require("node:vm");
    const changed = indicators.match(/function onChanged\(\) \{([\s\S]*?)\n        \}/)[1];
    const timeout = indicators.match(/id: collapseDelay[\s\S]*?onTriggered: \{([\s\S]*?)\n        \}/)[1];
    const context = {
        root: {
            host: { tooltipPointerInside: false, popoutActive: true },
            reminderOpen: false,
            disclosureLatched: true
        },
        Settings: { modOpts: { indicators: { mode: "hover" } } },
        collapseDelay: {
            running: true,
            stop() { this.running = false; },
            restart() { this.running = true; }
        }
    };
    vm.createContext(context);
    // Calendar and every other local view stop an already pending collapse.
    vm.runInContext(changed, context);
    assert.equal(context.collapseDelay.running, false);
    vm.runInContext(timeout, context);
    assert.equal(context.root.disclosureLatched, true);
    // Opening an unrelated view does not reveal shortcuts on its own.
    context.root.disclosureLatched = false;
    vm.runInContext(changed, context);
    assert.equal(context.root.disclosureLatched, false);
    context.root.reminderOpen = true;
    vm.runInContext(changed, context);
    assert.equal(context.root.disclosureLatched, true);
    // Closing or handing the view to another output permits normal collapse.
    context.root.reminderOpen = false;
    context.root.host.popoutActive = false;
    vm.runInContext(changed, context);
    assert.equal(context.collapseDelay.running, true);
    context.root.host.tooltipPointerInside = true;
    vm.runInContext(timeout, context);
    assert.equal(context.root.disclosureLatched, true);
    context.root.host.tooltipPointerInside = false;
    vm.runInContext(timeout, context);
    assert.equal(context.root.disclosureLatched, false);
});

test("indicators declares the seven canonical quick actions in order", () => {
    const helpers = load("SettingsHelpers.js");
    assert.deepEqual(helpers.INDICATOR_ACTION_IDS, [
        "dictation", "recording", "ocr", "reminder", "night-light", "dnd", "stay-awake"
    ]);
    assert.deepEqual(helpers.defaultModOpts().indicators.order,
        helpers.INDICATOR_ACTION_IDS);
    assert.match(indicators, /SettingsHelpers\.INDICATOR_ACTION_CHOICES/);
    assert.match(indicators, /Settings\.modOpts\.indicators\.order/);
});

test("OCR is an orderable stateless action that launches the installed helper", () => {
    const helpers = load("SettingsHelpers.js");
    assert.deepEqual(
        helpers.INDICATOR_ACTION_CHOICES.find(action => action.id === "ocr"),
        { id: "ocr", label: "OCR", glyph: "document_scanner" }
    );
    assert.match(indicators, /case "ocr": return false;/,
        "OCR must stay in the inactive disclosure instead of claiming persistent state");
    assert.match(indicators, /Copy text or QR code from a region · Super Shift O/);
    assert.match(indicators,
        /case "ocr":\s*Quickshell\.execDetached\(\[root\.ocrScript\]\);/);
    assert.match(indicators,
        /"screen-ocr"/);
});

test("inactive disclosure and persistent active actions use separate animated blocks", () => {
    const cluster = read("Bar/Cluster.qml");
    const revealer = read("Common/Revealer.qml");
    assert.match(indicators, /readonly property var inactiveActions:/);
    assert.match(indicators, /readonly property var activeActions:/);
    assert.match(indicators,
        /Revealer\s*\{[\s\S]{0,180}?orientation:\s*Qt\.Horizontal[\s\S]{0,180}?reveal:\s*root\.revealInactive/);
    assert.match(indicators, /opacity:\s*reveal \? 0\.58 : 0/);
    assert.match(indicators,
        /actionEnabled\(action\.id\) && !isActive\(action\.id\)/,
        "inactive shortcuts honor per-action visibility");
    assert.match(indicators,
        /actionEnabled\(action\.id\) \|\| mandatoryWhileActive\(action\.id\)/,
        "running recording and dictation controls can override being hidden");
    assert.match(indicators, /Settings\.modOpts\.indicators\.mode === "always"/);
    assert.match(indicators, /Settings\.modOpts\.indicators\.mode === "hover"/);
    assert.match(indicators, /interval:\s*180/,
        "leaving the bar should use a short anti-oscillation delay");
    assert.match(indicators, /root\.host\.tooltipPointerInside/,
        "disclosure stays latched while the pointer crosses the rest of the bar");
    assert.match(revealer, /readonly property bool widthAnimating:[\s\S]{0,100}?horizontalWidthAnimation\.running/);
    assert.match(revealer,
        /easing\.bezierCurve:\s*root\.reveal\s*\? Theme\.springCurve : Theme\.easeInCurve/,
        "closing disclosure must not spring past zero width and rebound");
    const bar = read("Bar/Bar.qml");
    assert.match(cluster,
        /groupHovered:\s*entry\.modelData\.entry\.id === "indicators"[\s\S]{0,100}?indicatorTriggerHovered/,
        "the separate clock pill must still disclose its neighbouring actions");
    assert.match(cluster,
        /group\.items\[0\]\.entry\.id === "indicators"[\s\S]{0,100}?indicatorDisclosureAnimating/,
        "the Indicators wrapper must yield while its revealer owns width motion");
    assert.match(bar,
        /indicatorTriggerHovered = barWindow\.itemContainsPoint\([\s\S]{0,100}?panelAnchors\.calendar/,
        "bar-wide pointer truth must recover a clock enter lost while mapping a popout");
    assert.doesNotMatch(cluster, /kind === "center"|center:\s*"notifications"/,
        "the indicators must not depend on a shared notification-center target");
    assert.match(bar,
        /readonly property real centerPinBias:[\s\S]{0,180}?currentCenterExtents\(\)/,
        "the centre pin must follow reveal geometry synchronously");
    assert.doesNotMatch(bar, /centerPinBias\s*=/,
        "the deferred fit pass must not assign the centre pin a frame late");
    assert.match(bar,
        /id:\s*centerCluster[\s\S]*?x:\s*parent\.width \/ 2 - barWindow\.currentCenterPin\(\)/,
        "center placement must use the centre pin directly, without cancelling two changing widths");
    assert.match(bar, /LayoutHelpers\.centerPin\(\{[\s\S]{0,180}?excludedWidth:\s*indicatorsCenterExtent\(\)/,
        "center placement must centre the other middle widgets while excluding quick icons");
    assert.match(bar, /const shown = slot\.renderedWidth;[\s\S]{0,120}?centerCluster\.width <= shown \+ Theme\.barSpacing/,
        "indicators exclusion must follow the animated rendered width and fall back when alone");
    assert.match(cluster, /renderedWidth:\s*group\.items\.length === 1\s*\?\s*group\.width : width/,
        "ModuleSlot must expose the group pill's live animated width for frame-synchronous pinning");
    assert.doesNotMatch(indicators, /restingWidth|hoverDisclosureWidth/);
});

test("clock and weather own their targets without covering indicator actions", () => {
    const cluster = read("Bar/Cluster.qml");
    const clock = read("Bar/Modules/Clock.qml");
    const weather = read("Bar/Modules/Weather.qml");
    assert.match(clock, /BarChip\s*\{[\s\S]*?panelName:\s*"calendar"/);
    assert.match(weather, /BarChip\s*\{[\s\S]*?panelName:\s*"weather"/);
    assert.doesNotMatch(cluster, /ownsPointer|groupPanels|groupMouse/,
        "layout groups must not cover independently interactive widgets");
    assert.doesNotMatch(cluster, /center:\s*"notifications"/);
    assert.match(indicators, /acceptedButtons:\s*Qt\.LeftButton \| Qt\.MiddleButton/);
});

test("recording and dictation expose their complete live state", () => {
    assert.match(indicators, /Recorder\.elapsedLabel/);
    // The recording mark blinks on the elapsed timer's 1 Hz tick: one frame
    // a second, not a pulse that repaints every bar at display rate for the
    // whole recording.
    assert.match(indicators,
        /opacity:\s*button\.recording && !Theme\.reducedMotion\s*&& Recorder\.elapsed % 2 === 1 \? [\d.]+ : 1/,
        "recording must blink with its elapsed timer");
    assert.doesNotMatch(indicators, /SequentialAnimation on opacity/,
        "a continuous recording pulse renders the bar at display rate");
    assert.match(indicators, /Dictation\.recording/);
    assert.match(indicators, /Dictation\.transcribing/);
    assert.match(indicators, /"progress_activity"/);
    assert.match(indicators, /RotationAnimation on rotation/);
    // One dictation for both languages: Whisper tells them apart.
    assert.match(indicators, /Dictation\.toggle\(\);/);
    assert.doesNotMatch(indicators, /dictationSecondaryLanguage/);
    const dictation = read("Common/Dictation.qml");
    assert.match(dictation, /readonly property var options: Settings\.modOpts\.indicators/);
    assert.match(dictation, /options\.dictationModel/);
    assert.match(read("Common/Recorder.qml"),
        /Settings\.modOpts\.indicators\.recordingMode/);

    const clock = read("Bar/Modules/Clock.qml");
    const bar = read("Bar/Bar.qml");
    assert.doesNotMatch(clock, /StateMark|do_not_disturb_on|coffee/);
    assert.doesNotMatch(bar, /RecordingChip\s*\{/);
    assert.equal(fs.existsSync(path.join(shellDir, "Bar/RecordingChip.qml")), false);
});

test("indicator settings cover ordering, display, actions, and feature defaults", () => {
    const detail = read("Settings/ModuleDetailView.qml");
    // Dictation's options are the indicator's, set on their own page
    // (Assistant → Dictation), which the Indicators page links to.
    const dictationPage = read("Settings/DictationPage.qml");
    for (const key of [
        "dictationPrimaryLanguage", "dictationSecondaryLanguage", "dictationModel",
        "dictationLiveText", "dictationAutoStop", "dictationOrb", "dictationVocabulary", "dictationCorrections", "dictationTidy",
        "dictationPolishAgent", "dictationTidyCode", "dictationHistory", "dictationKeepAudio"
    ])
        assert.match(dictationPage, new RegExp(`(?:page\\.opts\\.|page\\.(?:set|reset|dirty)(?:Opt)?\\(\")${key}`),
            `${key} must be reachable from the Dictation settings page`);
    assert.match(detail, /onTriggered: Settings\.showPanel\("dictation"\)/);
    for (const key of [
        "order", "enabled",
        "recordingMode", "recordingShowElapsed",
        "reminderDisplay", "reminderClick", "reminderMinutes",
        "nightLightStartup", "dndStartup", "dndDefaultMode",
        "idleStartup", "idleDefaultMode", "idleShowRemaining"
    ])
        assert.match(detail, new RegExp(`(?:view\\.opts\\.|view\\.(?:set|reset)Opt\\(\")${key}`),
            `${key} must be reachable from the Indicators settings page`);
    assert.match(detail, /value:\s*"active", label:\s*"Active only"/);
    assert.match(detail, /function beginIndicatorDrag/);
    assert.match(detail, /function commitIndicatorDrag/);
    // Picking a model not yet downloaded downloads it first; the languages
    // come from the list Whisper and the shell can both name.
    assert.match(dictationPage, /onChosen: Dictation\.useModel\(modelData\.value\)/);
    assert.match(dictationPage, /SettingsHelpers\.DICTATION_LANGUAGES/);
    assert.match(detail, /Restarting only the menubar resumes its current state/);
    assert.match(indicators, /Settings\.modOpts\.indicators\.reminderDisplay/);
    assert.match(indicators, /Settings\.modOpts\.indicators\.idleShowRemaining/);
    assert.match(indicators, /Notifs\.toggleDefaultDnd\(\)/);
    assert.match(indicators, /Reminders\.add\(Settings\.modOpts\.indicators\.reminderMinutes/);
});

test("all shared toggles use one persisted write path", () => {
    const sys = read("Common/SysInfo.qml");
    const control = read("Popovers/Drawer/DrawerOverview.qml");
    assert.match(sys, /readonly property bool nightLight:\s*Settings\.nightLight/);
    assert.match(sys,
        /readonly property bool idleInhibited:\s*idleInhibitMode !== "off"/);
    assert.match(sys, /readonly property string idleInhibitMode:\s*Settings\.idleInhibitMode/);
    assert.match(sys, /readonly property double idleInhibitUntilMs:\s*Settings\.idleInhibitUntilMs/);
    assert.match(sys, /function setIdleInhibitMode\(mode\)/);
    assert.match(sys, /\["off", "30m", "1h", "unplugged", "always"\]/);
    assert.match(sys, /idleInhibitUntilMs/);
    assert.match(sys, /onPluggedInChanged/);
    assert.match(sys, /function setNightLight\(value\)/);
    assert.match(sys, /function toggleNightLight\(\)/);
    assert.match(sys, /function setIdleInhibited\(value\)/);
    assert.match(sys, /function toggleIdleInhibited\(\)/);
    assert.match(sys, /Settings\.modOpts\.indicators\.idleDefaultMode/);
    assert.match(sys, /function applyStartupPolicies\(\)/);
    assert.match(sys, /Startup\.firstStart/);
    for (const state of ["nightLightPending", "nightLightEffective",
        "nightLightError", "idleInhibitPending", "idleInhibitEffective",
        "idleInhibitError"])
        assert.match(sys, new RegExp(`property \\w+ ${state}:`),
            `${state} must distinguish desired state from process reality`);
    assert.match(sys,
        /id: nightLightConfirm[\s\S]*nightLightEffective = true/);
    assert.match(sys,
        /id: idleInhibitConfirm[\s\S]*idleInhibitEffective = true/);
    assert.match(sys,
        /nightLightLifecycle = "error"[\s\S]*nightLightRetry\.restart\(\)/);
    assert.match(sys,
        /idleInhibitLifecycle = "error"[\s\S]*idleInhibitRetry\.restart\(\)/);
    // The drawer's tiles show the process reality, and a press on a tile
    // whose start failed retries it instead of withdrawing the request.
    assert.match(control, /on:\s*SysInfo\.nightLightEffective\s*requested:\s*SysInfo\.nightLight\s*pending:\s*SysInfo\.nightLightPending\s*error:\s*SysInfo\.nightLightError/);
    assert.match(control, /onToggled:\s*nightTile\.target === SysInfo\.nightLight\s*\? SysInfo\.syncNightLight\(\) : SysInfo\.toggleNightLight\(\)/);
    assert.match(control, /on:\s*SysInfo\.idleInhibitEffective\s*requested:\s*SysInfo\.idleInhibited\s*pending:\s*SysInfo\.idleInhibitPending\s*error:\s*SysInfo\.idleInhibitError/);
    assert.match(control, /onToggled:\s*awakeTile\.target === SysInfo\.idleInhibited\s*\? SysInfo\.syncIdleInhibit\(\) : SysInfo\.toggleIdleInhibited\(\)/);
    assert.match(sys, /function syncNightLight\(\)/);
    assert.match(sys, /function syncIdleInhibit\(\)/);
    const systemPage = read("Settings/PowerPage.qml");
    for (const mode of ["off", "30m", "1h", "unplugged", "always"])
        assert.match(systemPage, new RegExp(`value: "${mode}"`));
    assert.match(systemPage, /SysInfo\.setIdleInhibitMode\(value\)/);

    const notifs = read("Common/Notifs.qml");
    assert.match(notifs, /function setDndMode\(mode\)/);
    assert.match(notifs, /function toggleDefaultDnd\(\)/);
    assert.match(notifs, /Settings\.notifDndUntilMs/);
    assert.match(notifs, /Settings\.modOpts\.indicators\.dndDefaultMode/);
    assert.match(notifs, /Startup\.firstStart/);

    const startup = read("Common/Startup.qml");
    assert.match(startup, /XDG_RUNTIME_DIR/);
    assert.match(startup, /HYPRLAND_INSTANCE_SIGNATURE/,
        "a lingering user manager must still distinguish compositor sessions");
    assert.match(startup, /text\(\)\.trim\(\) !== root\.sessionKey/,
        "service reloads in one compositor session must not reapply login policy");
    assert.match(startup, /error === FileViewError\.FileNotFound/,
        "an absent marker must be treated as a fresh login");
    assert.match(startup, /else \{[\s\S]{0,180}?root\.finish\(false\)/,
        "permission and IO failures must not be mistaken for a fresh login");
});

test("reminder manager and shell-wide refresh IPC are wired to the action", () => {
    const registry = read("Common/PanelRegistryData.js");
    const shell = read("shell.qml");
    const manager = read("Popovers/ReminderPopover.qml");
    assert.match(indicators, /panelName:\s*"reminders"/);
    assert.match(registry,
        /name:\s*"reminders"[^\n]+moduleId:\s*"indicators"[^\n]+ReminderPopover\.qml/);
    assert.match(shell, /target:\s*"reminders"[\s\S]{0,120}?Reminders\.refresh\(\)/);
    // The presets are the lengths Settings offers as the indicator's default,
    // so the default always lands on one of them.
    const countdown = load("CountdownHelpers.js");
    assert.deepEqual([...countdown.PRESET_MINUTES], [5, 15, 30, 60]);
    assert.match(read("Common/SettingsHelpers.js"),
        /reminderMinutes: function\(v, d\) \{ return enumIn\(v, \[5, 15, 30, 60\], d\); \}/);
    assert.match(manager, /model:\s*Countdown\.PRESET_MINUTES/);
    assert.match(manager,
        /Countdown\.initialReminderChoice\(Settings\.modOpts\.indicators\.reminderMinutes\)/);
    assert.match(manager, /Countdown\.reminderChoice\(lastPreset, otherInput\.text\)/);
    assert.match(manager, /validator:\s*IntValidator \{ bottom: 1 \}/);
    assert.match(manager, /What for\? \(optional\)/);
    assert.match(manager, /root\.clearArmed \? "Confirm clear all" : "Clear all"/);
    assert.match(manager, /Reminders\.cancel\(reminderRow\.modelData\.id\)/);
    assert.match(manager, /"Cancel %1", \[reminderRow\.message\]/);
});

test("the reminders popover follows the shared popover rules", () => {
    const manager = read("Popovers/ReminderPopover.qml");
    // One header, Clear all on its right.
    assert.match(manager,
        /PopoverHeader \{\s*glyph: "notifications_active"\s*glyphColor: Reminders\.count > 0 \? Theme\.accentText : Theme\.textMid\s*title: "Reminders"\s*ActionButton \{\s*id: clearAction\s*visible: Reminders\.count > 0/);
    // The chosen time is a raised segment, never an accent fill, and the
    // group is a radio group the arrow keys move through.
    const preset = manager.match(/delegate: Rectangle \{\s*id: preset[\s\S]*?\n {20}\}\n/)[0];
    assert.match(preset, /color: on \? Theme\.segmentSelected : "transparent"/);
    assert.doesNotMatch(preset, /Theme\.accent\b/);
    assert.match(preset, /Accessible\.role: Accessible\.RadioButton/);
    assert.match(preset, /Accessible\.checked: on/);
    assert.match(preset, /DrawerFormat\.segmentTarget\(event\.key, index,/);
    assert.match(preset, /font\.family: Theme\.fontMenu/);
    assert.match(manager, /radius: Theme\.concentricRadius\(presetTrack\.radius, presetTrack\.inset\)/);
    // The one primary action, sized from its label like every other.
    assert.match(manager,
        /ActionButton \{\s*id: addButton\s*anchors\.right: parent\.right\s*primary: true\s*glyph: "add"\s*label: "Add"\s*enabled: root\.selectedMinutes > 0/);
    assert.doesNotMatch(manager, /width:\s*56\b/, "no fixed-width Add pill");
    // Side-by-side controls share the row's height and corner.
    assert.match(manager,
        /component Field: Rectangle \{[\s\S]*?height: Theme\.inlineActionHeight\s*radius: Theme\.chipRadius/);
    assert.match(manager, /border\.color: invalid \? Theme\.red : focused \? Theme\.focusRing : Theme\.cardEdge/);
    // Enter in either field adds.
    for (const field of ["otherInput", "messageInput"]) {
        const body = manager.match(new RegExp(`id: ${field}[\\s\\S]*?Keys\\.onEnterPressed: root\\.addReminder\\(\\)`));
        assert.ok(body, `${field} adds on Enter`);
        assert.match(body[0], /Keys\.onReturnPressed: root\.addReminder\(\)/);
    }
    // The next reminder's pill is the accent; the × is quiet until hovered.
    assert.match(manager, /color: reminderRow\.soonest \? Theme\.accent : Theme\.tile/);
    assert.match(manager, /color: reminderRow\.soonest \? Theme\.textOnAccent : Theme\.textMid/);
    assert.match(manager, /color: hot \? Theme\.redBg : "transparent"/);
    assert.match(manager, /color: cancelButton\.hot \? Theme\.redText : Theme\.textLow/);
    // Nothing pending reads as a quiet dashed box.
    assert.match(manager, /visible: Reminders\.count === 0[\s\S]*?strokeStyle: ShapePath\.DashLine/);
    assert.match(manager, /"Nothing scheduled"/);
    assert.match(manager, /"Pick a time and press Add\."/);
});
