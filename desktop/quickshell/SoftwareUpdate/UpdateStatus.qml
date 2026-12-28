import QtQuick
import "../Common"
import "../Common/UpdatesHelpers.js" as Helpers

// How things stand with updates, in the words the window says it with: its
// first line, and what there is to know under it. Technical wording and the
// updater's own messages stay behind "Details".
QtObject {
    id: root

    property var service: Updates
    readonly property string page: service.page
    readonly property string problem: service.problem
    readonly property var deployment: service.deployment
    readonly property var firmware: deployment.firmware || ({})
    readonly property bool update: (deployment.changeKind || "update") === "update"
    readonly property var vendor: service.sourcesLoaded ? service.sources.cybexos : ({})
    readonly property bool appsRolledBack: service.sourcesLoaded && (service.sources.apps || {}).state === "rolled-back"
    // Up to date on a release the person kept, with its What's New.
    readonly property var kept: page === "current" ? service.kept : null
    readonly property var current: info()
    // Everything said under the first line, for the tests and Ask Cybex.
    readonly property string body: [current.detail].concat((current.points || []).map(point => point.title + "\n" + point.text)).join("\n")

    readonly property var tints: ({ accent: "#286dd7", ok: "#16864b", warn: "#d98a1f", error: "#c43d3d", neutral: "#525c72" })

    // "today at 18:39", in the clock's own setting.
    function checked(): string {
        if (service.busy)
            return I18n.tr("Checking now…");
        if (!service.checkedAt)
            return I18n.tr("Not checked yet");
        const time = Qt.formatTime(service.checkedAt, Settings.timeFormat);
        return new Date().toDateString() === service.checkedAt.toDateString()
            ? I18n.format("Checked today at %1", [time])
            : I18n.format("Checked on %1", [I18n.formatDate(service.checkedAt, "d MMMM")]);
    }

    // What an update is for, in one line.
    function forWhom(): string {
        const upstream = service.sources.upstream.state === "available";
        const apps = (service.sources.apps || {}).state === "available";
        const names = ((service.sources.apps || {}).updates || []).map(item => item.title || item.name).filter(Boolean);
        if (vendor.state === "available")
            return upstream || apps ? I18n.format("Cybex OS %1, and your apps", [vendor.available])
                : I18n.format("Cybex OS %1", [vendor.available]);
        if (upstream)
            return I18n.tr("For the system and your apps");
        if (apps)
            return names.length > 0 ? I18n.format("For %1", [names.join(", ")]) : I18n.tr("For your apps");
        return I18n.tr("For the devices in your computer");
    }

    function point(glyph, tint, title, text) {
        return { glyph: glyph, tint: tint, title: title, text: text || "" };
    }

    // What an up-to-date computer still has to say, if anything.
    function currentPoints() {
        const points = [];
        if (appsRolledBack)
            points.push(point("arrow-back-up", tints.warn, I18n.tr("Your apps went back a version"),
                I18n.tr("Their update didn't work here. Newer versions are looked for by themselves.")));
        // After leaving beta (or a withdrawn release) this computer runs a
        // newer Cybex OS than its channel offers: say why none comes. The
        // channel itself is chosen in Settings only.
        if (vendor.state === "ahead")
            points.push(point("info-circle", tints.neutral, I18n.format("Cybex OS %1 is ahead", [vendor.installed]),
                service.channel === "beta" ? I18n.tr("It is newer than the newest beta release. Updates of Cybex OS go on with the next one.")
                    : I18n.tr("It is newer than the newest stable release. Updates of Cybex OS go on with the next one.")));
        // Nothing to install yet, but a newer update exists: what it waits
        // for, and what happens next.
        if (service.nixosPending)
            points.push(point("clock", tints.neutral, I18n.tr("A newer update is on its way"),
                service.automatic.prepare
                    ? I18n.tr("NixOS is still building its packages. It's made ready for you after that; you don't need to do anything.")
                    : I18n.tr("NixOS is still building its packages. Check again later.")));
        return points;
    }

    function info() {
        const plain = [];
        switch (page) {
        case "checking":
            return { tone: "neutral", busy: true, title: I18n.tr("Looking for updates"),
                detail: I18n.tr("For Cybex OS, your apps and your devices"), points: plain };
        case "current":
            return { tone: "ok", busy: false, title: I18n.tr("You're up to date"),
                detail: (service.installedComponents.cybexos || kept
                    ? I18n.format("Cybex OS %1", [kept ? kept.version : service.installedComponents.cybexos]) + ", "
                        + checked().charAt(0).toLowerCase() + checked().slice(1)
                    : checked()), points: currentPoints() };
        case "available":
            return { tone: "accent", busy: false, title: I18n.tr("An update is waiting"), detail: forWhom(), points: [
                point("list-check", tints.neutral, I18n.tr("First it gets ready"),
                    service.automatic.prepare && service.automatic.apps && service.selectedScope === "apps"
                        ? I18n.tr("It downloads and checks everything, and installs by itself when nothing else changes and no restart is needed.")
                        : I18n.tr("It downloads and checks everything. Then you see exactly what changes, and nothing is installed until you say so.")) ] };
        case "waiting":
            if (service.incompatible)
                return { tone: "warn", busy: false, title: I18n.tr("Waiting for a Cybex OS update"),
                    detail: I18n.tr("Nothing on your computer has changed"), points: [
                        point("package-export", tints.neutral, I18n.tr("The new NixOS packages don't work with this version yet"),
                            service.incompatible.message ? I18n.format("NixOS says: %1", [service.incompatible.message]) : ""),
                        point("clock", tints.neutral, service.automatic.prepare ? I18n.tr("You don't need to do anything") : I18n.tr("Check again later"),
                            service.automatic.prepare ? I18n.tr("The update is made ready once a new release of Cybex OS works with them.")
                                : I18n.tr("The next release of Cybex OS may work with them. What you have now keeps working.")) ] };
            return { tone: "warn", busy: false, title: I18n.tr("Waiting for NixOS"),
                detail: I18n.tr("Nothing on your computer has changed"), points: [
                    point("package-export", tints.neutral, I18n.tr("Not every package has been built yet"),
                        I18n.format("Still waiting for %1", [service.waitingPackages.join(", ")])),
                    point("clock", tints.neutral, service.automatic.prepare ? I18n.tr("You don't need to do anything") : I18n.tr("Check again later"),
                        service.automatic.prepare ? I18n.tr("Cybex OS looks again by itself.")
                            : I18n.tr("You don't need to restart, or change what you update.")) ] };
        // Arch Linux's calm waits: nothing for the person to do, and the
        // running system is untouched, so no warning colour.
        case "held":
            return service.repoHold.kind === "rebuild"
                ? { tone: "neutral", busy: false, title: service.holdTitle, detail: I18n.tr("Nothing on your computer has changed"), points: [
                    point("package-export", tints.neutral, I18n.tr("A package is being rebuilt"),
                        I18n.tr("Arch Linux has newer packages than a Cybex OS package was built for.")),
                    point("clock", tints.neutral, service.automatic.prepare ? I18n.tr("You don't need to do anything") : I18n.tr("Check again later"),
                        service.automatic.prepare ? I18n.tr("The update is made ready once the rebuilt package is there.")
                            : I18n.tr("The update can be made ready once the rebuilt package is there.")) ] }
                : { tone: "neutral", busy: false, title: service.holdTitle, detail: I18n.tr("Nothing on your computer has changed"), points: [
                    point("list-check", tints.neutral, I18n.tr("Today's Arch Linux packages are being tested"),
                        I18n.tr("Cybex OS tests every day's packages before computers install them.")),
                    point("clock", tints.neutral, I18n.tr("You don't need to do anything"),
                        I18n.tr("Updates go on by themselves once the test has passed.")) ] };
        case "preparing":
            return { tone: "accent", busy: true, title: I18n.tr("Getting the update ready"),
                detail: service.automatic.prepare && service.automatic.apps && deployment.scope === "apps"
                    ? I18n.tr("It installs by itself when no restart is needed.")
                    : I18n.tr("Close this if you like. The menubar tells you when it's done."), points: plain };
        case "installing":
            return { tone: "accent", busy: true, title: I18n.tr("Installing the update"),
                detail: deployment.state === "firmware" ? I18n.tr("Keep your computer on, and plugged in.")
                    : service.restartToInstall ? I18n.tr("What runs now stays as it is until you restart.")
                    : I18n.tr("This takes a few minutes. Keep your computer on."), points: plain };
        case "restart":
            if (firmware.needsShutdown)
                return { tone: "warn", busy: false, title: I18n.tr("Shut down when it suits you"),
                    detail: I18n.tr("Your devices finish their update then."), points: [
                        point("device-floppy", tints.neutral, I18n.tr("Save your work first"),
                            I18n.tr("Your apps are asked to close before the computer shuts down.")),
                        point("power_settings_new", tints.neutral, I18n.tr("Then turn it on again"),
                            I18n.tr("A restart is not enough for this one.")) ] };
            return { tone: "warn", busy: false, title: I18n.tr("Restart when it suits you"),
                detail: service.restartToInstall && deployment.state === "awaiting-boot"
                    ? I18n.tr("Restart to finish installing the update.") : I18n.tr("The new version starts then. It's installed already."), points: [
                    point("device-floppy", tints.neutral, I18n.tr("Save your work first"),
                        I18n.tr("Your apps are asked to close before the computer restarts.")),
                    point("shield-lock", tints.neutral, I18n.tr("Then it checks itself"),
                        I18n.tr("After you sign in, Cybex OS makes sure everything works before it keeps the new version. If it can't start, the next restart brings back the version you have now.")) ] };
        case "finishing":
            return { tone: "accent", busy: true, title: I18n.tr("Finishing the update"),
                detail: I18n.tr("Making sure everything works after the restart"), points: plain };
        case "confirm":
            return Helpers.confirmFailed(deployment.state, deployment.request)
                ? { tone: "warn", busy: false, title: I18n.tr("Does everything work?"),
                    detail: I18n.tr("Cybex OS couldn't tell by itself."), points: [
                        point("list-check", tints.neutral, I18n.tr("Keep this version if it works for you"),
                            I18n.tr("Or go back to the one before. If you restart without keeping it, that happens by itself.")) ] }
                : { tone: "accent", busy: false, title: I18n.tr("Does everything work?"),
                    detail: I18n.tr("Then keep the new version."), points: [
                        point("list-check", tints.neutral, I18n.tr("Try what you use every day"),
                            I18n.tr("Wi-Fi, sound and your apps, for example. If you restart without keeping it, your computer goes back to the version before.")) ] };
        case "recovering":
            return { tone: "warn", busy: true, title: I18n.tr("Going back to the version before"),
                detail: I18n.tr("Your files and settings stay as they are."), points: plain };
        case "unavailable":
            return { tone: "neutral", busy: false, title: I18n.tr("Updates come after installing"),
                detail: I18n.tr("Install Cybex OS on this computer first."), points: plain };
        }
        return problemInfo();
    }

    function problemInfo() {
        const unchanged = I18n.tr("Nothing on your computer has changed");
        switch (problem) {
        case "status":
            return { tone: "error", busy: false, title: I18n.tr("The updater doesn't answer"),
                detail: I18n.tr("Try again in a moment."), points: [] };
        case "failed":
            if (firmware.state === "failed")
                return { tone: "error", busy: false, title: I18n.tr("Not every device was updated"),
                    detail: I18n.tr("Check the device, then try again."), points: [
                        point("devices", tints.neutral, I18n.tr("What went wrong"), I18n.tr(firmware.error || "")) ] };
            if (service.wentBack)
                return { tone: "warn", busy: false,
                    title: service.wentBack.chosen ? I18n.tr("You went back from this update") : I18n.tr("This update didn't work last time"),
                    detail: service.wentBack.chosen ? unchanged : I18n.tr("Your computer went back to the version you have now."), points: [
                        point("arrow-back-up", tints.neutral, I18n.tr("It isn't installed again by itself"),
                            I18n.tr("You can allow it once more, or wait for a newer one.")) ] };
            if (service.personalBuilds.length > 0)
                return { tone: "warn", busy: false, title: I18n.tr("Your own package blocks this update"), detail: unchanged, points: [
                    point("package-export", tints.neutral, service.personalBuilds.join(", "),
                        I18n.tr("You added it in your own NixOS configuration, and it would have to be built again here. Cybex OS only installs packages that are ready-made.")),
                    point("list-check", tints.neutral, I18n.tr("Take it out, or allow it to be built"),
                        I18n.tr("Both are in your own configuration. The details say how.")) ] };
            if (deployment.notStarted === true)
                return { tone: "error", busy: false,
                    title: update ? I18n.tr("The update couldn't be installed") : I18n.tr("The change couldn't be installed"),
                    detail: I18n.tr("Your computer still runs the version you had."), points: [
                        point("info-circle", tints.neutral, I18n.tr("It stopped before the new version started"), I18n.tr("So it is safe to try again.")) ] };
            return { tone: "error", busy: false,
                title: update ? I18n.tr("The update couldn't be made ready") : I18n.tr("The change couldn't be made ready"),
                detail: unchanged, points: [] };
        case "interrupted":
            if (["installing", "failed"].includes(firmware.state))
                return { tone: "warn", busy: false, title: I18n.tr("The firmware update was interrupted"),
                    detail: I18n.tr("Check the device before you try again."), points: [
                        point("devices", tints.warn, I18n.tr("Firmware can't go back"),
                            I18n.tr("Going back to the version before doesn't undo what was done to a device.")) ] };
            return { tone: "warn", busy: false, title: I18n.tr("Getting ready was interrupted"), detail: unchanged, points: [] };
        case "stale":
            return { tone: "warn", busy: false, title: I18n.tr("Your system has changed since"),
                detail: I18n.tr("Make the update ready again, so those changes are in it."), points: [] };
        case "rolled-back":
            return { tone: "warn", busy: false, title: I18n.tr("Your computer went back a version"),
                detail: I18n.tr("Your files and settings are as they were."), points: [
                    point("arrow-back-up", tints.neutral, I18n.tr("The update didn't pass its checks"),
                        I18n.tr("So Cybex OS brought back the version you had before.")) ] };
        case "recovery-failed":
            return { tone: "error", busy: false, title: I18n.tr("Going back didn't finish"),
                detail: I18n.tr("It needs your help."), points: [
                    point("arrow-back-up", tints.neutral, I18n.tr("Try again, or restart your computer"),
                        I18n.tr("A restart brings back the version before as well.")) ] };
        }
        return { tone: "warn", busy: false, title: I18n.tr("Couldn't look for updates"),
            detail: service.sourcesLoaded ? I18n.tr("Not every source answered. Try again later.")
                : I18n.tr("Check your internet connection, then try again."), points: [] };
    }
}
