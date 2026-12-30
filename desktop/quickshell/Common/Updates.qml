pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "UpdatesHelpers.js" as Helpers

// Discovery, request outcomes and the reviewed deployment have separate lifetimes.
// Only the systemd worker owns an update; closing this client never interrupts it.
// Software owns the tab. Poll and restore it only while that tab is in view.
Singleton {
    id: root

    property bool appOpen: false
    property string sheet: ""
    property string logTransaction: ""
    // A replacement may be prepared in the background while someone is
    // reviewing. Never carry a decision across versions, states or tokens.
    readonly property string reviewIdentity: [deployment.state, deployment.transaction, deployment.reviewToken,
        (deployment.firmware || {}).needsShutdown, restartSuggested].join("/")
    onReviewIdentityChanged: {
        if (sheet && !["settings", "history", "log"].includes(sheet)) closeSheet();
    }
    function closeSheet() {
        sheet = "";
        logTransaction = "";
    }
    // The app's window belongs to this shell, and activating or restoring a
    // generation restarts the shell when NixOS restarts its changed user
    // unit. A marker keyed to the compositor session reopens the app in the
    // replacement shell, so an update's progress and result stay in view.
    // Closing the app clears it; a new login never reopens the app.
    readonly property string reopenPath: Startup.runtimeDir !== ""
        ? Startup.runtimeDir + "/cybexos-software-update-open" : ""
    property bool reopenLoaded: false

    property var sources: ({upstream: {state: "unknown"}, cybexos: {state: "unknown"}})
    property var deployment: ({state: "idle"})
    property bool sourcesLoaded: false
    property bool statusLoaded: false
    property string checkError: ""
    property bool checkQueued: false
    property bool checkQueuedExplicit: false
    property bool explicitCheck: false
    property string requestError: ""
    property string statusError: ""
    property var checkedAt: null
    property string installedIdentity: ""
    property var selectedSources: ["upstream", "cybexos"]
    property int requestEpoch: 0
    property int pollEpoch: 0
    property string requestAction: ""
    // Background preparation is requested once per discovered target, and a
    // trial boot is confirmed once per shell session; the units decide.
    property string preparedTarget: ""
    property bool confirmRequested: false
    // Heavy background work waits until the session has settled, unless
    // the person explicitly checks for updates.
    property bool preparationAllowed: false
    property string lastState: ""
    // The transaction the last status named ("none" without one, "" before the first).
    property string lastTransaction: ""
    property real lastUpdatedAt: 0
    // The running system's own component versions, for the up-to-date page.
    property var installedComponents: ({})
    // A kept Cybex OS release (UpdatesHelpers.keptRelease), or null. The app
    // shows it on the up-to-date page with its What's New.
    readonly property var kept: Helpers.keptRelease(deployment)
    // The release What's New shows, held while it is open: preparing the
    // next update replaces the worker's record, not the page being read.
    property var whatsNew: null
    // The kept release last announced, so each is announced once. Shell
    // state, as the guide's progress is: it follows the person, not the
    // machine. While it is unreadable nothing is announced, rather than the
    // same release on every start.
    readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/cybexos"
    readonly property string systemStateDir: Quickshell.env("CYBEXOS_STATE_DIR") || "/var/lib/cybexos"
    property bool statusRefreshQueued: false
    property string announced: ""
    property bool announcedLoaded: false

    // The installation's base (OsBase): NixOS updates its packages and Cybex
    // OS as two sources and switches to them live; Arch Linux updates both
    // from one mirror snapshot into a new root that starts at the next
    // restart, and can wait calmly on a canary or a package rebuild.
    readonly property string base: OsBase.base
    readonly property var osCapabilities: OsBase.capabilities
    readonly property bool separateSources: osCapabilities.separateUpdateSources !== false
    readonly property bool restartToInstall: osCapabilities.rebootRequiredForUpdates === true
    // Arch Linux's calm wait (UpdatesHelpers.repoHold), or null. A check made
    // after a preparation's snapshot hold that finds the channel open clears it.
    readonly property var repoHold: osCapabilities.supportsRepoRebuildHold === true
        ? Helpers.repoHold(deployment, sourcesLoaded ? sources : null) : null
    // A preparation a hold stopped (only Arch writes "held"). Its hold's
    // reason is no failure to show once the hold has cleared.
    readonly property bool heldPreparation: deployment.state === "held"
    readonly property string holdTitle: !repoHold ? ""
        : repoHold.kind === "rebuild" ? I18n.tr("Waiting for Cybex OS package rebuild")
        : I18n.tr("Updates paused while today's Arch snapshot is checked")
    readonly property bool available: statusLoaded && deployment.available !== false && sources.available !== false
    readonly property bool busy: checker.busy
    readonly property bool requestPending: requester.busy || allower.busy || Helpers.pending(deployment.request)
    readonly property bool runActive: Helpers.active(deployment.state) || requestPending
    // Packages NixOS hasn't built yet are no update to offer (nixosPending).
    readonly property bool hasUpdates: sourcesLoaded && !nixosPending && !repoHold
        && [sources.upstream, sources.cybexos, sources.apps || {}, sources.firmware || {}].some(source => source.state === "available")
    readonly property var waitingPackages: Helpers.waitingPackages(deployment)
    // Waiting for a Cybex OS release that supports the new Nixpkgs, or null.
    readonly property var incompatible: Helpers.incompatible(deployment)
    // This very update was installed before and the computer went back, or null.
    readonly property var wentBack: Helpers.wentBack(deployment)
    readonly property var personalBuilds: Helpers.personalBuilds(deployment)
    readonly property bool held: Helpers.held(deployment)
    readonly property string holdTarget: Helpers.holdTarget(deployment, sourcesLoaded ? sources : null)
    // Only newer NixOS packages, and NixOS hasn't built them all yet: up to
    // date until it has. Software Update says so in one quiet line.
    readonly property bool nixosPending: Helpers.quietHold(deployment, sourcesLoaded ? sources : null, holdTarget)
    // NixOS packages alone, not known to change anything here yet
    // (Helpers.unproven). Nothing outside this page points at them, unless
    // the person asked for them or preparing takes long, as on a metered
    // connection.
    readonly property string discovered: sourcesLoaded ? Helpers.targetKey(sources, installedIdentity) : ""
    property string pointedAt: ""
    readonly property bool unproven: sourcesLoaded && discovered !== pointedAt && Helpers.unproven(sources, automatic, deployment)
    readonly property bool offered: hasUpdates && !unproven
    readonly property bool working: runActive && !unproven
    readonly property bool showIndicator: !Helpers.firmwareRestart(deployment) && Helpers.indicator(offered, deployment.state, holdTarget)
    readonly property string selectedScope: sourcesLoaded ? Helpers.scope(sources, selectedSources) : ""
    readonly property var actions: Helpers.capabilities(deployment, runActive || !statusLoaded || statusError !== "", available, selectedScope)
    readonly property bool ready: deployment.state === "ready"
    // A Cybex OS release published after this update was prepared, or "".
    readonly property string newerRelease: sourcesLoaded ? Helpers.newerRelease(deployment, sources) : ""
    // Preparing again (for that release, or newer packages) did not finish;
    // the prepared update stays installable. Null otherwise.
    readonly property var replacement: Helpers.replacement(deployment, newerRelease)
    readonly property bool rebootRecommended: ["awaiting-boot", "awaiting-login"].includes(deployment.state) || Helpers.firmwareRestart(deployment)
    // Suggested, not required: an update that changed nothing the computer
    // starts with. Unlike rebootRecommended it blocks no other change.
    readonly property bool restartSuggested: Helpers.restartSuggested(deployment)
    readonly property string rebootRecommendation: deployment.state === "awaiting-login"
        ? I18n.tr("Confirm this boot after signing in. No further restart is needed.")
        : rebootRecommended ? (restartToInstall && !Helpers.firmwareRestart(deployment)
            ? I18n.tr("Restart to finish installing the update.")
            : I18n.tr("Restart when ready to finish this update.")) : ""
    readonly property string runPhaseLabel: deployment.phase || ""
    // The closed Island follows the same deployment as the Updates page.
    // Only downloads with a known total and firmware have a percentage.
    readonly property string islandStatus: {
        if (page === "preparing" && !unproven) {
            const work = Helpers.preparation(deployment);
            return work.fraction >= 0 ? I18n.format("Downloading · %1%", [Math.round(work.fraction * 100)])
                : I18n.tr(work.label);
        }
        if (page === "installing") {
            const fraction = Helpers.firmwareProgress(deployment);
            return fraction >= 0 ? I18n.tr("Installing…") + " " + Math.round(fraction * 100) + "%"
                : I18n.tr("Installing…");
        }
        if (page === "restart")
            return (deployment.firmware || {}).needsShutdown ? I18n.tr("Shutdown required") : I18n.tr("Restart required");
        if (working)
            return I18n.tr("Updating");
        // Scheduled discovery leaves the date alone.
        return busy && (explicitCheck || checkQueuedExplicit) ? I18n.tr("Checking for updates…") : "";
    }
    readonly property var automatic: deployment.automatic || ({prepare: false, apps: false, confirm: false})
    readonly property bool choosingAutomatic: chooser.busy
    // The Cybex OS release channel this machine follows ("stable" or
    // "beta"; "" when it declares none), another machine policy.
    readonly property string channel: Helpers.channel(deployment)
    readonly property bool choosingChannel: channelChooser.busy
    // How often NixOS packages update ("daily", "weekly" or "release"; ""
    // where that isn't a choice), a machine policy too.
    readonly property string packages: Helpers.packages(deployment)
    // This request's refusal, or the latest worker request's durable failure.
    // A failed preparation over a prepared update is the review's to show.
    readonly property string requestFailure: requestError
        || ((deployment.request || {}).state === "failed" && !Helpers.replacementRequest(deployment)
            && !(held && deployment.request.action === "stage"
                && deployment.request.id === deployment.requestId)
            && !((repoHold || heldPreparation) && deployment.request.action === "stage") ? deployment.request.error || "" : "")
    readonly property string page: Helpers.page({statusLoaded: statusLoaded, statusError: statusError,
        sourcesLoaded: sourcesLoaded, hasUpdates: hasUpdates, error: error, state: deployment.state,
        request: deployment.request, requestAction: requestAction, automatic: automatic,
        waitingForPackages: held, quietHold: nixosPending, holdTarget: holdTarget, repoHold: repoHold,
        firmwareRestart: Helpers.firmwareRestart(deployment)})
    readonly property string problem: Helpers.problem({statusLoaded: statusLoaded, state: deployment.state})
    readonly property var review: Helpers.summary(deployment)
    // Packages a newer release pins come only with it (Helpers.scope).
    readonly property bool upstreamOnlyAvailable: separateSources && deployment.state === "failed" && deployment.scope === "both"
        && sourcesLoaded && Helpers.scope(sources, ["upstream"]) === "upstream"
        && sourcesLoaded && sources.upstream.state === "available"
    readonly property string error: [...new Set([requestError, statusError, checkError,
        Helpers.replacementRequest(deployment) || nixosPending || repoHold || heldPreparation ? "" : (deployment.request || {}).error || "",
        nixosPending || repoHold || heldPreparation ? "" : deployment.error || "",
        sources.error || "", sources.upstream.error || "", sources.cybexos.error || "",
        (sources.apps || {}).state === "unreachable" ? (sources.apps.error || "") : "",
        (sources.firmware || {}).error || "", (deployment.firmware || {}).error || ""].filter(value => value))].join("\n\n")
    // An "ahead" source names its channel's older newest release, never an update.
    readonly property string projectVersion: ready ? deployment.availableVersion || ""
        : sources.cybexos.state !== "ahead" ? sources.cybexos.available || "" : ""
    readonly property string scopeLabel: Helpers.scopeLabel(ready || runActive || rebootRecommended ? deployment.scope : selectedScope, base)
    readonly property bool overviewVisible: Helpers.overviewVisible(offered, overviewDeployment, error)
    readonly property var overviewDeployment: unproven ? {} : nixosPending ? { request: deployment.request } : deployment
    readonly property string summary: deployment.available === false ? deployment.phase || "System updates are available after installation."
        : requester.busy ? "Waiting for authorisation…"
        : Helpers.active(deployment.state) ? runPhaseLabel
        : Helpers.pending(deployment.request) ? "Starting the system update request…"
        : ready ? (deployment.changeKind === "update" ? "Ready to update" : "System change ready for review")
        : rebootRecommended ? rebootRecommendation
        : deployment.state === "recovery-failed" ? "Recovery needs attention"
        : deployment.state === "stale" ? "The configuration changed. Prepare again."
        : page === "held" ? holdTitle
        : page === "waiting" ? (incompatible ? "Waiting for a Cybex OS update" : "Waiting for NixOS packages")
        : nixosPending ? "Your system is up to date"
        : ["failed", "interrupted"].includes(deployment.state) ? "The update did not finish"
        : hasUpdates ? "System updates available"
        : busy ? "Checking for system updates…"
        : error ? "Some update sources could not be checked"
        : !sourcesLoaded ? "System updates have not been checked"
        : "Your system is up to date"

    function show() {
        closeSheet();
        closeWhatsNew();
        const alreadyOpen = appOpen;
        Software.showUpdates();
        if (alreadyOpen) opened();
    }
    function close() { if (appOpen) Software.close(); }
    // The kept release's notes and important changes, in the app. Once its
    // record is gone the app opens on whatever it shows now.
    function showWhatsNew() {
        const release = kept;
        show();
        if (release) whatsNew = release;
    }
    function closeWhatsNew() { whatsNew = null; }
    onAppOpenChanged: {
        rememberOpen();
        if (appOpen) {
            componentsFile.reload();
            opened();
        } else {
            closeSheet();
            closeWhatsNew();
        }
    }
    function rememberOpen() {
        if (reopenLoaded) reopenFile.setText(appOpen ? Startup.sessionKey + "\n" : "");
    }
    function restoreOpen(text) {
        if (reopenLoaded) return;
        reopenLoaded = true;
        if (text.trim() === Startup.sessionKey && !appOpen) Qt.callLater(root.show);
        else rememberOpen();
    }
    function opened() {
        Software.checkFlathubUpdates(false);
        refreshStatus();
        if (!checkedAt || Date.now() - checkedAt.getTime() > 60000) check();
    }
    // A check someone asked for asks GitHub again; the desktop's own checks
    // reuse its answers from the last few hours, because every computer on
    // the same internet connection shares GitHub's 60 requests an hour.
    function check(explicit, queueIfBusy) {
        if (explicit === true) preparationAllowed = true;
        if (checker.busy) {
            if (explicit === true || queueIfBusy === true) {
                checkQueued = true;
                if (explicit === true) checkQueuedExplicit = true;
            }
            return;
        }
        checkError = "";
        explicitCheck = explicit === true;
        checker.run(["cybex", "update", "check", "--json"].concat(explicit === true ? [] : ["--cached"]));
    }
    function drainQueuedCheck() {
        if (!checkQueued) return false;
        const explicit = checkQueuedExplicit;
        checkQueued = false;
        checkQueuedExplicit = false;
        Qt.callLater(() => root.check(explicit));
        return true;
    }
    function refreshStatus() {
        if (poll.busy) return;
        pollEpoch = requestEpoch;
        poll.run(["cybex", "update", "status", "--json"]);
    }
    // Arch Linux installs its packages and Cybex OS together: no choice.
    function selectSource(name, selected) {
        if (runActive || !separateSources || !["upstream", "cybexos"].includes(name)) return;
        selectedSources = selected ? [...new Set(selectedSources.concat([name]))] : selectedSources.filter(value => value !== name);
    }
    function request(args) {
        if (runActive || !statusLoaded || statusError !== "") {
            requestError = I18n.tr("Another operation is pending, or its status is unavailable. Review the current status before retrying.");
            return;
        }
        requestError = "";
        requestAction = args[0];
        pointedAt = discovered;
        requester.run(["cybex", "update"].concat(args).concat(["--json"]));
    }
    function prepare() { if (actions.prepare) request(["stage", selectedScope]); }
    // Preparing alone would be refused again: an administrator allows the
    // update the computer went back from once more, then it is prepared.
    function allowAgain() {
        if (!wentBack || !actions.prepare || allower.busy) return;
        requestError = "";
        allower.run(["cybex", "update", "retry-failed", wentBack.id, "--json"]);
    }
    // A prepared update with different sources is replaced by a new preview.
    function restage() {
        if (!runActive && selectedScope !== "" && ["ready", "stale"].includes(deployment.state)
                && selectedScope !== deployment.scope) request(["stage", selectedScope]);
    }
    // Replace a prepared update with one that includes a newer Cybex OS
    // release, or try an attempt that did not finish again.
    function prepareAgain() {
        if (runActive) return;
        if (newerRelease !== "")
            request(["stage", Helpers.scope(sources, [...new Set(selectedSources.concat(["cybexos"]))])]);
        else if (replacement)
            request(["stage", replacement.scope]);
    }
    // NixOS packages alone, up to the installed release's pinned revision.
    function prepareUpstream() { if (upstreamOnlyAvailable && !runActive) request(["stage", "upstream"]); }
    // A calm wait's "Check again": a package rebuild is tried again by
    // preparing the update; a canary hold asks whether it has cleared. Once
    // that check finds the channel open, the held preparation's target may
    // be prepared again (maybePrepare), and Prepare is offered meanwhile.
    function retryHold() {
        if (repoHold && repoHold.kind === "rebuild" && actions.prepare) prepare();
        else {
            if (heldPreparation) preparedTarget = "";
            refreshStatus();
            check(true);
        }
    }
    function apply() { if (actions.apply) request(["apply", deployment.transaction, deployment.reviewToken]); }
    function discard() { if (actions.discard) request(["discard", deployment.transaction]); }
    function rollback() { if (actions.rollback) request(["rollback", deployment.transaction]); }
    function confirm() { if (actions.confirm) request(["confirm"]); }
    function openLog(transaction) {
        const id = transaction || deployment.transaction;
        if (!/^[0-9a-f]{32}$/.test(id || "")) return;
        if (!appOpen) show();
        logTransaction = id;
        sheet = "log";
    }
    function openRecoveryPoints() {
        if (!appOpen) show();
        sheet = "history";
    }
    // Machine policies, so changing one asks for administrator authorization.
    // Only `tools` (Claude Code and Codex) is this account's own choice.
    function setAutomatic(name, enabled) {
        if (chooser.busy || !["prepare", "apps", "tools", "confirm"].includes(name)) return;
        requestError = "";
        chooser.run(["cybex", "update", "automatic", name, enabled ? "on" : "off", "--json"]);
    }
    // Only Cybex OS releases follow the channel. The next check offers what
    // the chosen channel has; a beta release prepared for review goes stale
    // when the machine moves to stable.
    function setChannel(name) {
        if (channelChooser.busy || !["stable", "beta"].includes(name) || name === channel) return;
        requestError = "";
        channelChooser.run(["cybex", "update", "channel", name, "--json"]);
    }
    // The next check offers what the chosen schedule has.
    function setPackages(name) {
        if (channelChooser.busy || !["daily", "weekly", "release"].includes(name) || name === packages) return;
        requestError = "";
        channelChooser.run(["cybex", "update", "packages", name, "--json"]);
    }
    // The units validate state as root and take no input; a polkit rule lets
    // the signed-in administrator start them without a prompt.
    function startUnit(unit) {
        Quickshell.execDetached(["systemctl", "--no-ask-password", "start", "--no-block", unit]);
    }
    function maybePrepare() {
        if (!preparationAllowed || !statusLoaded || !sourcesLoaded || Helpers.firmwareRestart(deployment)
                || !Helpers.autoPrepare(hasUpdates, automatic, deployment.state, runActive,
                    held && deployment.changeKind === "update",
                    Helpers.preparedUpdate(deployment))) return;
        const target = Helpers.targetKey(sources, installedIdentity);
        if (target === preparedTarget) return;
        preparedTarget = target;
        startUnit("cybexos-update-auto.service");
    }
    function finished(previous, value) {
        if (previous === "firmware" && ["done", "failed"].includes(value.state)) {
            sourcesLoaded = false;
            check(false, true);
        }
        if (!["awaiting-login", "activating"].includes(previous) || value.state !== "done") return;
        // A new Cybex OS release is announced with its What's New instead.
        if (announcedLoaded && Helpers.announce(Helpers.keptRelease(value), announced)) return;
        Quickshell.execDetached(["notify-send", "--app-name=Software", "--icon=cybexos",
            value.changeKind === "update" ? I18n.tr("Update complete") : I18n.tr("System change complete"),
            (value.firmware || {}).error
                ? I18n.tr("The system update passed its checks. Some device firmware still needs attention.")
                : Helpers.restartSuggested(value)
                ? I18n.tr("Everything passed its checks. Restart when convenient so open apps use the new version.")
                : previous === "activating" ? I18n.tr("Everything passed its checks.")
                : I18n.tr("Everything passed its checks after the restart.")]);
    }
    // One toast per kept release, whose action opens What's New. An open app
    // already shows the release as kept, so it needs no toast.
    function maybeAnnounce() {
        if (!announcedLoaded || !statusLoaded || !Helpers.announce(kept, announced)) return;
        const release = kept;
        announced = release.version;
        stateDirectory.running = true;
        if (appOpen) return;
        announcement.running = false;
        announcement.command = ["notify-send", "--app-name=Software", "--icon=cybexos",
            "--action=default=" + I18n.tr("What's New"), "--action=whats-new=" + I18n.tr("What's New"),
            I18n.format("Cybex OS %1 is ready", [release.version]),
            (deployment.firmware || {}).error ? I18n.tr("See what's new. Some device firmware still needs attention.")
                : restartSuggested ? I18n.tr("See what's new. Restart when convenient so open apps use the new version.")
                : I18n.tr("See what's new.")];
        announcement.running = true;
    }
    function loadAnnounced(text) {
        if (announcedLoaded) return;
        try {
            const value = JSON.parse(text);
            announced = value && typeof value.announced === "string" ? value.announced : "";
        } catch (error) {
            announced = "";
        }
        announcedLoaded = true;
        maybeAnnounce();
    }

    JsonCommand {
        id: checker
        onCompleted: value => {
            // Discovery may finish after activation selected a different lock.
            // Never offer updates computed against the previous installation.
            if (root.installedIdentity && value.installedIdentity
                    && value.installedIdentity !== root.installedIdentity) {
                root.sourcesLoaded = false;
                root.checkQueued = false;
                root.checkQueuedExplicit = false;
                Qt.callLater(() => root.check());
                return;
            }
            if (root.drainQueuedCheck()) {
                root.sourcesLoaded = false;
                return;
            }
            if (!Helpers.validSources(value)) {
                root.checkError = "The update checker returned an invalid response. Retry checking for updates.";
                root.sourcesLoaded = false;
                root.sources = {upstream: {state: "unknown"}, cybexos: {state: "unknown"}};
                return;
            }
            root.sources = value;
            root.sourcesLoaded = true;
            root.checkError = "";
            root.checkedAt = new Date((value.checkedAt || Date.now() / 1000) * 1000);
            root.maybePrepare();
        }
        onFailed: message => {
            if (root.drainQueuedCheck()) return;
            root.checkError = message;
            root.sourcesLoaded = false;
            root.sources = {upstream: {state: "unknown"}, cybexos: {state: "unknown"}};
        }
    }
    JsonCommand {
        id: requester
        onCompleted: value => {
            if (value.accepted !== true || !/^[a-f0-9]{32}$/.test(value.requestId || "")) {
                root.requestError = "The update request was not accepted. Refresh its status and retry.";
                root.refreshStatus();
                return;
            }
            root.requestEpoch++;
            root.deployment = Object.assign({}, root.deployment,
                {request: {id: value.requestId, state: "queued", action: root.requestAction}});
            root.refreshStatus();
        }
        onFailed: message => { root.requestError = message; root.refreshStatus(); }
    }
    JsonCommand {
        id: poll
        onCompleted: value => {
            if (!Helpers.validDeployment(value)) {
                root.statusError = "The updater returned an invalid status. Retry checking its status.";
                return;
            }
            // A poll started before authorization may finish after acceptance.
            // Do not clear the new queued request using that older snapshot.
            if (root.pollEpoch !== root.requestEpoch) return;
            const previousState = root.lastState;
            const previousIdentity = root.installedIdentity;
            root.finished(previousState, value);
            root.lastState = value.state;
            root.deployment = value;
            root.statusLoaded = true;
            root.statusError = "";
            const identityChanged = Boolean(value.installedIdentity && value.installedIdentity !== previousIdentity);
            if (identityChanged)
                root.installedIdentity = value.installedIdentity;
            // A rollback restores the original identity. Refresh even if the
            // polls missed both the switch to the candidate and its restoration.
            const rolledBack = value.state === "rolled-back" && previousState !== value.state;
            const activationFinished = previousState === "activating" && value.state === "done";
            // A refused preparation can change what there is to offer: packages
            // that failed here are skipped, and the release's own come instead.
            // Compared with the old offer, the refusal would read as outdated.
            // So can packages that turned out to change nothing here, which may
            // be done between two polls: then only the time tells.
            const updatedAt = value.updatedAt || 0;
            const stageFinishedCurrent = (["discovering", "building", "validating"].includes(previousState)
                    && ["idle", "done", "failed"].includes(value.state))
                || (["idle", "done"].includes(value.state) && value.state === previousState && updatedAt > root.lastUpdatedAt)
                || (root.lastTransaction !== "" && value.state === "failed" && !!value.transaction
                    && value.transaction !== root.lastTransaction);
            root.lastTransaction = value.transaction || "none";
            root.lastUpdatedAt = updatedAt;
            const staleInitialSources = identityChanged && previousIdentity === ""
                && (!root.sourcesLoaded || (root.sources.installedIdentity && root.sources.installedIdentity !== value.installedIdentity));
            if ((identityChanged && previousIdentity !== "") || staleInitialSources || rolledBack || activationFinished || stageFinishedCurrent) {
                root.sourcesLoaded = false;
                root.check(false, rolledBack || activationFinished || stageFinishedCurrent);
            }
            root.maybePrepare();
            root.maybeAnnounce();
            if (root.statusRefreshQueued) {
                root.statusRefreshQueued = false;
                Qt.callLater(root.refreshStatus);
            }
        }
        onFailed: message => {
            root.statusError = message;
            if (root.statusRefreshQueued) {
                root.statusRefreshQueued = false;
                Qt.callLater(root.refreshStatus);
            }
        }
    }
    FileView {
        id: componentsFile
        path: "/etc/cybexos/components.json"
        printErrors: false
        onLoaded: {
            try {
                const value = JSON.parse(text());
                root.installedComponents = value && value.schema === 1 && value.components ? value.components : {};
            } catch (error) {
                root.installedComponents = {};
            }
        }
        onLoadFailed: root.installedComponents = {}
    }
    // Silent: the activation health check rejects a shell whose journal
    // shows file errors, and a missing marker is the normal case.
    FileView {
        id: reopenFile
        path: root.reopenPath
        printErrors: false
        atomicWrites: true
        blockWrites: true
        onLoaded: root.restoreOpen(text())
        onLoadFailed: root.restoreOpen("")
    }
    // Silent for the same reason: no record yet is the normal case. Any
    // other read failure leaves the announcement off.
    FileView {
        id: announcedFile
        path: root.stateDir + "/software-update.json"
        printErrors: false
        atomicWrites: true
        blockWrites: true
        onLoaded: root.loadAnnounced(text())
        onLoadFailed: error => {
            if (error === FileViewError.FileNotFound) root.loadAnnounced("");
        }
    }
    Process {
        id: stateDirectory
        command: ["mkdir", "-p", "--", root.stateDir]
        onExited: code => {
            if (code === 0) announcedFile.setText(JSON.stringify({schema: 1, announced: root.announced}) + "\n");
        }
    }
    // notify-send waits for the toast and prints the action chosen, or
    // nothing when it is dismissed.
    Process {
        id: announcement
        stdout: StdioCollector {
            onStreamFinished: {
                if (["default", "whats-new"].includes(text.trim())) root.showWhatsNew();
            }
        }
    }
    JsonCommand {
        id: chooser
        onCompleted: () => root.refreshStatus()
        onFailed: message => { root.requestError = message; root.refreshStatus(); }
    }
    JsonCommand {
        id: allower
        onCompleted: () => Qt.callLater(root.prepare)
        onFailed: message => { root.requestError = message; root.refreshStatus(); }
    }
    JsonCommand {
        id: channelChooser
        onCompleted: () => { root.refreshStatus(); root.check(); }
        onFailed: message => { root.requestError = message; root.refreshStatus(); }
    }
    Timer {
        interval: 600000
        running: true
        onTriggered: {
            root.preparationAllowed = true;
            root.maybePrepare();
        }
    }
    // Preparation starts within ten minutes of signing in and is rarely long.
    Timer {
        interval: 30 * 60000
        running: root.unproven
        onTriggered: root.pointedAt = root.discovered
    }
    // Health checks inspect the running shell, so give it time to settle.
    Timer {
        interval: 20000
        running: root.deployment.state === "awaiting-login" && root.automatic.confirm === true
            && !root.confirmRequested && !Helpers.pending(root.deployment.request)
        onTriggered: {
            root.confirmRequested = true;
            root.startUnit("cybexos-update-confirm.service");
        }
    }
    // Status rests while nobody is at the machine (Activity.qml), except while
    // work runs or the login confirmation above waits on it. Initial fetches
    // wait until the first frame has settled so login stays quiet.
    property bool startupFetched: false
    function runStartupFetch() {
        if (startupFetched) return;
        startupFetched = true;
        if (!statusLoaded) refreshStatus();
        if (!sourcesLoaded) check();
    }
    Connections {
        target: FirstFrame
        function onPassedChanged() {
            if (FirstFrame.passed) root.runStartupFetch();
        }
    }
    Component.onCompleted: {
        if (FirstFrame.passed) runStartupFetch();
    }
    // Watch the updater's public state files instead of polling every 30 s
    // while idle and closed. preload: false avoids reading or logging missing
    // files on a fresh machine.
    FileView {
        path: root.systemStateDir + "/status.json"
        watchChanges: true
        printErrors: false
        preload: false
        onFileChanged: statusWatchDebounce.restart()
    }
    FileView {
        path: root.systemStateDir + "/update-request.json"
        watchChanges: true
        printErrors: false
        preload: false
        onFileChanged: statusWatchDebounce.restart()
    }
    FileView {
        path: root.systemStateDir + "/update-automatic.json"
        watchChanges: true
        printErrors: false
        preload: false
        onFileChanged: statusWatchDebounce.restart()
    }
    FileView {
        path: root.systemStateDir + "/update-packages.json"
        watchChanges: true
        printErrors: false
        preload: false
        onFileChanged: statusWatchDebounce.restart()
    }
    FileView {
        path: root.systemStateDir + "/update-channel.json"
        watchChanges: true
        printErrors: false
        preload: false
        onFileChanged: statusWatchDebounce.restart()
    }
    Timer {
        id: statusWatchDebounce
        interval: 150
        onTriggered: {
            if (!root.startupFetched) return;
            if (poll.busy) root.statusRefreshQueued = true;
            else root.refreshStatus();
        }
    }
    readonly property int statusPollMs: Helpers.statusPollInterval(root.appOpen, root.runActive, root.deployment.state)
    Timer {
        interval: Math.max(1000, root.statusPollMs)
        repeat: true
        running: root.statusPollMs > 0
            && (!Activity.idle || root.runActive || root.deployment.state === "awaiting-login")
        onTriggered: root.refreshStatus()
    }
    Connections {
        target: Activity
        function onResumed() { root.refreshStatus(); }
    }
    Timer {
        interval: Math.max(10, Number((Settings.modOpts.updates || {}).pollMins) || 60) * 60000
        repeat: true; running: true; onTriggered: root.check()
    }
}
