pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "WelcomeHelpers.js" as Helpers
import "WallpaperNames.js" as WallpaperNames

Singleton {
    id: root
    readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/cybexos"
    readonly property string filePath: stateDir + "/welcome.json"
    readonly property string version: {
        if (Quickshell.env("CYBEXOS_VERSION")) return Quickshell.env("CYBEXOS_VERSION");
        try { return JSON.parse(releaseVersion.text()).version || sourceVersion.text().trim(); }
        catch (_) { return sourceVersion.text().trim(); }
    }
    property var document: Helpers.initial(version)
    property bool loaded: false
    property bool protectedFile: false
    property string error: ""
    property bool open: false
    property string screenName: ""
    property bool wallpaperDrawn: false
    property bool autoAttempted: false
    property bool writeInFlight: false
    property string writeSnapshot: ""
    property string storeText: ""
    property string persistedText: ""
    property bool directoryReady: false
    property bool resetPending: false
    readonly property string step: document.step
    readonly property bool hasHyprland: Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") !== ""
    property string firstName: Quickshell.env("USER") || ""
    property string fullName: ""
    property bool userLoaded: false
    readonly property string userName: Quickshell.env("USER") || ""
    onOpenChanged: {
        if (open) Software.refresh();
        if (open && !userLoaded && !userRequest.running) userRequest.running = true;
    }
    // The guide fills the screen. It steps aside, leaving a resume pill, while
    // the person uses Settings, an app or a shell surface it opened; a
    // transient aside (the launcher, the overview) resumes when that closes.
    property bool aside: false
    property bool asideTransient: false
    // The installer-style sheet over the guide: "", language, keyboard,
    // timezone, theme, or shortcuts: leaving the Shortcuts step with
    // unapplied shortcut changes asks to apply or discard them first, then
    // goes on to `leaving` (a step, or "dismiss").
    property string sheet: ""
    property string leaving: ""
    readonly property var checklist: Helpers.checklist({
        reader: (SystemSettings.security.snapshot.reader || {}).state === "ready",
        fingerprint: (SystemSettings.security.snapshot.fingers || []).length > 0,
        backupKnown: Backup.statusError === "" && backupRead,
        backup: Backup.configured, accountsKnown: SystemSettings.accounts.loaded && SystemSettings.accounts.error === "",
        accounts: (SystemSettings.accounts.snapshot.accounts || []).length > 0
    }, document.checklist)
    property bool backupRead: false
    // ---- Connect ---------------------------------------------------------------
    // The chosen manager and Chrome, only while each is the default.
    // While the guide stands aside for one of them, its window
    // tells the guide when the person is done: closing it brings the guide
    // back, and coming back by Resume (or by opening the guide again) closes
    // it, so it does not cover the sign-in that follows. Once the guide is
    // back, or stands aside for a sign-in, their windows no longer count.
    readonly property string manager: DefaultApplications.manager
    readonly property var passwordEntry: manager === "" || DefaultApplications.password.pending ? null
        : DesktopEntries.applications.values.find(entry => entry.id + ".desktop" === DefaultApplications.password.effective) ?? null
    readonly property string passwordName: passwordEntry ? passwordEntry.name : ""
    onManagerChanged: {
        passwordOpened = false;
        if (manager === "onepassword" && open) refreshPassword();
    }
    readonly property bool passwordAvailable: passwordEntry !== null
    property bool passwordOpened: false
    // The first window of the app the guide stands aside for.
    property string appWindow: ""
    readonly property bool appAside: aside && (connectAside === "password" || connectAside === "google")
    // How many accounts 1Password has: counted read-only in its own database,
    // never read (scripts/onepassword-accounts.py). -1 while unknown.
    property int passwordAccounts: -1
    readonly property bool passwordSignedIn: manager === "onepassword" && passwordAccounts > 0
    // Chrome, for the Google account: it opens on its own sign-in settings in
    // a window of its own. The tick comes from the profile Chrome reports
    // signed in, in its Local State file.
    readonly property var googleEntry: DesktopEntries.applications.values.find(entry => Helpers.isChrome(entry.id)) ?? null
    readonly property bool googleAvailable: googleEntry !== null && !DefaultApplications.browser.pending
        && DefaultApplications.browser.effective === "google-chrome.desktop"
    readonly property string googleSignInPage: "chrome://settings/people"
    readonly property string chromeStatePath: (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config")
        + "/google-chrome/Local State"
    property bool googleOpened: false
    // The signed-in Google account, {account}, or null while none is.
    property var googleAccount: null
    readonly property bool googleSignedIn: googleAccount !== null
    // A sign-in started here: the guide comes back once the agent is ready.
    property bool signInPending: false
    // What the guide stands aside for, "password", "google", "sign-in" or
    // "setup" (Software, for a browser on its way),
    // and the windows that opened for it (WelcomeHelpers.connectWindow).
    // Leaving for the desktop closes them, so the person does not find them there.
    property string connectAside: ""
    property var connectWindows: []
    readonly property bool connectAvailable: passwordAvailable || googleAvailable || Assistant.available
    readonly property bool appsPending: !!(DefaultApplications.password.pending || DefaultApplications.browser.pending)
    // Sign-ins open in the default browser, so while the browser chosen here
    // is still on its way they wait for it, instead of opening in the one it
    // replaces: "" when nothing waits, else what for (Software.setupWait).
    readonly property string browserWait: DefaultApplications.browser.pending ? Software.setupWait : ""
    readonly property string pendingBrowser: (Software.roleCard("browser").pending || {}).name || I18n.tr("Your browser")
    readonly property string currentBrowser: ((DefaultApplications.browser.choices || [])
        .find(row => row.value === DefaultApplications.browser.effective) || {}).label || ""
    // The person would rather sign in with the browser that is here now.
    property bool signInAnyway: false
    readonly property bool signInWaits: browserWait !== "" && !signInAnyway
    // The browser Software was opened for: the guide comes back once it is
    // the default one, and not when its install failed or was cancelled.
    property string setupBrowser: ""
    onBrowserWaitChanged: {
        if (browserWait !== "") return;
        signInAnyway = false;
        if (setupBrowser !== "" && aside && connectAside === "setup"
                && DefaultApplications.browser.effective === setupBrowser) {
            Software.close();
            resume();
        }
        setupBrowser = "";
    }
    function showSoftware() {
        stepAside(false);
        if (aside && browserWait !== "") {
            connectAside = "setup";
            setupBrowser = DefaultApplications.browser.pending;
        }
        Software.show();
    }
    readonly property var steps: Helpers.steps(connectAvailable)
    // The wallpaper on the desktop, named as the guide names it.
    readonly property string wallpaperName: Settings.wall === "" ? I18n.tr("No wallpaper selected")
        : /^wallhaven-/.test(Settings.wall) ? "Wallhaven " + WallpaperNames.label(Settings.wall).replace(/^wallhaven /, "")
        : WallpaperNames.label(Settings.wall)
    // none, wallhaven or library.
    readonly property string wallpaperSource: Settings.wall === "" ? "none"
        : /^wallhaven-/.test(Settings.wall) ? "wallhaven" : "library"
    // While the full-screen guide covers the screen, the assistant's own
    // surfaces stay hidden (AssistantWindow, NotificationToasts).
    // WelcomeWindow keeps this current.
    property bool coversAssistant: false
    signal present()
    // WelcomeWindow closes these through Hyprland and stays up until they are gone.
    signal closeWindows(var addresses)
    onAsideChanged: {
        if (aside) return;
        connectAside = "";
        appWindow = "";
    }

    function changed(value) {
        document = value;
        saveTimer.restart();
    }
    function maybeOpen() {
        if (autoAttempted || !loaded || !Settings.loaded || !wallpaperDrawn) return;
        autoAttempted = true;
        if (!protectedFile && Quickshell.env("CYBEXOS_WELCOME") !== "0"
                && ["new", "open"].includes(document.status)) show("");
    }
    function wallpaperReady() { wallpaperDrawn = true; maybeOpen(); }
    function show(requested) {
        let next = Helpers.resume(document, requested);
        if (!next) return "unknown";
        if (DefaultApplications.loaded && !steps.includes(next.step)) next = Helpers.visit(next, Helpers.neighbour(steps, next.step, 1));
        next.version = version;
        // Ready reports what the check found; it runs while the person goes through the guide.
        Doctor.refreshIfStale();
        refreshPassword();
        refreshGoogle();
        const wasOpen = open;
        if (!wasOpen || !aside) screenName = Screens.focused ? Screens.focused.name : "";
        if (appAside) closeAppWindows();
        changed(next);
        aside = false;
        open = true;
        if (wasOpen) present();
        return "ok";
    }
    function go(id) {
        if (!Helpers.STEPS.includes(id)) return;
        closeSheet();
        changed(Helpers.visit(document, id));
    }
    // The guide's own ways out: Continue, Back, their keys and Close.
    function leave(target) {
        if (open && !aside && step === "shortcuts" && target !== step && Keybindings.dirty) {
            leaving = target;
            sheet = "shortcuts";
        } else if (target === "dismiss") {
            dismiss();
        } else {
            go(target);
        }
    }
    // The shortcut changes were applied or discarded: go where the person was going.
    function proceed() {
        const target = leaving;
        closeSheet();
        if (target !== "") leave(target);
    }
    function stepAside(transient) {
        if (!open) return;
        closeSheet();
        asideTransient = aside ? asideTransient && transient === true : transient === true;
        aside = true;
    }
    function resume() {
        if (!open || !aside) return;
        if (appAside) closeAppWindows();
        aside = false;
        asideTransient = false;
        refreshPassword();
        refreshGoogle();
        present();
    }
    function openSheet(id) {
        if (open && !aside && ["language", "keyboard", "timezone", "theme"].includes(id)) sheet = id;
    }
    function closeSheet() {
        sheet = "";
        leaving = "";
    }
    function move(delta) {
        leave(Helpers.neighbour(steps, step, delta));
    }
    // When resuming directly on Connect, wait for the account defaults.
    onConnectAvailableChanged: skipEmptyConnect()
    Connections {
        target: DefaultApplications
        function onLoadedChanged() { Qt.callLater(root.skipEmptyConnect); }
    }
    function skipEmptyConnect() {
        if (open && step === "connect" && DefaultApplications.loaded && !connectAvailable)
            move(1);
    }
    function refreshPassword() {
        if (manager === "onepassword" && passwordAvailable && !passwordCount.running) passwordCount.running = true;
    }
    function openPassword() {
        if (!passwordEntry) return;
        stepAside(false);
        if (aside) connectAside = "password";
        passwordOpened = true;
        appWindow = "";
        Pointer.launch(passwordEntry);
    }
    function refreshGoogle() {
        if (googleAvailable) chromeState.reload();
    }
    // Chrome's sign-in settings rather than a Google web page: signing in to
    // Chrome itself is what turns on sync, and the page offers it whatever
    // state the profile is in. A new window, so there is one to come back
    // from even when Chrome is already running.
    function openGoogle() {
        if (!googleAvailable) return;
        stepAside(false);
        if (aside) connectAside = "google";
        googleOpened = true;
        appWindow = "";
        Pointer.launch(googleEntry, ["--new-window", googleSignInPage]);
    }
    // The sign-in opens the browser, so the guide steps aside, and it waits
    // for the browser chosen in the guide.
    function signIn(agentId) {
        if (signInWaits || !Assistant.signIn(agentId)) return;
        signInPending = true;
        stepAside(false);
        if (aside) connectAside = "sign-in";
    }
    // The Connect step's actions as its buttons run them, for the IPC call
    // qualification uses: "password", "google", or an agent id to sign in to.
    function connect(item) {
        if (item === "password") {
            if (!passwordAvailable) return "unavailable";
            openPassword();
            return "ok";
        }
        if (item === "google") {
            if (!googleAvailable) return "unavailable";
            openGoogle();
            return "ok";
        }
        if (item !== "claude" && item !== "codex") return "unknown";
        if (!Assistant.available) return "unavailable";
        if (signInWaits) return "waiting";
        signIn(item);
        return signInPending ? "ok" : "unavailable";
    }
    // Hyprland's openwindow and closewindow events while the guide is open.
    function windowOpened(data) {
        const owned = Helpers.connectWindow(data, aside ? connectAside : "", manager);
        if (owned) connectWindows = connectWindows.concat([owned]);
        const window = Helpers.openedWindow(data);
        if (appAside && window && Helpers.appWindow(connectAside, window.windowClass, manager) && appWindow === "")
            appWindow = window.address;
    }
    function windowClosed(address) {
        connectWindows = connectWindows.filter(window => window.address !== address);
        if (appAside && address === appWindow) resume();
    }
    // As their close buttons would; a sign-in still waiting keeps its windows.
    // Closing the guide from its pill keeps them all: the person is using them.
    function closeConnectWindows(close) {
        const addresses = close ? Helpers.windowsToClose(connectWindows, signInPending) : [];
        connectWindows = [];
        if (addresses.length > 0) closeWindows(addresses);
    }
    function closeAppWindows() {
        const addresses = Helpers.appWindows(connectWindows);
        connectWindows = connectWindows.filter(window => window.action === "sign-in");
        if (addresses.length > 0) closeWindows(addresses);
    }
    function dismiss() {
        if (!open) return;
        closeConnectWindows(!aside);
        open = false;
        aside = false;
        closeSheet();
        const notify = !document.notified;
        changed(Object.assign({}, document, {status: "dismissed", notified: true}));
        saveNow();
        if (notify) Notifs.send({appName: "Cybex OS", summary: I18n.tr("Welcome guide"),
            body: I18n.tr("You can finish setting up any time: open the launcher and search for Welcome.")});
    }
    // `ask`: Ready's "Try a question" opens Ask Cybex once the guide is gone.
    function finish(ask) {
        closeConnectWindows(true);
        changed(Object.assign({}, document, {status: "completed"}));
        open = false;
        aside = false;
        closeSheet();
        saveNow();
        if (ask === true && Assistant.available)
            Qt.callLater(() => Assistant.openFresh(true));
    }
    function status() {
        return JSON.stringify({open: open, aside: aside, sheet: sheet, leaving: leaving, status: document.status, step: step,
            coversAssistant: coversAssistant, browserWait: browserWait, signInWaits: signInWaits,
            steps: steps, checklist: checklist, connectWindows: connectWindows.map(window => window.address), connect: {
                password: !passwordAvailable ? "unavailable" : passwordSignedIn ? "ready" : passwordOpened ? "opened" : "available",
                google: !googleAvailable ? "unavailable" : googleSignedIn ? "ready" : googleOpened ? "opened" : "available",
                assistant: !Assistant.available ? "unavailable" : Assistant.agentReady ? "ready"
                    : Assistant.signingIn !== "" ? "signing-in" : "required"},
            doctor: Doctor.status()});
    }
    function reset() {
        open = false;
        aside = false;
        connectWindows = [];
        closeSheet();
        autoAttempted = true;
        saveTimer.stop();
        resetPending = true;
        if (!writeInFlight) resetRequest.running = true;
    }
    function applyLoaded(text) {
        const result = Helpers.parse(text);
        loaded = true;
        if (result.error) {
            protectedFile = true;
            error = I18n.tr("Your welcome progress could not be read. The file has been kept unchanged.");
            console.warn("welcome: invalid state at", filePath);
        } else {
            document = result.value;
            persistedText = storeText = text;
        }
        maybeOpen();
    }
    function loadFailed(code) {
        loaded = true;
        if (code !== FileViewError.FileNotFound) {
            protectedFile = true;
            error = I18n.tr("Your welcome progress could not be read. The file has been kept unchanged.");
            console.warn("welcome: load failed", FileViewError.toString(code));
        }
        maybeOpen();
    }
    function saveNow() {
        if (!loaded || protectedFile || writeInFlight || resetPending) return;
        if (!directoryReady) { if (!makeDirectory.running) makeDirectory.running = true; return; }
        const next = Helpers.serialize(document);
        if (next === persistedText || next + "\n" === persistedText) return;
        // FileView remembers failed attempted bytes too. A newline makes an
        // identical retry emit saved/saveFailed instead of silently skipping.
        writeSnapshot = next === storeText ? next + "\n" : next;
        writeInFlight = true;
        store.setText(writeSnapshot);
    }
    function settled(success) {
        storeText = writeSnapshot;
        if (success) { persistedText = writeSnapshot; if (!protectedFile) error = ""; }
        writeInFlight = false;
        writeSnapshot = "";
        if (!success) error = I18n.tr("Your progress could not be saved. Try again.");
        if (resetPending) resetRequest.running = true;
        else if (success) saveTimer.restart();
    }
    Connections { target: Backup; function onStatusChanged() { root.backupRead = true; } }
    Connections {
        target: Assistant
        function onAgentReadyChanged() {
            if (!root.signInPending || !Assistant.agentReady) return;
            root.signInPending = false;
            root.resume();
        }
        function onSigningInChanged() {
            // The sign-in gave up (five minutes without completing).
            if (Assistant.signingIn === "" && !Assistant.agentReady) root.signInPending = false;
        }
    }
    Connections { target: Settings; function onLoadedChanged() { root.maybeOpen(); } }
    Timer { id: saveTimer; interval: 120; onTriggered: root.saveNow() }
    Timer {
        interval: 10000; repeat: true; running: root.open && root.step === "finish"
        onTriggered: Backup.refresh()
    }
    CommandRequest {
        id: makeDirectory
        command: ["mkdir", "-p", "--", root.stateDir]
        onCompleted: (code, body, detail) => {
            root.directoryReady = code === 0;
            if (code === 0) root.saveNow();
            else root.error = I18n.tr("Your progress could not be saved. Try again.");
        }
    }
    CommandRequest {
        id: resetRequest
        command: ["rm", "-f", "--", root.filePath]
        onCompleted: (code, body, detail) => {
            root.resetPending = false;
            if (code !== 0) { root.error = I18n.tr("Your progress could not be saved. Try again."); return; }
            root.document = Helpers.initial(root.version);
            root.protectedFile = false;
            root.error = root.persistedText = "";
            store.reload();
        }
    }
    CommandRequest {
        id: userRequest; command: ["getent", "passwd", Quickshell.env("USER") || ""]
        onCompleted: (code, body, detail) => {
            root.userLoaded = true;
            root.firstName = Helpers.firstName(code === 0 ? body : "", Quickshell.env("USER"));
            root.fullName = Helpers.fullName(code === 0 ? body : "");
        }
    }
    CommandRequest {
        id: passwordCount; command: ["python3", "-B", Quickshell.shellDir + "/scripts/onepassword-accounts.py"]
        timeoutMs: 10000
        // Anything but a count leaves the card without a tick, as before.
        onCompleted: (code, body, detail) => {
            root.passwordAccounts = code === 0 && /^\d+\s*$/.test(body) ? parseInt(body, 10) : -1;
        }
    }
    // Chrome replaces Local State whole, so it is read again rather than watched.
    FileView {
        id: chromeState
        path: root.googleAvailable ? root.chromeStatePath : ""
        printErrors: false
        onLoaded: root.googleAccount = Helpers.chromeAccount(text())
        onLoadFailed: code => root.googleAccount = null
    }
    FileView { id: releaseVersion; path: "/etc/cybexos/release.json"; printErrors: false; blockLoading: true }
    FileView { id: sourceVersion; path: Quickshell.shellDir + "/../../VERSION"; printErrors: false; blockLoading: true }
    FileView {
        id: store; path: root.filePath; printErrors: false
        atomicWrites: true; blockWrites: false; blockLoading: true
        onLoaded: root.applyLoaded(text())
        onLoadFailed: code => root.loadFailed(code)
        onSaved: root.settled(true)
        onSaveFailed: code => root.settled(false)
    }
    Component.onCompleted: {
        const text = store.text();
        if (!loaded && store.loaded) applyLoaded(text);
    }
}
