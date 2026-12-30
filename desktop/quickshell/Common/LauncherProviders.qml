pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import "DockHelpers.js" as DockHelpers
import "EmojiHelpers.js" as EmojiHelpers
import "KeybindEditor.js" as KeybindEditor
import "LauncherProviders.js" as ProviderHelpers
import "ProcHelpers.js" as ProcHelpers
import "SettingsSearchData.js" as SettingsSearchData
import "WindowCommands.js" as WindowCommands

// All command-palette data and side effects live here. LauncherView only
// renders normalized rows, so adding a provider no longer expands the view's
// input, result and activation branches independently.
Singleton {
    id: root

    property string query: ""
    property string selectedProviderId: "apps"
    // The lists scroll. These only bound the work: fd stops there, and
    // cliphist keeps no more than 500 entries itself.
    readonly property int fileLimit: 60
    readonly property int clipboardLimit: 500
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
    // The view owns the text field and the tabs; these ask it to replace the
    // text, or to go to a tab.
    signal inputReplaced(string text)
    signal tabRequested(string tab)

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
    // A sum is worked out after "=", and wherever Apps recognises one.
    readonly property bool summing: !argumentMode && term !== "" && (activeProviderId === "calculator"
        || activeProviderId === "apps" && ProviderHelpers.isSum(term))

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
    // The list is some 200 KB read on the UI thread; nothing reads it until
    // the Emoji tab is first shown.
    property bool emojiRequested: false
    readonly property bool emojiLoading: emojiRequested && !emojiFile.settled
    property string emojiError: ""
    property var emojiUsage: EmojiHelpers.parseUsage("")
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
    // A file for its next question, waiting too.
    property string pendingAskFile: ""

    // Each visible app's row fields and search text, read from the desktop
    // entries once per change of the list, not once per keystroke: reading an
    // entry's properties and lowering them was most of a keystroke's work.
    // The lowered fields score exactly as the entry would (appScore lowers
    // what it is given).
    readonly property var appIndex: DesktopEntries.applications.values
        .filter(app => !app.noDisplay && !/^cybexos-software-update(?:\.desktop)?$/.test(app.id || ""))
        .map(app => {
            const name = app.name || "";
            const genericName = app.genericName || "";
            return {
                app: app,
                appId: String(app.id || "").replace(/\.desktop$/i, "").toLowerCase(),
                title: name || I18n.tr("Application"),
                subtitle: genericName && genericName !== name
                    ? genericName : (app.comment || I18n.tr("Application")),
                icon: app.icon || "",
                search: ProviderHelpers.appSearch(app)
            };
        })

    readonly property var appRows: {
        const term = root.term;
        if (root.activeProviderId !== "apps" || term === "")
            return [];
        const found = [];
        for (const entry of root.appIndex) {
            const match = ProviderHelpers.appScore(entry.search, term);
            if (match < 0)
                continue;
            const usage = Launcher.usageBoost(entry.app);
            found.push({
                providerId: "apps",
                kind: "app",
                appId: entry.appId,
                title: entry.title,
                subtitle: entry.subtitle,
                glyph: "apps",
                icon: entry.icon,
                app: entry.app,
                kept: Launcher.isKept(entry.app),
                usage: usage,
                match: match,
                score: match + usage
            });
        }
        return found.sort((a, b) => b.score - a.score
                || a.title.localeCompare(b.title));
    }

    // Every app, as nothing typed shows them: kept, so the grid is there the
    // moment the launcher opens or its text is cleared.
    readonly property var allApps: root.appIndex.map(entry => ({
        providerId: "apps", kind: "app", appId: entry.appId, title: entry.title, subtitle: entry.subtitle,
        glyph: "apps", icon: entry.icon, app: entry.app, kept: Launcher.isKept(entry.app),
        usage: Launcher.usageBoost(entry.app)
    }))
    readonly property var homeRows: ProviderHelpers.homeRows(root.allApps, root.defaultAppIds)

    // Which apps have a window, by app id: { windows, recent, workspace }. The
    // Dock knows too, but it polls for as long as the shell runs, and there
    // may be none.
    readonly property var runningApps: {
        const map = {};
        if (!Launcher.open)
            return map;
        const toplevels = Hyprland.toplevels.values;
        const age = win => {
            const id = (win.lastIpcObject || {}).focusHistoryID;
            return win.activated ? -1 : id === undefined ? 1000 : id;
        };
        const groups = DockHelpers.groupApps(toplevels.map(win => {
            const ipc = win.lastIpcObject || {};
            const appId = (win.wayland && win.wayland.appId) || ipc.class || ipc.initialClass || "";
            return { address: win.address, appId: appId, entryId: root.entryIdFor(appId), arriving: appId === "" };
        }), [], toplevels.slice().sort((a, b) => age(a) - age(b)).map(win => win.address));
        for (const group of groups) {
            if (group.entryId === "")
                continue;
            const win = toplevels.find(entry => entry.address === group.recent);
            map[group.entryId.replace(/\.desktop$/i, "").toLowerCase()] = {
                windows: group.windows, recent: group.recent,
                workspace: win ? root.workspaceName(win) : ""
            };
        }
        return map;
    }

    function entryIdFor(appId) {
        if (appId === "" || DockHelpers.isShellWindow(appId))
            return "";
        const webId = DockHelpers.webAppEntryId(appId, root.webApps);
        const entry = DesktopEntries.byId(appId) || (webId !== "" ? DesktopEntries.byId(webId) : null)
            || DesktopEntries.heuristicLookup(appId);
        return entry ? entry.id : "";
    }

    function runningOf(row) {
        return row && row.kind === "app" ? root.runningApps[row.appId] || null : null;
    }

    // The window Enter goes to: the app's last used one, or its next when it
    // is in front already. "" starts the app instead, also when its only
    // window is the one the launcher was opened over.
    function windowOf(row): string {
        const running = root.runningOf(row);
        if (!running)
            return "";
        const active = Launcher.openedOver;
        const action = DockHelpers.clickAction({ windows: running.windows, recent: running.recent,
            running: true, entryId: row.appId }, active);
        return action.kind === "focus" && action.address !== active ? action.address : "";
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
                || a.title.localeCompare(b.title));
    }

    function workspaceName(win): string {
        const text = root.workspaceDescription(win).split(" · ").pop();
        return DesktopWorkspaces.isMinimized(win.address) ? I18n.tr("Minimized") : text;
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
            return root.fileResults.map(path => ({
                providerId: "files",
                kind: "file",
                // fd marks a directory with a trailing slash. Keep the
                // original path for opening it and display its last name.
                title: path.replace(/\/$/, "").split("/").pop(),
                subtitle: ProviderHelpers.shownFolder(path, root.home),
                glyph: ProviderHelpers.fileGlyph(path),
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
            return root.sumRows;
        case "web":
            return root.webRows();
        case "windows":
            return root.windowRows;
        case "clipboard":
            return ProviderHelpers.shownClipboard(ProviderHelpers.clipboardRows(
                root.clipboardEntries.filter(raw => raw !== root.removing && root.removed.indexOf(raw) === -1),
                root.term, root.clipboardLimit, {
                    pins: root.clipboardPins,
                    previews: root.clipboardPreviews,
                    pinDir: root.pinDir
                }), I18n.tr);
        case "emoji": {
            const options = { usage: root.emojiUsage, tone: root.emojiUsage.tone, language: I18n.language };
            return root.term === "" ? EmojiHelpers.browse(root.emojiEntries, options)
                : EmojiHelpers.search(root.emojiEntries, root.term, options);
        }
        case "actions":
            return ProviderHelpers.actionRows(root.actions,
                root.term, root.actions.length);
        default: {
            // Apps. Empty, it is the apps themselves. Whatever is typed is
            // looked for everywhere: a sum is worked out, and otherwise apps,
            // settings and actions stand under their headings, the group with
            // the best match first. A name one typing error away stands in
            // when nothing matches; past that the words are a question for
            // Ask Cybex. The assistant's state is read only then, so it never
            // rebuilds a list of matches. A last row offers the words to the
            // Files tab, which searches only when chosen.
            if (root.term === "")
                return root.homeRows;
            const ask = () => ProviderHelpers.askRows(root.term, root.assistantState())
                .map(row => Object.assign({}, row, { title: I18n.tr("Ask Cybex") }));
            const also = rows => rows.map(row => Object.assign({}, row, { section: "also" }));
            if (root.sumRows.length > 0)
                return root.sumRows.concat(also(ask()).map(row => Object.assign(row, { small: true })));
            const fileRow = ProviderHelpers.fileSearchRow(root.term);
            const files = fileRow ? [Object.assign({}, fileRow, {
                title: I18n.format("Search files for “%1”", fileRow.titleArgs),
                subtitle: I18n.tr("Look by name in your home folder")
            })] : [];
            const found = ProviderHelpers.foundRows(root.appRows,
                ProviderHelpers.settingRows(SettingsSearchData.ROWS, root.term, I18n.tr,
                    page => Settings.pageInfo(page).glyph), root.actions, root.term);
            if (found.length > 0)
                return found.concat(files);
            const guessed = ProviderHelpers.guessedApps(root.allApps, root.term);
            if (guessed.length > 0)
                return guessed.concat(also(files), also(ask()).map(row => Object.assign(row, { small: true })));
            return ask().concat(also(files), also(root.webRows()));
        }
        }
    }

    // The sum in the field, or what is known of it so far: an answer that is
    // still being worked out shows the last one, and Enter waits for the new.
    readonly property var sumRows: !root.summing ? []
        : ProviderHelpers.sumRows(root.term, root.calcResult).map(row => row.kind === "sum-copy"
            ? Object.assign({}, row, { title: I18n.tr(row.title) }) : row)

    function webRows() {
        return root.term === "" ? [] : [{
            providerId: "web",
            kind: "web",
            title: I18n.format("Search the web for “%1”", [root.term]),
            subtitle: "duckduckgo.com",
            glyph: "public",
            highlight: false,
            value: root.term
        }];
    }

    // A group's heading.
    function sectionTitle(row): string {
        if (!row || !row.section)
            return "";
        if (row.section === "frequent" && !(row.usage > 0) && !row.kept)
            return I18n.tr("Suggested");
        return I18n.tr(ProviderHelpers.sectionLabel(row.section));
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

    // What there is to know about an action before running it.
    function stateOf(row): string {
        const id = row && row.kind === "action" ? row.action.id : "";
        return id === "updates-open" ? (Updates.ready ? I18n.tr("Ready to install") : "")
            : id === "dnd-toggle" ? (Notifs.dnd ? I18n.tr("On") : I18n.tr("Off"))
            : id === "game-mode" ? (GameMode.active ? I18n.tr("On") : I18n.tr("Off")) : "";
    }

    readonly property bool busy: argumentMode
        ? pendingAction.choices === "webapps" && webAppsLoading
        : activeProviderId === "files" ? fileLoading
        : summing ? calcLoading
        : activeProviderId === "clipboard" ? clipboardLoading
        : activeProviderId === "emoji" ? emojiLoading : false

    readonly property string error: argumentMode
        ? (pendingAction.choices === "webapps" ? webAppsError : "")
        : activeProviderId === "files" ? fileError
        : summing ? calcError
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
        return I18n.tr("No matching results");
    }

    // The provider and term a query selects, worked out from the query itself:
    // in onQueryChanged the bindings from `query` to `activeProviderId` and
    // `term` may not have run yet, and reading them there missed a pasted
    // "= 12*7.5" or a quickly typed "/ab".
    function searchFor(text) {
        const prefixed = root.argumentMode ? null : ProviderHelpers.prefixedProviderFor(text);
        const provider = prefixed !== null ? prefixed : ProviderHelpers.providerById(root.selectedProviderId);
        const term = prefixed !== null ? ProviderHelpers.termFor(text, prefixed) : String(text).trim();
        return {
            providerId: provider.id,
            term: term,
            summing: !root.argumentMode && term !== "" && (provider.id === "calculator"
                || provider.id === "apps" && ProviderHelpers.isSum(term))
        };
    }

    // The last results stay in view while the next search waits out its
    // debounce, so the list does not blank on every key; a provider change or
    // a term too short to search clears them.
    onQueryChanged: root.search()

    function search(): void {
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
        if (search.summing) {
            root.calcLoading = true;
            calcDebounce.restart();
        } else {
            calcDebounce.stop();
            root.calcLoading = false;
            root.calcResult = "";
        }
    }

    // The words stay when the tab changes, so the new tab looks for them too.
    onSelectedProviderIdChanged: {
        if (root.query !== "")
            root.search();
    }

    // Enter on a calculator or file result that is still being worked out waits
    // for the new result instead of acting on the previous query's stale row.
    property bool calcCopyPending: false
    property bool fileOpenPending: false

    onActiveProviderIdChanged: {
        if (root.activeProviderId === "clipboard")
            root.refreshClipboard();
        else if (root.activeProviderId === "emoji")
            root.emojiRequested = true;
    }

    // `other` is Shift+Enter: a clipboard entry or emoji is copied without
    // being pasted into the previous window, and an app that is running opens
    // a new window. `origin` is the row's icon, for a new window to grow out of.
    function activate(row, other, origin): void {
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
        case "apps": {
            Launcher.recordLaunch(row.app);
            const address = other ? "" : root.windowOf(row);
            if (address === "" || !DesktopWorkspaces.activate(address))
                Pointer.launch(row.app, undefined, origin);
            Launcher.close();
            break;
        }
        case "settings":
            root.openSetting(row.target);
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
            root.useClipboardEntry(row, !other);
            break;
        case "emoji":
            root.setEmojiUsage(EmojiHelpers.withUsed(root.emojiUsage, row.base));
            if (other) {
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
            // The words go along to the Files tab, and fd runs now.
            root.tabRequested("files");
            break;
        }
    }

    function canRemove(row): bool {
        return !!row && row.providerId === "clipboard";
    }

    // Shift+Delete on a pin unpins it; on history it removes the entry. That
    // leaves the list at once and cliphist a little later, so Ctrl+Z can
    // still bring it back. Closing the launcher settles it.
    property string removing: ""
    // Gone for good, and those of them cliphist still has to be told about.
    // Its lines are numbered, so one never comes back as another.
    property var removed: []
    property var removals: []

    function remove(row): void {
        if (!root.canRemove(row))
            return;
        if (row.pinned) {
            root.togglePin(row);
            return;
        }
        root.settleRemoval();
        root.removing = row.raw;
        removalTimer.restart();
    }

    function undoRemove(): bool {
        if (root.removing === "")
            return false;
        removalTimer.stop();
        root.removing = "";
        return true;
    }

    function settleRemoval(): void {
        removalTimer.stop();
        if (root.removing === "")
            return;
        root.removed = root.removed.concat([root.removing]).slice(-500);
        root.removals = root.removals.concat([root.removing]);
        root.removing = "";
        root.removeNext();
    }

    function removeNext(): void {
        if (root.removals.length === 0 || clipboardDeleteProc.running)
            return;
        clipboardDeleteProc.command = ["sh", "-c",
            "printf '%s' " + root.shellQuote(root.removals[0]) + " | cliphist delete"];
        root.removals = root.removals.slice(1);
        clipboardDeleteProc.running = true;
    }

    Timer {
        id: removalTimer
        interval: 6000
        onTriggered: root.settleRemoval()
    }

    // A place in Settings, or a tab of the Control Center.
    function openSetting(target): void {
        Launcher.close();
        Qt.callLater(() => {
            if (target.panel) {
                Popouts.openPanel(target.panel, undefined, undefined, Screens.focused ? Screens.focused.name : "");
                return;
            }
            Settings.showPanel(target.page, "", "", target.tab || "");
            if (target.widget)
                Settings.openWidgetSettings(target.widget);
            Settings.highlightKey = "";
            Settings.highlightKey = target.anchor || target.key || "";
        });
    }

    // ---- The menu ---------------------------------------------------------
    // What else can be done with a row (ProviderHelpers.menuEntries).
    function menuFor(row) {
        if (!row || root.argumentMode)
            return [];
        const app = row.kind === "app" ? row.app : null;
        const entries = ProviderHelpers.menuEntries(row, {
            running: root.windowOf(row) !== "" || root.runningOf(row) !== null,
            actions: app && app.actions ? Array.from(app.actions) : [],
            kept: app !== null && Launcher.isKept(app),
            docked: app !== null && root.dockShown && DockHelpers.isPinned(Dock.pins, app.id),
            assistant: Assistant.available
        });
        return root.dockShown ? entries : entries.filter(entry => entry.id !== "dock");
    }

    // Reading Dock starts it, so it is read only where a screen shows one.
    readonly property bool dockShown: Launcher.open && Object.keys(WindowFlights.docks).length > 0

    // "enter", "new-window" and "copy" are the view's: they are Enter.
    function runMenu(row, entry): void {
        const later = act => {
            Launcher.close();
            Qt.callLater(act);
        };
        switch (entry.id) {
        case "app-action": {
            const action = Array.from(row.app.actions)[entry.index];
            Launcher.recordLaunch(row.app);
            Pointer.launch({ id: row.app.id, command: action.command, workingDirectory: row.app.workingDirectory });
            Launcher.close();
            break;
        }
        case "keep":
            Launcher.toggleKept(row.app);
            break;
        case "dock":
            Settings.set("dockPinned", DockHelpers.isPinned(Dock.pins, row.app.id)
                ? DockHelpers.unpin(Dock.pins, row.app.id) : DockHelpers.pin(Dock.pins, row.app.id));
            break;
        case "show-in-files":
            // The file manager marks the file; one that can't opens its folder.
            AppEnvironment.run(["sh", "-c",
                'gdbus call --session --dest org.freedesktop.FileManager1 --object-path /org/freedesktop/FileManager1'
                + ' --method org.freedesktop.FileManager1.ShowItems "[\'$1\']" "" >/dev/null 2>&1 || gio open -- "$2"',
                "show", ProviderHelpers.fileUrl(row.path).replace(/'/g, "%27"),
                row.path.replace(/\/$/, "").split("/").slice(0, -1).join("/") || "/"]);
            Launcher.close();
            break;
        case "copy-path":
            Quickshell.clipboardText = row.path.replace(/(.)\/$/, "$1");
            Launcher.close();
            break;
        case "ask-file":
            Launcher.close();
            root.pendingAskFile = row.path;
            askTimer.restart();
            break;
        case "pin":
            root.togglePin(row);
            break;
        case "remove":
            root.remove(row);
            break;
        case "open-link":
            AppEnvironment.openDefault(row.text);
            Launcher.close();
            break;
        case "tone":
            root.nextTone();
            break;
        case "close-window":
            Hyprland.dispatch(WindowCommands.closeWindow(row.win.address));
            break;
        case "shortcut":
            later(() => Settings.showPanel("keyboard", "", "", "shortcuts"));
            break;
        }
    }

    // ---- Emoji --------------------------------------------------------------
    function setEmojiUsage(usage): void {
        root.emojiUsage = usage;
        emojiUsageView.setText(JSON.stringify(usage));
    }

    function setTone(tone): void {
        root.setEmojiUsage({ tone: EmojiHelpers.validTone(tone), used: root.emojiUsage.used });
    }

    function nextTone(): void {
        const at = EmojiHelpers.TONES.findIndex(tone => tone.id === root.emojiUsage.tone);
        root.setTone(EmojiHelpers.TONES[(at + 1) % EmojiHelpers.TONES.length].id);
    }

    // The skin tone and the emoji used last, beside the launcher's app use.
    FileView {
        id: emojiUsageView
        path: Quickshell.statePath("launcher-emoji.json")
        printErrors: false
        atomicWrites: true
        onLoaded: root.emojiUsage = EmojiHelpers.parseUsage(text())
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
        if (action.tab) {
            root.inputReplaced("");
            root.tabRequested(action.tab);
            return;
        }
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
            if (Launcher.open)
                return;
            root.cancelFileSearch();
            root.settleRemoval();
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
            "--max-results", String(root.fileLimit), "--exclude", ".cache", "--exclude",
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
                if (previous.length >= root.fileLimit)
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
            calcProc.command = ProviderHelpers.sumCommand(root.term);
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
            if (request !== root.term || !root.summing)
                return;
            root.calcLoading = false;
            const code = exitSeen ? lastExit : ProcHelpers.NOT_STARTED;
            // No answer: what stood there was another sum's.
            if (code !== 0)
                root.calcResult = "";
            if (code !== 0 && root.calcError === "")
                root.calcError = ProcHelpers.commandError("Calculator", code, "");
        }
        stdout: StdioCollector {
            onStreamFinished: {
                if (calcProc.request === root.term && root.summing) {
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
                if (calcProc.request === root.term && root.summing)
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
            if (root.pendingAskFile !== "") {
                Assistant.attachUrls([ProviderHelpers.fileUrl(root.pendingAskFile)]);
                root.pendingAskFile = "";
                return;
            }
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
        onRunningChanged: {
            if (running)
                return;
            if (root.removals.length > 0)
                Qt.callLater(() => root.removeNext());
            else
                root.refreshClipboard();
        }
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

    // Unicode's emoji with their names and search words (scripts/update-emoji).
    FileView {
        id: emojiFile
        property bool settled: false
        path: root.emojiRequested ? Quickshell.shellPath("assets/emoji/emoji.tsv") : ""
        printErrors: false
        onLoaded: {
            root.emojiEntries = EmojiHelpers.parse(text());
            root.emojiError = root.emojiEntries.length > 0 ? "" : "The emoji list is empty";
            settled = true;
        }
        onLoadFailed: {
            // Without a path there is nothing to load yet.
            if (!root.emojiRequested)
                return;
            root.emojiEntries = [];
            root.emojiError = "The emoji list could not be read";
            settled = true;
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
