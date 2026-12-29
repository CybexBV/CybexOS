import QtQuick
import "../Common"
import "../Common/SoftwareHelpers.js" as Helpers

// The one right action for a catalogue app wherever it appears: Add to
// queue, In queue (press again to take it out), Open (also when it was
// installed from Flathub instead), or why it can't be installed yet.
//
// One rule for the words: "Install" always starts installing now (the
// queue bar's "Install N apps", a Flathub app, "Install and use", and an
// app's own page while nothing else is queued), while "Add to queue" only
// joins the queue, because the queued apps install together as one checked
// system change (docs/software-and-defaults.md).
SoftwareButton {
    id: root

    property var app: null
    // An accent-filled Install, for the one main action of a surface.
    property bool prominent: false
    // On an app's own page: with the queue empty and nothing in flight,
    // Install adds this app and starts the queue's install at once, the
    // same call as the queue bar's "Install 1 app", so one app is one step
    // (2026-11-24 review). With other apps queued it joins them instead;
    // cards and lists always add.
    property bool direct: false

    readonly property string attribute: app && app.attribute ? app.attribute : ""
    readonly property string queuedAction: Software.queued(attribute)
    readonly property var verdict: attribute !== "" ? Software.checks[attribute] || null : null
    readonly property string flathubId: app ? Helpers.flathubOf(app) : ""
    readonly property bool archFlathub: OsBase.arch && !!app && !app.installed
        && (Helpers.archFlathub(app) || (verdict !== null && verdict.state === "unavailable" && verdict.reason === "flathub"))
        && Helpers.flathubId(flathubId)
    // The app as a Flathub search result describes it (flathub.py), so
    // Software.flathubMode judges it as Flathub's worker will: a proprietary
    // app while proprietary apps are turned off is "unfree" (the worker
    // refuses the install), and one Flathub has no build of for this
    // computer is unsupported. The catalogue knows the licence; this
    // computer's Flathub status knows whether proprietary apps are allowed.
    // Software's own queue marker (unavailable "flathub") is not Flathub's.
    readonly property var flathubEntry: archFlathub ? ({ id: flathubId, name: app.name || "", free: app.free !== false,
        supported: app.supported !== false && app.unavailable !== "unsupported",
        unavailable: app.unavailable === "unfree" || (app.free === false && Software.flathub.proprietary !== true)
            ? "unfree" : "" }) : null
    // Flathub turned off or unreachable ("off"), proprietary apps turned off
    // ("unfree") or no build for this computer ("unsupported"): Unavailable,
    // never an action that does nothing.
    readonly property string flathubState: flathubEntry ? Software.flathubMode(flathubEntry) : "none"
    readonly property string flathubMode: ["off", "unfree", "unsupported", "unavailable"].includes(flathubState)
        ? "unavailable" : flathubState
    // flowChange names apps by attribute, live and after a shell restart
    // (Helpers.changed), also when the Arch package differs.
    readonly property bool inFlight: attribute !== "" && !app.installed && !archFlathub
        && ["checking", "authorizing", "preparing", "ready", "installing"].includes(Software.phase)
        && Software.flowChange.installs.includes(attribute)
    // The shipped catalogue shown before the machine's (Software.previewed)
    // doesn't know what is installed: no action until it does.
    readonly property string mode: !app || Software.previewed ? "none"
        : archFlathub ? flathubMode
        : inFlight ? (Software.phase === "ready" ? "ready" : "installing")
        : app.installed || Software.viaFlathub(app) ? "open"
        : queuedAction === "install" ? "added"
        : app.unavailable ? "unavailable"
        : verdict && verdict.state === "compiles" ? "compiles"
        : "install"

    // Pressing it installs now (installsNow) or adds the app to the queue.
    readonly property bool adds: !archFlathub && mode === "install"
    // Software.install() would refuse a blocked or busy flow; then the app
    // joins the queue and the queue bar says why it waits.
    readonly property bool installsNow: archFlathub ? mode === "install"
        : direct && mode === "install" && Software.loaded
        && Software.queue.length === 0 && Software.phase === "idle" && Software.blockReason === ""

    visible: mode !== "none"
    text: mode === "open" ? I18n.tr("Open")
        : mode === "added" ? I18n.tr("In queue")
        : mode === "installing" ? I18n.tr("Installing…")
        : mode === "removing" ? I18n.tr("Removing…")
        : mode === "updating" ? I18n.tr("Updating…")
        : mode === "ready" ? I18n.tr("Ready to install")
        : mode === "unavailable" ? I18n.tr("Unavailable")
        : mode === "compiles" ? I18n.tr("Not ready yet")
        : installsNow ? I18n.tr("Install")
        : I18n.tr("Add to queue")
    queued: mode === "added" || mode === "ready"
    glyph: queued ? "check" : installsNow ? "download" : adds ? "plus" : ""
    primary: prominent && mode === "install"
    busy: ["installing", "removing", "updating"].includes(mode)
    // While a change is checked or installed the queue is frozen
    // (Software.queueFrozen): adding or taking an app out waits.
    enabled: archFlathub
        ? ((mode === "install" && !Software.flathubBusy) || mode === "open")
        : (((mode === "install" || mode === "added") && !Software.queueFrozen)
            || (mode === "open" && Software.canOpenApp(app)))
    accessibleName: !app ? "" : mode === "open" ? I18n.format("Open %1", [app.name])
        : archFlathub && mode === "install" ? I18n.format("Install %1 from Flathub", [app.name])
        : mode === "added" ? I18n.format("Take %1 out of the install queue", [app.name])
        : installsNow ? I18n.format("Install %1 now", [app.name])
        : mode === "install" ? I18n.format("Add %1 to the install queue", [app.name])
        : text
    onTriggered: {
        if (archFlathub) {
            if (mode === "open")
                Software.launchFlathub(flathubId, app.name || "");
            else if (mode === "install")
                Software.installFlathub(flathubId, app.name || "");
        } else if (mode === "open") {
            Software.openApplication(app);
        } else if (installsNow) {
            Software.toggleInstall(attribute);
            Software.install();
        } else if (mode === "install" || mode === "added") {
            Software.toggleInstall(attribute);
        }
    }
}
