pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/UpdatesHelpers.js" as Helpers
import "../Popovers" as Popovers
import "../Settings" as SettingsUi

// The Software Update app's content: the prepared-update review, one
// centred status with the next step, or what's new in a kept release.
// Technical wording stays behind "Show details"; the updater's own messages
// are never the headline.
Item {
    id: root

    property var service: Updates
    property bool problemDetails: false
    property bool chooseSources: false
    readonly property string page: service.page
    readonly property string problem: service.problem
    readonly property var deployment: service.deployment
    readonly property var firmware: deployment.firmware || ({})
    readonly property var preparation: Helpers.preparation(deployment)
    readonly property bool update: (deployment.changeKind || "update") === "update"
    readonly property var installed: service.installedComponents
    readonly property var vendor: service.sourcesLoaded ? service.sources.cybexos : ({})
    // Notes only for a Cybex OS version this computer can install; the check
    // also returns the installed release's notes when it is current.
    readonly property var notes: Helpers.noteItems(vendor.state === "available" ? vendor.notes || "" : "", 5)
    readonly property bool appsRolledBack: service.sourcesLoaded && (service.sources.apps || {}).state === "rolled-back"
    readonly property bool bothAvailable: service.sourcesLoaded && service.sources.upstream.state === "available"
        && vendor.state === "available"
    // Up to date on a release the person kept, with its What's New.
    readonly property var kept: page === "current" ? service.kept : null
    readonly property bool whatsNew: service.whatsNew !== null
    // While a restarted update waits to be kept: the version running now and
    // the one "Go back" returns to (UpdatesHelpers.trialVersions).
    readonly property var trial: page === "confirm" ? Helpers.trialVersions(deployment) : null

    onPageChanged: problemDetails = false

    // The status page's icon (UpdatesHelpers.statusIcon), tinted by its tone.
    readonly property string statusGlyph: Helpers.statusIcon(page, problem,
        Helpers.confirmFailed(deployment.state, deployment.request))

    // "Cybex OS 1.0.26", "NixOS 26.05 · 27 Oct 2026", "Linux kernel 6.12.58".
    function identity(id, value) {
        const parts = Helpers.versionParts(id, value);
        let date = "";
        if (parts.date !== "") {
            const [year, month, day] = parts.date.split("-").map(Number);
            date = new Date(year, month - 1, day).toLocaleDateString(Qt.locale(), "d MMM yyyy");
        }
        return I18n.tr(Helpers.component(id).label) + " " + [parts.text, date].filter(part => part !== "").join(" · ");
    }

    function checked() {
        if (!service.checkedAt)
            return I18n.tr("Not checked yet");
        const time = Qt.formatTime(service.checkedAt, Settings.timeFormat);
        return new Date().toDateString() === service.checkedAt.toDateString()
            ? I18n.format("Last checked today at %1", [time])
            : I18n.format("Last checked %1", [service.checkedAt.toLocaleDateString(Qt.locale(), Locale.ShortFormat)]);
    }

    // After leaving beta (or a withdrawn release) this computer runs a newer
    // Cybex OS than its channel offers: say why no Cybex OS update comes. The
    // channel itself is chosen in Settings only.
    function aheadNote() {
        if (vendor.state !== "ahead")
            return "";
        return service.channel === "beta"
            ? I18n.format("Cybex OS %1 is newer than the newest beta release. Cybex OS updates resume with the next beta release.", [vendor.installed])
            : I18n.format("Cybex OS %1 is newer than the newest stable release. Cybex OS updates resume with the next stable release.", [vendor.installed]);
    }

    // Plain words for what is waiting (2026-11-24 review): NixOS packages are
    // the system and its apps, as people meet them; the source choice and the
    // technical details still name NixOS.
    function availableBody() {
        const upstream = service.sources.upstream.state === "available";
        const apps = (service.sources.apps || {}).state === "available";
        const appNames = ((service.sources.apps || {}).updates || []).map(item => item.title || item.name).filter(Boolean);
        const lead = vendor.state === "available" && (upstream || apps)
            ? I18n.format("Cybex OS %1 is available, with updates for the system and your apps.", [vendor.available])
            : vendor.state === "available" ? I18n.format("Cybex OS %1 is available.", [vendor.available])
            : upstream ? I18n.tr("Updates for the system and your apps are available.")
            : apps ? (appNames.length > 0
                ? I18n.format("Updates are available for %1.", [appNames.join(", ")])
                : I18n.tr("Updates for your apps are available."))
            : I18n.tr("Device firmware updates are available.");
        if (service.automatic.prepare && service.automatic.apps && service.selectedScope === "apps")
            return lead + " " + I18n.tr("They install automatically when nothing else changes and no restart is needed.");
        return lead + " " + I18n.tr("Prepare the update to see exactly what changes. Nothing is installed until you choose to.");
    }

    function info() {
        switch (page) {
        case "checking":
            return { tone: "neutral", busy: true, title: I18n.tr("Checking for updates…"), body: "" };
        case "current":
            return { tone: "ok", busy: false,
                title: appsRolledBack ? I18n.tr("App update paused")
                    : kept ? I18n.format("You're on Cybex OS %1", [kept.version]) : I18n.tr("Your system is up to date"),
                body: (appsRolledBack ? I18n.tr("The previous versions were restored. Cybex OS will check for newer versions automatically.") + "\n"
                    : deployment.state === "done" && deployment.changeKind === "update"
                    ? I18n.tr("The last update was installed and passed its checks.") + "\n" : "")
                    + (service.restartSuggested ? I18n.tr("Restart when convenient so open apps use the new version.") + "\n" : "")
                    + (aheadNote() !== "" ? aheadNote() + "\n" : "")
                    // Nothing to install yet, but say plainly that a newer
                    // update exists, what it waits for and what happens next.
                    + (service.nixosPending ? (service.automatic.prepare
                        ? I18n.tr("A newer update is waiting for NixOS to finish building its packages. It's prepared for you once they're ready; you don't need to do anything.")
                        : I18n.tr("A newer update is waiting for NixOS to finish building its packages. Check again later to prepare it once they're ready.")) + "\n" : "")
                    + checked() };
        case "available":
            return { tone: "accent", busy: false, title: I18n.tr("Updates are available"),
                body: availableBody() };
        case "waiting":
            if (service.incompatible)
                return { tone: "warn", busy: false, title: I18n.tr("Waiting for a Cybex OS update"),
                    body: I18n.tr("The new NixOS packages no longer work with this version of Cybex OS. Your current system is unchanged.")
                        + (service.incompatible.message ? "\n" + I18n.format("NixOS: %1", [service.incompatible.message]) : "")
                        + "\n" + (service.automatic.prepare
                            ? I18n.tr("Cybex OS prepares the update again once a release supports these packages.")
                            : I18n.tr("Check again after the next Cybex OS release. Your current system keeps working.")) };
            return { tone: "warn", busy: false, title: I18n.tr("Waiting for NixOS packages"),
                body: I18n.tr("Some packages for this update aren't available from NixOS yet. Your current system is unchanged.")
                    + "\n" + I18n.format("Waiting for: %1", [service.waitingPackages.join(", ")])
                    + "\n" + (service.automatic.prepare
                        ? I18n.tr("Update checks remain enabled. Cybex OS will check again automatically.")
                        : I18n.tr("Check again later. You don't need to restart or change your update sources.")) };
        // Arch Linux's calm waits: nothing for the person to do, and the
        // running system is untouched, so no warning colour.
        case "held":
            return service.repoHold.kind === "rebuild"
                ? { tone: "neutral", busy: false, title: service.holdTitle,
                    body: I18n.tr("Arch Linux has newer packages than a Cybex OS package was built for. It is being rebuilt to match. Your current system is unchanged.")
                        + "\n" + (service.automatic.prepare
                            ? I18n.tr("The update is prepared again by itself once the rebuild is published.")
                            : I18n.tr("Check again later to prepare the update once the rebuild is published.")) }
                : { tone: "neutral", busy: false, title: service.holdTitle,
                    body: I18n.tr("Cybex OS tests each day's Arch Linux packages before computers install them. Your current system is unchanged.")
                        + "\n" + I18n.tr("Updates continue by themselves once the check passes. You don't need to do anything.") };
        case "preparing":
            return { tone: "accent", busy: true, title: I18n.tr("Getting the update ready"),
                body: service.automatic.prepare && service.automatic.apps && deployment.scope === "apps"
                    ? I18n.tr("Checking the update. It installs automatically when nothing else changes and no restart is needed.")
                    : I18n.tr("Downloading packages, building components when needed, and checking compatibility. Nothing changes until you choose to install it.") };
        case "installing":
            return { tone: "accent", busy: true, title: I18n.tr("Installing the update"),
                body: deployment.state === "firmware"
                    ? I18n.tr("Installing device firmware. Keep your computer on and external power connected. Follow any device instructions below.")
                    : service.restartToInstall
                    ? I18n.tr("Setting up the new system. What runs now stays as it is until you restart.")
                    : I18n.tr("This takes a few minutes. Keep your computer on. The desktop may restart briefly; this window opens again by itself.") };
        case "restart":
            if (firmware.needsShutdown)
                return { tone: "warn", busy: false, title: I18n.tr("Shut down to finish updating"),
                    body: I18n.tr("This device firmware requires a full shutdown. Save your work, shut down, then turn your computer on again.") };
            return { tone: "warn", busy: false, title: service.restartToInstall && deployment.state === "awaiting-boot"
                    ? I18n.tr("Restart to finish installing the update") : I18n.tr("Restart to finish updating"),
                body: I18n.tr("The update is installed and starts the next time you restart. Save your work first.") };
        case "finishing":
            return { tone: "accent", busy: true, title: I18n.tr("Finishing the update"),
                body: I18n.tr("Checking that everything works after the restart…") };
        case "confirm":
            return Helpers.confirmFailed(deployment.state, deployment.request)
                ? { tone: "warn", busy: false, title: I18n.tr("The restart couldn't be confirmed"),
                    body: I18n.tr("Cybex OS couldn't confirm that everything works after the restart. Keep this version if it works for you, or go back to the previous one.") }
                : { tone: "accent", busy: false, title: I18n.tr("Does everything work?"),
                    body: I18n.tr("Try what you use every day, such as Wi-Fi, sound and your apps. Keep this version if everything works. If you restart without keeping it, your computer returns to the previous version.") };
        case "recovering":
            return { tone: "warn", busy: true, title: I18n.tr("Restoring the previous version"),
                body: I18n.tr("Please wait. Your files and settings are kept.") };
        case "unavailable":
            return { tone: "neutral", busy: false, title: I18n.tr("Updates are available after installation"),
                body: I18n.tr("Install Cybex OS to receive system updates.") };
        }
        switch (problem) {
        case "status":
            return { tone: "error", busy: false, title: I18n.tr("The update status is unavailable"),
                body: I18n.tr("The updater didn't respond. Try again in a moment.") };
        case "failed":
            if (firmware.state === "failed")
                return { tone: "error", busy: false, title: I18n.tr("Some firmware updates did not finish"), body: I18n.tr(firmware.error || "Check the device and try again.") };
            if (service.wentBack)
                return { tone: "warn", busy: false,
                    title: service.wentBack.chosen ? I18n.tr("You went back from this update before") : I18n.tr("This update didn't work last time"),
                    body: (service.wentBack.chosen ? "" : I18n.tr("Your computer went back to the version you have now.") + " ")
                        + I18n.tr("The same update is only installed again if you allow it. You can also wait for a newer one.") };
            if (service.personalBuilds.length > 0)
                return { tone: "warn", busy: false,
                    title: I18n.tr("A package you added yourself blocks this update"),
                    body: I18n.format("%1 comes from your own NixOS configuration and would have to be built again on this computer. Cybex OS only installs prebuilt packages.", [service.personalBuilds.join(", ")])
                        + "\n" + I18n.tr("Remove it from your configuration, or allow the build there. The details say how.") };
            if (deployment.notStarted === true)
                return { tone: "error", busy: false,
                    title: update ? I18n.tr("The update couldn't be installed") : I18n.tr("The system change couldn't be installed"),
                    body: I18n.tr("It stopped before the new version started. Your computer still runs the version you had.") };
            return { tone: "error", busy: false,
                title: update ? I18n.tr("The update couldn't be prepared") : I18n.tr("The system change couldn't be prepared"),
                body: I18n.tr("Nothing on your computer was changed.") };
        case "interrupted":
            if (["installing", "failed"].includes(firmware.state))
                return { tone: "warn", busy: false, title: I18n.tr("Firmware installation was interrupted"), body: I18n.tr("Check the device before retrying. Firmware changes cannot be undone by restoring the previous OS version.") };
            return { tone: "warn", busy: false, title: I18n.tr("Preparing the update was interrupted"),
                body: I18n.tr("Nothing on your computer was changed.") };
        case "stale":
            return { tone: "warn", busy: false, title: I18n.tr("Your system changed after the update was prepared"),
                body: I18n.tr("Prepare the update again so that it includes those changes.") };
        case "rolled-back":
            return { tone: "warn", busy: false, title: I18n.tr("Your computer went back to the previous version"),
                body: I18n.tr("The update didn't pass its checks, so Cybex OS restored the version you had before. Your files and settings are not affected.") };
        case "recovery-failed":
            return { tone: "error", busy: false, title: I18n.tr("Restoring the previous version needs attention"),
                body: I18n.tr("Cybex OS couldn't finish returning to the previous version. Try again, or restart your computer to start the previous version.") };
        }
        return { tone: "warn", busy: false, title: I18n.tr("Couldn't check for updates"),
            body: service.sourcesLoaded ? I18n.tr("Some update sources could not be checked. Try again later.")
                : I18n.tr("Check your internet connection and try again.") };
    }

    readonly property var current: info()
    readonly property var actionIcons: ({ available: "download" })
    // Where installing is: the request waiting for authorization (0), then
    // the worker installing and checking (1). The worker reports nothing
    // finer, so the view claims nothing finer.
    readonly property int installStep: ["activating", "firmware"].includes(deployment.state) ? 1 : 0

    // ---- header ----------------------------------------------------------
    // The window's name and one small Close, drawn as Settings draws its
    // header (2026-11-24 review); What's New adds Back on the left. Close
    // does what Escape does and never interrupts an update: the worker owns
    // that. No page repeats it as a "Close" button.
    Item {
        id: header
        width: parent.width
        height: Theme.scaled(44)
        z: 2

        SettingsUi.SettingsAction {
            id: backAction
            objectName: "updateBack"
            visible: root.whatsNew
            x: Theme.panelPadding / 2
            anchors.verticalCenter: parent.verticalCenter
            compact: true
            glyph: "arrow_back"
            text: I18n.tr("Back")
            Accessible.name: I18n.tr("Back to the update status")
            onTriggered: root.service.closeWhatsNew()
        }

        Text {
            objectName: "updateWindowTitle"
            anchors.left: backAction.visible ? backAction.right : parent.left
            anchors.leftMargin: backAction.visible ? Theme.scaled(6) : Theme.panelPadding / 2 + Theme.scaled(8)
            anchors.right: closeAction.left
            anchors.rightMargin: Theme.scaled(10)
            anchors.verticalCenter: parent.verticalCenter
            text: I18n.tr("Software Update")
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.title
            font.weight: Theme.weightSemibold
            color: Theme.textHi
            elide: Text.ElideRight
            textFormat: Text.PlainText
        }

        SettingsUi.SettingsAction {
            id: closeAction
            objectName: "updateClose"
            anchors.right: parent.right
            anchors.rightMargin: Theme.panelPadding / 2
            anchors.verticalCenter: parent.verticalCenter
            compact: true
            glyph: "close"
            text: I18n.tr("Close")
            onTriggered: root.service.close()
        }

        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: 1
            color: Theme.hairlineSoft
        }
    }

    ReadyPage {
        anchors.fill: parent
        anchors.topMargin: header.height
        visible: root.page === "ready" && !root.whatsNew
        service: root.service
    }

    WhatsNewPage {
        anchors.fill: parent
        anchors.topMargin: header.height
        visible: root.whatsNew
        release: root.service.whatsNew || ({ version: "", notes: "", components: [] })
    }

    StatusPage {
        id: status
        anchors.fill: parent
        anchors.topMargin: header.height
        visible: root.page !== "ready" && !root.whatsNew
        glyph: root.statusGlyph
        tone: root.current.tone
        busy: root.current.busy
        title: root.current.title
        body: root.current.body
        progress: root.page === "preparing" ? root.preparation.fraction
            : root.deployment.state === "firmware" && typeof root.firmware.percent === "number" ? root.firmware.percent / 100 : -1
        progressLabel: root.page !== "preparing" ? root.current.title : root.preparation.fraction >= 0
            ? I18n.tr("Download progress") : I18n.tr("Update preparation progress")

        Column {
            width: parent.width
            spacing: Theme.scaled(8)
            visible: ["installing", "restart", "current", "problem", "confirm", "finishing"].includes(root.page)
                && (root.firmware.state === "installing" || !!root.firmware.error || (root.firmware.requests || []).length > 0)
            Text {
                width: parent.width
                text: (root.firmware.devices || []).find(device => device.id === root.firmware.current)?.name || ""
                visible: root.deployment.state === "firmware"
                color: Theme.textHi
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
            }
            Repeater {
                model: root.firmware.requests || []
                delegate: Text {
                    required property var modelData
                    objectName: "updateFirmwareRequest"
                    width: parent.width
                    text: modelData.message || ""
                    color: Theme.amber
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                }
            }
            Text {
                width: parent.width
                text: I18n.tr(root.firmware.error || "")
                visible: text !== ""
                color: Theme.redText
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
            }
        }

        // Preparation steps follow the worker's phases; installing shows its
        // own three, so neither long wait is only a moving bar.
        Row {
            visible: root.page === "preparing" || (root.page === "installing" && root.deployment.state !== "firmware")
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: Theme.scaled(18)
            Repeater {
                model: root.page === "installing" ? [
                    { label: I18n.tr("Authorise"), done: root.installStep > 0, active: root.installStep === 0 },
                    { label: I18n.tr("Install and check"), done: false, active: root.installStep === 1 },
                    { label: I18n.tr("Restart to finish"), done: false, active: false }
                ] : [
                    { label: I18n.tr("Download and build"), done: root.deployment.state === "validating", active: root.deployment.state !== "validating" },
                    { label: I18n.tr("Check compatibility"), done: false, active: root.deployment.state === "validating" },
                    { label: I18n.tr("Ready to review"), done: false, active: false }
                ]
                delegate: Row {
                    id: step
                    required property var modelData
                    spacing: Theme.scaled(6)
                    Sym {
                        anchors.verticalCenter: parent.verticalCenter
                        name: step.modelData.done ? "check" : "circle-dot"
                        size: Theme.iconSmall
                        color: step.modelData.done ? Theme.ok : step.modelData.active ? Theme.accentText : Theme.textFaint
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: step.modelData.label
                        color: step.modelData.active ? Theme.textHi : Theme.textDim
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        font.weight: step.modelData.active ? Theme.weightSemibold : Theme.weightMedium
                    }
                }
            }
        }

        Column {
            visible: root.page === "preparing"
            width: parent.width
            spacing: Theme.scaled(6)
            Text {
                objectName: "updateActivity"
                width: parent.width
                text: I18n.tr(root.preparation.label)
                color: Theme.textHi
                horizontalAlignment: Text.AlignHCenter
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightSemibold
                wrapMode: Text.Wrap
            }
            Text {
                objectName: "updateDownloadProgress"
                visible: !!root.preparation.downloads
                width: parent.width
                text: {
                    const value = root.preparation.downloads;
                    if (!value) return "";
                    return value.expected > value.done
                        ? I18n.format("Downloaded %1 of %2", [Helpers.downloadSize(value.done), Helpers.downloadSize(value.expected)])
                        : I18n.format("Downloaded %1", [Helpers.downloadSize(value.done)]);
                }
                color: Theme.textDim
                horizontalAlignment: Text.AlignHCenter
                font.family: Theme.fontNumeric
                font.pixelSize: Theme.typography.secondary
                wrapMode: Text.Wrap
            }
            // Packages, not "builds": the count is the worker's, the word is
            // the person's, and "steps" clashed with the three-step tracker
            // above (2026-11-24 review, rounds 1 and 2). The log is behind
            // Details.
            Text {
                objectName: "updateBuildProgress"
                visible: !!root.preparation.builds
                width: parent.width
                text: {
                    const value = root.preparation.builds;
                    if (!value) return "";
                    return value.expected > 0
                        ? I18n.format("%1 of %2 packages ready", [value.done, value.expected])
                        : value.active === 1 ? I18n.tr("Preparing 1 package")
                        : I18n.format("Preparing %1 packages", [value.active]);
                }
                color: Theme.textDim
                horizontalAlignment: Text.AlignHCenter
                font.family: Theme.fontNumeric
                font.pixelSize: Theme.typography.secondary
                wrapMode: Text.Wrap
            }
            Text {
                objectName: "updateElapsed"
                width: parent.width
                text: I18n.format("Elapsed: %1", [Helpers.elapsed(root.deployment.elapsedSeconds)])
                color: Theme.textDim
                horizontalAlignment: Text.AlignHCenter
                font.family: Theme.fontNumeric
                font.pixelSize: Theme.typography.secondary
            }
        }

        // What installing is doing now, as preparing names its activity.
        Text {
            objectName: "updateActivity"
            visible: root.page === "installing" && root.deployment.state !== "firmware"
            width: parent.width
            text: root.installStep === 1 ? (root.service.restartToInstall ? I18n.tr("Setting up the new system for the next restart…")
                    : I18n.tr("Installing the new version and checking it…"))
                : I18n.tr("Waiting for authorisation…")
            color: Theme.textHi
            horizontalAlignment: Text.AlignHCenter
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightSemibold
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
        }

        // Installed versions, from the running system's own manifest.
        Row {
            visible: root.page === "current" && Object.keys(root.installed).length > 0
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: Theme.scaled(8)
            Repeater {
                model: ["cybexos", "nixos", "arch", "kernel"].filter(id => !!root.installed[id])
                delegate: Rectangle {
                    id: fact
                    required property string modelData
                    width: factColumn.implicitWidth + Theme.scaled(28)
                    height: factColumn.implicitHeight + Theme.scaled(16)
                    radius: Theme.chipRadius + 3
                    color: Theme.cardFill
                    border.width: 1
                    border.color: Theme.hairlineSoft
                    Column {
                        id: factColumn
                        anchors.centerIn: parent
                        spacing: Theme.scaled(2)
                        Text {
                            text: I18n.tr(Helpers.component(fact.modelData).label)
                            color: Theme.textDim
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.metadata
                            font.weight: Theme.weightSemibold
                        }
                        Text {
                            text: Helpers.versionParts(fact.modelData, root.installed[fact.modelData]).text
                                || root.installed[fact.modelData]
                            color: Theme.textHi
                            font.family: Theme.fontNumeric
                            font.pixelSize: Theme.typography.secondary
                            textFormat: Text.PlainText
                        }
                    }
                }
            }
        }

        // Release notes for an available Cybex OS version.
        Rectangle {
            visible: root.page === "available" && root.notes.items.length > 0
            width: parent.width
            height: notesColumn.implicitHeight + Theme.scaled(24)
            radius: Theme.chipRadius + 3
            color: Theme.cardFill
            border.width: 1
            border.color: Theme.hairlineSoft
            Column {
                id: notesColumn
                x: Theme.scaled(14)
                y: Theme.scaled(12)
                width: parent.width - Theme.scaled(28)
                spacing: Theme.scaled(8)
                Text {
                    text: I18n.format("What's new in Cybex OS %1", [root.vendor.available || ""])
                    color: Theme.textHi
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    font.weight: Theme.weightSemibold
                    textFormat: Text.PlainText
                }
                // Release notes are prose: at most 72 characters a line, at
                // the prose line height (docs/updates.md).
                FontMetrics {
                    id: noteMetrics
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                }
                Repeater {
                    model: root.notes.items
                    delegate: Text {
                        required property string modelData
                        width: Math.min(notesColumn.width, noteMetrics.averageCharacterWidth * 72)
                        text: "•  " + modelData
                        color: Theme.textMid
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        lineHeight: Theme.proseLineHeight
                        wrapMode: Text.Wrap
                        textFormat: Text.PlainText
                    }
                }
            }
        }

        // After a failed combined preview, NixOS updates can go ahead alone.
        Rectangle {
            visible: root.page === "problem" && root.service.upstreamOnlyAvailable
            width: parent.width
            height: Math.max(upstreamOnly.implicitHeight, upstreamOnlyButton.height) + Theme.scaled(24)
            radius: Theme.chipRadius + 3
            color: Theme.cardFill
            border.width: 1
            border.color: Theme.hairlineSoft
            Column {
                id: upstreamOnly
                x: Theme.scaled(14)
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - upstreamOnlyButton.width - Theme.scaled(40)
                spacing: Theme.scaled(2)
                Text {
                    width: parent.width
                    text: I18n.tr("Install the NixOS updates on their own")
                    color: Theme.textHi
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    font.weight: Theme.weightSemibold
                    wrapMode: Text.Wrap
                }
                Text {
                    width: parent.width
                    text: I18n.format("Linux, apps and system fixes. Cybex OS stays at %1.", [root.vendor.installed || ""])
                    color: Theme.textDim
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                }
            }
            UpdateButton {
                id: upstreamOnlyButton
                objectName: "updateUpstreamOnly"
                anchors.right: parent.right
                anchors.rightMargin: Theme.scaled(12)
                anchors.verticalCenter: parent.verticalCenter
                primary: true
                text: I18n.tr("Prepare")
                enabled: !root.service.runActive && !root.service.requestPending
                onTriggered: root.service.prepareUpstream()
            }
        }

        // Source choice before a manual download, when both have updates.
        // Arch Linux installs both together, so it offers no choice.
        Column {
            visible: root.page === "available" && root.bothAvailable && root.chooseSources && root.service.separateSources
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: Theme.scaled(8)
            Repeater {
                model: ["upstream", "cybexos"]
                delegate: Row {
                    id: source
                    required property string modelData
                    readonly property string name: modelData === "upstream" ? I18n.tr("NixOS packages") : I18n.tr("Cybex OS")
                    spacing: Theme.scaled(10)
                    Toggle {
                        objectName: source.modelData === "upstream" ? "updateSelectUpstream" : "updateSelectCybexOS"
                        metrics: Theme.switchCompact
                        checked: root.service.selectedSources.includes(source.modelData)
                        enabled: !root.service.runActive
                        accessibleName: I18n.format("Include %1", [source.name])
                        onToggled: value => root.service.selectSource(source.modelData, value)
                    }
                    Text {
                        objectName: source.modelData === "upstream" ? "updateUpstreamLabel" : "updateCybexOSLabel"
                        anchors.verticalCenter: parent.verticalCenter
                        text: source.name
                        color: Theme.textHi
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.primary
                    }
                }
            }
        }

        // The two versions the confirmation decides between, named as the
        // buttons below name them.
        Rectangle {
            objectName: "updateTrialVersions"
            visible: root.trial !== null
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(parent.width, Theme.scaled(440))
            height: trialColumn.implicitHeight + Theme.scaled(20)
            radius: Theme.chipRadius + 3
            color: Theme.cardFill
            border.width: 1
            border.color: Theme.hairlineSoft
            Accessible.role: Accessible.Grouping
            Accessible.name: I18n.tr("Versions")
            Column {
                id: trialColumn
                x: Theme.scaled(14)
                y: Theme.scaled(10)
                width: parent.width - Theme.scaled(28)
                spacing: Theme.scaled(6)
                Repeater {
                    model: root.trial === null ? [] : [
                        { label: I18n.tr("This version"), value: root.identity(root.trial.id, root.trial.now), current: true },
                        { label: I18n.tr("Previous version"), value: root.identity(root.trial.id, root.trial.before), current: false }
                    ]
                    delegate: Item {
                        id: version
                        required property var modelData
                        width: trialColumn.width
                        height: Math.max(versionLabel.implicitHeight, versionValue.implicitHeight)
                        Accessible.role: Accessible.StaticText
                        Accessible.name: modelData.label + ": " + modelData.value
                        Text {
                            id: versionLabel
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            text: version.modelData.label
                            color: Theme.textDim
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.secondary
                            textFormat: Text.PlainText
                        }
                        Text {
                            id: versionValue
                            objectName: version.modelData.current ? "updateTrialNow" : "updateTrialBefore"
                            anchors.left: versionLabel.right
                            anchors.leftMargin: Theme.scaled(12)
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            horizontalAlignment: Text.AlignRight
                            text: version.modelData.value
                            color: version.modelData.current ? Theme.textHi : Theme.textMid
                            font.family: Theme.fontNumeric
                            font.pixelSize: Theme.typography.secondary
                            font.weight: version.modelData.current ? Theme.weightSemibold : Theme.weightMedium
                            elide: Text.ElideMiddle
                            textFormat: Text.PlainText
                        }
                    }
                }
            }
        }

        Row {
            id: actions
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: Theme.scaled(10)

            UpdateButton {
                visible: root.page === "available" && root.bothAvailable && root.service.separateSources
                text: root.chooseSources ? I18n.tr("Hide sources") : I18n.tr("Choose sources")
                onTriggered: root.chooseSources = !root.chooseSources
            }
            UpdateButton {
                visible: ["problem", "waiting", "held"].includes(root.page) || (root.page === "confirm" && root.service.error !== "")
                text: root.problemDetails ? I18n.tr("Hide details") : I18n.tr("Show details")
                onTriggered: root.problemDetails = !root.problemDetails
            }
            UpdateButton {
                objectName: "updateDismiss"
                visible: root.page === "problem" && root.service.actions.discard && root.problem !== "rolled-back"
                text: root.problem === "stale" ? I18n.tr("Discard") : I18n.tr("Dismiss")
                onTriggered: root.service.discard()
            }
            // The build log, for those who want it; the header's Close
            // already leaves preparation running.
            UpdateButton {
                objectName: "updateBuildLog"
                visible: root.page === "preparing" && !!root.deployment.transaction
                text: I18n.tr("Details")
                Accessible.name: I18n.tr("Open the build log")
                onTriggered: root.service.openLog()
            }
            UpdateButton {
                visible: root.page === "restart"
                text: I18n.tr("Later")
                onTriggered: root.service.close()
            }
            UpdateButton {
                visible: root.page === "confirm"
                text: I18n.tr("Go back to the previous version")
                enabled: root.service.actions.rollback && !root.service.requestPending
                onTriggered: root.service.rollback()
            }
            UpdateButton {
                objectName: "updateCheck"
                visible: ["current", "held"].includes(root.page) || (root.page === "problem" && root.problem === "check")
                primary: root.page === "problem"
                tone: root.current.tone
                text: root.page === "problem" ? I18n.tr("Try again") : I18n.tr("Check again")
                enabled: !root.service.busy && !(root.page === "held" && root.service.requestPending)
                onTriggered: {
                    if (root.page === "held") root.service.retryHold();
                    else { root.service.refreshStatus(); root.service.check(true); }
                }
            }
            UpdateButton {
                objectName: "updatePrimary"
                visible: ["available", "waiting", "restart", "confirm"].includes(root.page)
                    || (root.page === "problem" && ["failed", "interrupted", "stale", "rolled-back", "recovery-failed", "status"].includes(root.problem))
                primary: true
                tone: root.current.tone
                glyph: root.actionIcons[root.page] || ""
                enabled: !root.service.requestPending && (root.page === "restart" ? !root.service.runActive
                    : root.page === "confirm" ? root.service.actions.confirm
                    : root.problem === "rolled-back" ? root.service.actions.discard
                    : root.problem === "recovery-failed" ? root.service.actions.rollback
                    : root.problem === "status" ? true
                    : root.service.actions.prepare)
                text: root.service.requestPending && !root.service.runActive ? I18n.tr("Waiting for authorisation…")
                    : root.page === "available" ? I18n.tr("Prepare update")
                    : root.page === "waiting" ? I18n.tr("Check again")
                    : root.page === "restart" ? (root.firmware.needsShutdown ? I18n.tr("Shut down now") : I18n.tr("Restart now"))
                    : root.page === "confirm" ? I18n.tr("Keep this version")
                    : root.problem === "rolled-back" ? I18n.tr("OK")
                    : root.problem === "recovery-failed" ? I18n.tr("Try restoring again")
                    : root.problem === "stale" ? I18n.tr("Prepare again")
                    : root.service.wentBack ? I18n.tr("Allow once more")
                    : I18n.tr("Try again")
                onTriggered: {
                    if (root.page === "restart") {
                        if (root.firmware.needsShutdown) Session.shutdown();
                        else Session.reboot();
                    }
                    else if (root.page === "confirm") root.service.confirm();
                    else if (root.problem === "rolled-back") root.service.discard();
                    else if (root.problem === "recovery-failed") root.service.rollback();
                    else if (root.problem === "status") root.service.refreshStatus();
                    else if (root.service.wentBack) root.service.allowAgain();
                    else root.service.prepare();
                }
            }
            // Something went wrong: Ask Cybex can explain it, with what
            // Software Update knows attached (docs/assistant.md).
            UpdateButton {
                objectName: "updateAskCybex"
                visible: root.page === "problem" && Assistant.canAsk
                glyph: "assistant"
                text: I18n.tr("Ask about this")
                Accessible.name: I18n.tr("Ask Cybex about this")
                onTriggered: {
                    root.service.close();
                    Assistant.askAboutUpdate();
                }
            }
            // Suggested after an update that needed no restart; never the
            // primary, since nothing waits for it.
            UpdateButton {
                objectName: "updateRestartSuggested"
                visible: root.page === "current" && root.service.restartSuggested
                text: I18n.tr("Restart now")
                onTriggered: Session.reboot()
            }
            UpdateButton {
                objectName: "updatePrimary"
                visible: root.kept !== null
                primary: true
                glyph: "sparkles"
                text: I18n.tr("What's new")
                onTriggered: root.service.showWhatsNew()
            }
        }

        Text {
            objectName: "updateRequestError"
            visible: root.service.requestFailure !== "" && !["problem", "confirm"].includes(root.page)
            width: parent.width
            text: root.service.requestFailure
            color: Theme.redText
            horizontalAlignment: Text.AlignHCenter
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            Accessible.role: Accessible.AlertMessage
            Accessible.name: text
        }

        Text {
            visible: ["preparing", "restart", "available"].includes(root.page)
            width: parent.width
            text: root.page === "preparing"
                ? I18n.tr("You can close this window and keep working. The menubar shows when the update is ready.")
                : root.page === "restart"
                ? I18n.tr("After you sign in, Cybex OS checks that everything works before it keeps the new version. If your computer can't start it, the next restart uses the previous version.")
                : root.service.automatic.prepare
                ? I18n.tr("Updates are also prepared automatically while your computer is plugged in and on an unmetered network.") : ""
            color: Theme.textDim
            horizontalAlignment: Text.AlignHCenter
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
        }

        // The updater's own explanation, for those who want it.
        Rectangle {
            visible: root.problemDetails
            width: parent.width
            height: detailsColumn.implicitHeight + Theme.scaled(24)
            radius: Theme.chipRadius + 3
            color: Theme.insetSurface
            border.width: 1
            border.color: Theme.hairlineSoft
            Column {
                id: detailsColumn
                x: Theme.scaled(14)
                y: Theme.scaled(12)
                width: parent.width - Theme.scaled(28)
                spacing: Theme.scaled(10)
                Text {
                    objectName: "updateError"
                    width: parent.width
                    text: root.service.error || (root.service.repoHold ? root.service.repoHold.reason : "")
                        || root.deployment.phase || I18n.tr("No further details were reported.")
                    color: Theme.textMid
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.typography.metadata
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                }
                Flow {
                    width: parent.width
                    spacing: Theme.scaled(8)
                    UpdateButton {
                        visible: !!root.deployment.transaction
                        text: I18n.tr("Build log")
                        onTriggered: root.service.openLog()
                    }
                    UpdateButton {
                        text: I18n.tr("Update history")
                        onTriggered: root.service.openRecoveryPoints()
                    }
                }
            }
        }

        // Machine policies, which ask for administrator authorization, and this
        // account's own choice for its coding tools.
        component AutomaticRow: Rectangle {
            id: row
            required property string policy
            required property string label
            required property string description
            required property string toggleName
            visible: root.page === "current"
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(parent.width, Theme.scaled(480))
            height: automaticCopy.implicitHeight + Theme.scaled(24)
            radius: Theme.chipRadius + 3
            color: Theme.cardFill
            border.width: 1
            border.color: Theme.hairlineSoft
            Column {
                id: automaticCopy
                x: Theme.scaled(14)
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - automaticToggle.width - Theme.scaled(40)
                spacing: Theme.scaled(2)
                Text {
                    width: parent.width
                    text: row.label
                    color: Theme.textHi
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    font.weight: Theme.weightSemibold
                    wrapMode: Text.Wrap
                }
                Text {
                    width: parent.width
                    text: row.description
                    color: Theme.textDim
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    wrapMode: Text.Wrap
                }
            }
            Toggle {
                id: automaticToggle
                objectName: row.toggleName
                anchors.right: parent.right
                anchors.rightMargin: Theme.scaled(14)
                anchors.verticalCenter: parent.verticalCenter
                checked: root.service.automatic[row.policy] === true
                enabled: !root.service.choosingAutomatic && root.service.statusLoaded
                    && (row.policy !== "apps" || root.service.automatic.prepare === true)
                accessibleName: row.label
                onToggled: value => root.service.setAutomatic(row.policy, value)
            }
        }

        AutomaticRow {
            policy: "prepare"
            toggleName: "updateAutomatic"
            label: I18n.tr("Prepare updates automatically")
            description: I18n.tr("Downloads and checks updates while plugged in and on an unmetered network.")
        }

        AutomaticRow {
            visible: root.page === "current" && !OsBase.arch
            policy: "apps"
            toggleName: "updateAutomaticApps"
            label: I18n.tr("Install app updates automatically")
            description: root.service.automatic.prepare
                ? I18n.tr("Installs verified updates of apps such as Google Chrome and 1Password when nothing else changes and no restart is needed.")
                : I18n.tr("Turn on automatic downloads first.")
        }

        // This account's own choice (cybex update tools).
        AutomaticRow {
            visible: root.page === "current" && root.service.automatic.tools !== undefined
            policy: "tools"
            toggleName: "updateAutomaticTools"
            label: I18n.tr("Update Claude Code and Codex automatically")
            description: I18n.tr("Keeps both current for your account within hours, without a password or a restart.")
        }

        Row {
            visible: root.page === "current"
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: Theme.scaled(16)
            Popovers.LinkText {
                text: I18n.tr("Update history")
                onClicked: root.service.openRecoveryPoints()
            }
        }
    }
}
