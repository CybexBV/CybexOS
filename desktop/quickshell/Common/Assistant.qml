pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Notifications
import "AssistantHelpers.js" as AssistantHelpers
import "AssistantTurnViews.js" as AssistantTurnViews
import "AgentModels.js" as AgentModels

// The shell's side of the Cybex OS Assistant (docs/assistant.md). The
// cybexos-assistant user service owns the agent processes and every turn, so
// a reload of this shell never ends one; this singleton is its client. It
// owns what only the desktop can know: where the character stands, whether
// its box is open, push-to-talk through Voxtype, and the one screenshot a
// question may carry.
Singleton {
    id: root

    // ---- availability ------------------------------------------------------
    readonly property bool available: Settings.assistantConfigured
    readonly property string runtimeDir:
        (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/cybexos"
    readonly property string socketPath: runtimeDir + "/assistant.sock"
    readonly property string scratchDir: runtimeDir + "/assistant"
    readonly property string home: Quickshell.env("HOME") || ""

    // ---- service state -------------------------------------------------------
    readonly property bool connected: socket.connected && helloed
    property bool helloed: false
    property var agents: ({})
    property bool speechAvailable: false
    property var turn: null
    // A question asked while the main one runs, answered alongside; it may
    // only look (docs/assistant.md).
    property var side: null
    // The question waiting until Whiz is free ("Up next"), or null.
    property var queue: null
    property var routines: []
    // The conversation a routine found something in: Whiz's star is amber
    // until it is opened.
    property string attentionConversation: ""
    // Bumped whenever the change log changes, so Settings reloads it.
    property int changesRevision: 0
    // The `cybex agent` default, which "auto" follows.
    property string preferredAgent: ""

    readonly property string agent: AssistantHelpers.resolveAgent(
        Settings.assistantAgent, agents, preferredAgent)
    readonly property string agentLabel: AssistantHelpers.AGENT_LABELS[agent] || agent
    readonly property bool agentInstalled: !!(agents[agent] && agents[agent].available)
    readonly property bool agentReady: agentInstalled && agents[agent].auth === "ready"
    // Chosen with the logo button in the box's field (AssistantModelPicker),
    // for this conversation only; Settings keeps the defaults. Effort, like
    // the model, takes "default" for the agent's own; Fast is -1 for the
    // default, 0 off and 1 on.
    property string agentOverride: ""
    property string modelOverride: ""
    property string effortOverride: ""
    property int fastOverride: -1
    // Who answers the next question: a continued conversation keeps the
    // agent it started with, a new one takes the chip's choice or the default.
    readonly property string askAgent: continuingRow ? continuingRow.agent
        : thread && continuing !== "" ? thread.agent : agentOverride !== "" ? agentOverride : agent
    readonly property string askModel: modelOverride !== ""
        ? (modelOverride === "default" ? "" : modelOverride)
        : AssistantHelpers.modelFor(askAgent, Settings.assistantClaudeModel, Settings.assistantCodexModel)
    // "Default" translates; model names stay as their makers write them.
    readonly property string askModelLabel: I18n.tr(AssistantHelpers.modelLabel(askAgent, askModel === "" ? "default" : askModel))
    // How hard the agent thinks; "" leaves it to the agent's own setting.
    readonly property string askEffort: effortOverride !== ""
        ? (effortOverride === "default" ? "" : effortOverride)
        : AssistantHelpers.effortFor(askAgent, Settings.assistantClaudeEffort, Settings.assistantCodexEffort)
    // Codex's Fast service tier, which an API-key sign-in does not offer.
    readonly property bool fastAvailable: !!(agents.codex && agents.codex.fast !== false)
    readonly property bool askFast: askAgent === "codex" && fastAvailable
        && (fastOverride !== -1 ? fastOverride === 1 : Settings.assistantCodexFast === true)
    // "Codex · Terra · High effort · Fast": the logo button's name.
    readonly property string askSummary: [askAgentLabel, askModelLabel]
        .concat(askEffort !== "" ? [I18n.format("%1 effort", [I18n.tr(AgentModels.effortLabel(askEffort, false))])] : [])
        .concat(askFast ? [I18n.tr("Fast")] : []).join(" · ")
    readonly property string askAgentLabel: AssistantHelpers.AGENT_LABELS[askAgent] || askAgent
    readonly property bool askReady: !!(agents[askAgent] && agents[askAgent].available
        && agents[askAgent].auth === "ready")
    readonly property bool setupRequired: !askReady
    property bool authChecking: false
    property string signingIn: ""

    // Without the service nothing runs or waits. `turn`, `side` and `queue`
    // keep its last word until it is back (hello), so each of these asks
    // `connected` first: a stopped service leaves no working box, no wisp and
    // nothing drawing behind.
    readonly property bool busy: connected && AssistantHelpers.active(turn)
    readonly property bool sideBusy: connected && AssistantHelpers.active(side)
    readonly property bool waiting: connected && turn !== null && turn.status === "waiting"
    readonly property var approvals: turn && turn.approvals ? turn.approvals : []
    readonly property bool hasReply: AssistantHelpers.finished(turn)
    // The conversation a running question belongs to.
    readonly property string busyConversation: busy && turn ? turn.conversation || "" : ""

    // ---- conversation history (docs/assistant.md) -------------------------------
    // Every conversation, newest first, as the service lists them.
    property var conversations: []
    // The conversation the next question continues; "" starts a new one.
    property string continuing: ""
    // That conversation's questions and answers, once loaded.
    property var thread: null
    readonly property var continuingRow: continuing === "" ? null
        : conversations.find(row => row.id === continuing) ?? null
    property bool historyOpen: false
    property string historyQuery: ""
    // Search results while a query is typed; the full list otherwise.
    property var searchResults: []
    readonly property var historyRows: historyQuery.trim() === "" ? conversations : searchResults
    // The conversation deleted last, offered back with Undo while the box stays open.
    property var deletedConversation: null
    property bool confirmingClear: false

    // ---- presence and placement --------------------------------------------
    // The character is out unless game mode wants the screen to itself.
    readonly property bool shown: available && Settings.assistantShown && !GameMode.active
    // Hidden, he vanishes in a puff of smoke: the window stays this long for
    // it to play (shell.qml's LazyLoader, AssistantWindow), longer than the
    // poof itself. Not when he may not move: then he goes at once.
    property bool leaving: false

    onShownChanged: {
        if (shown) {
            leave.stop();
            leaving = false;
        } else if (!Theme.reducedMotion && !Activity.idle) {
            leaving = true;
            leave.restart();
        }
    }

    Timer {
        id: leave
        interval: 700
        onTriggered: root.leaving = false
    }

    // His display: the one his workspace is on now (it may have been moved
    // there), else where he was left, else the focused one.
    readonly property ShellScreen screen: Screens.byName(workspaceOutput)
        ?? Screens.byName(Settings.assistantScreen) ?? Screens.focused
    readonly property string screenName: screen ? screen.name : ""

    // ---- his workspace (docs/assistant.md) ---------------------------------
    // He stays on the Hyprland workspace he was called to
    // (Settings.assistantWorkspace), unless assistantAllWorkspaces. Called
    // from another workspace (show), he comes over; carried to one in a drag,
    // he stays there. A window full screen on his workspace hides him too,
    // until he is called over it or it ends. `shown` says he is out at all,
    // `here` that his display shows his workspace, `present` both: he is on
    // screen. Away, his window stays loaded but draws nothing
    // (AssistantWindow.qml).
    readonly property string workspaceOutput: Settings.assistantAllWorkspaces ? ""
        : DesktopWorkspaces.outputOf(Settings.assistantWorkspace)
    // The workspace his display shows; 0 without Hyprland.
    readonly property int screenWorkspace: screen ? DesktopWorkspaces.activeWorkspaceId(screen.name) : 0
    readonly property bool onWorkspace: dragging || AssistantHelpers.onWorkspace(
        Settings.assistantAllWorkspaces, Settings.assistantWorkspace, screenWorkspace)
    readonly property bool fullscreenHere: AssistantHelpers.fullscreenOn(Hyprland.toplevels.values, screenWorkspace)
    // Called over a full-screen window, he stays until it is no longer full
    // screen.
    property bool overFullscreen: false
    readonly property bool here: onWorkspace && (!fullscreenHere || overFullscreen || dragging)
    readonly property bool present: shown && here
    // show() is bringing him over from elsewhere: he arrives in his puff of
    // smoke rather than fading back in.
    property bool arriving: false

    onFullscreenHereChanged: {
        if (!fullscreenHere)
            overFullscreen = false;
    }
    onScreenWorkspaceChanged: settleWorkspace()
    onPresentChanged: {
        if (present) {
            openUnseenReply();
        } else {
            // The keyboard goes back to the windows on screen.
            focusRequested = false;
            statusShown = false;
        }
    }

    Connections {
        target: Settings

        function onLoadedChanged() {
            root.settleWorkspace();
        }

        // Turned off, on every workspace becomes this one: the one he is
        // seen on now.
        function onAssistantAllWorkspacesChanged() {
            if (!Settings.assistantAllWorkspaces)
                root.claimWorkspace(root.screenName);
        }
    }

    // Hyprland gives a window's full-screen state only in its toplevel's IPC
    // object, read afresh on request: after anything that can change it.
    // Also while he is hidden, so that show() knows whether he is called over
    // a full-screen window; a stale "no" would let him go again moments
    // after he came.
    readonly property var fullscreenEvents: ["fullscreen", "openwindow", "closewindow", "movewindowv2", "workspacev2"]
    Connections {
        target: Hyprland

        function onRawEvent(event) {
            if (root.available && root.fullscreenEvents.indexOf(event.name) !== -1)
                fullscreenRefresh.restart();
        }
    }

    Timer {
        id: fullscreenRefresh
        interval: 80
        onTriggered: Hyprland.refreshToplevels()
    }

    // Out, but not on a workspace yet (a new account, or one from before he
    // kept to one): the one his display shows now.
    function settleWorkspace() {
        if (Settings.loaded && Settings.assistantShown && !Settings.assistantAllWorkspaces
                && !AssistantHelpers.knownWorkspace(Settings.assistantWorkspace))
            claimWorkspace(screenName);
    }

    // He stays on the workspace that display shows now.
    function claimWorkspace(outputName) {
        const id = DesktopWorkspaces.activeWorkspaceId(outputName);
        if (AssistantHelpers.knownWorkspace(id) && id !== Settings.assistantWorkspace)
            Settings.set("assistantWorkspace", id);
    }

    // His menu's Move to workspace: he goes there, on its display, and the
    // person stays where they are.
    function moveToWorkspace(id) {
        if (!AssistantHelpers.knownWorkspace(id))
            return;
        const output = DesktopWorkspaces.outputOf(id);
        if (output !== "" && output !== Settings.assistantScreen && Screens.byName(output))
            Settings.set("assistantScreen", output);
        Settings.set("assistantWorkspace", id);
        if (Settings.assistantAllWorkspaces)
            Settings.set("assistantAllWorkspaces", false);
    }

    function setAllWorkspaces(on) {
        Settings.set("assistantAllWorkspaces", !!on);
    }

    // Back in view (out again, on his workspace again, the full-screen window
    // gone): the answer that finished meanwhile opens, as it would have.
    function openUnseenReply() {
        if (unread && hasReply && !busy && Settings.assistantTuck === "") {
            unread = false;
            replyOpen = true;
            if (turn && turn.status === "completed")
                magicEvent("reply");
        }
    }
    // Where he takes the pointer at rest on that output, in its coordinates
    // (AssistantWindow's hitArea): the notification toasts keep clear of it
    // (NotifPolicy.assistantClearance).
    readonly property var restingArea: screen ? AssistantHelpers.restingHitArea(
        restingPlace(screen.width, screen.height), characterSize, Settings.assistantTuck, screen.width,
        Theme.scaled(AssistantHelpers.HIT_PAD), Theme.scaled(AssistantHelpers.TUCK_MIN_TARGET)) : null

    // ---- box state -----------------------------------------------------------
    // The composer: a new conversation, or `continuing` with its transcript.
    property bool composing: false
    // The box was opened by the keyboard or a click, so it takes the keyboard.
    property bool focusRequested: false
    // What the field of the conversation in view holds: the composer's and
    // the reply's, which continue the same one. Each conversation keeps its
    // own (AssistantTurnViews.storeDraft), "" a new one's, until it is sent.
    property string draft: ""
    property var drafts: ({})
    // The conversation `draft` belongs to.
    property string draftKey: ""
    // The standalone question waiting in the field behind sign-in (startTurn).
    property string setupQuestion: ""
    // The working box's own field, to ask something else while he works
    // (AssistantWorking.qml), and what Ask Whiz attached to it. Both go with
    // that question only; unsent when the work ends, they move to a new
    // conversation's draft (onBusyChanged).
    property string asideDraft: ""
    property var asideAttachments: []
    // Whether that field takes a question now: not while he waits on a
    // decision, nor while one runs alongside with another up next.
    readonly property bool canAskAside: !waiting && !(queue !== null && sideBusy)
    // While he works the box stays closed, so it never covers the person's
    // work: he shows he is busy, and the clock in the bar says what he does.
    // A click on him or Super+I opens it (progress, Stop, a question
    // meanwhile) and closes it again. It opens by itself while he waits for
    // an answer (AssistantWindow.showWorking) and when an answer alongside is
    // ready; the reply opens when he is done.
    property bool workingOpen: false
    property bool replyOpen: false
    property bool unread: false
    property bool celebrating: false
    property string notice: ""
    property bool dragging: false
    // The status line under him while the pointer rests on him.
    property bool statusShown: false
    // He has stepped aside for a pointer passing across him and lets its
    // clicks through (AssistantWindow.qml; reported by `status`).
    property bool faded: false
    readonly property bool failed: turn !== null && turn.status === "failed" && replyOpen

    // A file or image is held over the character, about to be dropped on him.
    property bool fileOver: false
    // Widgets the reply on screen offered and its button has added since.
    property var addedWidgets: []
    // The reply in view offers something to act on: he points at it. A
    // widget is on offer until it is on the bar, as the shell itself knows
    // (Common/UserPlugins): added from Settings or with `cybex plugin
    // enable`, or before the shell last started, it is not offered again.
    readonly property bool replyOffers: replyOpen && !composing && !historyOpen && !busy
        && AssistantHelpers.replyOffers(turn, Updates.deployment, addedWidgets,
            UserPlugins.enabledWidgets.map(widget => widget.id))

    readonly property var characterState: ({
        connected: root.connected, listening: root.listening, waiting: root.waiting,
        busy: root.busy, transcribing: root.transcribing, dragging: root.dragging,
        speaking: root.speaking, celebrating: root.celebrating, failed: root.failed,
        composing: root.composing || root.historyOpen, step: root.turn ? root.turn.step || "" : "",
        stepKind: root.turn ? root.turn.stepKind : undefined,
        refused: !!(root.turn && root.turn.refused),
        took: root.turn && root.turn.finishedAt ? root.turn.finishedAt - (root.turn.startedAt || 0) : 0,
        attention: root.attentionConversation !== "", fileOver: root.fileOver,
        drowsy: root.drowsy, offers: root.replyOffers
    })
    readonly property string pose: AssistantHelpers.characterPose(characterState)
    // The wisp beside him: someone works alongside or waits behind him. A
    // second question answered in the side lane, a question waiting as Up
    // next, or a routine's run (which takes the main lane). It keeps him
    // drawing, so only while that work really runs or waits, and never
    // without the service: asleep, he draws nothing.
    readonly property bool helper: connected && (sideBusy || queue !== null || (busy && !!turn.routine))
    // Tucked behind the right edge he faces left, so his star still shows;
    // picked up, he turns back.
    readonly property int facing: Settings.assistantTuck === "right" && !dragging ? -1 : 1
    // Whiz stands on his own and needs the room: Small, Medium (the 88 he
    // always had) or Large (Settings: assistantSize). His window, snap zones,
    // tuck and box all follow it.
    readonly property real characterSize: Theme.scaled(({ small: 72, medium: 88, large: 112 })[Settings.assistantSize] || 88)

    // ---- drowsy --------------------------------------------------------------
    // After a long while in which nobody used the assistant (no hover, click,
    // question, box or drag) he gets drowsy; anything of that kind wakes him
    // (stir). Never while something is going on or waits for the person: a
    // question running, alongside or Up next, a reply not yet seen, a routine's
    // finding. One timer, started afresh whenever he is used.
    property int drowsyAfter: AssistantHelpers.DROWSY_AFTER_MS
    property bool drowsy: false
    readonly property bool quiet: shown && connected && !busy && !sideBusy && queue === null && !listening
        && !transcribing && !speaking && !celebrating && !dragging && !fileOver && !unread
        && attentionConversation === "" && !capturing
    onQuietChanged: {
        if (!quiet)
            drowsy = false;
    }

    function stir() {
        drowsy = false;
        if (dozing.running)
            dozing.restart();
    }

    Timer {
        id: dozing
        interval: root.drowsyAfter
        running: root.quiet && !root.drowsy
        onTriggered: root.drowsy = true
    }

    // ---- voice ---------------------------------------------------------------
    // Voxtype runs on every installation; Dictation watches its state for us.
    readonly property bool voiceAvailable: available && !Dictation.stateMissing
    property bool listening: false
    property bool transcribing: false
    // A tap on the microphone latches it; a held key or press does not.
    property bool voiceLatched: false
    property bool sendAfterTranscript: false
    // The recording ended without a stop from here (see onStateChanged).
    property bool endedByDaemon: false
    property double listenStartedAt: 0
    readonly property string transcriptPath: scratchDir + "/voice.txt"

    // ---- screen context ------------------------------------------------------
    property bool capturing: false
    // A suggestion about the screen waits for its screenshot.
    property string pendingScreenQuestion: ""
    property bool screenAttached: false
    property string screenPath: ""
    property string screenOutput: ""

    // ---- attachments (docs/assistant.md) --------------------------------------------
    // What goes with the next question besides the screenshot: the focused
    // window, selected text, files and pasted or dropped images. Each is a
    // chip the person can remove; images are copied to the scratch folder,
    // which the service empties once the question is answered.
    property var attachments: []
    property int attachmentSerial: 0
    // A dropped image is copied before it can go: its chip says "Attaching…"
    // (`status: "pending"`) until the copy is there, or why it is not
    // (`status: "failed"`). Neither is sent; Send waits for the one and asks
    // to remove the other. A paste holds Send only once it turns out to be a
    // picture (its chip); a send before that waits for the answer (heldSend).
    readonly property bool attachmentsPending: attachments.some(item => item.status === "pending")
    readonly property bool attachmentsFailed: attachments.some(item => item.status === "failed")
    readonly property bool attachmentsReady: !attachmentsPending && !attachmentsFailed
    // Drops whose images are still to be copied, one batch per drop, in turn.
    property var imageCopies: []
    // The chips, the screenshot and its output above are the draft in view's
    // (`draftKey`). Every other draft keeps its own here, under the same key
    // as its words (AssistantTurnViews.extrasFor), so nothing attached to one
    // question goes with another; a copy or capture that finishes after its
    // draft left the view lands in that draft.
    property var parkedExtras: ({})
    // A question sent while a paste into its draft was still finding out
    // whether the clipboard holds a picture: it goes once that is known
    // ({ prompt, how, owner }; pasteSettled).
    property var heldSend: null
    // What each recent question was asked with, by turn id, for Try again.
    property var askedWithByTurn: ({})

    // ---- the suggestion that fits the moment ------------------------------------------
    property var updateFailedAt: null
    property var keptRelease: null
    property var warnings: []
    property double situationDismissedAt: 0
    readonly property var situation: AssistantHelpers.situation({ now: now, updateFailed: updateFailedAt,
        kept: keptRelease, warnings: warnings, dismissedAt: situationDismissedAt })

    // ---- speech ----------------------------------------------------------------
    property bool speaking: false
    property string speechId: ""
    property int speechIndex: 0
    property int speechCount: 0

    // ---- Super+I --------------------------------------------------------------
    property bool shortcutHolding: false

    // ---- the system check ------------------------------------------------------
    // The question behind "Check this computer". Sending it, however it was
    // typed or chosen, tells the service this is a system check, so the agent
    // starts from `cybex doctor` (docs/system-check.md).
    readonly property string systemCheckQuestion:
        I18n.tr("Check this computer for missing drivers and other problems.")

    signal focusComposer()
    // Visual cues for AssistantWindow's wand arc:
    // "reply", "approval", "send", "receive", "drop", "summon".
    signal magicEvent(string kind)

    // ---- presence ------------------------------------------------------------
    // Out on the workspace that output shows (his own display's without one).
    // Called by the person he also comes over a full-screen window there; not
    // when `automatic` (a question waiting while he was hidden).
    function show(outputName, automatic) {
        if (!available)
            return;
        const movedScreen = !!(outputName && outputName !== Settings.assistantScreen && Screens.byName(outputName));
        const movedHere = !present && Settings.assistantShown && !here;
        arriving = !present;
        if (movedScreen)
            moveTo(outputName, Settings.assistantX, Settings.assistantY);
        else if (Settings.assistantScreen === "" && screen)
            Settings.set("assistantScreen", screen.name);
        if (!Settings.assistantAllWorkspaces)
            claimWorkspace(outputName && Screens.byName(outputName) ? outputName : screenName);
        if (!automatic && fullscreenHere)
            overFullscreen = true;
        Settings.set("assistantShown", true);
        Qt.callLater(() => { root.arriving = false; });
        // Brought back for a reply that finished while it was away.
        if (unread && hasReply && !busy) {
            unread = false;
            replyOpen = true;
            if (turn && turn.status === "completed")
                magicEvent("reply");
        } else if (!automatic && (movedScreen || movedHere) && Settings.assistantTuck === "") {
            magicEvent("summon");
        }
    }

    function hide() {
        if (listening)
            cancelListening();
        closeBox();
        overFullscreen = false;
        Settings.set("assistantShown", false);
    }

    // The bar's button: hidden while he is on screen, else out here, also
    // when he was out on another workspace.
    function toggleShown(outputName) {
        if (present)
            hide();
        else
            show(outputName);
    }

    // The clock's live activity (Bar/LiveActivity.qml): what he is doing, in
    // his working box, brought here if he is not on screen; again, it closes.
    function toggleWork(outputName) {
        untuck();
        if (!present) {
            show(outputName);
            workingOpen = true;
        } else {
            workingOpen = !workingOpen;
        }
    }

    // Called up (Super+I, the launcher, History): out here, unless he is
    // already on screen on some display.
    function bringOut() {
        if (!Settings.assistantShown || !here)
            show(Screens.focused ? Screens.focused.name : "");
    }

    // Where the character rests on an output this size: AssistantWindow puts
    // him there, and the welcome guide's hand-off flies him there.
    function restingPlace(width, height) {
        const reserve = Settings.position === "top" ? Theme.barHeight + Theme.barTopMargin : 0;
        return AssistantHelpers.placement({ x: Settings.assistantX, y: Settings.assistantY },
            { width: width, height: height }, characterSize, reserve);
    }

    function moveTo(outputName, x, y) {
        if (outputName !== Settings.assistantScreen)
            Settings.set("assistantScreen", outputName);
        if (x !== Settings.assistantX)
            Settings.set("assistantX", Math.round(x));
        if (y !== Settings.assistantY)
            Settings.set("assistantY", Math.round(y));
    }

    // ---- the box -------------------------------------------------------------
    function openComposer(withFocus) {
        if (!available)
            return;
        bringOut();
        // While a question runs, the box is its pill; another conversation
        // can still be read (and answered once Whiz is free).
        if (busy && (continuing === "" || continuing === busyConversation)) {
            workingOpen = true;
            return;
        }
        composing = true;
        if (withFocus) {
            focusRequested = true;
            focusComposer();
        }
    }

    // Opened by a click, a tap of Super+I or the launcher: a new conversation,
    // unless the last one still needs the person (opensLastConversation).
    // Hovering opens the box as it was left instead (AssistantWindow.qml).
    function openFresh(withFocus) {
        if (!available)
            return;
        bringOut();
        untuck();
        // A routine's finding comes first: its conversation opens.
        if (attentionConversation !== "" && !busy) {
            const id = attentionConversation;
            attentionConversation = "";
            if (conversations.some(row => row.id === id)) {
                openConversation(id);
                return;
            }
        }
        if (AssistantHelpers.opensLastConversation({ busy: busy, unread: unread, hasReply: hasReply })) {
            if (busy) {
                workingOpen = true;
                if (withFocus) {
                    focusRequested = true;
                    focusComposer();
                }
            } else {
                unread = false;
                closeComposer();
                replyOpen = true;
                if (turn && turn.status === "completed")
                    magicEvent("reply");
            }
            return;
        }
        startNew();
        openComposer(withFocus);
    }

    // The next question starts a new conversation. Its draft keeps its words,
    // chips and screenshot; only the focused window's chip is taken afresh.
    function startNew() {
        continuing = "";
        thread = null;
        historyOpen = false;
        confirmingClear = false;
        replyOpen = false;
        agentOverride = "";
        modelOverride = "";
        effortOverride = "";
        fastOverride = -1;
        attachments = attachments.filter(item => item.kind !== "window");
        stopSpeaking();
        if (Settings.assistantWindowContext)
            attachWindow();
    }

    function toggleComposer() {
        if ((composing || historyOpen) && focusRequested && !listening)
            closeBox();
        else if (busy && present && !composing && !historyOpen) {
            // While he works, Super+I opens the working box to ask something
            // else meanwhile, and closes it again.
            if (workingOpen && focusRequested) {
                workingOpen = false;
                focusRequested = false;
            } else {
                untuck();
                workingOpen = true;
                focusRequested = true;
                focusComposer();
            }
        }
        else if (composing || historyOpen)
            openComposer(true);
        else
            openFresh(true);
    }

    function closeComposer() {
        composing = false;
        focusRequested = false;
        notice = "";
    }

    // The empty box a hover opened closes again once the pointer leaves.
    function hoverEnded() {
        if (composing && !focusRequested && draft.trim() === "" && !listening
                && !transcribing && !screenAttached && !capturing)
            closeComposer();
    }

    // A click elsewhere: History closes with the rest of the box.
    function focusLost() {
        if (historyOpen)
            closeHistory();
        hoverEnded();
    }

    function closeReply() {
        replyOpen = false;
        unread = false;
        stopSpeaking();
    }

    function closeBox() {
        closeComposer();
        closeReply();
        closeHistory();
    }

    function reviewStagedChange() {
        if (!turn || !turn.staged || Updates.deployment.transaction !== turn.staged)
            return;
        closeBox();
        Updates.closeWhatsNew();
        // Release the overlay's focus and input region before showing the
        // review window. The turn stays available on the character.
        Qt.callLater(Updates.show);
    }

    // His menu's New question: an empty box for a new conversation, also
    // over a reply not yet seen. While a question runs, its box, as a click.
    function newQuestion() {
        untuck();
        if (busy) {
            openFresh(true);
            return;
        }
        startNew();
        openComposer(true);
    }

    // When a click on him last opened something: a second click right after
    // it (a habitual double click) leaves that open (clickIgnored).
    property double clickOpenedAt: 0

    function characterClicked() {
        stir();
        const now = Date.now();
        if (AssistantHelpers.clickIgnored(clickOpenedAt, now, Application.styleHints.mouseDoubleClickInterval))
            return;
        clickOpenedAt = 0;
        if (Settings.assistantTuck !== "") {
            untuck();
            clickOpenedAt = now;
            return;
        }
        if (attentionConversation !== "" && !busy) {
            openFresh(true);
            clickOpenedAt = now;
            return;
        }
        if (unread && hasReply) {
            unread = false;
            closeComposer();
            closeHistory();
            replyOpen = true;
            if (turn && turn.status === "completed")
                magicEvent("reply");
            clickOpenedAt = now;
            return;
        }
        unread = false;
        if (historyOpen) {
            closeBox();
            return;
        }
        if (busy && !composing) {
            workingOpen = !workingOpen;
            if (workingOpen)
                clickOpenedAt = now;
            return;
        }
        if (composing && focusRequested && draft.trim() === "")
            closeComposer();
        else if (composing) {
            // The box a hover opened takes the keyboard, as it was, and a
            // double click's second click leaves it open.
            openComposer(true);
            clickOpenedAt = now;
        } else {
            openFresh(true);
            clickOpenedAt = now;
        }
    }

    // Continues the conversation of the answer on screen.
    function reply() {
        const id = turn ? turn.conversation || "" : "";
        closeReply();
        if (id !== "")
            continueConversation(id);
        openComposer(true);
    }

    // The answer on screen is the conversation its field continues, also
    // after History showed another one meanwhile.
    function followReply() {
        const id = turn ? turn.conversation || "" : "";
        if (id !== "" && continuing !== id) {
            continuing = id;
            thread = null;
        }
    }

    // Answered from the reply's own field: the same conversation, without
    // the composer. A question that cannot go yet waits in the composer, as
    // any other (send).
    function replyWith(text) {
        followReply();
        send(text);
    }

    // "Try again" on a failed or stopped answer: the same question, in the
    // same conversation, asked of the agent, model, effort and Fast it first
    // went with (AssistantTurnViews.askedWith), whatever the picker says now.
    // It carries no chips or screenshot (the service deleted the first ones)
    // and leaves the field's draft as it is.
    // `shown`: an answer of the conversation the composer shows (History's),
    // asked again in that conversation; without it, the latest answer.
    function retry(shown) {
        const last = shown || turn;
        if (busy || !AssistantTurnViews.retryable(last) || (shown && continuing === ""))
            return;
        if (!shown && (last.conversation || "") !== "")
            followReply();
        const again = AssistantTurnViews.askedWith(last, askedWithByTurn[last.id],
            { agent: askAgent, model: askModel, effort: askEffort, fast: askFast });
        startTurn(String(last.prompt).trim(), { again: again });
    }

    // "Edit": the answer's question back in its field, to change and send;
    // `shown` as for retry.
    function editQuestion(shown) {
        const last = shown || turn;
        if (!last || (last.prompt || "") === "")
            return;
        if (!shown)
            followReply();
        draft = last.prompt;
    }

    // A failed answer's heading in its red block; the agent's own message
    // follows it.
    function failureTitle(kind, agentId) {
        const name = AssistantHelpers.AGENT_LABELS[agentId] || agentId || I18n.tr("The assistant");
        switch (kind) {
        case "auth": return I18n.format("%1 isn't signed in", [name]);
        case "missing": return I18n.format("%1 isn't installed", [name]);
        default: return I18n.format("%1 couldn't answer", [name]);
        }
    }


    // ---- drafts ------------------------------------------------------------------
    // Another conversation in view: the field leaves its words, chips and
    // screenshot with the one it was in and shows the new one's.
    onContinuingChanged: {
        if (continuing === draftKey)
            return;
        drafts = AssistantTurnViews.storeDraft(drafts, draftKey, draft);
        parkedExtras = AssistantTurnViews.parkExtras(parkedExtras, draftKey, { attachments: attachments,
            screenPath: screenAttached ? screenPath : "", screenOutput: screenOutput });
        draftKey = continuing;
        const extras = AssistantTurnViews.extrasFor(parkedExtras, continuing);
        parkedExtras = AssistantTurnViews.parkExtras(parkedExtras, continuing, null);
        attachments = extras.attachments;
        screenPath = extras.screenPath;
        screenOutput = extras.screenOutput;
        screenAttached = extras.screenPath !== "";
        draft = AssistantTurnViews.draftFor(drafts, continuing);
    }

    // The chips of draft `key`, in view or not, and setting them.
    function attachmentsOf(key) {
        return key === draftKey ? attachments : AssistantTurnViews.extrasFor(parkedExtras, key).attachments;
    }

    function setAttachmentsOf(key, list) {
        if (key === draftKey) {
            attachments = list;
            return;
        }
        const extras = AssistantTurnViews.extrasFor(parkedExtras, key);
        extras.attachments = list;
        parkedExtras = AssistantTurnViews.parkExtras(parkedExtras, key, extras);
    }

    // The draft whose chips hold the image copied to `path`, or null.
    function imageOwner(path) {
        const holds = list => list.some(entry => entry.kind === "image" && entry.path === path);
        if (holds(attachments))
            return draftKey;
        return Object.keys(parkedExtras).find(key => holds(parkedExtras[key].attachments || [])) ?? null;
    }

    // A conversation gone from the history: what its draft carried goes too.
    function discardExtras(key) {
        const extras = AssistantTurnViews.extrasFor(parkedExtras, key);
        for (const item of extras.attachments) {
            if (item.kind === "image" && item.path)
                Quickshell.execDetached(["rm", "-f", "--", item.path]);
        }
        if (extras.screenPath !== "")
            Quickshell.execDetached(["rm", "-f", "--", extras.screenPath]);
        parkedExtras = AssistantTurnViews.parkExtras(parkedExtras, key, null);
    }

    // The words in conversation `id`'s field, in view or not.
    function draftOf(id) {
        return (id || "") === draftKey ? draft : AssistantTurnViews.draftFor(drafts, id || "");
    }

    // Whether conversation `id`'s draft holds words, chips or a screenshot.
    function draftHolds(id) {
        const key = id || "";
        const shot = key === draftKey ? (screenAttached ? screenPath : "")
            : AssistantTurnViews.extrasFor(parkedExtras, key).screenPath;
        // The focused window's chip comes by itself; it is not the person's.
        return draftOf(key).trim() !== "" || attachmentsOf(key).some(item => item.kind !== "window") || shot !== "";
    }

    // Words for conversation `id`'s field, in view or not.
    function setDraftFor(id, text) {
        if ((id || "") === draftKey)
            draft = text;
        else
            drafts = AssistantTurnViews.storeDraft(drafts, id, text);
    }

    // A screenshot back with draft `key`, in view or not, unless that draft
    // has one again; then the returned one goes.
    function giveScreenBack(key, path, output) {
        if (key === draftKey) {
            if (screenAttached && screenPath !== "") {
                Quickshell.execDetached(["rm", "-f", "--", path]);
                return;
            }
            screenPath = path;
            screenOutput = output;
            screenAttached = true;
            return;
        }
        const extras = AssistantTurnViews.extrasFor(parkedExtras, key);
        if (extras.screenPath !== "") {
            Quickshell.execDetached(["rm", "-f", "--", path]);
            return;
        }
        extras.screenPath = path;
        extras.screenOutput = output;
        parkedExtras = AssistantTurnViews.parkExtras(parkedExtras, key, extras);
    }

    // ---- the history -------------------------------------------------------------
    function continueConversation(id) {
        if (continuing !== id || thread === null || thread.id !== id) {
            continuing = id;
            thread = null;
        }
        loadThread();
    }

    function loadThread() {
        const id = continuing;
        if (id === "" || !connected)
            return;
        request("conversation.open", { id: id }, (result, error) => {
            if (root.continuing !== id)
                return;
            if (error || !result || !result.conversation) {
                root.continuing = "";
                root.thread = null;
                root.notice = error ? error.message : "";
                return;
            }
            root.thread = result.conversation;
        });
    }

    function openHistory() {
        if (!available)
            return;
        bringOut();
        historyOpen = true;
        confirmingClear = false;
        focusRequested = true;
        refreshConversations();
        focusComposer();
    }

    function closeHistory() {
        historyOpen = false;
        historyQuery = "";
        searchResults = [];
        confirmingClear = false;
        deletedConversation = null;
    }

    // Back from History to the box it was opened from.
    function backFromHistory() {
        closeHistory();
        if (busy && continuing === busyConversation)
            composing = false;
        else
            openComposer(true);
    }

    // History's "New": the box for a new conversation.
    function newConversation() {
        closeHistory();
        startNew();
        openComposer(true);
    }

    // A row in History or under the suggestions.
    function openConversation(id) {
        closeHistory();
        replyOpen = false;
        if (busy && id === busyConversation) {
            // Its question is still running: the pill shows it.
            continuing = id;
            composing = false;
            workingOpen = true;
            return;
        }
        if (turn && turn.conversation === id)
            unread = false;
        continueConversation(id);
        openComposer(true);
    }

    function refreshConversations() {
        request("conversation.list", {}, (result, error) => {
            if (result)
                root.conversations = result.conversations || [];
        });
        search();
    }

    function search() {
        const query = historyQuery.trim();
        if (query === "") {
            searchResults = [];
            return;
        }
        request("conversation.list", { query: query }, (result, error) => {
            if (result && root.historyQuery.trim() === query)
                root.searchResults = result.conversations || [];
        });
    }

    onHistoryQueryChanged: searchDelay.restart()

    Timer {
        id: searchDelay
        interval: 180
        onTriggered: root.search()
    }

    function deleteConversation(id) {
        const row = conversations.find(entry => entry.id === id) ?? null;
        request("conversation.delete", { id: id }, (result, error) => {
            if (error) {
                root.notice = error.message;
                return;
            }
            root.deletedConversation = row;
            if (root.continuing === id) {
                root.continuing = "";
                root.thread = null;
            }
            root.discardExtras(id);
            if (root.turn && root.turn.conversation === id)
                root.closeReply();
        });
    }

    function undoDelete() {
        const row = deletedConversation;
        if (!row)
            return;
        deletedConversation = null;
        request("conversation.restore", { id: row.id }, (result, error) => {
            if (error)
                root.notice = error.message;
        });
    }

    // Every conversation goes, from this computer's history; the agents
    // keep their own session files.
    function clearHistory() {
        confirmingClear = false;
        request("conversation.clear", {}, (result, error) => {
            if (error) {
                root.notice = error.message;
                return;
            }
            root.deletedConversation = null;
            root.continuing = "";
            root.thread = null;
            for (const key of Object.keys(root.parkedExtras)) {
                if (key !== "")
                    root.discardExtras(key);
            }
            root.closeReply();
        });
    }

    function copyConversation() {
        if (!thread)
            return;
        Quickshell.clipboardText = AssistantHelpers.conversationText(thread);
        notice = I18n.tr("Copied.");
    }

    // ---- Super+I: tap to type, hold to talk ------------------------------------
    function shortcutPressed() {
        if (!available)
            return;
        if (listening) {
            stopListening(true);
            return;
        }
        shortcutHolding = true;
        holdTimer.restart();
    }

    function shortcutReleased() {
        if (holdTimer.running) {
            holdTimer.stop();
            shortcutHolding = false;
            toggleComposer();
            return;
        }
        if (shortcutHolding && listening && !voiceLatched)
            stopListening(true);
        shortcutHolding = false;
    }

    Timer {
        id: holdTimer
        interval: AssistantHelpers.HOLD_MS
        onTriggered: {
            if (root.voiceAvailable && !root.busy) {
                root.openComposer(false);
                root.startListening(false);
            } else {
                root.shortcutHolding = false;
                root.toggleComposer();
            }
        }
    }

    // ---- asking ----------------------------------------------------------------
    // `aside`: asked in the working box, alongside the question at work. It
    // shows no chips, so it carries none: what is attached stays with the
    // draft it was added to.
    function send(text, aside) {
        const prompt = String(text === undefined ? draft : text).trim();
        // Sending empties the field it came from: the draft, unless the words
        // came from elsewhere (asked alongside, Ask Whiz).
        startTurn(prompt, { aside: aside === true,
            fromDraft: !aside && (text === undefined || prompt === draft.trim()) });
    }

    // Asks `prompt`. `how.fromDraft`: it is the draft's words; `how.aside`:
    // as for send; `how.again`: Try again's question, with what it was
    // first asked with ({ agent, model, effort, fast }) and without chips
    // or a screenshot (the service deleted the first ones);
    // `how.standalone`: a question of its own from elsewhere (Ask Whiz, the
    // system check), in a new conversation, which carries nothing the new
    // question's draft holds: the person never saw it go.
    // An aside or a standalone question leaves the conversation in view and
    // its draft as they are.
    function startTurn(prompt, how) {
        stir();
        const aside = how.aside === true;
        const again = how.again || null;
        const standalone = how.standalone === true;
        const fromDraft = how.fromDraft === true && !standalone;
        // What is attached goes only with the draft's own question.
        const carries = !aside && !again && !standalone;
        if (prompt === "" || (busy && queue !== null && sideBusy))
            return;
        if (!connected) {
            notice = I18n.tr("The assistant service is not running.");
            return;
        }
        const agentId = again ? again.agent || askAgent : askAgent;
        const ready = !!(agents[agentId] && agents[agentId].available && agents[agentId].auth === "ready");
        if (!ready) {
            if (aside) {
                returnAside(prompt, []);
                refreshAuth();
                return;
            }
            // It waits in the field behind the sign-in prompt. A standalone
            // one (ask(), the system check) takes the field only when it is
            // empty or holds the last such question: typed words, chips and a
            // screenshot are the person's own, for another question.
            if (standalone && draftHolds(draftKey) && (draft !== setupQuestion
                    || attachments.some(item => item.kind !== "window") || screenAttached))
                notice = I18n.tr("Sign in first, then ask again.");
            else if (!again) {
                draft = prompt;
                setupQuestion = standalone ? prompt : "";
            }
            openComposer(true);
            refreshAuth();
            return;
        }
        // A paste that may still be a picture for this question: it is asked
        // with it, or without it, once that is known (pasteSettled).
        if (carries && imagePaste.running && imagePaste.owner === draftKey && !imagePaste.announced) {
            heldSend = { prompt: prompt, how: how, owner: draftKey };
            return;
        }
        heldSend = null;
        // An image still being copied, or one that could not be, never goes.
        if (carries && !attachmentsReady) {
            if (!fromDraft)
                draft = prompt;
            notice = attachmentsPending ? I18n.tr("Wait a moment: an image is still being attached.")
                : I18n.tr("Remove the image that could not be attached, then send.");
            return;
        }
        stopSpeaking();
        const context = { output: screenName, speak: Settings.assistantSpeak, language: I18n.language };
        if (prompt === systemCheckQuestion)
            context.purpose = "system-check";
        // A question of its own (alongside, up next, or from elsewhere)
        // starts a new conversation; the one in view stays in view.
        const continued = aside || standalone ? "" : continuing;
        // A standalone question takes the focused window's chip afresh, as a
        // new question's draft does (Settings.assistantWindowContext).
        const fresh = standalone && Settings.assistantWindowContext ? windowChip() : null;
        const sent = carries ? attachments : aside ? asideAttachments : fresh !== null ? [fresh] : [];
        const shot = carries && screenAttached ? screenPath : "";
        const shotOutput = screenOutput;
        const asked = again ? { agent: agentId, model: again.model || "", effort: again.effort || "",
            fast: typeof again.fast === "boolean" ? again.fast : null } : { agent: askAgent, model: askModel, effort: askEffort, fast: askFast };
        const params = {
            text: prompt,
            agent: asked.agent,
            model: asked.model,
            effort: asked.effort,
            fast: asked.fast,
            conversation: continued,
            screenshot: shot,
            // Each image says whether it is a screenshot Whiz took of the
            // desktop; a pasted or dropped picture is the person's own.
            attachments: sent.map(item => Object.assign({ kind: item.kind, label: item.label, path: item.path || "",
                text: item.text || "" }, item.kind === "image" ? { screenshot: item.screenshot === true } : {})),
            context: context
        };
        if (aside)
            asideAttachments = [];
        // The service owns the screenshot and images from here and deletes them.
        if (carries) {
            screenAttached = false;
            screenPath = "";
            attachments = [];
        }
        // Asking anything ends the moment's suggestion.
        situationDismissedAt = Date.now();
        if (fromDraft)
            draft = "";
        notice = "";
        composing = false;
        focusRequested = false;
        replyOpen = false;
        workingOpen = false;
        unread = false;
        closeHistory();
        if (!aside && !standalone && present && Settings.assistantTuck === "")
            magicEvent("send");
        else if (standalone && Settings.assistantTuck === "")
            magicEvent("receive");
        const wasBusy = busy;
        request("turn.start", params, (result, error) => {
            if (error) {
                root.notice = error.code === -32001
                    ? I18n.tr("Whiz is still working on another question.")
                    : error.message || I18n.tr("The assistant could not start.");
                // A conversation deleted meanwhile: the question starts a new one.
                const gone = error.code === -32002;
                if (gone && root.continuing === continued) {
                    root.continuing = "";
                    root.thread = null;
                }
                if (aside) {
                    root.returnAside(prompt, sent);
                    return;
                }
                // The words, chips and screenshot go back to the draft they
                // came from, whichever is in view now: refused, the service
                // took none of them. Typed words, or a screenshot taken there
                // meanwhile, are not replaced.
                const owner = gone ? "" : continued;
                // Its conversation gone, a new question's draft that holds
                // something else meanwhile keeps its own: the words come back
                // only to an empty field, and the images and screenshot this
                // one carried go, rather than join a question they weren't for.
                const lost = gone && root.draftHolds("");
                // One the service turned down itself (gone, or not its own)
                // goes: sent again, it would only be refused again.
                const badShot = error.code === -32602 && /screenshot/i.test(error.message || "");
                if (shot !== "" && (badShot || lost))
                    Quickshell.execDetached(["rm", "-f", "--", shot]);
                else if (shot !== "")
                    root.giveScreenBack(owner, shot, shotOutput);
                if (lost) {
                    for (const item of sent) {
                        if (item.kind === "image" && item.path)
                            Quickshell.execDetached(["rm", "-f", "--", item.path]);
                    }
                } else if (carries && sent.length > 0) {
                    const back = AssistantTurnViews.returnAttachments(root.attachmentsOf(owner), sent,
                        AssistantHelpers.MAX_ATTACHMENTS);
                    for (const item of back.dropped) {
                        if (item.kind === "image" && item.path)
                            Quickshell.execDetached(["rm", "-f", "--", item.path]);
                    }
                    root.setAttachmentsOf(owner, back.attachments);
                }
                if (!again && !lost && root.draftOf(owner).trim() === "")
                    root.setDraftFor(owner, prompt);
                if (lost)
                    root.notice = I18n.tr("That conversation was deleted. Ask the question again in a new one.");
                // The working box stays while Whiz works on another question
                // in the conversation in view.
                if (!root.busy || (root.continuing !== "" && root.continuing !== root.busyConversation))
                    root.composing = true;
                if (error.code === -32004)
                    root.refreshAuth();
                return;
            }
            if (result.queued) {
                root.queue = result.queued;
                root.notice = I18n.tr("Up next: Whiz asks this once he is free.");
                return;
            }
            if (result.turn)
                root.askedWithByTurn = AssistantTurnViews.noteAsked(root.askedWithByTurn, result.turn.id, asked);
            if (result.turn && result.turn.lane === "side") {
                root.adoptSide(result.turn);
                return;
            }
            // The box reopened by a hover continues this conversation.
            root.continuing = result.turn ? result.turn.conversation || "" : "";
            root.thread = null;
            root.adopt(result.turn);
            if (wasBusy)
                root.composing = false;
        });
    }

    function stop() {
        if (busy)
            request("turn.stop", {});
    }

    function stopSide() {
        if (sideBusy)
            request("turn.stop", { lane: "side" });
    }

    // ---- the queue -------------------------------------------------------------------
    function removeQueued() {
        request("queue.remove", {}, (result, error) => {
            if (!error)
                root.queue = null;
        });
    }

    // Stops the current question, so the waiting one starts now.
    function runQueuedNow() {
        request("queue.run", {}, (result, error) => {
            if (error)
                root.notice = error.message;
        });
    }

    // Asks the assistant to check this computer, from the welcome guide or
    // the box's first suggestion. Without a signed-in agent the question
    // waits in the box while setup is shown, like any other.
    // It goes on its own: what the new question's draft holds stays there.
    function checkSystem() {
        if (!available || busy)
            return;
        bringOut();
        startNew();
        startTurn(systemCheckQuestion, { standalone: true });
    }

    // `cybexos-runtime ipc assistant ask` and the launcher's Ask Whiz: a
    // question of its own, in a new conversation, without the chips or
    // screenshot a draft holds.
    function ask(text) {
        if (!available)
            return;
        if (!busy)
            startNew();
        openComposer(false);
        startTurn(String(text === undefined ? "" : text).trim(), { standalone: true });
    }

    function respond(approvalId, decision) {
        request("approval.respond", { id: approvalId, decision: decision });
    }

    function undo() {
        if (!turn)
            return;
        const ids = (turn.changes || []).filter(change => change.undoable).map(change => change.id);
        if (ids.length > 0)
            undoChanges(ids);
    }

    // Words a changed setting's value can be, in the person's language, and
    // the button that takes a change back: one wording for the reply's list
    // of changes (AssistantChanges.qml) and Settings → Assistant.
    function changeValueWord(text) {
        switch (text) {
        case "On": return I18n.tr("On");
        case "Off": return I18n.tr("Off");
        case "default": return I18n.tr("Default");
        case "none": return I18n.tr("None");
        case "empty": return I18n.tr("Empty");
        default: return text;
        }
    }

    function undoVerb(row) {
        switch (row.action) {
        case "delete": return I18n.tr("Delete");
        case "remove": return I18n.tr("Remove");
        default: return I18n.tr("Undo");
        }
    }

    // Undoes changes from the log (the reply's rows, Settings → Assistant).
    function undoChanges(ids, done) {
        request("change.undo", { ids: ids }, (result, error) => {
            if (error) {
                root.notice = error.message;
                if (done)
                    done(false);
                return;
            }
            const skipped = result.skipped || [];
            root.notice = skipped.length === 0 ? I18n.tr("Undone.")
                : skipped.length === 1 && (result.restored || []).length === 0 ? skipped[0].reason
                : I18n.format("Undid %1; %2 were left as they are.", [(result.restored || []).length,
                    skipped.length]);
            if (done)
                done(true);
        });
    }

    // The log for Settings → Assistant → Changes.
    function loadChanges(callback) {
        request("change.list", {}, (result, error) => callback(error ? null : result.changes || []));
    }

    // ---- routines ---------------------------------------------------------------------
    function createRoutine(fields, callback) {
        request("routine.create", fields, (result, error) => {
            if (error)
                root.notice = error.message;
            if (callback)
                callback(error ? null : result.routine, error);
        });
    }

    function updateRoutine(id, fields, callback) {
        request("routine.update", Object.assign({ id: id }, fields), (result, error) => {
            if (error)
                root.notice = error.message;
            if (callback)
                callback(error ? null : result.routine, error);
        });
    }

    function deleteRoutine(id) {
        request("routine.delete", { id: id });
    }

    function runRoutine(id) {
        request("routine.run", { id: id }, (result, error) => {
            if (error)
                root.notice = error.message;
            else if (result.waiting)
                root.notice = I18n.tr("Whiz runs it as soon as he is free.");
        });
    }

    // Settings → Assistant, scrolled to its routines.
    function showRoutines() {
        Settings.showPanel("assistant", screenName);
        Settings.highlightKey = "";
        Settings.highlightKey = "assistant-routines";
    }

    // "Mondays at 09:00", "Every day at 08:00", "After each kept update".
    function routineLabel(routine) {
        const schedule = routine && routine.schedule ? routine.schedule : {};
        const days = [I18n.tr("Mondays"), I18n.tr("Tuesdays"), I18n.tr("Wednesdays"), I18n.tr("Thursdays"),
            I18n.tr("Fridays"), I18n.tr("Saturdays"), I18n.tr("Sundays")];
        switch (schedule.kind) {
        case "daily": return I18n.format("Every day at %1", [schedule.time]);
        case "weekly": return I18n.format("%1 at %2", [days[schedule.weekday || 0], schedule.time]);
        case "monthly": return I18n.format("Day %1 of each month at %2", [schedule.day, schedule.time]);
        default: return I18n.tr("After each kept update");
        }
    }

    // Continues the same Claude Code or Codex session in Kitty, for work that
    // outgrows a box under a character: the conversation given, else the
    // answer's.
    function handoff(id) {
        const conversation = id || (turn ? turn.conversation || "" : "");
        request("conversation.handoff", { id: conversation }, (result, error) => {
            if (error || !result || !(Array.isArray(result.argv) || result.argv instanceof Array)) {
                root.notice = error ? error.message : I18n.tr("Nothing to continue yet.");
                return;
            }
            AppEnvironment.run(["cybexos-apps", "terminal", "--app-id=cybexos-agent",
                "--dir=" + (result.cwd || root.home), "--"].concat(result.argv));
        });
    }

    // The reply's answer, or another one of the conversation on screen.
    function copyReply(answer) {
        Quickshell.clipboardText = AssistantHelpers.copyText(answer || turn);
        notice = I18n.tr("Copied.");
    }

    function addWidget(pluginId) {
        Quickshell.execDetached(["cybex", "plugin", "enable", pluginId]);
        if (addedWidgets.indexOf(pluginId) === -1)
            addedWidgets = addedWidgets.concat([pluginId]);
        notice = I18n.tr("Added to the bar.");
    }

    // `agentId` is the failed answer's agent when it is not the reply's (an
    // answer in the conversation on screen).
    function fix(kind, agentId) {
        const failedAgent = agentId || (turn ? turn.agent : agent);
        const action = AssistantHelpers.errorAction(kind, failedAgent);
        if (!action)
            return;
        if (action.auth) {
            // The failed question's conversation continues once signed in:
            // the reply's, unless a conversation is already on screen.
            if (!composing && turn && turn.conversation)
                continueConversation(turn.conversation);
            openComposer(true);
            signIn(failedAgent);
        } else if (action.command)
            AppEnvironment.run(["cybexos-apps", "terminal", "--hold", "--"].concat(action.command));
        else if (action.unit)
            Quickshell.execDetached(["systemctl", "--user", "start", action.unit]);
        else if (action.page)
            Settings.showPanel(action.page, screenName);
    }

    // Sign-in stays with the agent. The service only supplies its fixed login
    // command and checks its status; no credential is sent through this socket.
    // Both agents' commands open the browser and wait for it on localhost, so
    // the command runs in the background, without a terminal.
    // Returns whether the sign-in was asked for.
    function signIn(agentId) {
        if (!connected || authChecking || busy || signInProcess.running)
            return false;
        Settings.set("assistantAgent", agentId);
        request("auth.login", { agent: agentId }, (result, error) => {
            if (error || !result || !(Array.isArray(result.argv) || result.argv instanceof Array)) {
                root.notice = error ? error.message : I18n.tr("Sign-in could not start.");
                return;
            }
            if (signInProcess.running)
                return;
            root.signingIn = agentId;
            root.focusRequested = false;
            signInProcess.agent = agentId;
            signInProcess.workingDirectory = result.cwd;
            signInProcess.command = ["sh", "-c", "exec \"$@\" </dev/null >/dev/null 2>&1", "sh"].concat(result.argv);
            signInProcess.running = true;
            authPoll.restart();
            authDeadline.restart();
        });
        return true;
    }

    // Stops a sign-in still waiting for the browser.
    function cancelSignIn() {
        authPoll.stop();
        authDeadline.stop();
        signingIn = "";
        signInProcess.running = false;
    }

    function refreshAuth() {
        if (!connected || authChecking)
            return;
        authChecking = true;
        request("auth.status", {}, (result, error) => {
            root.authChecking = false;
            if (result)
                root.adoptAgents(result.agents || {});
            else if (error)
                root.notice = error.message;
        });
    }

    function adoptAgents(next) {
        agents = next;
        if (signingIn !== "" && next[signingIn] && next[signingIn].auth === "ready") {
            signingIn = "";
            authPoll.stop();
            authDeadline.stop();
            signInProcess.running = false;
            notice = I18n.tr("Signed in. Your question is ready to send.");
        }
    }

    Timer {
        id: authPoll
        interval: 3000
        repeat: true
        onTriggered: root.refreshAuth()
    }

    Timer {
        id: authDeadline
        interval: 300000
        onTriggered: root.cancelSignIn()
    }

    // The agent's login command. Its output can name the account, so it is
    // discarded rather than read or logged. It exits once the browser has
    // signed in; the status check confirms it.
    Process {
        id: signInProcess
        property string agent: ""
        onExited: (code) => {
            if (root.signingIn !== agent)
                return;
            if (code === 0) {
                root.refreshAuth();
                return;
            }
            authPoll.stop();
            authDeadline.stop();
            root.signingIn = "";
            root.notice = I18n.tr("Sign-in did not finish. Try again.");
        }
    }

    // ---- voice -----------------------------------------------------------------
    function startListening(latched) {
        if (!askReady) {
            openComposer(true);
            refreshAuth();
            return;
        }
        if (!voiceAvailable || listening || transcribing || busy)
            return;
        listening = true;
        endedByDaemon = false;
        voiceLatched = latched === true;
        listenStartedAt = Date.now();
        notice = "";
        // Removing the previous transcript first is what makes the next read
        // this recording's words. The model and languages are dictation's,
        // in Voxtype's configuration (Dictation applies Settings there).
        Quickshell.execDetached(["sh", "-c",
            'mkdir -p -m 0700 "$1" && rm -f -- "$2" "$2.done" "$2.live" "$2.wav" && exec voxtype record start --file="$2"',
            "sh", scratchDir, transcriptPath]);
        Dictation.refresh();
        transcriptTimeout.stop();
    }

    function stopListening(sendWhenDone) {
        if (!listening)
            return;
        listening = false;
        voiceLatched = false;
        transcribing = true;
        sendAfterTranscript = sendWhenDone === true;
        Quickshell.execDetached(["voxtype", "record", "stop"]);
        Dictation.refresh();
        transcriptTimeout.restart();
        transcriptCheck.restart();
    }

    function cancelListening() {
        if (!listening && !transcribing)
            return;
        listening = false;
        transcribing = false;
        voiceLatched = false;
        transcriptTimeout.stop();
        Quickshell.execDetached(["voxtype", "record", "cancel"]);
    }

    function toggleMicrophone() {
        if (listening)
            stopListening(false);
        else
            startListening(true);
    }

    // Voxtype's state returns to idle once the transcript is on disk.
    Connections {
        target: Dictation

        function onStateChanged() {
            if (root.listening && Dictation.state === "transcribing") {
                // Voxtype ended the recording itself, at its length limit:
                // the words still arrive, for the person to send.
                root.listening = false;
                root.voiceLatched = false;
                root.transcribing = true;
                root.sendAfterTranscript = false;
                transcriptTimeout.restart();
            } else if (root.transcribing && Dictation.state === "idle") {
                transcript.reload();
            } else if (root.listening && Dictation.state === "idle"
                    && Date.now() - root.listenStartedAt > 1500) {
                // A live recording that Voxtype ended at its length limit goes
                // straight back to idle with its words on disk; a dropped one
                // (a device error, or Voxtype restarting) leaves none.
                root.listening = false;
                root.voiceLatched = false;
                root.transcribing = true;
                root.sendAfterTranscript = false;
                root.endedByDaemon = true;
                transcript.reload();
            }
        }
    }

    // A release that came before Voxtype had started recording leaves its
    // state idle throughout, so no change announces the end.
    Timer {
        id: transcriptCheck
        interval: 1500
        onTriggered: {
            if (root.transcribing && Dictation.state === "idle")
                transcript.reload();
        }
    }

    FileView {
        id: transcript
        path: root.transcriptPath
        printErrors: false
        onLoaded: root.transcribed(text().trim())
        onLoadFailed: root.transcribed("")
    }

    function transcribed(words) {
        if (!transcribing)
            return;
        transcribing = false;
        transcriptTimeout.stop();
        Quickshell.execDetached(["rm", "-f", "--", transcriptPath, transcriptPath + ".wav"]);
        const dropped = endedByDaemon;
        endedByDaemon = false;
        if (words === "") {
            notice = dropped ? I18n.tr("The microphone stopped. Try again.") : I18n.tr("Nothing was heard.");
            return;
        }
        draft = draft.trim() === "" ? words : draft.trim() + " " + words;
        if (sendAfterTranscript)
            send();
        else
            openComposer(true);
    }

    Timer {
        id: transcriptTimeout
        interval: 45000
        onTriggered: {
            if (root.transcribing) {
                root.transcribing = false;
                root.notice = I18n.tr("Transcription took too long.");
            }
        }
    }

    // ---- screen context ----------------------------------------------------------
    // One screenshot of the display the character is on, taken with the
    // character hidden; it travels with the next question only.
    function attachScreen() {
        if (!Settings.assistantScreenContext || capturing || screenName === "" || !askReady)
            return;
        capturing = true;
        capture.owner = draftKey;
        captureDelay.restart();
    }

    function askAboutScreen(question) {
        if (screenAttached) {
            send(question);
            return;
        }
        pendingScreenQuestion = question;
        attachScreen();
        // No capture started (screen context off, no output, not ready): a
        // later screenshot must not send this question by itself.
        if (!capturing)
            pendingScreenQuestion = "";
    }

    function detachScreen() {
        if (screenPath !== "")
            Quickshell.execDetached(["rm", "-f", "--", screenPath]);
        screenAttached = false;
        screenPath = "";
    }

    function toggleScreen() {
        if (screenAttached)
            detachScreen();
        else
            attachScreen();
    }

    // Long enough for the compositor to present a frame without the
    // character before grim reads the output.
    Timer {
        id: captureDelay
        interval: 160
        onTriggered: {
            const path = root.scratchDir + "/screen-" + Date.now() + ".png";
            capture.path = path;
            capture.output = root.screenName;
            capture.command = ["sh", "-c", 'mkdir -p -m 0700 "$1" && exec grim -o "$2" -l 6 "$3"',
                "sh", root.scratchDir, root.screenName, path];
            capture.running = true;
            captureTimeout.restart();
        }
    }

    // The character stays hidden while capturing, so a capture that hangs
    // must not hide it for good.
    Timer {
        id: captureTimeout
        interval: 8000
        onTriggered: {
            if (!root.capturing)
                return;
            capture.running = false;
            root.capturing = false;
            root.pendingScreenQuestion = "";
            root.notice = I18n.tr("The screen could not be captured.");
        }
    }

    Process {
        id: capture
        property string path: ""
        property string output: ""
        // The draft the screenshot is for, which may leave the view meanwhile.
        property string owner: ""
        onExited: (code) => {
            captureTimeout.stop();
            if (!root.capturing)
                return;
            root.capturing = false;
            if (code === 0 && capture.owner !== root.draftKey) {
                // Taken for a draft no longer in view: it waits there, with
                // the question it was for, unless that draft has words.
                const extras = AssistantTurnViews.extrasFor(root.parkedExtras, capture.owner);
                if (extras.screenPath !== "" && extras.screenPath !== capture.path)
                    Quickshell.execDetached(["rm", "-f", "--", extras.screenPath]);
                extras.screenPath = capture.path;
                extras.screenOutput = capture.output;
                root.parkedExtras = AssistantTurnViews.parkExtras(root.parkedExtras, capture.owner, extras);
                if (root.pendingScreenQuestion !== ""
                        && AssistantTurnViews.draftFor(root.drafts, capture.owner).trim() === "")
                    root.setDraftFor(capture.owner, root.pendingScreenQuestion);
            } else if (code === 0) {
                if (root.screenPath !== "" && root.screenPath !== capture.path)
                    Quickshell.execDetached(["rm", "-f", "--", root.screenPath]);
                root.screenPath = capture.path;
                root.screenOutput = capture.output;
                root.screenAttached = true;
                if (root.pendingScreenQuestion !== "")
                    root.send(root.pendingScreenQuestion);
            } else {
                root.notice = I18n.tr("The screen could not be captured.");
            }
            root.pendingScreenQuestion = "";
        }
    }

    // ---- speech --------------------------------------------------------------
    // The reply's answer, or another one of the conversation on screen.
    function speak(answer) {
        const said = answer || turn;
        if (!said || !said.text || !connected)
            return;
        request("speech.say", { text: said.text, language: I18n.language }, (result, error) => {
            if (error || !result) {
                root.notice = error ? error.message : "";
                return;
            }
            root.speechId = result.id;
            root.speechIndex = 0;
            root.speechCount = (result.sentences || []).length;
            root.speaking = root.speechCount > 0;
        });
    }

    function stopSpeaking() {
        if (!speaking)
            return;
        speaking = false;
        request("speech.stop", {});
    }

    // ---- attachments ------------------------------------------------------------------
    // A chip for the draft in view, or for draft `key`; its id, or "" when
    // the question carries as much as it can already.
    function attach(item, key) {
        const owner = key === undefined ? draftKey : key;
        const present = attachmentsOf(owner);
        const others = item.kind === "window" || item.kind === "selection"
            ? present.filter(entry => entry.kind !== item.kind) : present.slice();
        if (others.length >= AssistantHelpers.MAX_ATTACHMENTS) {
            notice = I18n.tr("That is as much as one question can carry.");
            if (item.kind === "image" && item.path)
                Quickshell.execDetached(["rm", "-f", "--", item.path]);
            return "";
        }
        attachmentSerial++;
        const id = "a" + attachmentSerial;
        setAttachmentsOf(owner, others.concat([Object.assign({ id: id, detail: "", status: "" }, item)]));
        return id;
    }

    function removeAttachment(id) {
        const item = attachments.find(entry => entry.id === id);
        if (item && item.kind === "image" && item.path)
            Quickshell.execDetached(["rm", "-f", "--", item.path]);
        attachments = attachments.filter(entry => entry.id !== id);
    }

    function clearAttachments() {
        for (const item of attachments) {
            if (item.kind === "image" && item.path)
                Quickshell.execDetached(["rm", "-f", "--", item.path]);
        }
        attachments = [];
    }

    // The focused window's app and title, as Whiz's box opens over it. The box
    // is a layer, not a window, so the focus is still the person's window.
    function attachWindow() {
        const chip = windowChip();
        if (chip !== null)
            attach(chip);
    }

    // That window's chip, or null without a titled window.
    function windowChip() {
        const window = Hyprland.activeToplevel;
        if (!window || (window.title || "") === "")
            return null;
        const ipc = window.lastIpcObject || {};
        const app = String(ipc.class || "").replace(/^.*\./, "");
        const label = (app !== "" ? app.charAt(0).toUpperCase() + app.slice(1) + " · " : "") + window.title;
        return { kind: "window", label: label.length > 160 ? label.slice(0, 159) + "…" : label };
    }

    // Super+Shift+I: the box, with the selected text attached.
    function askAboutSelection() {
        if (!available)
            return;
        selectionReader.running = false;
        selectionReader.running = true;
    }

    Process {
        id: selectionReader
        command: ["sh", "-c", "wl-paste --primary --no-newline 2>/dev/null | head -c 262144"]
        stdout: StdioCollector {
            id: selectionText
            onStreamFinished: {
                const text = selectionText.text;
                root.openFresh(true);
                if (text.trim() === "") {
                    root.notice = I18n.tr("Nothing is selected.");
                    return;
                }
                const lines = AssistantHelpers.lineCount(text);
                root.attach({ kind: "selection", label: I18n.tr("Selected text"), text: text,
                    detail: lines === 1 ? I18n.tr("1 line") : I18n.format("%1 lines", [lines]) });
            }
        }
    }

    // Files dropped on Whiz or the box. Images travel as pictures, copied to
    // the scratch folder the service empties; anything else as text, which
    // the service reads and refuses when it is not.
    function attachUrls(urls) {
        const paths = (urls || []).map(url => AssistantHelpers.localPath(url.toString ? url.toString() : url))
            .filter(path => path !== "");
        if (paths.length === 0)
            return;
        // A file dropped on the open reply joins that conversation. Dropped
        // on him while he works, it waits with the draft of the conversation
        // at work, for the next question there, whatever is in view; the
        // working box shows no chips and a question asked in it carries none
        // (send).
        const working = busy && !composing && !replyOpen && !historyOpen;
        if (replyOpen && !composing && !historyOpen)
            followReply();
        if (!composing && !busy && !replyOpen)
            openFresh(true);
        // (A routine's run answers in its own conversation, not shown: the
        // draft in view keeps the drop then.)
        const owner = working && busyConversation !== "" && !turn.routine ? busyConversation : draftKey;
        const copies = [];
        // Each chip by the file it was made from, for its size.
        const chips = [];
        for (const path of paths) {
            const name = path.split("/").pop();
            let id = "";
            if (AssistantHelpers.isImagePath(path)) {
                attachmentSerial++;
                const copy = scratchDir + "/drop-" + Date.now() + "-" + attachmentSerial + "."
                    + name.split(".").pop().toLowerCase();
                // Its chip shows at once, copying; it is ready once the copy is.
                id = attach({ kind: "image", label: name, path: copy, status: "pending" }, owner);
                if (id !== "")
                    copies.push({ from: path, to: copy });
            } else {
                id = attach({ kind: "file", label: name, path: path }, owner);
            }
            if (id !== "")
                chips.push({ id: id, path: path });
        }
        if (copies.length > 0) {
            imageCopies = imageCopies.concat([copies]);
            copyNextImages();
        }
        // Only for what it took: a question that carries all it can says so
        // itself (attach).
        if (working && owner === busyConversation && chips.length === paths.length)
            notice = I18n.tr("Attached to your next question in this conversation.");
        if (chips.length === 0)
            return;
        if (Settings.assistantTuck === "")
            magicEvent("drop");
        fileSizes.owner = owner;
        fileSizes.chips = chips;
        fileSizes.running = false;
        fileSizes.running = true;
    }

    Process {
        id: fileSizes
        // The draft the drop went to, which may have left the view meanwhile,
        // and its chips: their sizes go there and nowhere else.
        property string owner: ""
        property var chips: []
        command: ["stat", "--printf=%s\t%n\n", "--"].concat(chips.map(chip => chip.path))
        stdout: SplitParser {
            onRead: line => {
                const tab = line.indexOf("\t");
                if (tab < 0)
                    return;
                const size = parseInt(line.slice(0, tab), 10);
                const path = line.slice(tab + 1);
                const ids = fileSizes.chips.filter(chip => chip.path === path).map(chip => chip.id);
                if (ids.length === 0)
                    return;
                root.setAttachmentsOf(fileSizes.owner, root.attachmentsOf(fileSizes.owner).map(item =>
                    ids.indexOf(item.id) !== -1 ? Object.assign({}, item, { detail: AssistantHelpers.sizeLabel(size) })
                        : item));
            }
        }
    }

    // The next drop's images, copied into the scratch folder one by one.
    function copyNextImages() {
        if (imageCopy.running || imageCopies.length === 0)
            return;
        imageCopy.batch = imageCopies[0];
        imageCopies = imageCopies.slice(1);
        imageCopy.running = true;
    }

    // A copy that finished: its chip is ready, or says it failed, in the
    // draft it was added to, in view or not. A chip removed meanwhile leaves
    // the copy behind, which goes too.
    function imageCopied(copy, ok) {
        const owner = imageOwner(copy);
        const list = owner === null ? [] : attachmentsOf(owner);
        const item = list.find(entry => entry.kind === "image" && entry.path === copy);
        if (!item || item.status !== "pending") {
            if (ok)
                Quickshell.execDetached(["rm", "-f", "--", copy]);
            return;
        }
        setAttachmentsOf(owner, list.map(entry => entry !== item ? entry
            : Object.assign({}, entry, { status: ok ? "" : "failed" })));
    }

    Process {
        id: imageCopy
        property var batch: []
        command: ["sh", "-c", 'mkdir -p -m 0700 "$1" || exit 1; shift; '
            + 'while [ "$#" -ge 2 ]; do if cp -- "$1" "$2" 2>/dev/null; then echo "ok $2"; '
            + 'else rm -f -- "$2"; echo "failed $2"; fi; shift 2; done', "sh", root.scratchDir]
            .concat([].concat.apply([], batch.map(copy => [copy.from, copy.to])))
        stdout: SplitParser {
            onRead: line => {
                const space = line.indexOf(" ");
                if (space > 0)
                    root.imageCopied(line.slice(space + 1), line.slice(0, space) === "ok");
            }
        }
        onExited: {
            // Whatever the copy did not report on (no scratch folder) failed,
            // once its last lines are read: the exit can come before them.
            const done = batch;
            batch = [];
            Qt.callLater(() => {
                for (const copy of done)
                    root.imageCopied(copy.to, false);
                root.copyNextImages();
            });
        }
    }

    // A pasted image (Ctrl+V with a picture on the clipboard). As soon as
    // the clipboard turns out to hold a picture, its chip says "Attaching…"
    // as a dropped one's does, and Send waits until the picture is there or
    // could not be (attachmentsPending). Plain text leaves Send as it is; a
    // question sent before the clipboard answered waits for it (heldSend).
    // One paste at a time.
    function pasteImage() {
        if (imagePaste.running)
            return;
        attachmentSerial++;
        imagePaste.target = scratchDir + "/paste-" + Date.now() + "-" + attachmentSerial + ".png";
        imagePaste.owner = draftKey;
        imagePaste.announced = false;
        imagePaste.running = true;
    }

    // The paste knows whether it is a picture: a question held for it goes,
    // with the picture's chip (and so waits for it: startTurn) or without,
    // if it is still the draft in view and its words are still there.
    function pasteSettled() {
        const held = heldSend;
        heldSend = null;
        if (!held || held.owner !== draftKey || (held.how.fromDraft && draft.trim() !== held.prompt))
            return;
        startTurn(held.prompt, held.how);
    }

    Process {
        id: imagePaste
        property string target: ""
        // The draft the paste is for, which may leave the view meanwhile.
        property string owner: ""
        // The clipboard holds a picture, and its chip is there.
        property bool announced: false
        command: ["sh", "-c", 'wl-paste --list-types 2>/dev/null | grep -qx "image/png" || exit 3; echo image; '
            + 'if mkdir -p -m 0700 "$1" && wl-paste --no-newline --type image/png > "$2"; then echo pasted; '
            + 'else rm -f -- "$2"; exit 1; fi', "sh", root.scratchDir, target]
        stdout: SplitParser {
            onRead: line => {
                if (line.trim() === "image") {
                    root.attach({ kind: "image", label: I18n.tr("Pasted image"), path: imagePaste.target,
                        status: "pending" }, imagePaste.owner);
                    imagePaste.announced = true;
                    root.pasteSettled();
                } else if (line.trim() === "pasted") {
                    root.imageCopied(imagePaste.target, true);
                }
            }
        }
        onExited: {
            // A picture that did not arrive says so, once the last lines are read.
            const target = imagePaste.target;
            Qt.callLater(() => {
                root.imageCopied(target, false);
                root.pasteSettled();
            });
        }
    }

    // "Ask Whiz" from a notification, Software Update or the system check:
    // the box opens with what that place knows attached and the question
    // typed, ready to send or change. Nothing is sent yet.
    // It is a new question, as New question opens one, never the last
    // conversation, and it keeps every unsent draft: other conversations'
    // stay with them, and words already in a new one's field stay above it.
    // While he works it lands in the working box's own field, which is the
    // one in view; when that cannot take it, it waits in a new conversation.
    function askWith(question, item) {
        if (!available)
            return;
        bringOut();
        untuck();
        // While he works the question lands in the working box: it opens.
        workingOpen = true;
        if (busy && canAskAside) {
            closeComposer();
            closeHistory();
            if (item && !AssistantTurnViews.holdsSame(asideAttachments, item))
                asideAttachments = asideAttachments.concat([Object.assign({ id: "a" + (++attachmentSerial),
                    detail: "", status: "" }, item)]).slice(-AssistantHelpers.MAX_ATTACHMENTS);
            asideDraft = AssistantTurnViews.withQuestion(asideDraft, question);
            focusRequested = true;
            focusComposer();
            return;
        }
        startNew();
        if (item && !AssistantTurnViews.holdsSame(attachments, item))
            attach(item);
        draft = AssistantTurnViews.withQuestion(draft, question);
        if (busy) {
            notice = I18n.tr("Your question waits in a new conversation until Whiz is free.");
            return;
        }
        openComposer(true);
        focusComposer();
    }

    // A question asked alongside that could not go: its words back to the
    // working box's field when it is empty, and its chips back first.
    function returnAside(prompt, chips) {
        if (asideDraft.trim() === "")
            asideDraft = prompt;
        const others = asideAttachments.filter(item => !AssistantTurnViews.holdsSame(chips, item));
        asideAttachments = chips.concat(others).slice(0, AssistantHelpers.MAX_ATTACHMENTS);
    }

    function removeAsideAttachment(id) {
        asideAttachments = asideAttachments.filter(entry => entry.id !== id);
    }

    // Asked nothing with them before the work ended: the working box's words
    // and chips become a new conversation's draft, after any words there.
    onBusyChanged: {
        if (busy || (asideDraft.trim() === "" && asideAttachments.length === 0))
            return;
        const words = asideDraft;
        const extras = asideAttachments;
        asideDraft = "";
        asideAttachments = [];
        setDraftFor("", AssistantTurnViews.withQuestion(draftOf(""), words));
        for (const item of extras) {
            if (!AssistantTurnViews.holdsSame(attachmentsOf(""), item))
                attach({ kind: item.kind, label: item.label, text: item.text || "", path: item.path || "" }, "");
        }
    }

    // Whether Ask Whiz may be offered: the service can take a question now.
    readonly property bool canAsk: available && connected && !GameMode.active

    // ---- the suggestion that fits the moment --------------------------------------------
    function noticeWarning(entry, critical) {
        if (!entry || !AssistantHelpers.looksLikeFailure(entry.summary, entry.body, critical))
            return;
        const summary = String(entry.displaySummary || entry.summary || "").replace(/\s+/g, " ").trim();
        if (summary === "" || AssistantHelpers.ownNotification(entry.appName))
            return;
        const now = Date.now();
        warnings = warnings.filter(item => now - item.at < AssistantHelpers.SITUATION_MS).slice(-40)
            .concat([{ key: (entry.sourceKey || entry.appName || "") + "|" + summary, summary: summary, at: now }]);
    }

    function useSituation() {
        situationDismissedAt = Date.now();
    }

    Connections {
        target: Updates

        function onDeploymentChanged() {
            const state = Updates.deployment.state;
            if (state === "failed" && (!root.updateFailedAt || root.updateFailedAt.transaction
                    !== (Updates.deployment.transaction || "")))
                root.updateFailedAt = { at: Date.now(), version: Updates.projectVersion || "",
                    transaction: Updates.deployment.transaction || "" };
        }

        function onKeptChanged() {
            const kept = Updates.kept;
            if (kept && kept.version && (!root.keptRelease || root.keptRelease.version !== kept.version))
                root.keptRelease = { at: Date.now(), version: kept.version };
        }
    }

    // Arrivals since the last look, including a repeat folded into an
    // earlier entry (its lastArrived moves on).
    property double notificationsSeenAt: Date.now()

    Connections {
        target: Notifs

        function onEntriesChanged() {
            let latest = root.notificationsSeenAt;
            for (const entry of Notifs.entries) {
                const arrived = entry.lastArrived || entry.arrived || 0;
                if (arrived <= root.notificationsSeenAt)
                    continue;
                latest = Math.max(latest, arrived);
                root.noticeWarning(entry, entry.urgency === NotificationUrgency.Critical);
            }
            root.notificationsSeenAt = latest;
        }
    }

    // The update that failed, for Ask Whiz: what Software Update knows of it.
    function updateFailureText() {
        const deployment = Updates.deployment || {};
        return [I18n.format("State: %1", [deployment.state || ""]),
            deployment.phase ? I18n.format("Phase: %1", [deployment.phase]) : "",
            deployment.transaction ? "Transaction: " + deployment.transaction + " (cybex update log "
                + deployment.transaction + ")" : "",
            Updates.error].filter(line => line !== "").join("\n");
    }

    function askAboutUpdate() {
        askWith(I18n.tr("Why did this update fail?"), { kind: "text",
            label: Updates.projectVersion !== "" ? I18n.format("Update · %1", [Updates.projectVersion])
                : I18n.tr("Software Update"),
            detail: I18n.tr("failed"), text: updateFailureText() });
    }

    // ---- tucked behind an edge -------------------------------------------------------
    function tuckTo(side) {
        if (Settings.assistantTuck !== side)
            Settings.set("assistantTuck", side);
        closeBox();
    }

    // Back out from behind the edge, standing just inside it.
    function untuck() {
        const side = Settings.assistantTuck;
        if (side === "")
            return;
        Settings.set("assistantTuck", "");
        if (screen)
            moveTo(screen.name, side === "left" ? AssistantHelpers.EDGE * 2
                : screen.width - characterSize - AssistantHelpers.EDGE * 2, Settings.assistantY);
    }

    // ---- what resting the pointer on him shows ---------------------------------------
    readonly property var status: {
        if (!connected)
            return { title: I18n.tr("Asleep"), detail: I18n.tr("The assistant service is not running") };
        if (waiting)
            return { title: I18n.tr("Waiting for you"), detail: approvals.length > 0 ? approvals[0].title || "" : "" };
        if (busy)
            return { title: I18n.tr("Working"), detail: turn ? turn.prompt || "" : "" };
        if (attentionConversation !== "") {
            const row = conversations.find(entry => entry.id === attentionConversation);
            return { title: I18n.tr("A routine found something"), detail: row ? row.title : "" };
        }
        if (unread && hasReply)
            return { title: I18n.tr("Reply ready"), detail: turn ? turn.prompt || "" : "" };
        return { title: I18n.tr("Ask me anything"), detail: "" };
    }

    // ---- desktop tools ---------------------------------------------------------------
    function runDesktopTool(params) {
        const id = params.id;
        let answered = false;
        const reply = (ok, result, error) => {
            if (answered)
                return;
            answered = true;
            request("desktop.respond", { id: id, ok: ok, result: result ?? null, error: error || "" });
        };
        AssistantTools.handle(String(params.tool || ""), params.arguments || {},
            result => reply(true, result, ""), message => reply(false, null, String(message)));
    }

    // ---- service ---------------------------------------------------------------
    property int nextId: 1
    property var pending: ({})

    function request(method, params, callback) {
        if (!socket.connected) {
            if (callback)
                callback(null, { code: -32000, message: I18n.tr("The assistant service is not running.") });
            return;
        }
        const id = nextId++;
        if (callback)
            pending[id] = { callback: callback, at: Date.now() };
        socket.write(JSON.stringify({ jsonrpc: "2.0", id: id, method: method, params: params || {} }) + "\n");
        socket.flush();
    }

    function receive(line) {
        let message;
        try {
            message = JSON.parse(line);
        } catch (e) {
            console.warn("assistant: unreadable message from the service");
            return;
        }
        if (message.id !== undefined && message.method === undefined) {
            const entry = pending[message.id];
            delete pending[message.id];
            if (entry)
                entry.callback(message.result ?? null, message.error ?? null);
            return;
        }
        const params = message.params || {};
        switch (message.method) {
        case "agents.updated":
            adoptAgents(params.agents || {});
            break;
        case "turn.updated":
            if (params.lane === "side")
                adoptSide(params.turn);
            else
                adopt(params.turn);
            break;
        case "queue.updated":
            queue = params.queue || null;
            break;
        case "changes.updated":
            changesRevision++;
            break;
        case "routines.updated":
            routines = params.routines || [];
            break;
        case "routine.finished":
            routineFinished(params);
            break;
        case "notice":
            notice = params.text || "";
            break;
        case "desktop.request":
            runDesktopTool(params);
            break;
        case "conversations.updated":
            adoptConversations(params.conversations || []);
            break;
        case "turn.delta":
            queueDelta(params.id, params.text || "");
            break;
        case "speech.progress":
            if (params.id === speechId)
                speechIndex = params.index;
            break;
        case "speech.done":
            if (params.id === speechId)
                speaking = false;
            break;
        }
    }

    // Whether the box would be in view on the screen the person is using:
    // he is on screen (out, on the workspace shown, no full-screen window or
    // game over him) and not tucked behind an edge.
    function boxInView() {
        return present && Settings.assistantTuck === ""
            && (!Screens.focused || !screen || Screens.focused.name === screen.name);
    }

    // ---- streamed words --------------------------------------------------------------
    // The service sends the answer a few words at a time, often a hundred
    // times a second. Each one used to replace `turn`, and every binding on
    // it across the shell ran again for each. They are gathered here instead
    // and added once a frame. A snapshot of the turn (turn.updated, or a
    // request's answer) already holds every word sent before it, so the
    // gathered words of that turn are dropped as it is adopted: the finished
    // answer lands at once, whole.
    property var deltaQueue: []
    readonly property int deltaFlushMs: 32
    // Bumped whenever streamed words reach the active turn (working-pill stream swell).
    property int streamSerial: 0

    function queueDelta(id, text) {
        if (text === "")
            return;
        const last = deltaQueue.length > 0 ? deltaQueue[deltaQueue.length - 1] : null;
        if (last && last.id === id)
            last.text += text;
        else
            deltaQueue.push({ id: id, text: text });
        if (!deltaFlush.running)
            deltaFlush.start();
    }

    function dropDeltas(id) {
        if (deltaQueue.length > 0)
            deltaQueue = deltaQueue.filter(entry => entry.id !== id);
    }

    function flushDeltas() {
        deltaFlush.stop();
        const queued = deltaQueue;
        if (queued.length === 0)
            return;
        deltaQueue = [];
        let nextTurn = turn;
        let nextSide = side;
        for (const entry of queued) {
            if (nextTurn && entry.id === nextTurn.id)
                nextTurn = Object.assign({}, nextTurn, { text: (nextTurn.text || "") + entry.text });
            else if (nextSide && entry.id === nextSide.id)
                nextSide = Object.assign({}, nextSide, { text: (nextSide.text || "") + entry.text });
        }
        if (nextTurn !== turn) {
            turn = nextTurn;
            streamSerial++;
        }
        if (nextSide !== side)
            side = nextSide;
    }

    Timer {
        id: deltaFlush
        interval: root.deltaFlushMs
        onTriggered: root.flushDeltas()
    }

    // Takes the service's snapshot of the current turn, and reacts to the
    // moment it finishes.
    function adopt(next) {
        if (next)
            dropDeltas(next.id);
        const previous = turn;
        turn = next || null;
        if (!next || !previous || previous.id !== next.id)
            addedWidgets = [];
        if (!next)
            return;
        const wasActive = previous !== null && previous.id === next.id && AssistantHelpers.active(previous);
        if (next.status === "waiting" && !(previous && previous.id === next.id && previous.status === "waiting")) {
            if (AssistantHelpers.notifies(Settings.assistantNotify, "waiting", boxInView(), 0))
                notifyTurn(next, "waiting");
            // A question nobody can see waits forever; bring the character
            // out. On another workspace he stays there: the notification and
            // the bar's clock say he waits.
            untuck();
            if (!Settings.assistantShown)
                show(Screens.focused ? Screens.focused.name : "", true);
            if (present && Settings.assistantTuck === "")
                magicEvent("approval");
        }
        if (!wasActive || !AssistantHelpers.finished(next))
            return;
        // Its transcript now has the answer.
        if (next.conversation === continuing)
            thread = null;
        if (next.status === "stopped") {
            // The stopped question back in its field, unless words were typed
            // there meanwhile (Try again leaves the field as it was).
            if (draftOf(next.conversation || "").trim() === "")
                setDraftFor(next.conversation || "", next.prompt || "");
            notice = next.undo && next.undo.length > 0
                ? I18n.tr("Stopped. Undo reverts what it had changed.")
                : I18n.tr("Stopped. Nothing was changed.");
            replyOpen = (next.undo && next.undo.length > 0) || (next.text || "") !== "";
            composing = !replyOpen;
            return;
        }
        if (!next.routine && AssistantHelpers.notifies(Settings.assistantNotify, "finished", boxInView(),
                (next.finishedAt || 0) - (next.startedAt || 0)))
            notifyTurn(next, "finished");
        // A routine's run reports through routine.finished instead.
        if (next.routine) {
            replyOpen = false;
            return;
        }
        // Not on screen (hidden, on another workspace, under a full-screen
        // window) or tucked behind an edge, he gets the dot instead: the reply
        // opens when he is back in view (openUnseenReply) or clicked.
        unread = !present || Settings.assistantTuck !== "";
        replyOpen = !unread;
        workingOpen = false;
        if (next.status === "completed") {
            celebrating = true;
            celebrateTimer.restart();
            if (!unread)
                magicEvent("reply");
            if (Settings.assistantSpeak && !unread)
                speak();
        }
    }

    Timer {
        id: celebrateTimer
        interval: 2400
        onTriggered: root.celebrating = false
    }

    // The side lane's question: shown in the working box under the main one.
    function adoptSide(next) {
        if (next)
            dropDeltas(next.id);
        const previous = side;
        side = next || null;
        // An answer alongside is ready while he still works: the working box
        // opens to show it.
        if (next && busy && previous && previous.id === next.id && AssistantHelpers.active(previous)
                && AssistantHelpers.finished(next))
            workingOpen = true;
    }

    function dismissSide() {
        if (side && !sideBusy)
            side = null;
    }

    // ---- notifications (docs/assistant.md) ----------------------------------------------
    // Whiz's notification poses, wherever this base installs Cybex OS's shared files.
    readonly property string posesDir: OsBase.shareDir + "/wiz/notify/"

    function notifyTurn(snapshot, moment) {
        const actions = [];
        if (moment === "finished") {
            for (const plugin of snapshot.plugins || [])
                actions.push("--action=add:" + plugin.id + "=" + I18n.tr("Add to bar"));
            if (snapshot.staged)
                actions.push("--action=review=" + I18n.tr("Review change…"));
        }
        actions.push("--action=open=" + I18n.tr("Open"));
        const failed = snapshot.status === "failed";
        const title = moment === "waiting" ? I18n.tr("Whiz needs your answer")
            : failed ? I18n.format("Whiz could not finish: %1", [snapshot.prompt || ""])
            : I18n.format("Done: %1", [snapshot.prompt || ""]);
        const card = (snapshot.approvals || [])[0];
        const body = moment === "waiting" ? (card ? card.title || "" : I18n.tr("A question is waiting for you."))
            : failed ? snapshot.error || "" : String(snapshot.text || "").replace(/\s+/g, " ").slice(0, 160);
        const pose = moment === "waiting" ? "needs-input" : failed ? "sorry" : "finished";
        turnNotice.conversation = snapshot.conversation || "";
        turnNotice.running = false;
        turnNotice.command = ["notify-send", "--app-name=" + AssistantHelpers.NOTIFY_APP_NAME, "--icon=" + posesDir + pose + ".png",
            "--urgency=" + (moment === "waiting" ? "critical" : "normal")].concat(actions, [title, body]);
        turnNotice.running = true;
    }

    Process {
        id: turnNotice
        property string conversation: ""
        stdout: SplitParser {
            onRead: line => root.noticeAction(line.trim(), turnNotice.conversation)
        }
    }

    Process {
        id: routineNotice
        property string conversation: ""
        stdout: SplitParser {
            onRead: line => root.noticeAction(line.trim(), routineNotice.conversation)
        }
    }

    function noticeAction(action, conversation) {
        if (action === "open") {
            if (turn && turn.conversation === conversation && (busy || (hasReply && unread))) {
                show(Screens.focused ? Screens.focused.name : "");
                untuck();
                if (busy)
                    workingOpen = true;
                else {
                    unread = false;
                    replyOpen = true;
                    if (turn && turn.status === "completed")
                        magicEvent("reply");
                }
            } else if (conversation !== "") {
                if (attentionConversation === conversation)
                    attentionConversation = "";
                show(Screens.focused ? Screens.focused.name : "");
                openConversation(conversation);
            }
        } else if (action.indexOf("add:") === 0) {
            addWidget(action.slice(4));
        } else if (action === "review") {
            reviewStagedChange();
        }
    }

    function routineFinished(params) {
        const conversation = params.conversation || "";
        if (params.attention && conversation !== "")
            attentionConversation = conversation;
        if (!params.notify || Settings.assistantNotify === "never")
            return;
        const routine = params.routine || {};
        routineNotice.conversation = conversation;
        routineNotice.running = false;
        routineNotice.command = ["notify-send", "--app-name=" + AssistantHelpers.NOTIFY_APP_NAME,
            "--icon=" + posesDir + (params.attention ? "needs-input" : "finished") + ".png",
            "--action=open=" + I18n.tr("Open"),
            params.attention ? I18n.format("%1: something needs you", [routine.title || I18n.tr("Routine")])
                : I18n.format("%1: all is well", [routine.title || I18n.tr("Routine")]),
            params.summary || ""];
        routineNotice.running = true;
    }

    function adoptConversations(rows) {
        conversations = rows;
        if (historyQuery.trim() !== "")
            searchDelay.restart();
        // Gone from the history (deleted or cleared elsewhere, or pruned).
        if (continuing !== "" && !rows.some(row => row.id === continuing) && !(busy && continuing === busyConversation)) {
            continuing = "";
            thread = null;
        } else if (continuing !== "" && composing)
            loadThread();
        // What the drafts of those conversations carried goes with them; the
        // ones at work stay, listed or not yet.
        const kept = [draftKey, turn ? turn.conversation || "" : "", side ? side.conversation || "" : ""];
        for (const key of Object.keys(parkedExtras)) {
            if (key !== "" && kept.indexOf(key) === -1 && !rows.some(row => row.id === key))
                discardExtras(key);
        }
    }

    function hello() {
        request("hello", { client: "quickshell", protocol: 1 }, (result, error) => {
            if (error || !result) {
                console.warn("assistant: hello failed:", error ? error.message : "no result");
                return;
            }
            root.helloed = true;
            root.adoptAgents(result.agents || {});
            root.speechAvailable = !!(result.speech && result.speech.available);
            root.adoptConversations(result.conversations || []);
            // A reconnect adopts the service's view of the turn; nothing is
            // replayed, and words gathered before it are in it already.
            root.deltaQueue = [];
            root.side = result.side || null;
            root.queue = result.queue || null;
            root.routines = result.routines || [];
            const previous = root.turn;
            root.turn = result.turn || null;
            if (!root.turn || !previous || previous.id !== root.turn.id)
                root.addedWidgets = [];
            if (root.turn && AssistantHelpers.finished(root.turn)
                    && (!previous || previous.id !== root.turn.id))
                root.replyOpen = false;
        });
    }

    // Opening or closing the box, and typing in it, is using him. The reply
    // on screen answers in its own conversation: its field is that one's
    // draft, whatever was in view before (an aside, History).
    onReplyOpenChanged: {
        stir();
        if (replyOpen && !composing && !historyOpen)
            followReply();
    }
    onHistoryOpenChanged: stir()
    onDraftChanged: stir()

    // Recheck on opening: the person may have signed in or out in a terminal.
    onComposingChanged: {
        stir();
        if (composing && connected)
            refreshAuth();
        if (composing && continuing !== "" && thread === null)
            loadThread();
    }

    Socket {
        id: socket
        path: root.socketPath
        parser: SplitParser {
            onRead: line => root.receive(line)
        }
        onConnectionStateChanged: {
            root.helloed = false;
            if (connected) {
                reconnect.interval = 1000;
                root.hello();
            } else {
                // Requests in flight will never be answered.
                const waiting = root.pending;
                root.pending = {};
                for (const id of Object.keys(waiting))
                    waiting[id].callback(null, { code: -32000,
                        message: I18n.tr("The assistant service is not running.") });
            }
        }
    }

    // Reconnects with a gentle backoff; the service may start after the shell
    // or restart under it.
    Timer {
        id: reconnect
        interval: 1000
        repeat: true
        running: root.available && !socket.connected
        triggeredOnStart: true
        onTriggered: {
            socket.connected = true;
            interval = Math.min(15000, interval * 2);
        }
    }

    // ---- the `cybex agent` default ----------------------------------------------
    FileView {
        path: (Quickshell.env("XDG_CONFIG_HOME") || (root.home + "/.config"))
            + "/cybexos/defaults/agent"
        printErrors: false
        watchChanges: true
        onFileChanged: reload()
        onLoaded: root.preferredAgent = text().trim()
        onLoadFailed: root.preferredAgent = ""
    }

    Binding {
        target: Dictation
        property: "assistantWatching"
        value: root.available
    }

    // The service applies "Keep conversations" whenever it lists them.
    Connections {
        target: Settings

        function onAssistantHistoryChanged() {
            if (root.connected)
                root.refreshConversations();
        }
    }

    // The elapsed time in the worker pill, and how long ago a listed
    // conversation was.
    property double now: Date.now()
    // The start of today: day headings follow it, so the lists under them
    // are rebuilt at midnight rather than with every tick of `now`.
    readonly property double today: AssistantHelpers.startOfDay(now, 0)
    Timer {
        interval: 1000
        repeat: true
        running: root.busy || root.listening || root.historyOpen || root.composing
        triggeredOnStart: true
        onTriggered: root.now = Date.now()
    }

    // A transient notice fades on its own.
    Timer {
        interval: 6000
        running: root.notice !== ""
        onTriggered: root.notice = ""
    }
}
