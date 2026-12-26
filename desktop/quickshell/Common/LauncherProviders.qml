pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import "KeybindEditor.js" as KeybindEditor
import "LauncherProviders.js" as ProviderHelpers
import "ProcHelpers.js" as ProcHelpers
import "WindowCommands.js" as WindowCommands

// All command-palette data and side effects live here. LauncherView only
// renders normalized rows, so adding a provider no longer expands the view's
// input, result and activation branches independently.
Singleton {
    id: root

    property string query: ""
    property string selectedProviderId: "apps"
    readonly property int maxResults: 8
    readonly property var tabProviders: ProviderHelpers.TAB_IDS.map(id =>
        ProviderHelpers.providerById(id))

    // Argument mode: an action that needs one value (a web address, a Git
    // repository, which web app to remove) turns the search field into its
    // prompt. The query typed before it is restored when the user backs out.
    property var pendingAction: null
    property string pendingReturnQuery: ""
    // The web app a first Enter chose to remove; the second Enter removes it.
    property string confirmChoice: ""
    readonly property bool argumentMode: pendingAction !== null
    // The view owns the text field; this asks it to replace the text.
    signal inputReplaced(string text)

    // While a prompt is open its text is the value, never a provider prefix:
    // a URL or path may well start with "/" or ":".
    readonly property var prefixedProvider: argumentMode ? null
        : ProviderHelpers.prefixedProviderFor(query)
    readonly property bool prefixActive: prefixedProvider !== null
    readonly property var activeProvider: prefixActive ? prefixedProvider
        : ProviderHelpers.providerById(selectedProviderId)
    readonly property string activeProviderId: activeProvider.id
    readonly property string mode: prefixActive ? activeProvider.prefix : ""
    readonly property string term: prefixActive
        ? ProviderHelpers.termFor(query, activeProvider) : query.trim()

    property var fileResults: []
    property int fileGeneration: 0
    property bool fileQueued: false
    // True until this query has its first usable result or finishes empty.
    property bool fileLoading: false
    property string fileError: ""
    property string calcResult: ""
    property bool calcLoading: false
    property string calcError: ""

    property var clipboardEntries: []
    property bool clipboardLoading: false
    property string clipboardError: ""
    property int clipboardRefreshGeneration: 0
    property var emojiEntries: []
    property bool emojiLoading: true
    // emoji-test.txt is ~600 KB parsed on the UI thread; nothing reads it
    // until the Emoji provider is first shown.
    property bool emojiRequested: false
    property string emojiError: ""
    property bool pastePending: false
    property var userActions: []
    property string actionsError: ""

    readonly property string home: Quickshell.env("HOME")
    readonly property string dataHome: Quickshell.env("XDG_DATA_HOME") || (home + "/.local/share")
    readonly property string clipboardTool: Quickshell.shellDir + "/scripts/clipboard-tool.py"
    readonly property string pinDir: dataHome + "/cybexos/clipboard/pins"
    property var clipboardPins: []
    property var clipboardPreviews: ({})
    property string clipboardPreviewKey: ""
    // The shared web-app list (WebApps.qml), read again when a prompt opens.
    readonly property var webApps: WebApps.apps
    readonly property bool webAppsLoading: WebApps.loading
    readonly property string webAppsError: WebApps.error
    // argv of the catalogue command waiting for the launcher to fade out.
    property var pendingCommand: []
    // The question for Ask Cybex waiting for the same.
    property string pendingQuestion: ""

    // Each visible app's row fields and search text, read from the desktop
    // entries once per change of the list, not once per keystroke: reading an
    // entry's properties and lowering them was most of a keystroke's work.
    // The lowered fields score exactly as the entry would (appScore lowers
    // what it is given).
    readonly property var appIndex: DesktopEntries.applications.values
        .filter(app => !app.noDisplay)
        .map(app => {
            const name = app.name || "";
            const genericName = app.genericName || "";
            const keywords = app.keywords && typeof app.keywords.join === "function"
                ? app.keywords.join(" ") : "";
            return {
                app: app,
                appId: String(app.id || "").replace(/\.desktop$/i, "").toLowerCase(),
                title: name || I18n.tr("Application"),
                subtitle: genericName && genericName !== name
                    ? genericName : (app.comment || I18n.tr("Application")),
                icon: app.icon || "",
                search: {
                    name: name.toLowerCase(),
                    genericName: genericName.toLowerCase(),
                    id: String(app.id || "").toLowerCase(),
                    keywords: [keywords.toLowerCase()]
                }
            };
        })

    readonly property var appRows: {
        if (root.activeProviderId !== "apps" && root.activeProviderId !== "applications")
            return [];
        const term = root.term;
        const glyph = "apps";
        // Only the empty All tab ranks by use alone (its suggestions).
        const suggesting = term === "" && root.activeProviderId === "apps";
        const found = [];
        for (const entry of root.appIndex) {
            const score = ProviderHelpers.appScore(entry.search, term,
                Launcher.usageBoost(entry.app));
            if (score < 0)
                continue;
            found.push({
                providerId: "apps",
                kind: "app",
                appId: entry.appId,
                title: entry.title,
                subtitle: entry.subtitle,
                glyph: glyph,
                icon: entry.icon,
                app: entry.app,
                usage: suggesting ? Launcher.usageBoost(entry.app) : 0,
                score: score
            });
        }
        return found.sort((a, b) => b.score - a.score
                || a.title.localeCompare(b.title));
    }

    readonly property var windowRows: {
        if (root.activeProviderId !== "windows")
            return [];
        return Hyprland.toplevels.values.map(win => {
            const ipc = win.lastIpcObject || {};
            const windowClass = ipc.class || ipc.initialClass || I18n.tr("Hyprland window");
            return {
                providerId: "windows",
                kind: "window",
                title: win.title || I18n.tr("Untitled window"),
                subtitle: windowClass + (DesktopWorkspaces.isMinimized(win.address)
                    ? " · " + I18n.tr("Minimized") : "")
                    + root.workspaceDescription(win),
                glyph: root.activeProvider.glyph,
                win: win,
                score: ProviderHelpers.windowScore(win.title, windowClass,
                    root.term, win.activated)
            };
        }).filter(row => row.score >= 0)
            .sort((a, b) => b.score - a.score
                || a.title.localeCompare(b.title))
            .slice(0, root.maxResults);
    }

    function workspaceDescription(win) {
        const minimized = DesktopWorkspaces.minimizedWindow(win.address);
        if (!minimized && win.workspace && WindowCommands.workspaceKind(win.workspace) === "named")
            return " · " + I18n.format("Workspace %1", [win.workspace.name]);
        const workspaceId = minimized ? minimized.workspace : win.workspace ? win.workspace.id : 0;
        const workspace = DesktopWorkspaces.workspace(workspaceId);
        return workspace ? " · " + workspace.monitor + " · " + I18n.format("Workspace %1", [workspace.label]) : "";
    }

    // Entries for a feature the installation left out (developer tools)
    // never appear, typed or blended.
    // Built-in entries are shown in the session's language; their English
    // name stays a keyword, so either language finds them.
    readonly property var actions: ProviderHelpers.availableActions(
        ProviderHelpers.BUILTIN_ACTIONS, {
            developerTools: Settings.developerToolsConfigured
        }).map(action => Object.assign({}, action, {
            name: I18n.tr(action.name),
            subtitle: I18n.tr(action.subtitle),
            keywords: (action.keywords || []).concat([action.name])
        })).concat(userActions)

    readonly property var pendingRows: {
        const action = root.pendingAction;
        if (!action)
            return [];
        if (action.choices === "webapps")
            return ProviderHelpers.webAppChoiceRows(root.webApps, root.term,
                root.webApps.length, root.confirmChoice);
        // The row's title is a whole template ("Install web app from %1").
        return ProviderHelpers.argumentRows(action, root.term).map(row =>
            Object.assign({}, row, { title: I18n.format(row.titleFormat, row.titleArgs) }));
    }

    readonly property var rows: {
        if (root.argumentMode)
            return root.pendingRows;
        switch (root.activeProviderId) {
        case "files":
            return root.fileResults.slice(0, root.maxResults).map(path => ({
                providerId: "files",
                kind: "file",
                // fd marks a directory with a trailing slash. Keep the
                // original path for opening it and display its last name.
                title: path.replace(/\/$/, "").split("/").pop(),
                subtitle: path,
                glyph: root.activeProvider.glyph,
                path: path
            }));
        case "command":
            return root.term === "" ? [] : [{
                providerId: "command",
                kind: "command",
                title: I18n.format("Run %1", [root.term]),
                subtitle: I18n.tr("Explicit shell command"),
                glyph: root.activeProvider.glyph,
                command: root.term
            }];
        case "calculator":
            return root.calcResult === "" ? [] : [{
                providerId: "calculator",
                kind: "calc",
                title: root.calcResult,
                subtitle: I18n.tr("Press Enter to copy result"),
                glyph: root.activeProvider.glyph,
                value: root.calcResult,
                highlight: false
            }];
        case "web":
            return root.term === "" ? [] : [{
                providerId: "web",
                kind: "web",
                title: I18n.format("Search DuckDuckGo for “%1”", [root.term]),
                subtitle: "duckduckgo.com",
                glyph: root.activeProvider.glyph,
                value: root.term
            }];
        case "windows":
            return root.windowRows;
        case "clipboard":
            return ProviderHelpers.clipboardRows(root.clipboardEntries,
                root.term, root.maxResults, {
                    pins: root.clipboardPins,
                    previews: root.clipboardPreviews,
                    pinDir: root.pinDir
                });
        case "emoji":
            return ProviderHelpers.emojiRows(root.emojiEntries,
                root.term, root.maxResults);
        case "actions":
            return ProviderHelpers.actionRows(root.actions,
                root.term, root.actions.length);
        case "applications":
            return root.appRows;
        default: {
            // The All tab. Empty, it suggests the apps people use most, their
            // default apps and a few everyday actions. A typed query ranks
            // apps and up to three clearly matching actions together, so the
            // best match is first. One that matches nothing is offered to
            // Ask Cybex as a question; the assistant's state is read only then, so
            // it never rebuilds a list of matches. A last row offers the same
            // words to the Files tab, which searches only when chosen.
            if (root.term === "")
                return ProviderHelpers.suggestedRows(root.appRows, root.actions, root.defaultAppIds);
            const matches = ProviderHelpers.rankedBlendRows(root.appRows, root.actions, root.term);
            const fileRow = ProviderHelpers.fileSearchRow(root.term);
            const files = fileRow ? [Object.assign({}, fileRow, {
                title: I18n.format("Search files for “%1”", fileRow.titleArgs),
                subtitle: I18n.tr("Look by name in your home folder"),
                tag: I18n.tr("Files")
            })] : [];
            return (matches.length > 0 ? matches
                : ProviderHelpers.askRows(root.term, root.assistantState()).map(row => Object.assign({}, row, {
                    title: I18n.tr("Ask Cybex"),
                    subtitle: I18n.tr("No matching apps or actions")
                }))).concat(files);
        }
        }
    }

    // The desktop entries of the person's default file manager, terminal and
    // browser (DefaultApplications, read while the launcher is open), and the
    // binding that opens each (desktop/hypr/bindings.lua).
    readonly property var defaultRoles: [
        { role: "files", binding: "apps.files" },
        { role: "terminal", binding: "apps.terminal" },
        { role: "browser", binding: "apps.browser" }
    ]
    readonly property var defaultAppIds: defaultRoles.map(item =>
        String((DefaultApplications.roles[item.role] || {}).effective || "")
            .replace(/\.desktop$/i, "").toLowerCase()).filter(id => id !== "")
    readonly property var appBindings: {
        const map = {};
        for (const item of root.defaultRoles) {
            const id = String((DefaultApplications.roles[item.role] || {}).effective || "")
                .replace(/\.desktop$/i, "").toLowerCase();
            if (id !== "" && !map[id])
                map[id] = item.binding;
        }
        return map;
    }

    // The keys that run a row's app or action right now, as key-cap labels
    // (["Super", "E"]), or [] when it has no binding or the bindings are not
    // read yet. Keys come from the person's live keybindings, never a copy.
    function shortcutKeys(row) {
        if (!row || !Keybindings.loaded)
            return [];
        const binding = row.kind === "action" && row.action ? String(row.action.shortcut || "")
            : row.kind === "app" ? (root.appBindings[row.appId] || "") : "";
        if (binding === "")
            return [];
        const keys = Keybindings.keysFor(binding);
        return keys.length > 0 ? KeybindEditor.display(keys[0]) : [];
    }

    readonly property bool busy: argumentMode
        ? pendingAction.choices === "webapps" && webAppsLoading
        : activeProviderId === "files" ? fileLoading
        : activeProviderId === "calculator" ? calcLoading
        : activeProviderId === "clipboard" ? clipboardLoading
        : activeProviderId === "emoji" ? emojiLoading : false

    readonly property string error: argumentMode
        ? (pendingAction.choices === "webapps" ? webAppsError : "")
        : activeProviderId === "files" ? fileError
        : activeProviderId === "calculator" ? calcError
        : activeProviderId === "clipboard" ? clipboardError
        : activeProviderId === "emoji" ? emojiError
        : activeProviderId === "actions" ? actionsError : ""

    // Shown as it reads in the shell's language: the helpers' hints and
    // errors are English keys (tests/quickshell/i18n-keys.cjs).
    readonly property string emptyText: {
        if (root.argumentMode) {
            if (root.busy)
                return I18n.tr("Loading…");
            if (root.error !== "")
                return I18n.tr(root.error);
            if (root.pendingAction.choices === "webapps")
                return root.webApps.length === 0 ? I18n.tr("No web apps are installed")
                    : I18n.tr("No matching web apps");
            return I18n.tr(ProviderHelpers.argumentEmptyText(root.pendingAction, root.term));
        }
        if (root.activeProviderId === "files" && root.term.length < 2)
            return I18n.tr("Type at least two characters to search files");
        if (root.busy)
            return I18n.tr("Searching…");
        if (root.error !== "")
            return I18n.tr(root.error);
        if (root.activeProviderId === "command")
            return I18n.tr("Enter a shell command");
        if (root.activeProviderId === "web")
            return I18n.tr("Enter a web query");
        if (root.activeProviderId === "clipboard")
            return I18n.tr("Clipboard history is empty");
        if (root.activeProviderId === "emoji")
            return I18n.tr("No matching emoji");
        if (root.activeProviderId === "actions")
            return I18n.tr("No matching actions");
        if (root.activeProviderId === "applications")
            return I18n.tr("No matching apps");
        return I18n.tr("No matching results");
    }

    // The provider and term a query selects, worked out from the query itself:
    // in onQueryChanged the bindings from `query` to `activeProviderId` and
    // `term` may not have run yet, and reading them there missed a pasted
    // "= 12*7.5" or a quickly typed "/ab".
    function searchFor(text) {
        const prefixed = root.argumentMode ? null : ProviderHelpers.prefixedProviderFor(text);
        const provider = prefixed !== null ? prefixed : ProviderHelpers.providerById(root.selectedProviderId);
        return {
            providerId: provider.id,
            term: prefixed !== null ? ProviderHelpers.termFor(text, prefixed) : String(text).trim()
        };
    }

    // The last results stay in view while the next search waits out its
    // debounce, so the list does not blank on every key; a provider change or
    // a term too short to search clears them.
    onQueryChanged: {
        root.confirmChoice = "";
        root.fileError = "";
        root.calcError = "";
        root.calcCopyPending = false;
        root.cancelFileSearch();
        const search = root.searchFor(root.query);
        if (search.providerId === "files" && search.term.length >= 2) {
            root.fileLoading = true;
            fileDebounce.restart();
        } else {
            root.fileResults = [];
        }
        if (search.providerId === "calculator" && search.term !== "") {
            root.calcLoading = true;
            calcDebounce.restart();
        } else {
            calcDebounce.stop();
            root.calcLoading = false;
            root.calcResult = "";
        }
    }

    // Enter on a calculator or file result that is still being worked out waits
    // for the new result instead of acting on the previous query's stale row.
    property bool calcCopyPending: false
    property bool fileOpenPending: false

    onActiveProviderIdChanged: {
        if (root.activeProviderId === "clipboard")
            root.refreshClipboard();
        else if (root.activeProviderId === "emoji" && !root.emojiRequested) {
            // Whatever the pathless FileView reported before this is moot.
            root.emojiLoading = true;
            root.emojiError = "";
            root.emojiRequested = true;
        }
    }

    // `copyOnly` is Shift+Enter: a clipboard entry or emoji is copied
    // without being pasted into the previous window. `origin` is the row's
    // icon, for an app's window to grow out of.
    function activate(row, copyOnly, origin): void {
        if (!row)
            return;
        if (row.kind === "choice" && !row.confirm) {
            root.confirmChoice = row.value;
            return;
        }
        if (row.kind === "argument" || row.kind === "choice") {
            root.runAction(root.pendingAction, row.value);
            return;
        }
        switch (row.providerId) {
        case "apps":
            Launcher.recordLaunch(row.app);
            Pointer.launch(row.app, undefined, origin);
            Launcher.close();
            break;
        case "files":
            if (root.fileLoading) {
                root.openFirstFile();
                break;
            }
            AppEnvironment.openDefault(row.path);
            Launcher.close();
            break;
        case "command":
            Launcher.executeCommand(row.command);
            break;
        case "calculator":
            if (root.calcLoading) {
                root.calcCopyPending = true;
                break;
            }
            Quickshell.clipboardText = row.value;
            Launcher.close();
            break;
        case "web":
            AppEnvironment.openDefault("https://duckduckgo.com/?q=" + encodeURIComponent(row.value));
            Launcher.close();
            break;
        case "windows":
            // A stale result must not fall back to the active window. The
            // module restores hidden windows to their saved monitor first.
            if (row.win && DesktopWorkspaces.activate(row.win.address))
                Launcher.close();
            break;
        case "clipboard":
            root.useClipboardEntry(row, !copyOnly);
            break;
        case "emoji":
            if (copyOnly) {
                Quickshell.clipboardText = row.value;
                Launcher.close();
            } else {
                root.pasteText(row.value);
            }
            break;
        case "actions":
            root.runAction(row.action);
            break;
        case "assistant":
            root.askAssistant(row.question);
            break;
        case "file-search":
            // Typed as "/" would be: the Files tab lights and fd runs now.
            root.inputReplaced(ProviderHelpers.providerById("files").prefix + row.value);
            break;
        }
    }

    function canRemove(row): bool {
        return !!row && row.providerId === "clipboard";
    }

    // Shift+Delete on a pin unpins it; on history it deletes the entry.
    function remove(row): void {
        if (!root.canRemove(row))
            return;
        if (row.pinned) {
            root.togglePin(row);
            return;
        }
        if (clipboardDeleteProc.running)
            return;
        clipboardDeleteProc.command = ["sh", "-c",
            "printf '%s' " + root.shellQuote(row.raw) + " | cliphist delete"];
        clipboardDeleteProc.running = true;
    }

    // An action that needs a value opens its prompt instead of running; the
    // value then arrives here as `argument`.
    function runAction(action, argument): void {
        if (!action)
            return;
        if ((action.argument || action.choices) && argument === undefined) {
            root.beginArgument(action);
            return;
        }
        root.resetPending();
        Launcher.close();
        if (action.user && (Array.isArray(action.command) || action.command instanceof Array)
                && action.command.length > 0) {
            AppEnvironment.run(action.command);
            return;
        }
        if (action.settingsPage) {
            const page = action.settingsPage;
            const key = action.settingsKey || "";
            Qt.callLater(() => key !== "" ? Settings.showSetting(page, key)
                : Settings.showPanel(page));
            return;
        }
        if ((Array.isArray(action.command) || action.command instanceof Array)) {
            const argv = ProviderHelpers.expandCommand(action.command, root.home, argument);
            if (argv.length === 0)
                return;
            // A value the user typed reaches the helper as its own argv
            // element with no shell in between; those helpers report their
            // own outcome. A fixed command runs under a fixed wrapper whose
            // only job is to say so when it fails.
            root.pendingCommand = argument !== undefined ? argv
                : ["sh", "-c", '"$@" || notify-send --app-name=Cybex OS -- "$0 failed"'
                    + ' "The command exited with an error"', action.name].concat(argv);
            // Started once the launcher has left the screen, so a capture
            // never contains it and a new window takes focus from no one.
            commandTimer.interval = Theme.launcherFadeOutDuration
                + (action.settle ? 160 : 40);
            commandTimer.restart();
            return;
        }
        // These windows already live here. Closing releases the launcher's
        // keyboard grab, so the next event-loop turn can take focus.
        switch (action.id) {
        case "software":
            Qt.callLater(() => Software.show());
            break;
        case "updates-open":
            Qt.callLater(() => Updates.show());
            break;
        case "updates-check":
            Qt.callLater(() => Updates.check(true));
            break;
        case "welcome":
            Qt.callLater(() => Welcome.show(""));
            break;
        case "overview":
            Qt.callLater(() => Overview.show());
            break;
        case "settings":
            Qt.callLater(() => Settings.showPanel("home"));
            break;
        case "wallpaper-shuffle":
            Wallpaper.shuffle();
            break;
        case "dnd-toggle":
            Notifs.setDnd(!Notifs.dnd);
            break;
        case "lock":
            Session.lock();
            break;
        case "power":
            Qt.callLater(() => Popouts.toggle("control", undefined, undefined,
                Screens.focused ? Screens.focused.name : ""));
            break;
        }
    }

    function beginArgument(action): void {
        root.pendingReturnQuery = root.query;
        root.pendingAction = action;
        if (action.choices === "webapps")
            root.refreshWebApps();
        root.inputReplaced("");
    }

    // Escape in a prompt: back to the list it was opened from.
    function cancelPending(): bool {
        if (!root.argumentMode)
            return false;
        const text = root.pendingReturnQuery;
        root.resetPending();
        root.inputReplaced(text);
        return true;
    }

    function resetPending(): void {
        root.pendingAction = null;
        root.pendingReturnQuery = "";
        root.confirmChoice = "";
        root.calcCopyPending = false;
        root.fileOpenPending = false;
    }

    // The launcher's own rows name icons either by theme name or, for web
    // apps and other user entries, by absolute path.
    function iconSource(icon): string {
        const value = String(icon || "");
        if (value === "")
            return "";
        return ProviderHelpers.directIconUrl(value) || Icons.path(value);
    }

    function refreshWebApps(): void {
        WebApps.refresh();
    }

    function canPin(row): bool {
        return !!row && row.providerId === "clipboard" && !clipboardPinProc.running;
    }

    // Ctrl+P keeps an entry above the history; pins live in a user-owned
    // store, so pruning or wiping cliphist does not take them along.
    function togglePin(row): void {
        if (!root.canPin(row))
            return;
        clipboardPinProc.command = row.pinned
            ? ["python3", root.clipboardTool, "unpin", "--notify", row.pinId]
            : ["python3", root.clipboardTool, "pin", "--notify", row.raw];
        clipboardPinProc.running = true;
    }

    function shellQuote(value): string {
        return "'" + String(value || "").replace(/'/g, "'\"'\"'") + "'";
    }

    // Enter copies the entry and, once the launcher has released keyboard
    // focus, pastes it into the window that was active before; Shift+Enter
    // only copies. The entry reaches the copy as a positional argument.
    function useClipboardEntry(row, paste): void {
        if (clipboardCopyProc.running)
            return;
        clipboardCopyProc.command = row.pinned
            ? ["python3", root.clipboardTool, "copy", row.pinId]
            : ["sh", "-c", 'printf "%s" "$1" | cliphist decode | wl-copy >/dev/null 2>&1',
                "sh", row.raw];
        root.pastePending = paste;
        Launcher.close();
        clipboardCopyProc.running = true;
    }

    function pasteText(value): void {
        const text = String(value || "");
        if (text === "")
            return;
        Quickshell.clipboardText = text;
        root.pastePending = true;
        Launcher.close();
        pasteTimer.restart();
    }

    function refreshClipboard(): void {
        pinsView.reload();
        clipboardRefreshGeneration++;
        root.clipboardError = "";
        root.clipboardLoading = true;
        if (clipboardListProc.running)
            return;
        root.startClipboardRefresh();
    }

    function startClipboardRefresh(): void {
        clipboardListProc.generation = clipboardRefreshGeneration;
        clipboardListProc.buffer = [];
        clipboardListProc.errText = "";
        clipboardListProc.running = true;
    }

    function cancelFileSearch(): void {
        root.fileGeneration++;
        root.fileOpenPending = false;
        root.fileQueued = false;
        root.fileLoading = false;
        fileDebounce.stop();
        fileProc.running = false;
    }

    Connections {
        target: Launcher
        function onOpenChanged() {
            if (!Launcher.open)
                root.cancelFileSearch();
        }
    }

    // Enter can arrive before there is even a row to activate.
    function openFirstFile(): void {
        if (!Launcher.open || root.activeProviderId !== "files" || !root.fileLoading)
            return;
        root.fileOpenPending = true;
        if (fileDebounce.running) {
            fileDebounce.stop();
            root.startFileSearch();
        }
    }

    Timer {
        id: fileDebounce
        interval: 90
        onTriggered: root.startFileSearch()
    }

    function startFileSearch(): void {
        if (!Launcher.open || root.activeProviderId !== "files" || !root.fileLoading)
            return;
        // Quickshell terminates the previous process asynchronously. Keep
        // its generation until both pipes have drained, even for A → B → A.
        if (fileProc.running) {
            root.fileQueued = true;
            return;
        }
        root.fileQueued = false;
        fileProc.generation = root.fileGeneration;
        fileProc.exitSeen = false;
        fileProc.command = ["fd", "--absolute-path", "--color", "never",
            "--print0", "--max-buffer-time", "16", "--hidden", "--fixed-strings",
            "--max-results", String(root.maxResults), "--exclude", ".cache", "--exclude",
            ".git", "--", root.term, Quickshell.env("HOME")];
        fileProc.running = true;
    }

    // The search processes settle on the falling edge of `running`: a binary
    // that cannot start (fd or qalc not installed) emits no `exited`, and
    // waiting for one would leave the launcher "Searching…" for good.
    Process {
        id: fileProc
        property int generation: -1
        property bool exitSeen: false
        property int lastExit: 0
        readonly property bool current: generation === root.fileGeneration
            && Launcher.open && root.activeProviderId === "files"
        onRunningChanged: {
            if (running)
                return;
            if (root.fileQueued) {
                Qt.callLater(() => { if (root.fileQueued) root.startFileSearch(); });
                return;
            }
            if (!current)
                return;
            if (root.fileLoading)
                root.fileResults = [];
            root.fileLoading = false;
            root.fileOpenPending = false;
            const code = exitSeen ? lastExit : ProcHelpers.NOT_STARTED;
            if (code !== 0 && root.fileError === "")
                root.fileError = ProcHelpers.commandError("File search", code, "");
        }
        stdout: SplitParser {
            // NUL separates whole paths, even with embedded newlines.
            splitMarker: "\x00"
            onRead: path => {
                if (!fileProc.current || !path.startsWith("/"))
                    return;
                const previous = root.fileLoading ? [] : root.fileResults;
                if (previous.length >= root.maxResults)
                    return;
                root.fileResults = previous.concat([path]);
                root.fileLoading = false;
                if (root.fileOpenPending) {
                    root.fileOpenPending = false;
                    AppEnvironment.openDefault(path);
                    Launcher.close();
                }
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                if (fileProc.current)
                    root.fileError = text.trim();
            }
        }
        onExited: (exitCode, exitStatus) => {
            fileProc.exitSeen = true;
            fileProc.lastExit = exitCode;
        }
    }

    Timer {
        id: calcDebounce
        interval: 120
        onTriggered: {
            calcProc.running = false;
            calcProc.command = ["qalc", "-t", root.term];
            calcProc.running = true;
        }
    }

    // Let the launcher release its exclusive keyboard focus before asking the
    // compositor to paste into the window that was active before it opened.
    Timer {
        id: pasteTimer
        interval: Theme.launcherFadeOutDuration + 40
        onTriggered: {
            if (root.pastePending && !Launcher.open)
                Quickshell.execDetached([
                    "wtype", "-M", "shift", "-k", "Insert", "-m", "shift"
                ]);
            root.pastePending = false;
        }
    }

    Process {
        id: calcProc
        property string request: ""
        property bool exitSeen: false
        property int lastExit: 0
        onRunningChanged: {
            if (running) {
                request = root.term;
                exitSeen = false;
                lastExit = 0;
                return;
            }
            if (request !== root.term || root.activeProviderId !== "calculator")
                return;
            root.calcLoading = false;
            const code = exitSeen ? lastExit : ProcHelpers.NOT_STARTED;
            if (code !== 0 && root.calcError === "")
                root.calcError = ProcHelpers.commandError("Calculator", code, "");
        }
        stdout: StdioCollector {
            onStreamFinished: {
                if (calcProc.request === root.term
                        && root.activeProviderId === "calculator") {
                    root.calcResult = text.trim().split("\n").pop() || "";
                    if (root.calcCopyPending && root.calcResult !== "") {
                        root.calcCopyPending = false;
                        if (Launcher.open) {
                            Quickshell.clipboardText = root.calcResult;
                            Launcher.close();
                        }
                    }
                }
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                if (calcProc.request === root.term
                        && root.activeProviderId === "calculator")
                    root.calcError = text.trim();
            }
        }
        onExited: (exitCode, exitStatus) => {
            calcProc.exitSeen = true;
            calcProc.lastExit = exitCode;
        }
    }

    Process {
        id: clipboardListProc
        property int generation: -1
        property var buffer: []
        property string errText: ""
        property bool exitSeen: false
        property int lastExit: 0
        command: ["sh", "-c", "command -v cliphist >/dev/null 2>&1"
            + " || exit 127; exec cliphist list"]
        stdout: SplitParser {
            onRead: line => clipboardListProc.buffer.push(line)
        }
        stderr: StdioCollector {
            onStreamFinished: clipboardListProc.errText = text.trim()
        }
        onExited: (exitCode, exitStatus) => {
            clipboardListProc.exitSeen = true;
            clipboardListProc.lastExit = exitCode;
        }
        onRunningChanged: {
            if (running) {
                exitSeen = false;
                lastExit = 0;
                return;
            }
            if (generation !== root.clipboardRefreshGeneration) {
                clipboardRefreshRestart.restart();
                return;
            }
            root.clipboardLoading = false;
            const code = exitSeen ? lastExit : ProcHelpers.NOT_STARTED;
            if (code === 0) {
                root.clipboardEntries = clipboardListProc.buffer.slice();
                root.clipboardError = "";
                root.requestPreviews();
            } else if (code === 127) {
                root.clipboardEntries = [];
                root.clipboardError = "cliphist is not installed";
            } else {
                root.clipboardError = clipboardListProc.errText !== ""
                    ? clipboardListProc.errText
                    : ProcHelpers.commandError("Clipboard history", code, "");
            }
        }
    }

    // Thumbnails for image entries, decoded by the helper into a bounded
    // cache that it also prunes. Asked again only when the set changes.
    function requestPreviews(): void {
        const targets = ProviderHelpers.clipboardPreviewTargets(root.clipboardEntries, 24);
        const key = JSON.stringify(targets);
        if (key === root.clipboardPreviewKey || clipboardPreviewProc.running)
            return;
        root.clipboardPreviewKey = key;
        clipboardPreviewProc.command = ["python3", root.clipboardTool, "previews"]
            .concat(targets);
        clipboardPreviewProc.running = true;
    }

    Process {
        id: clipboardPreviewProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text);
                    root.clipboardPreviews = parsed && typeof parsed === "object"
                        && !(Array.isArray(parsed) || parsed instanceof Array) ? parsed : {};
                } catch (e) {
                    root.clipboardPreviews = {};
                }
            }
        }
        onRunningChanged: {
            // A preview set that changed while this ran is asked for next.
            if (!running && root.activeProviderId === "clipboard")
                Qt.callLater(() => root.requestPreviews());
        }
    }

    Process {
        id: clipboardCopyProc
        property bool exitSeen: false
        property int lastExit: 0
        onExited: (exitCode, exitStatus) => {
            clipboardCopyProc.exitSeen = true;
            clipboardCopyProc.lastExit = exitCode;
        }
        onRunningChanged: {
            if (running) {
                exitSeen = false;
                lastExit = 0;
                return;
            }
            const code = exitSeen ? lastExit : ProcHelpers.NOT_STARTED;
            if (code === 0 && root.pastePending) {
                pasteTimer.restart();
                return;
            }
            root.pastePending = false;
            if (code !== 0)
                Quickshell.execDetached(["notify-send", "--app-name=Cybex OS",
                    "Clipboard", "The entry could not be copied"]);
        }
    }

    Process {
        id: clipboardPinProc
        // The helper prints the new pin; a closed pipe would fail it after
        // the pin was written. Failures reach the user as a notification.
        stdout: StdioCollector {}
        onRunningChanged: {
            if (!running)
                root.refreshClipboard();
        }
    }

    // Catalogue commands start after the launcher has faded out.
    Timer {
        id: commandTimer
        onTriggered: {
            if (root.pendingCommand.length > 0)
                AppEnvironment.run(root.pendingCommand);
            root.pendingCommand = [];
        }
    }

    // ---- Ask Cybex --------------------------------------------------------
    // What the assistant can take now (ProviderHelpers.askRows, askHandoff).
    function assistantState() {
        return {
            available: Assistant.available,
            connected: Assistant.connected,
            busy: Assistant.busy,
            away: GameMode.active,
            screenAttached: Assistant.screenAttached,
            capturing: Assistant.capturing
        };
    }

    // The launcher closes first and the question follows once it has faded
    // out, so a box that wants the keyboard (sign-in, a kept draft) takes it
    // from no one. Nothing about the screen goes with it.
    function askAssistant(question): void {
        const text = String(question || "").trim();
        if (text === "")
            return;
        root.pendingQuestion = text;
        Launcher.close();
        askTimer.restart();
    }

    Timer {
        id: askTimer
        interval: Theme.launcherFadeOutDuration + 40
        onTriggered: {
            const handoff = ProviderHelpers.askHandoff(root.pendingQuestion,
                root.assistantState());
            root.pendingQuestion = "";
            if (handoff.mode === "send") {
                // What `cybexos-runtime ipc assistant ask` does.
                Assistant.ask(handoff.text);
            } else if (handoff.mode === "draft") {
                // A new conversation's question, waiting in the box until
                // it can be sent.
                Assistant.draft = handoff.text;
                Assistant.openFresh(true);
            }
        }
    }

    FileView {
        id: pinsView
        path: root.dataHome + "/cybexos/clipboard/pins.json"
        printErrors: false
        watchChanges: true
        onFileChanged: reload()
        onLoaded: root.clipboardPins = ProviderHelpers.parsePins(text())
        onLoadFailed: root.clipboardPins = []
    }

    Timer {
        id: clipboardRefreshRestart
        interval: 0
        onTriggered: {
            if (!clipboardListProc.running)
                root.startClipboardRefresh();
            else
                restart();
        }
    }

    Process {
        id: clipboardDeleteProc
        onExited: (exitCode, exitStatus) => root.refreshClipboard()
    }

    // The two MIME-specific watchers make clipboard history useful for both
    // text and images. Process lifetime follows Quickshell, preventing stale
    // duplicate watchers after a shell restart. A watcher that dies (the
    // compositor restarted, wl-paste crashed) is restarted on the falling
    // edge of `running` — the only signal a failed launch sends — with a
    // backoff that resets once a run has lasted a minute.
    component ClipboardWatcher: Process {
        id: watcher

        // The wl-paste invocation this watcher keeps alive.
        required property string watch
        property double startedAt: 0
        property int failures: 0
        readonly property Timer restartTimer: Timer {
            onTriggered: watcher.running = true
        }

        command: ["sh", "-c", "command -v cliphist >/dev/null 2>&1"
            + " && command -v wl-paste >/dev/null 2>&1"
            + " || exec sleep infinity;"
            + " exec " + watch]
        running: true
        onRunningChanged: {
            if (running) {
                startedAt = Date.now();
                return;
            }
            if (Date.now() - startedAt >= 60000)
                failures = 0;
            restartTimer.interval = ProviderHelpers.watcherRestartDelayMs(failures);
            failures++;
            restartTimer.restart();
        }
    }

    ClipboardWatcher {
        watch: "wl-paste --type text --watch "
            + "clipboard-history-store text"
    }

    ClipboardWatcher {
        watch: "wl-paste --type image --watch "
            + "clipboard-history-store image"
    }

    Connections {
        target: Quickshell
        function onClipboardTextChanged() {
            if (root.activeProviderId === "clipboard")
                clipboardRefreshDelay.restart();
        }
    }

    Timer {
        id: clipboardRefreshDelay
        interval: 100
        onTriggered: root.refreshClipboard()
    }

    FileView {
        id: emojiFile
        path: root.emojiRequested ? "/etc/cybexos/emoji-test.txt" : ""
        printErrors: false
        onLoaded: {
            root.emojiEntries = ProviderHelpers.parseEmojiData(text());
            root.emojiLoading = false;
            root.emojiError = root.emojiEntries.length > 0
                ? "" : "Unicode emoji data is empty";
        }
        onLoadFailed: {
            root.emojiEntries = [];
            root.emojiLoading = false;
            root.emojiError = "Unicode emoji data is unavailable";
        }
    }

    FileView {
        id: actionsFile
        path: Quickshell.shellDir + "/launcher-actions.json"
        printErrors: false
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            const parsed = ProviderHelpers.parseActions(text());
            root.userActions = parsed.actions;
            root.actionsError = parsed.error;
        }
        onLoadFailed: {
            root.userActions = [];
            root.actionsError = "launcher-actions.json could not be read";
        }
    }
}
