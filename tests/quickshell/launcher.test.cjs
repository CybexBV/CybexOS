const test = require("node:test");
const { untranslated } = require("./shell.cjs");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir, load } = require("./shell.cjs");

function read(rel) {
    return untranslated(fs.readFileSync(path.join(shellDir, rel), "utf8"));
}

test("the launcher is warm before the first shortcut press", () => {
    const window = read("LauncherWindow.qml");

    assert.match(window, /Rectangle \{\s*id: panel\s*clip: true/, "the card must paint on the software backend");
    assert.doesNotMatch(window, /ClippingRectangle/);
    assert.match(read("LauncherView.qml"), /delegate: Keycap \{[^}]*anchors.verticalCenter: trailing\.verticalCenter/,
        "removing a result detaches its keycaps from their parent");
    assert.match(window, /LauncherView\s*\{/);
    assert.match(window, /width:\s*launcherView\.implicitWidth/);
    assert.match(window, /height:\s*launcherView\.implicitHeight/);
    assert.doesNotMatch(window, /\bLoader\s*\{|launcherLoader/,
        "constructing LauncherView on demand adds cold-start latency");
});

test("opening claims focus immediately and preserves the first typed key", () => {
    const window = read("LauncherWindow.qml");
    const view = read("LauncherView.qml");

    assert.match(window, /keyboardFocus:\s*!Launcher\.open\s*\?\s*WlrKeyboardFocus\.None\s*:\s*dismissalGrab\.active\s*\?\s*WlrKeyboardFocus\.OnDemand\s*:\s*WlrKeyboardFocus\.Exclusive/);
    assert.match(window, /focus:\s*Launcher\.open/);
    assert.match(window, /!launcherView\.inputActiveFocus/);
    assert.match(window, /launcherView\.handleEarlyKey\(event\)/);

    assert.match(view, /function prepareOpen\(\): void/);
    assert.match(view,
        /search\.text = Launcher\.openRequest\.query;\s*selected = 0;\s*focusInput\(\);/s);
    assert.match(view, /Qt\.callLater\(\(\) => \{\s*if \(Launcher\.open\)\s*root\.focusInput\(\);/s);
    assert.match(view, /function handleEarlyKey\(event\): bool/);
    assert.match(view, /search\.insert\(search\.cursorPosition, event\.text\)/);
    assert.match(view, /focus:\s*Launcher\.open/);
});

test("the dismissal grab waits for layershell keyboard focus and keeps native text input", () => {
    const window = read("LauncherWindow.qml");
    const view = read("LauncherView.qml");
    assert.match(window, /import QtQuick\.Window/);
    assert.match(window, /readonly property bool keyboardActive:\s*root\.contentItem\.Window\.active/);
    assert.match(window, /onKeyboardActiveChanged:\s*\{\s*if \(keyboardActive && Launcher\.open\)\s*dismissalGrabReady = true;/);
    assert.match(window, /root\.dismissalGrabReady = Launcher\.open && root\.keyboardActive;/);
    assert.match(window, /HyprlandFocusGrab\s*\{[\s\S]*?active:\s*Launcher\.open && root\.dismissalGrabReady/);
    // Disabling Qt's input method or making the field read-only loses native
    // IME/Compose support and does not repair the compositor's stale grab.
    assert.doesNotMatch(read("shell.qml"), /QT_IM_MODULE/);
    assert.doesNotMatch(view, /readOnly:\s*true|inputMethodHints:\s*Qt\.Imh/);
});

test("the app directory keeps every match in a fixed scrolling viewport", () => {
    const view = read("LauncherView.qml");
    const providers = read("Common/LauncherProviders.qml");
    const appRows = providers.slice(providers.indexOf("readonly property var appRows"),
        providers.indexOf("readonly property var windowRows"));
    const results = view.slice(view.indexOf("// ---- Results"),
        view.indexOf("// ---- Empty state"));

    assert.doesNotMatch(appRows, /slice\(0, root\.maxResults\)/,
        "the provider must not discard apps below the first viewport");
    // At most six two-line rows tall; a selected clipboard image adds its
    // preview inside that viewport rather than growing the card, as Whiz's
    // taller row does.
    assert.match(results,
        /height:\s*Math\.min\(Math\.min\(root\.visibleRows \* root\.rowHeight, root\.rows\.length \* root\.rowHeight\s*\+ \(root\.selectedPreview \? root\.previewRowHeight - root\.rowHeight : 0\)\s*\+ \(root\.asking \? root\.askRowHeight - root\.rowHeight : 0\)\),/);
    assert.match(view, /fullHeight: padding \* 2 \+ tabHeight \+ searchHeight\s*\+ visibleRows \* rowHeight \+ listPad \* 2 \+ footHeight/,
        "the window's fixed envelope must hold the whole card");
    assert.match(results, /interactive:\s*contentHeight > height/);
    assert.match(results, /boundsBehavior:\s*Flickable\.StopAtBounds/);
    assert.match(results, /ScrollChrome\s*\{[\s\S]*target:\s*resultList/);
    assert.match(view,
        /resultList\.positionViewAtIndex\(selected, ListView\.Contain\)/,
        "keyboard navigation must reveal selections beyond the first viewport");
});

test("clipboard refreshes are generation-safe and password-aware", () => {
    const providers = read("Common/LauncherProviders.qml");
    const store = untranslated(fs.readFileSync(path.resolve(__dirname,
        "../../assets/scripts/clipboard-history-store"), "utf8"));

    assert.doesNotMatch(providers,
        /function refreshClipboard\(\)[\s\S]{0,180}clipboardListProc\.running = false/,
        "refreshing must not overlap a cancelled process with its replacement");
    assert.match(providers,
        /clipboardListProc\.generation = clipboardRefreshGeneration/);
    assert.match(providers,
        /if \(generation !== root\.clipboardRefreshGeneration\)[\s\S]*clipboardRefreshRestart\.restart\(\)/);
    assert.match(providers, /clipboard-history-store/);
    assert.match(store, /passwordmanagerhint\|x-kde-secret\|keepassxc\|concealed/i);
    assert.match(store, /cliphist -max-items 500 store/,
        "the continuously running history must retain a bounded number of entries");
});

test("the launcher defaults to Apps and exposes the discoverable provider tabs", () => {
    const view = read("LauncherView.qml");
    const providers = read("Common/LauncherProviders.qml");

    assert.match(providers, /property string selectedProviderId:\s*"apps"/);
    assert.match(providers,
        /activeProvider:\s*prefixActive\s*\?\s*prefixedProvider\s*:\s*ProviderHelpers\.providerById\(selectedProviderId\)/s);
    assert.match(view, /readonly property var tabs:\s*LauncherProviders\.tabProviders/);
    assert.match(view,
        /apps:\s*"All",\s*applications:\s*"Apps",\s*files:\s*"Files",\s*actions:\s*"Actions",\s*emoji:\s*"Emoji",\s*clipboard:\s*"History"/s);
    // Super+Space always opens plain Apps; only `launcher open <id>` asks
    // for another tab.
    assert.match(view,
        /function prepareOpen\(\): void \{\s*LauncherProviders\.selectedProviderId = Launcher\.openRequest\.tab;/s);
    const launcher = read("Common/Launcher.qml");
    assert.match(launcher,
        /function toggle\(targetScreen\) \{[\s\S]*?openRequest = \{ tab: "apps", query: "" \};/);
    assert.match(view,
        /function selectTab\(providerId\): void \{\s*LauncherProviders\.selectedProviderId = providerId;\s*search\.text = "";/s);
    assert.match(view, /Qt\.ControlModifier[\s\S]*Qt\.Key_Tab[\s\S]*cycleTab/);
    assert.match(view,
        /Qt\.Key_Left\) \{\s*cycleTab\(-1\);[\s\S]*Qt\.Key_Right\) \{\s*cycleTab\(1\);/);
    assert.doesNotMatch(view,
        /Qt\.NoModifier[\s\S]{0,80}Qt\.Key_(?:Left|Right)/,
        "empty-input arrow navigation must tolerate compositor keyboard flags");
    assert.match(view, /Accessible\.role:\s*Accessible\.PageTab/);
});

test("the launcher's layer surface is the card's envelope, not the output", () => {
    const window = read("LauncherWindow.qml");

    // The compositor blurs every pixel of the layer surface: a full-output
    // overlay blurred ~8 MP on a 4K output each frame for a 460 px card.
    const anchors = window.match(/anchors \{([^}]*)\}/)?.[1] ?? "";
    assert.match(anchors, /top: true/);
    assert.match(anchors, /left: true/);
    assert.doesNotMatch(anchors, /right|bottom/,
        "anchoring opposite edges stretches the surface across the output");
    assert.match(window, /exclusionMode:\s*ExclusionMode\.Ignore/,
        "margins must count from the output edge, not from the bar's zone");
    assert.match(window, /implicitWidth:\s*launcherView\.implicitWidth \+ root\.shadowPad \* 2/);
    // A fixed envelope: the surface must not follow the card's animated
    // height, or every result-count change reconfigures and reblurs it.
    assert.match(window, /implicitHeight:\s*root\.travel \+ launcherView\.fullHeight \+ root\.shadowPad \* 2/);
    assert.match(window, /top:\s*root\.cardTop - root\.travel - root\.shadowPad/);
    assert.match(window,
        /left:\s*Math\.max\(0,\s*Math\.round\(\(root\.outputWidth - launcherView\.implicitWidth\) \/ 2\) - root\.shadowPad\)/);
    assert.match(window, /y:\s*root\.shadowPad \+ root\.travel/);
    // The view's envelope comes from the output: the window is sized from the
    // view, so reading the window back would shrink the card on every pass.
    assert.match(window, /outputWidth:\s*root\.screen \? root\.screen\.width : 0/);
    assert.match(window, /availableWidth:\s*root\.outputWidth > 0/);
    assert.match(window, /availableHeight:\s*root\.outputHeight > 0/);
    assert.doesNotMatch(window, /root\.(?:width|height)\b/);
    // Outside clicks now land on other surfaces; the focus grab closes.
    assert.match(window, /HyprlandFocusGrab \{[\s\S]*?onCleared:\s*Launcher\.close\(\)/);
});

test("a closed launcher stops feeding its query to the providers", () => {
    const view = read("LauncherView.qml");
    const window = read("LauncherWindow.qml");
    const providers = read("Common/LauncherProviders.qml");

    // A `$` query binds every toplevel's title and focus, and the History tab
    // re-reads cliphist on each copy; neither is on screen once closed.
    assert.match(view,
        /function resetForClose\(\): void \{\s*LauncherProviders\.selectedProviderId = "apps";\s*search\.text = "";/s);
    assert.match(window,
        /onVisibleChanged:\s*\{\s*if \(!visible\)\s*launcherView\.resetForClose\(\);/s,
        "the reset waits for the fade-out to unmap the window");
    // The emoji paste lands after the fade; it must not depend on the query.
    const paste = providers.match(/id:\s*pasteTimer[\s\S]*?\n    \}/)?.[0] ?? "";
    assert.ok(paste !== "");
    assert.doesNotMatch(paste, /\b(?:query|term|rows|activeProvider\w*)\b/);
});

test("result navigation wraps, pages by six, and Escape clears before closing", () => {
    const view = read("LauncherView.qml");
    const window = read("LauncherWindow.qml");

    assert.match(view,
        /Qt\.Key_Down \|\| event\.key === Qt\.Key_Tab\) \{\s*wrapSelection\(1\);/s);
    assert.match(view, /Qt\.Key_Up\) \{\s*wrapSelection\(-1\);/s);
    assert.match(view, /Qt\.Key_PageDown\) \{\s*pageSelection\(6\);/s);
    assert.match(view, /Qt\.Key_PageUp\) \{\s*pageSelection\(-6\);/s);
    assert.match(view,
        /Qt\.Key_Escape\) \{\s*if \(query !== ""\) \{\s*search\.text = "";\s*selected = 0;\s*\} else \{\s*Launcher\.close\(\);/s);
    assert.doesNotMatch(window, /Keys\.onEscapePressed:\s*Launcher\.close\(\)/,
        "the early-focus path must preserve two-stage Escape behavior");
});

test("clipboard, emoji, and action providers have installed data sources", () => {
    const providers = read("Common/LauncherProviders.qml");
    const packages = fs.readFileSync(path.resolve(__dirname, "../../nix/modules/applications.nix"), "utf8");
    const actions = JSON.parse(read("launcher-actions.json"));

    assert.match(providers,
        /wl-paste --type text --watch [\s\S]{0,100}?clipboard-history-store/);
    assert.match(providers,
        /wl-paste --type image --watch [\s\S]{0,100}?clipboard-history-store/);
    assert.match(providers, /\/etc\/cybexos\/emoji-test\.txt/);
    assert.match(providers, /watchChanges:\s*true/);
    assert.match(packages, /\bcliphist\b/);
    assert.match(packages, /unicode-emoji/);
    // The AI agent entries moved into the built-in catalogue, gated on the
    // developer tools that install the agents; the file is the user's own.
    assert.deepEqual(actions, []);
    const catalogue = Object.fromEntries(load("LauncherProviders.js").BUILTIN_ACTIONS
        .map(action => [action.id, action]));
    assert.deepEqual(catalogue["ai-agent-launch"].command,
        ["cybex", "agent", "--window"]);
    assert.deepEqual(catalogue["ai-agent-choose"].command,
        ["cybex", "agent", "--window", "--pick"]);
});

test("emoji activation pastes into the previously active window", () => {
    const providers = read("Common/LauncherProviders.qml");
    const activate = providers.slice(providers.indexOf("function activate(row"));
    const emojiActivation = activate.slice(activate.indexOf('case "emoji":'),
        activate.indexOf('case "actions":'));

    assert.match(emojiActivation, /root\.pasteText\(row\.value\)/);
    assert.match(providers,
        /function pasteText\(value\): void \{[\s\S]*Quickshell\.clipboardText = text;[\s\S]*Launcher\.close\(\);[\s\S]*pasteTimer\.restart\(\);/);
    assert.match(providers,
        /id:\s*pasteTimer[\s\S]*Theme\.launcherFadeOutDuration[\s\S]*!Launcher\.open[\s\S]*"wtype", "-M", "shift", "-k", "Insert", "-m", "shift"/,
        "pasting must wait until the launcher has returned keyboard focus");
});

test("Super+Space uses Hyprland's in-process global shortcut", () => {
    const shell = read("shell.qml");
    const bindings = untranslated(fs.readFileSync(path.resolve(shellDir, "../hypr/bindings.lua"), "utf8"));

    assert.match(shell, /GlobalShortcut\s*\{/);
    assert.match(shell, /appid:\s*"quickshell"/);
    assert.match(shell, /name:\s*"launcherToggle"/);
    assert.match(shell, /onPressed:\s*Launcher\.toggle\(\)/);
    assert.match(bindings,
        /mainMod \.\. " \+ SPACE", hl\.dsp\.global\("quickshell:launcherToggle"\)/);
    assert.doesNotMatch(bindings, /qs ipc call launcher toggle/);
});

test("launcher IPC opens a requested tab, and Super+Ctrl+V opens History", () => {
    const window = read("LauncherWindow.qml");
    const launcher = read("Common/Launcher.qml");
    const view = read("LauncherView.qml");
    const bindings = untranslated(fs.readFileSync(path.resolve(shellDir, "../hypr/bindings.lua"), "utf8"));

    assert.match(window,
        /target: "launcher"[\s\S]*function open\(providerId: string\): void \{\s*Launcher\.openProvider\(providerId\);/);
    assert.match(launcher,
        /function openProvider\(providerId, targetScreen\) \{\s*openRequest = ProviderHelpers\.openTarget\(providerId\);\s*if \(open\) \{\s*targetRequested\(\);\s*return;\s*\}\s*show\(targetScreen\);/,
        "opening an open launcher switches tabs instead of closing it");
    assert.match(view, /function onTargetRequested\(\) \{\s*root\.selectTab\(Launcher\.openRequest\.tab\);/);
    assert.match(bindings,
        /mainMod \.\. " \+ CTRL \+ V", hl\.dsp\.global\("quickshell:clipboardHistory"\),\s*\{ description = "Clipboard: Clipboard history" \}/);
});

test("argument mode turns the field into a prompt that Escape backs out of", () => {
    const view = read("LauncherView.qml");
    const providers = read("Common/LauncherProviders.qml");

    // A typed URL or path must not be read as a provider prefix.
    assert.match(providers,
        /prefixedProvider: argumentMode \? null\s*: ProviderHelpers\.prefixedProviderFor\(query\)/);
    assert.match(providers, /if \(root\.argumentMode\)\s*return root\.pendingRows;/);
    assert.match(providers,
        /if \(\(action\.argument \|\| action\.choices\) && argument === undefined\) \{\s*root\.beginArgument\(action\);/);
    assert.match(providers,
        /function beginArgument\(action\): void \{\s*root\.pendingReturnQuery = root\.query;/);
    assert.match(providers,
        /function cancelPending\(\): bool \{[\s\S]*?root\.inputReplaced\(text\);/);
    assert.match(view, /pendingAction\.argument \? I18n\.tr\(pendingAction\.argument\.placeholder\)/);
    assert.match(view,
        /event\.key === Qt\.Key_Escape && argumentMode\) \{[^}]*LauncherProviders\.cancelPending\(\);/);
    assert.match(view, /function onInputReplaced\(text\) \{\s*search\.text = text;/);
    // Removing a web app takes a second Enter on the same row.
    assert.match(providers,
        /if \(row\.kind === "choice" && !row\.confirm\) \{\s*root\.confirmChoice = row\.value;\s*return;/);
    assert.match(providers, /onQueryChanged: \{\s*root\.confirmChoice = "";/);
    // Every way out of the launcher leaves the prompt behind.
    for (const fn of ["prepareOpen", "resetForClose", "selectTab"])
        assert.match(view, new RegExp(`function ${fn}\\([^)]*\\): void \\{[^}]*LauncherProviders\\.resetPending\\(\\);`), fn);
});

test("typed arguments run as argv without a shell; fixed commands report failure", () => {
    const providers = read("Common/LauncherProviders.qml");
    const run = providers.slice(providers.indexOf("function runAction(action, argument)"),
        providers.indexOf("function beginArgument(action)"));

    assert.match(run, /ProviderHelpers\.expandCommand\(action\.command, root\.home, argument\)/);
    assert.match(run, /root\.pendingCommand = argument !== undefined \? argv\s*:/,
        "a value the user typed is never handed to sh");
    assert.match(run, /\["sh", "-c", '"\$@" \|\| notify-send/);
    assert.match(run, /commandTimer\.interval = Theme\.launcherFadeOutDuration\s*\+ \(action\.settle \?/,
        "captures start once the launcher has left the screen");
    assert.match(run, /Settings\.showSetting\(page, key\)/);
    assert.match(providers, /ProviderHelpers\.availableActions\(\s*ProviderHelpers\.BUILTIN_ACTIONS, \{\s*developerTools: Settings\.developerToolsConfigured\s*\}/);
    assert.match(providers, /const matches = ProviderHelpers\.rankedBlendRows\(root\.appRows, root\.actions, root\.term\);/);
});

test("clipboard entries paste on Enter, copy on Shift+Enter, and pin on Ctrl+P", () => {
    const view = read("LauncherView.qml");
    const providers = read("Common/LauncherProviders.qml");

    assert.match(providers,
        /case "clipboard":\s*root\.useClipboardEntry\(row, !copyOnly\);/);
    // Decoded straight into wl-copy, with the cliphist line as a positional
    // argument; the paste waits for the copy and then for the fade-out.
    assert.match(providers,
        /\["sh", "-c", 'printf "%s" "\$1" \| cliphist decode \| wl-copy >\/dev\/null 2>&1',\s*"sh", row\.raw\]/);
    const copy = providers.slice(providers.indexOf("id: clipboardCopyProc"));
    assert.match(copy, /if \(code === 0 && root\.pastePending\) \{\s*pasteTimer\.restart\(\);/);
    assert.match(view,
        /Qt\.ControlModifier && event\.key === Qt\.Key_P\s*&& LauncherProviders\.canPin\(rows\[selected\]\)\) \{\s*LauncherProviders\.togglePin\(rows\[selected\]\);/);
    // The one hint the History tab adds names the key.
    assert.match(view, /id: clipboardHint[\s\S]*?"Ctrl\+P unpin" : "Ctrl\+P pin"/);
    assert.match(providers, /\["python3", root\.clipboardTool, "pin", "--notify", row\.raw\]/);
    assert.match(providers, /path: root\.dataHome \+ "\/cybexos\/clipboard\/pins\.json"/);
    // A selected image shows its picture inside the row; others only a thumb.
    assert.match(view, /readonly property bool previewing: isSelected && !!modelData\.thumbnail/);
    assert.match(view, /name: "pin"/);
});

test("the password-manager hint keeps a secret out of the history", () => {
    const store = untranslated(fs.readFileSync(path.resolve(__dirname,
        "../../assets/scripts/clipboard-history-store"), "utf8"));
    assert.match(store, /case \$\{CLIPBOARD_STATE:-\} in[\s\S]*?sensitive\) discard ;;/);
    assert.ok(store.indexOf("CLIPBOARD_STATE") < store.indexOf("exec cliphist"));
});

test("a plain query nothing matches offers Ask Whiz, reading the assistant only then", () => {
    const providers = read("Common/LauncherProviders.qml");
    const rows = providers.slice(providers.indexOf("readonly property var rows:"),
        providers.indexOf("readonly property bool busy:"));
    const plain = rows.slice(rows.indexOf("default:"));

    // Only the Apps list's default case: prefixes and prompts return earlier
    // with their own empty states.
    assert.ok(rows.indexOf("if (root.argumentMode)") < rows.indexOf("askRows"));
    assert.equal((rows.match(/askRows/g) || []).length, 1);
    assert.match(plain,
        /return \(matches\.length > 0 \? matches\s*: ProviderHelpers\.askRows\(root\.term, root\.assistantState\(\)\)\)\.concat\(files\);/,
        "a list of matches must not depend on the assistant's state");
    const state = providers.match(/function assistantState\(\) \{[\s\S]*?\n    \}/)?.[0] ?? "";
    for (const name of ["available", "connected", "busy", "screenAttached", "capturing"])
        assert.match(state, new RegExp(`${name}: Assistant\\.${name}`), name);
    assert.match(state, /away: GameMode\.active/);
});

test("Ask Whiz closes the launcher, then asks as Super+I and Enter would", () => {
    const providers = read("Common/LauncherProviders.qml");
    const shell = read("shell.qml");
    const activate = providers.slice(providers.indexOf("function activate(row"),
        providers.indexOf("function canRemove(row)"));
    const ask = providers.slice(providers.indexOf("function askAssistant(question)"),
        providers.indexOf("id: pinsView"));
    const timer = ask.slice(ask.indexOf("id: askTimer"));
    assert.ok(timer.includes("onTriggered"));

    assert.match(activate, /case "assistant":\s*root\.askAssistant\(row\.question\);/);
    // The launcher lets go of the keyboard before the assistant's box can
    // want it: closed at once, the question handed over after the fade-out.
    assert.match(ask,
        /const text = String\(question \|\| ""\)\.trim\(\);\s*if \(text === ""\)\s*return;\s*root\.pendingQuestion = text;\s*Launcher\.close\(\);\s*askTimer\.restart\(\);/);
    assert.match(timer, /interval: Theme\.launcherFadeOutDuration \+ 40/);
    assert.match(timer,
        /ProviderHelpers\.askHandoff\(root\.pendingQuestion,\s*root\.assistantState\(\)\);\s*root\.pendingQuestion = "";/);
    // The same call as the assistant's `ask` IPC: a new conversation, and
    // send() itself keeps the question behind the sign-in prompt when no
    // agent is signed in.
    assert.match(timer,
        /handoff\.mode === "send"\) \{[^}]*Assistant\.ask\(handoff\.text\);/);
    assert.match(shell,
        /function ask\(text: string\): void \{\s*Assistant\.ask\(text\);/);
    assert.match(timer,
        /handoff\.mode === "draft"\) \{[^}]*Assistant\.draft = handoff\.text;\s*Assistant\.openFresh\(true\);/);
    // Nothing about the screen is attached on the launcher's behalf.
    assert.doesNotMatch(ask, /attachScreen|askAboutScreen|screenPath|screenshot/);
});

test("the Ask Whiz row shows a listening Whiz, the quoted query and the Enter key", () => {
    const view = read("LauncherView.qml");
    const results = view.slice(view.indexOf("// ---- Results"),
        view.indexOf("// ---- Empty state"));
    const askRow = view.slice(view.indexOf("component AskWiz: Item"));

    assert.match(view, /import "Assistant"/);
    assert.match(view, /readonly property bool asking: rows\.length > 0 && rows\[0\]\.kind === "ask"/);
    assert.match(view, /askRowHeight: Theme\.scaled\(58\)/);
    assert.match(view, /askWizSize: Theme\.scaled\(52\)/);
    // The ordinary row stays single-line. Whiz exists only while his row is
    // listed, drawn over it rather than in the delegate: every key rebuilds
    // the delegates, and must not rebuild him.
    assert.match(results, /height: asking \? root\.askRowHeight\s*: previewing \? root\.previewRowHeight : root\.rowHeight/);
    assert.equal((view.match(/visible: !resultRow\.asking/g) || []).length, 3,
        "the icon, the title lines and the trailing keys step aside for Whiz's row");
    const delegate = results.slice(results.indexOf("delegate:"), results.indexOf("// Whiz over the list"));
    assert.ok(delegate.length > 0);
    assert.doesNotMatch(delegate, /AskWiz|\bWiz \{/);
    assert.match(results,
        /Loader \{\s*active: root\.asking\s*width: resultList\.width\s*height: root\.askRowHeight\s*sourceComponent: AskWiz \{\}/);
    assert.match(view, /readonly property string askQuote: asking \? rows\[0\]\.subtitle : ""/);

    // Curious, hands out for what is handed to him: a pose that moves once
    // as it arrives, then holds still.
    assert.match(askRow, /Wiz \{[\s\S]*?width: root\.askWizSize[\s\S]*?pose: "curious"/);
    assert.equal(load("WizRig.js").light("curious", false), "ready", "his star lit, not at work");
    assert.doesNotMatch(askRow, /recording:|animated:/,
        "he never loops, and keeps the shared motion gate");
    assert.match(askRow, /text: "Ask Whiz"/);
    // A typed "<b>" is shown, not interpreted.
    assert.match(askRow, /text: "“" \+ root\.askQuote\s*textFormat: Text\.PlainText[\s\S]*?elide: Text\.ElideRight/);
    assert.match(askRow, /id: closingQuote\s*text: "”"/);
    assert.match(askRow, /text: "Enter" \/\/ i18n: untranslated \(key name\)/);
});

test("launcher match highlights use the contrast-checked accent text token", () => {
    const view = read("LauncherView.qml");
    const fn = view.slice(view.indexOf("function highlight("), view.indexOf("function highlight(") + 600);
    assert.match(fn, /\$\{Theme\.accentText\}/);
    assert.doesNotMatch(fn, /\$\{Theme\.accent\}/);
});

test("Enter during pending file or calculator search waits for the new result instead of acting on stale rows", () => {
    const providers = read("Common/LauncherProviders.qml");
    assert.match(providers, /property bool fileOpenPending: false/);
    assert.match(providers, /case "files":\s*if \(root\.fileLoading\) \{\s*root\.fileOpenPending = true;\s*break;\s*\}/);
    assert.match(providers, /if \(root\.fileOpenPending\) \{\s*root\.fileOpenPending = false;\s*if \(Launcher\.open && root\.fileResults\.length > 0\)/);
    assert.match(providers, /function resetPending\(\): void \{[\s\S]*?root\.calcCopyPending = false;\s*root\.fileOpenPending = false;/);
});

test("the All tab suggests, blends, and offers Files without reading folders unasked", () => {
    const providers = read("Common/LauncherProviders.qml");
    const view = read("LauncherView.qml");
    const rows = providers.slice(providers.indexOf("readonly property var rows:"),
        providers.indexOf("readonly property bool busy:"));
    const plain = rows.slice(rows.indexOf("default:"));
    assert.match(plain, /if \(root\.term === ""\)\s*return ProviderHelpers\.suggestedRows\(root\.appRows, root\.actions, root\.defaultAppIds\);/);
    assert.match(plain, /ProviderHelpers\.fileSearchRow\(root\.term\)/);
    assert.match(rows, /case "applications":\s*return root\.appRows;/);
    // fd starts only from the Files provider ("/" or the row that types it).
    const fd = providers.slice(providers.indexOf("id: fileDebounce"), providers.indexOf("id: fileProc"));
    assert.match(fd, /"fd"/);
    assert.match(providers, /if \(search\.providerId === "files" && search\.term\.length >= 2\) \{/);
    assert.match(providers, /case "file-search":\s*\/\/[^\n]*\n\s*root\.inputReplaced\(ProviderHelpers\.providerById\("files"\)\.prefix \+ row\.value\);/);
    // Shortcuts come from the live keybindings, read while the launcher is open.
    assert.match(providers, /function shortcutKeys\(row\) \{[\s\S]*?Keybindings\.keysFor\(binding\)/);
    assert.match(view, /Claim \{\s*active: Launcher\.open && !Keybindings\.loaded\s*onClaimed: Keybindings\.refresh\(\)/);
    assert.match(view, /Claim \{\s*active: Launcher\.open && !DefaultApplications\.loaded\s*onClaimed: DefaultApplications\.refresh\(\)/);
    // The query row, tabs, two-line rows and the footer's key hints.
    assert.ok(view.indexOf("// ---- Query") < view.indexOf("// ---- Provider tabs"));
    assert.match(view, /label: "Esc" \/\/ i18n: untranslated \(key name\)/);
    assert.match(view, /text: "Navigate"/);
    assert.match(view, /text: root\.enterHint/);
    assert.match(view, /model: resultRow\.keys/);
});
