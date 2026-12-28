import QtQuick
import QtQuick.Window
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import "Bar"
import "Common"
import "Common/DockHelpers.js" as DockHelpers

// The static linter cannot resolve Quickshell's private PostReloadHook base from the
// installed qmltypes. The shell does not instantiate it; importing Quickshell
// nevertheless makes the tool inspect that private base.
// qmllint disable import

ShellRoot {
    id: shell

    WelcomeWindow {}
    IpcHandler {
        target: "welcome"
        function open(step: string): string { return Welcome.show(step); }
        function close(): void { Welcome.dismiss(); }
        function status(): string { return Welcome.status(); }
        function reset(): void { Welcome.reset(); }
        // Connect's buttons: "password", "google", "claude" or "codex"; ok, unavailable or unknown.
        function connect(item: string): string { return Welcome.connect(item); }
    }

    SettingsWindow {}
    SoftwareWindow {}
    SoftwareUpdateWindow {}

    IpcHandler {
        target: "software"
        function open(): void { Software.show(); }
        function close(): void { Software.close(); }
        // Software's home at the default apps, with a job's picker open ("" for none).
        function defaults(role: string): void { Software.showDefaults(role); }
    }

    // `cybexos-password`. Only opens the dialog: what is typed there never
    // comes over here.
    IpcHandler {
        target: "password"
        function open(): void { PasswordChange.show(null); }
    }

    // Hyprland dispatches this in-process. Super+Space no longer waits for a
    // new `qs ipc` client process to start and connect before opening.
    GlobalShortcut {
        appid: "quickshell"
        name: "launcherToggle"
        description: I18n.tr("Toggle the application launcher")
        onPressed: Launcher.toggle()
    }

    GlobalShortcut {
        appid: "quickshell"
        name: "clipboardHistory"
        description: I18n.tr("Clipboard history")
        onPressed: Launcher.openProvider("clipboard")
    }

    GlobalShortcut {
        appid: "quickshell"
        name: "settingsToggle"
        description: I18n.tr("Cybex OS Settings")
        onPressed: Settings.togglePanel(undefined, Screens.focused ? Screens.focused.name : "")
    }

    GlobalShortcut {
        appid: "quickshell"
        name: "notificationsToggle"
        description: I18n.tr("Notifications")
        onPressed: Popouts.toggle("notifications", undefined, undefined, Screens.focused ? Screens.focused.name : "")
    }

    GlobalShortcut {
        appid: "quickshell"
        name: "controlPanelToggle"
        description: I18n.tr("Control Center")
        onPressed: Popouts.toggle("control", undefined, undefined, Screens.focused ? Screens.focused.name : "")
    }

    GlobalShortcut {
        appid: "quickshell"
        name: "shortcutsToggle"
        description: I18n.tr("Keyboard shortcuts")
        onPressed: Session.toggleKeys()
    }

    // Super+Tab, in-process like the launcher. The `overview` IPC target in
    // OverviewWindow serves the touchpad gesture and scripts.
    GlobalShortcut {
        appid: "quickshell"
        name: "overviewToggle"
        description: I18n.tr("Toggle the window overview")
        onPressed: Overview.toggle()
    }

    GlobalShortcut {
        appid: "quickshell"
        name: "windowSwitchNext"
        description: I18n.tr("Switch to the next window")
        onPressed: WindowSwitcher.step(1)
    }

    GlobalShortcut {
        appid: "quickshell"
        name: "windowSwitchPrev"
        description: I18n.tr("Switch to the previous window")
        onPressed: WindowSwitcher.step(-1)
    }

    GlobalShortcut {
        appid: "quickshell"
        name: "captureStudioToggle"
        description: I18n.tr("Open Capture")
        onPressed: CaptureStudio.toggle()
    }

    IpcHandler {
        target: "capture"
        function open(): void { CaptureStudio.show(); }
        function close(): void { CaptureStudio.close(); }
        function toggle(): void { CaptureStudio.toggle(); }
    }

    // Super+I, in-process so a held key reports its release: a tap opens the
    // assistant's box, holding it records a question that is sent on
    // release (docs/assistant.md).
    GlobalShortcut {
        appid: "quickshell"
        name: "assistantTalk"
        description: I18n.tr("Ask the Cybex OS Assistant; hold to talk")
        onPressed: Assistant.shortcutPressed()
        onReleased: Assistant.shortcutReleased()
    }

    // Super+Shift+I: the box, with the selected text attached.
    GlobalShortcut {
        appid: "quickshell"
        name: "assistantSelection"
        description: I18n.tr("Ask the Cybex OS Assistant about the selected text")
        onPressed: Assistant.askAboutSelection()
    }

    // F9 and Super+Ctrl+X, in-process like the launcher: start or stop a
    // dictation (docs/dictation.md).
    GlobalShortcut {
        appid: "quickshell"
        name: "dictationToggle"
        description: I18n.tr("Start or stop dictation")
        onPressed: Dictation.toggle()
    }

    // Escape, which Hyprland holds only while a dictation listens
    // (Common/DictationEscape.js).
    GlobalShortcut {
        appid: "quickshell"
        name: "dictationFinish"
        description: I18n.tr("Finish dictation")
        onPressed: Dictation.finishListening()
    }

    // Alt+Shift+Space: the last dictation again, for when it went to the wrong
    // window or to none.
    GlobalShortcut {
        appid: "quickshell"
        name: "dictationAgain"
        description: I18n.tr("Type the last dictation again")
        onPressed: Dictation.typeLast()
    }

    // Super+Ctrl+Shift+X: the dictation history.
    GlobalShortcut {
        appid: "quickshell"
        name: "dictationHistory"
        description: I18n.tr("Show dictation history")
        onPressed: Dictation.toggleHistory()
    }

    // Scripts and tests drive dictation as the shortcut does.
    IpcHandler {
        target: "dictation"
        function toggle(): void { Dictation.toggle(); }
        function start(): void { Dictation.start(); }
        function stop(): void { Dictation.stop(); }
        function cancel(): void { Dictation.cancel(); }
        function again(): void { Dictation.typeLast(); }
        // The enhanced-model offer the first typed dictation shows.
        function offer(): void { Dictation.showOffer(); }
        function dismissOffer(): void { Dictation.dismissOffer(); }
        // As Settings sets them: a second language code or "off", the model
        // ("base", or "large-v3-turbo", which downloads it first) and live text.
        function language(code: string): void { Dictation.setSecondaryLanguage(code); }
        function model(value: string): void { Dictation.useModel(value); }
        function liveText(enabled: bool): void {
            Settings.setModuleOption("indicators", "dictationLiveText", enabled);
        }
        // Seconds of silence that end a dictation: 2, 3 or 5, or 0 for never.
        function autoStop(seconds: int): void {
            Settings.setModuleOption("indicators", "dictationAutoStop", seconds);
        }
        function refreshModel(): void { Dictation.refreshStatus(); }
        // Settings → Assistant → Dictation, where dictation's choices are.
        function settings(): void { Dictation.openSettings(); }
        // The dictation history, and a dictation's way back out of it.
        function history(): void { Dictation.toggleHistory(); }
        function closeHistory(): void { Dictation.closeHistory(); }
        // As Settings → Assistant → Dictation sets them.
        function tidy(mode: string): void {
            Settings.setModuleOption("indicators", "dictationTidy", mode);
        }
        function addCorrection(heard: string, write: string): void { Dictation.addCorrection(heard, write); }
        function removeCorrection(heard: string): void { Dictation.removeCorrection(heard); }
        function keepRecordings(enabled: bool): void {
            Settings.setModuleOption("indicators", "dictationKeepAudio", enabled);
        }
        function status(): string { return Dictation.statusJson(); }
    }

    // `cybex assistant show|hide|toggle|ask` and scripts.
    IpcHandler {
        target: "assistant"

        function show(): void {
            Assistant.show(Screens.focused ? Screens.focused.name : "");
        }

        function hide(): void {
            Assistant.hide();
        }

        function toggle(): void {
            Assistant.toggleShown(Screens.focused ? Screens.focused.name : "");
        }

        // Opens the box with the keyboard, as a tap of Super+I does: a new
        // conversation unless the last one still needs you.
        function compose(): void {
            Assistant.openFresh(true);
        }

        // A question of its own, in a new conversation.
        function ask(text: string): void {
            Assistant.ask(text);
        }

        // The conversation history in the box, and one conversation from it.
        function history(): void {
            Assistant.openHistory();
        }

        function open(id: string): void {
            Assistant.openConversation(id);
        }

        // "Check this computer": the question that starts from `cybex doctor`.
        function check(): void {
            Assistant.checkSystem();
        }

        // The box with the selected text attached (Super+Shift+I).
        function selection(): void {
            Assistant.askAboutSelection();
        }

        // Read-only state for diagnostics.
        function status(): string {
            return JSON.stringify({available: Assistant.available, shown: Assistant.shown,
                connected: Assistant.connected, screen: Assistant.screenName,
                agent: Assistant.agent, busy: Assistant.busy,
                agentReady: Assistant.agentReady, setupRequired: Assistant.setupRequired,
                authChecking: Assistant.authChecking, hasDraft: Assistant.draft.trim() !== "",
                turn: Assistant.turn ? Assistant.turn.status : "",
                unread: Assistant.unread, transcribing: Assistant.transcribing,
                composing: Assistant.composing, listening: Assistant.listening,
                historyOpen: Assistant.historyOpen, continuing: Assistant.continuing,
                conversations: Assistant.conversations.length,
                turnConversation: Assistant.turn ? Assistant.turn.conversation || "" : "",
                side: Assistant.side ? Assistant.side.status : "", queued: Assistant.queue !== null,
                attachments: Assistant.attachments.map(item => item.kind),
                attention: Assistant.attentionConversation, workingOpen: Assistant.workingOpen,
                here: Assistant.here, present: Assistant.present, workspace: Assistant.workspace,
                screenWorkspace: Assistant.screenWorkspace,
                fullscreen: Assistant.fullscreenHere,
                routines: Assistant.routines.length});
        }
    }

    // Popout IPC lives here rather than in Bar: the bar is instantiated
    // once per output, and an IpcHandler target may only be registered
    // once shell-wide.
    IpcHandler {
        target: "popouts"

        function toggle(name: string): void {
            Popouts.toggle(name, undefined, undefined,
                Screens.focused ? Screens.focused.name : "");
        }

        function open(name: string): void {
            Popouts.openPanel(name, undefined, undefined,
                Screens.focused ? Screens.focused.name : "");
        }

        function close(): void {
            Popouts.close();
        }
    }

    // Shell-wide because every output has a bar and an IpcHandler target may
    // only be registered once. IPC opens on the focused output; pointer opens
    // pass their own output through the bar instead.
    IpcHandler {
        target: "settings"

        function toggle(): void {
            Settings.togglePanel(undefined,
                Screens.focused ? Screens.focused.name : "");
        }

        function open(page: string): void {
            Settings.showPanel(page,
                Screens.focused ? Screens.focused.name : "");
        }

        function close(): void {
            Settings.closePanel();
        }

        // Read-only effective preferences for same-source installation audits.
        function values(): string { return JSON.stringify(Settings.snapshot()); }

        // Read-only lifecycle diagnostics; no device or account metadata.
        function status(): string {
            const services = {};
            for (const name of ["sound", "network", "accounts", "input", "region"]) {
                const service = SystemSettings[name];
                services[name] = {loaded: service.loaded, busy: service.busy,
                    loading: service.loading, watchers: service.watchers,
                    watching: service.watching, failed: service.error !== ""};
            }
            return JSON.stringify({page: Settings.page, tab: Settings.tab, open: Settings.panelOpen,
                services: services});
        }
    }

    // Wallpaper calls for the welcome window: its row of popular Wallhaven
    // images (popular, results, pick), the wallpaper folder as the offline
    // fallback (list, set), and the Settings Online view (browse). The Online
    // singleton is created by the first call, not at startup.
    IpcHandler {
        target: "wallpaper"

        function browse(): void {
            OnlineWallpapers.view = "online";
            Settings.showPanel("wallpaper",
                Screens.focused ? Screens.focused.name : "");
        }

        function list(): string {
            return JSON.stringify({dir: Settings.wallDir, current: Settings.wall,
                files: Wallpaper.files.map(file => Wallpaper.basename(file))});
        }

        function set(name: string): string {
            return Wallpaper.setByName(name) ? "ok" : "unknown";
        }

        // Read-only diagnostics of the Online view's search and download.
        function status(): string {
            return JSON.stringify({view: OnlineWallpapers.view,
                results: OnlineWallpapers.results.length,
                page: OnlineWallpapers.page, lastPage: OnlineWallpapers.lastPage,
                busy: OnlineWallpapers.busy, error: OnlineWallpapers.error,
                downloading: OnlineWallpapers.downloadingId,
                downloadError: OnlineWallpapers.downloadError});
        }
    }

    // The desktop outside the shell (terminal, compositor, GTK, lock screen)
    // follows the shell's appearance on its own; `apply` re-renders and
    // reloads every target even when nothing changed, for an application
    // that missed a reload or a target file edited by hand.
    IpcHandler {
        target: "theme"

        function apply(): void {
            SystemTheme.apply(true);
        }

        function status(): string {
            return SystemTheme.status();
        }

        // `cybex theme apply`: a named theme its helper has validated and
        // resolved (scripts/theme-packs.py), checked again here before it
        // changes anything. Returns "ok" or "error: <reason>".
        function use(theme: string): string {
            return Themes.use(theme);
        }

        // Re-reads the theme folders after `cybex theme install` or `remove`.
        function refresh(): void {
            Themes.refresh();
        }
    }

    // Settings -> Appearance -> Pointer from scripts and tests: the pointer
    // in use and every theme known, picking one (a catalogue theme that is
    // not here yet is downloaded first) and removing a download. `use` and
    // `remove` answer "ok" once the work has started, or "error: <reason>";
    // `status` then shows how it went.
    IpcHandler {
        target: "pointer"

        function status(): string {
            return Pointer.status();
        }

        function use(theme: string): string {
            return Pointer.use(theme);
        }

        function remove(theme: string): string {
            return Pointer.remove(theme) ? "ok"
                : "error: " + theme + " is in use, part of Cybex OS, or not a download";
        }

        function refresh(): void {
            Pointer.refresh();
        }
    }

    // Pinged by brightness-control after brightnessctl runs; volume needs
    // no IPC because the OSD watches Pipewire directly.
    IpcHandler {
        target: "osd"

        function brightness(): void {
            Osd.brightnessChanged();
        }
        function keyboard(): void {
            Osd.keyboardLightChanged();
        }
        function status(): string {
            return JSON.stringify({ shown: Osd.active, kind: Osd.kind, caps: Osd.capsOn,
                layouts: Osd.layoutChoices, track: Osd.track ? Osd.track.trackTitle : "" });
        }
    }

    // What covers the whole screen for a moment (ScreenCover.qml). hypridle
    // dims before its lock and wakes at the first input; cybexos-session-action
    // goes black before the apps close, and clears that if the session stays.
    IpcHandler {
        target: "cover"

        function dim(seconds: string): void {
            ScreenCover.dim(seconds);
        }

        function wake(): void {
            ScreenCover.wake();
        }

        function black(): string {
            return ScreenCover.goBlack() ? "yes" : "no";
        }

        function clear(): void {
            ScreenCover.clear();
        }
    }

    // Made once the desktop is up, so that it only has to be mapped when it
    // is needed: a picture of the screen must be there before anyone notices.
    Variants {
        model: FirstFrame.passed ? Screens.layerSurfaceModel : []

        ScreenCoverWindow {}
    }

    // Timer services call this after delivering a reminder so the indicator
    // and an open manager update without waiting for their polling fallback.
    IpcHandler {
        target: "reminders"

        function refresh(): void {
            Reminders.refresh();
        }
    }

    // Shell-wide session routes. The compatibility `power` call now targets
    // the focused output's Control Panel; direct actions keep their names.
    IpcHandler {
        target: "session"

        function power(): void {
            Session.closeKeys();
            Launcher.close();
            Popouts.toggle("control", undefined, undefined,
                Screens.focused ? Screens.focused.name : "");
        }

        function keys(): void {
            Session.toggleKeys();
        }

        function lock(): void {
            Session.lock();
        }

        function close(): void {
            Session.closeAll();
            if (Popouts.open && Popouts.currentName === "control")
                Popouts.close();
        }
    }

    // The launcher's "Check for updates", `cybexos-software-update` and
    // scripts. `check` refreshes every source (a run in progress is left
    // alone); `open` shows Software Update, which refreshes stale discovery.
    IpcHandler {
        target: "updates"

        function check(): void {
            Updates.check(true);
        }

        function open(): void {
            Updates.show();
        }

        function close(): void {
            Updates.close();
        }
    }

    // A configuration reload rebuilds Hyprland's Lua state; runtime choices
    // the compositor cannot read back from a file are sent again.
    Connections {
        target: Hyprland

        function onRawEvent(event) {
            if (event.name !== "configreloaded")
                return;
            Settings.compositorReloaded();
            WindowFlights.compositorReloaded();
        }
    }

    // Wallpaper on the background layer, one per output. The model also
    // changes identity when a surviving output moves, forcing the layer
    // surface to remap instead of retaining its old global coordinates.
    Variants {
        model: Screens.layerSurfaceModel

        PanelWindow {
            id: wallpaperWindow

            required property var modelData

            screen: modelData.screen
            anchors {
                top: true
                left: true
                right: true
                bottom: true
            }
            exclusionMode: ExclusionMode.Ignore
            // Without a picture, the theme's base colour: the colour the early
            // wallpaper shows then too (desktop/hypr/early_wallpaper.lua).
            // Over the early wallpaper nothing at all is drawn until the
            // picture is ready, so no flat frame flashes over the same picture.
            color: holding && wallpaperImage.status === Image.Loading ? "transparent" : Theme.background

            WlrLayershell.layer: WlrLayer.Background
            WlrLayershell.namespace: "qs-wallpaper"

            // Whether this window waits over the early wallpaper, and whether
            // a frame with what it draws (the picture, or the colour when
            // there is none or it cannot decode) has reached the screen.
            property bool holding: false
            property bool presented: false
            // Frames swapped since the picture settled. The frame signal can
            // arrive for a frame rendered just before the picture was ready,
            // so the second one is the first known to carry it.
            property int settledFrames: 0

            Component.onCompleted: holding = EarlyWallpaper.hold()
            Component.onDestruction: if (!presented) EarlyWallpaper.dropped(holding)

            Connections {
                target: wallpaperImage.Window.window
                enabled: !wallpaperWindow.presented
                function onFrameSwapped() {
                    if (wallpaperImage.status === Image.Loading)
                        return;
                    Welcome.wallpaperReady();
                    wallpaperWindow.settledFrames++;
                    if (wallpaperWindow.settledFrames < 2) {
                        wallpaperImage.Window.window.update();
                        return;
                    }
                    wallpaperWindow.presented = true;
                    EarlyWallpaper.shownBy(wallpaperWindow.holding);
                }
            }
            Image {
                id: wallpaperImage
                anchors.fill: parent
                source: Wallpaper.current !== "" ? Wallpaper.url(Wallpaper.current) : ""
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                // Keep drawing the outgoing wallpaper until the next one has
                // decoded, instead of flashing the window's fallback colour
                // for the length of every asynchronous load (Qt 6.8+).
                retainWhileLoading: true
                cache: true
                // screen is briefly null while an output is torn down;
                // 0 falls back to the image's own size for that instant.
                sourceSize.width: wallpaperWindow.screen
                    ? Math.ceil(wallpaperWindow.screen.width * wallpaperWindow.screen.devicePixelRatio) : 0
                sourceSize.height: wallpaperWindow.screen
                    ? Math.ceil(wallpaperWindow.screen.height * wallpaperWindow.screen.devicePixelRatio) : 0

                // Keep the wallpaper static during workspace switches so it
                // never invalidates Hyprland's new_optimizations blur cache or
                // fights the compositor for 5K@120Hz frame time.
                readonly property bool parallaxActive: false
                readonly property var hyprMonitor: wallpaperWindow.screen
                    ? Hyprland.monitorFor(wallpaperWindow.screen) : null
                readonly property int activeWorkspaceSlot: {
                    const liveId = hyprMonitor && hyprMonitor.activeWorkspace
                        ? Number(hyprMonitor.activeWorkspace.id) : 0;
                    if (liveId > 0) {
                        const info = DesktopWorkspaces.workspace(liveId);
                        if (info && info.localNumber > 0)
                            return info.localNumber;
                        return liveId;
                    }
                    const mon = wallpaperWindow.screen
                        ? DesktopWorkspaces.monitor(wallpaperWindow.screen.name) : null;
                    const snapId = mon ? Number(mon.activeWorkspace) : 0;
                    if (snapId > 0) {
                        const info = DesktopWorkspaces.workspace(snapId);
                        if (info && info.localNumber > 0)
                            return info.localNumber;
                        return snapId;
                    }
                    return 1;
                }
                readonly property real parallaxScale: parallaxActive ? 1.06 : 1.0
                readonly property real parallaxShift: parallaxActive
                    ? -Math.tanh((activeWorkspaceSlot - 3) * 0.42) * wallpaperWindow.width * 0.025
                    : 0

                transform: [
                    Scale {
                        origin.x: wallpaperImage.width / 2
                        origin.y: wallpaperImage.height / 2
                        xScale: wallpaperImage.parallaxScale
                        yScale: wallpaperImage.parallaxScale

                        Behavior on xScale {
                            enabled: wallpaperImage.parallaxActive
                            NumberAnimation { duration: Theme.calm; easing.type: Easing.OutCubic }
                        }
                        Behavior on yScale {
                            enabled: wallpaperImage.parallaxActive
                            NumberAnimation { duration: Theme.calm; easing.type: Easing.OutCubic }
                        }
                    },
                    Translate {
                        x: wallpaperImage.parallaxShift

                        Behavior on x {
                            enabled: wallpaperImage.parallaxActive
                            NumberAnimation {
                                duration: Theme.calm
                                easing.type: Easing.BezierSpline
                                easing.bezierCurve: Theme.popoutEnterCurve
                            }
                        }
                    }
                ]
            }

            WallpaperMorph {
                anchors.fill: parent
                wallpaperImage: wallpaperImage
                presented: wallpaperWindow.presented
            }
        }
    }

    // One permanently mapped bar per output. Binding each window to one
    // output for its lifetime avoids layer-surface migration during focus
    // changes and lets hotplug create or destroy just that output's bar.
    Variants {
        model: OmarchyPlugins.replacementActive ? [] : Screens.layerSurfaceModel

        Scope {
            id: barScope

            required property var modelData
            readonly property ShellScreen output: modelData ? modelData.screen : null
            property string outputName: ""

            Component.onCompleted: outputName = output ? output.name : ""
            Component.onDestruction: {
                if (Popouts.open && Popouts.hostScreenName === outputName)
                    Popouts.close();
            }

            Bar {
                id: barWindow
                screen: barScope.output
                visible: barScope.output !== null
            }

            BarPopoutWindow {
                bar: barWindow
                screen: barScope.output
            }

            ScreenCorners {
                bar: barWindow
                screen: barScope.output
                visible: barScope.output !== null
            }
        }
    }

    // Floating workspaces get a dock automatically, independently per output.
    // The saved dock preference additionally shows it in other layouts.
    Variants {
        model: Screens.layerSurfaceModel.filter(output => {
            const monitor = Hyprland.monitorFor(output.screen);
            const active = monitor ? monitor.activeWorkspace : null;
            return DockHelpers.showOnWorkspace(Settings.dock, active,
                DesktopWorkspaces.workspace(active ? active.id : 0));
        })

        DockWindow {}
    }

    LauncherWindow {}
    OverviewWindow {}
    WindowSwitcherWindow {}
    LazyLoader {
        id: networkOverlayLoader
        readonly property bool wanted: NetworkOverlayState.open && shell.warming === 0
        readonly property string target: "NetworkOverlayWindow.qml"
        active: false
        function ensure() {
            if (wanted && !active) { source = target; active = true; }
        }
        onWantedChanged: ensure()
        Component.onCompleted: ensure()
    }
    NotificationToasts {}
    LazyLoader {
        id: osdLoader
        readonly property bool wanted: Osd.active
        readonly property string target: "OsdWindow.qml"
        active: false
        function ensure() {
            if ((wanted || shell.prewarmed) && !active) { source = target; active = true; }
        }
        onWantedChanged: ensure()
        Component.onCompleted: ensure()
    }
    DictationOrb {}
    DictationOffer {}
    DictationHistory {}
    LazyLoader {
        id: shortcutsOverlayLoader
        readonly property bool wanted: Session.keysOpen
        readonly property string target: "ShortcutsOverlay.qml"
        active: false
        function ensure() {
            if ((wanted || shell.prewarmed) && !active) { source = target; active = true; }
        }
        onWantedChanged: ensure()
        Component.onCompleted: ensure()
    }
    LazyLoader {
        id: passwordLoader
        readonly property bool wanted: PasswordChange.open && shell.warming === 0
        readonly property string target: "PasswordWindow.qml"
        active: false
        function ensure() {
            if (wanted && !active) { source = target; active = true; }
        }
        onWantedChanged: ensure()
        Component.onCompleted: ensure()
    }
    PolkitWindow {}

    // The webcam bubble exists only for a --webcam recording: the window,
    // the camera and its device list are created when one starts and
    // destroyed, releasing the camera, when it stops. Loading by URL on demand
    // avoids pulling QtMultimedia in during login startup.
    LazyLoader {
        id: webcamLoader
        readonly property bool wanted: Recorder.webcamWanted && shell.warming === 0
        readonly property string target: "WebcamOverlay.qml"
        active: false
        function sync() {
            if (wanted && source === "") source = target;
            active = wanted;
        }
        onWantedChanged: sync()
        Component.onCompleted: sync()
    }

    LazyLoader {
        id: captureStudioLoader
        readonly property bool wanted: (CaptureStudio.open || CaptureStudio.leaving) && shell.warming === 0
        readonly property string target: "CaptureStudioWindow.qml"
        active: false
        function sync() {
            if (wanted && source === "") source = target;
            active = wanted;
        }
        onWantedChanged: sync()
        Component.onCompleted: sync()
    }

    // Create the panel on first use. Unmapping it when closed preserves
    // pending input and avoids reloading between a question and its reply.
    LazyLoader {
        id: assistantLoader
        active: false
        source: "AssistantWindow.qml"
        property bool wanted: Assistant.shown && shell.warming === 0
        onWantedChanged: if (wanted) active = true
        Component.onCompleted: if (wanted) active = true
    }

    // Reading a singleton's property is what constructs it. Notifications
    // must start collecting and settings must load from session start rather than
    // from the first popover open. Constructing them is cheap; the
    // non-critical first fetches stagger themselves behind their own
    // start-up timers (Reminders restore 8 s, Calendar 12 s,
    // Updates 20 s) so a login does not run them all at once.
    // Lightweight post-FirstFrame prewarm: compiles lightweight modal overlays
    // and caches heavy QML component prototypes asynchronously after the bar
    // has painted, without instantiating hidden capture or assistant windows.
    property bool prewarmed: false
    property bool systemServicesStarted: false
    property var _warmComponents: []
    // How many of those are still being compiled. A window asked for in that
    // moment waits for it: made from a type that is not ready yet, it would
    // stay empty.
    property int warming: 0

    // Attach system D-Bus singletons (PowerProfiles, UPower, NetworkManager,
    // BlueZ) only once the bar has drawn its first frame, orchestrated here
    // rather than inside each singleton to avoid singleton init cycles with
    // FirstFrame -> Welcome -> Settings -> Activity.
    function startSystemServices() {
        if (systemServicesStarted) return;
        systemServicesStarted = true;
        PowerProfileState.ensure();
        Battery.ensure();
        BatteryWarning.start();
        WifiState.ensure();
        BluetoothState.ensure();
    }

    function runPrewarm() {
        if (prewarmed) return;
        prewarmed = true;
        // An app chosen before a restart (Arch Linux) takes over now, not when
        // Software or the launcher first asks: links would open in the old one.
        DefaultApplications.refresh();
        osdLoader.ensure();
        shortcutsOverlayLoader.ensure();
        // Pre-compile component prototypes only (zero instances, zero idle cost).
        const urls = ["OverviewView.qml", "AssistantWindow.qml", "CaptureStudioWindow.qml"];
        const compiled = [];
        for (const u of urls) {
            const component = Qt.createComponent(Qt.resolvedUrl(u), Component.Asynchronous);
            compiled.push(component);
            if (component.status !== Component.Loading)
                continue;
            warming++;
            component.statusChanged.connect(() => warming--);
        }
        _warmComponents = compiled;
    }

    Connections {
        target: FirstFrame
        function onBarReadyChanged() {
            if (FirstFrame.barReady)
                Qt.callLater(shell.startSystemServices);
        }
        function onPassedChanged() {
            if (FirstFrame.passed)
                Qt.callLater(shell.runPrewarm);
        }
    }

    Component.onCompleted: {
        Settings.modeTransition = change => ScreenCover.through(change);
        void DesktopWorkspaces.ready;
        void WindowSwitcher.open;
        void OmarchyPlugins.ready;
        void Notifs.server;
        void Calendar.enabled;
        void Settings.loaded;
        void SystemTheme.settled;
        void Pointer.loaded;
        // Reads the session's environment once, before the first app starts.
        void AppEnvironment.loaded;
        void Updates.hasUpdates;
        void Recorder.active;
        void Dictation.state;
        void Assistant.available;
        void Reminders.count;
        // Screen-on time for the Power tab counts from session start.
        void BatteryHistory.tracking;
        // A recovery boot must announce itself without waiting for Settings.
        void Recovery.recoveryBoot;
        if (FirstFrame.barReady)
            Qt.callLater(shell.startSystemServices);
        if (FirstFrame.passed)
            Qt.callLater(shell.runPrewarm);
    }
}
