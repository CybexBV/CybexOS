import QtQuick
import "../Common"
import "../Common/SoftwareHelpers.js" as Helpers

// The one right action for a catalogue app wherever it appears: Add, Added
// (press again to take it back), Open (also when it was installed from
// Flathub instead), or why it can't be installed yet.
//
// One rule for the words: "Add" only puts an app in the bar at the window's
// foot, because what is added installs together as one checked system change
// (docs/software-and-defaults.md). "Install" always starts installing now:
// the bar's own button, a Flathub app, "Install and use".
SoftwareButton {
    id: root

    property var app: null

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

    // An Arch Linux app from Flathub installs at once, for this account; the
    // rest is added.
    readonly property bool installsNow: archFlathub && mode === "install"
    readonly property bool adds: !archFlathub && mode === "install"

    visible: mode !== "none"
    text: mode === "open" ? I18n.tr("Open")
        : mode === "added" ? I18n.tr("Added")
        : mode === "installing" ? I18n.tr("Installing…")
        : mode === "removing" ? I18n.tr("Removing…")
        : mode === "updating" ? I18n.tr("Updating…")
        : mode === "ready" ? I18n.tr("Ready to install")
        : mode === "unavailable" ? I18n.tr("Unavailable")
        : mode === "compiles" ? I18n.tr("Not ready yet")
        : installsNow ? I18n.tr("Install")
        : I18n.tr("Add")
    added: mode === "added" || mode === "ready"
    glyph: added ? "check" : ""
    busy: ["installing", "removing", "updating"].includes(mode)
    // While a change is checked or installed the queue is frozen
    // (Software.queueFrozen): adding or taking an app back waits.
    enabled: archFlathub
        ? ((mode === "install" && !Software.flathubBusy) || mode === "open")
        : (((mode === "install" || mode === "added") && !Software.queueFrozen)
            || (mode === "open" && Software.canOpenApp(app)))
    accessibleName: !app ? "" : mode === "open" ? I18n.format("Open %1", [app.name])
        : installsNow ? I18n.format("Install %1 from Flathub", [app.name])
        : mode === "added" ? I18n.format("Take %1 back", [app.name])
        : mode === "install" ? I18n.format("Add %1", [app.name])
        : text
    onTriggered: {
        if (archFlathub) {
            if (mode === "open")
                Software.launchFlathub(flathubId, app.name || "");
            else if (mode === "install")
                Software.installFlathub(flathubId, app.name || "");
        } else if (mode === "open") {
            Software.openApplication(app);
        } else if (mode === "install" || mode === "added") {
            Software.toggleInstall(attribute);
        }
    }
}
