pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/UpdatesHelpers.js" as Helpers
import "../Panes"
import "../Popovers" as Popovers

// Every state but the review: what there is to know, how far it is, and the
// choices that go with it.
Column {
    id: root

    property var service: Updates
    required property UpdateStatus status
    // The updater's own explanation is out, over the foot (UpdateView).
    property bool details: false
    property bool sourcesOut: false
    property bool earlierOut: false
    readonly property string page: status.page
    readonly property var deployment: status.deployment
    readonly property var firmware: status.firmware
    readonly property var preparation: Helpers.preparation(deployment)
    readonly property bool deviceWork: deployment.state === "firmware"
    readonly property bool bothAvailable: service.sourcesLoaded && service.sources.upstream.state === "available"
        && status.vendor.state === "available"
    // Notes only for a version this computer can install; the check also
    // returns the installed release's notes when it is current.
    readonly property string notes: status.vendor.state === "available" ? status.vendor.notes || "" : ""
    // While a restarted update waits to be kept: the version running now and
    // the one "Go back" returns to (UpdatesHelpers.trialVersions).
    readonly property var trial: page === "confirm" ? Helpers.trialVersions(deployment) : null
    // Where installing is: waiting to be allowed (0), then installing and
    // checking (1). The worker reports nothing finer, so this claims nothing
    // finer.
    readonly property int installStep: ["activating", "firmware"].includes(deployment.state) ? 1 : 0

    // "Cybex OS 1.0.26", "NixOS 26.05, 27 Oct 2026", "Linux 6.12.58".
    function identity(id, value) {
        const parts = Helpers.versionParts(id, value);
        let date = "";
        if (parts.date !== "") {
            const [year, month, day] = parts.date.split("-").map(Number);
            date = I18n.formatDate(new Date(year, month - 1, day), "d MMM yyyy");
        }
        return I18n.tr(Helpers.component(id).label) + " " + [parts.text, date].filter(part => part !== "").join(", ");
    }

    // "25 of 100 MB, 3 of 9 packages": what the worker counts, no more.
    function numbers(): string {
        const parts = [], downloads = preparation.downloads, builds = preparation.builds;
        if (downloads && downloads.expected > downloads.done) {
            const size = Helpers.downloaded(downloads.done, downloads.expected);
            parts.push(I18n.format("%1 of %2", [size.done, size.of]));
        } else if (downloads) {
            parts.push(Helpers.downloadSize(downloads.done));
        }
        if (builds)
            parts.push(builds.expected > 0 ? I18n.format("%1 of %2 packages", [builds.done, builds.expected])
                : builds.active === 1 ? I18n.tr("1 package") : I18n.format("%1 packages", [builds.active]));
        return parts.join(", ");
    }

    spacing: Theme.scaled(6)

    Popovers.ProgressLine {
        objectName: "updateProgress"
        visible: ["checking", "finishing", "recovering"].includes(root.page)
        anchors.horizontalCenter: parent.horizontalCenter
        width: parent.width - Theme.scaled(8)
        height: Theme.scaled(6)
        value: -1
        accessibleName: root.status.current.title
    }

    Repeater {
        model: root.status.current.points
        delegate: NotePoint {
            required property var modelData
            glyph: modelData.glyph
            tint: modelData.tint
            title: modelData.title
            text: modelData.text
        }
    }

    // Getting ready, and installing: what is done, what is going on, and what
    // comes after it.
    Rectangle {
        visible: root.page === "preparing" || (root.page === "installing" && !root.deviceWork)
        width: parent.width
        height: steps.implicitHeight + Theme.scaled(4)
        radius: Theme.controlTileRadius
        color: Theme.controlTile
        border.width: Theme.dark ? 0 : Theme.cardEdgeWidth
        border.color: Theme.cardEdge

        Column {
            id: steps
            y: Theme.scaled(2)
            width: parent.width
            Repeater {
                model: root.page === "installing" ? [
                    { title: I18n.tr("You allow it"), done: root.installStep > 0, active: root.installStep === 0,
                        doing: I18n.tr("Waiting for your permission…") },
                    { title: I18n.tr("Install and check"), done: false, active: root.installStep === 1,
                        doing: root.service.restartToInstall ? I18n.tr("Setting up the new system for the next restart…")
                            : I18n.tr("Installing the new version and checking it…") }
                ].concat(root.deployment.restartRequired === false ? [] : [
                    { title: I18n.tr("Restart to finish"), done: false, active: false, doing: "" }
                ]) : [
                    { title: I18n.tr("Download"), done: root.deployment.state === "validating",
                        active: root.deployment.state !== "validating",
                        // The step's own name says it while it only downloads.
                        doing: root.preparation.fraction >= 0 ? "" : I18n.tr(root.preparation.label), counted: true },
                    { title: I18n.tr("Check that it fits this computer"), done: false,
                        active: root.deployment.state === "validating", doing: "" },
                    { title: I18n.tr("Show you what changes"), done: false, active: false, doing: "" }
                ]
                delegate: StepRow {
                    required property var modelData
                    required property int index
                    number: index + 1
                    title: modelData.title
                    done: modelData.done
                    active: modelData.active
                    doing: modelData.doing
                    numbers: modelData.counted === true ? root.numbers() : ""
                    progress: modelData.counted === true ? root.preparation.fraction : -1
                    progressName: modelData.counted === true && root.preparation.fraction >= 0
                        ? I18n.tr("Download progress") : modelData.title
                }
            }
        }
    }

    // The device being updated, and what it asks for.
    NotePoint {
        visible: root.page === "installing" && root.deviceWork
        glyph: "devices"
        tint: root.status.tints.accent
        title: (root.firmware.devices || []).find(device => device.id === root.firmware.current)?.name || I18n.tr("Device firmware")
        text: I18n.tr("This can't be undone by going back to the version before.")
    }
    Popovers.ProgressLine {
        objectName: "updateProgress"
        visible: root.page === "installing" && root.deviceWork
        height: Theme.scaled(6)
        width: parent.width
        value: typeof root.firmware.percent === "number" ? root.firmware.percent / 100 : -1
        accessibleName: root.status.current.title
    }
    Repeater {
        model: ["installing", "restart", "current", "problem", "confirm", "finishing"].includes(root.page)
            ? root.firmware.requests || [] : []
        delegate: NotePoint {
            required property var modelData
            objectName: "updateFirmwareRequest"
            glyph: "alert-triangle"
            tint: root.status.tints.warn
            title: modelData.message || ""
        }
    }
    NotePoint {
        visible: text !== "" && ["installing", "restart", "current", "problem", "confirm", "finishing"].includes(root.page)
            && !(root.page === "problem" && root.firmware.state === "failed")
        glyph: "alert-circle"
        tint: root.status.tints.error
        title: I18n.tr("A device still needs attention")
        text: I18n.tr(root.firmware.error || "")
    }

    // The two versions the confirmation decides between, named as the
    // buttons below name them.
    PaneGroup {
        objectName: "updateTrialVersions"
        visible: root.trial !== null
        Accessible.role: Accessible.Grouping
        Accessible.name: I18n.tr("Versions")
        Repeater {
            model: root.trial === null ? [] : [
                { title: I18n.tr("This version"), value: root.identity(root.trial.id, root.trial.now), now: true },
                { title: I18n.tr("The version before"), value: root.identity(root.trial.id, root.trial.before), now: false }
            ]
            delegate: PaneRow {
                id: version
                required property var modelData
                glyph: modelData.now ? "check" : "arrow-back-up"
                tint: modelData.now ? root.status.tints.ok : root.status.tints.neutral
                title: modelData.title
                accessibleName: modelData.title + ": " + modelData.value
                Text {
                    objectName: version.modelData.now ? "updateTrialNow" : "updateTrialBefore"
                    width: Math.min(implicitWidth, version.width * 0.55)
                    rightPadding: Theme.scaled(3)
                    text: version.modelData.value
                    elide: Text.ElideMiddle
                    textFormat: Text.PlainText
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    font.features: Theme.tabularNumberFeatures
                    font.weight: version.modelData.now ? Theme.weightSemibold : Theme.weightMedium
                    color: version.modelData.now ? Theme.textHi : Theme.textMid
                }
            }
        }
    }

    // After a failed combined preview, NixOS updates can go ahead alone.
    NotePoint {
        visible: root.page === "problem" && root.service.upstreamOnlyAvailable
        glyph: "download"
        tint: root.status.tints.accent
        title: I18n.tr("Only the system and your apps?")
        text: I18n.format("Then Cybex OS stays at %1 for now.", [root.status.vendor.installed || ""])
        PaneButton {
            objectName: "updateUpstreamOnly"
            label: I18n.tr("Get that ready")
            enabled: !root.service.runActive && !root.service.requestPending
            onTriggered: root.service.prepareUpstream()
        }
    }

    // ---- an update is waiting ----
    PaneGroup {
        visible: root.page === "available"

        PaneRow {
            objectName: "updateNotesRow"
            visible: root.notes !== ""
            glyph: "sparkles"
            tint: "#874fc5"
            title: I18n.format("What's new in Cybex OS %1", [root.status.vendor.available || ""])
            endGlyph: "chevron-right"
            pressable: true
            onPressed: root.service.showNotes(root.status.vendor.available || "", root.notes, [])
        }
        // Both have something: which of them comes along. Arch Linux installs
        // them together, so it offers no choice.
        PaneRow {
            objectName: "updateSourcesRow"
            visible: root.bothAvailable && root.service.separateSources
            glyph: "stack-2"
            title: I18n.tr("What comes along")
            detail: root.service.selectedScope === "both" ? I18n.tr("Everything")
                : root.service.selectedScope === "upstream" ? I18n.tr("Only the system and your apps")
                : root.service.selectedScope === "cybexos" ? I18n.tr("Only Cybex OS") : I18n.tr("Nothing chosen")
            endGlyph: root.sourcesOut ? "chevron-up" : "chevron-down"
            pressable: true
            onPressed: root.sourcesOut = !root.sourcesOut
        }
        Repeater {
            model: root.sourcesOut && root.bothAvailable && root.service.separateSources ? ["cybexos", "upstream"] : []
            delegate: PaneRow {
                id: source
                required property string modelData
                objectName: modelData === "upstream" ? "updateUpstreamLabel" : "updateCybexOSLabel"
                x: Theme.scaled(35)
                width: parent.width - x
                title: modelData === "upstream" ? I18n.tr("The system and your apps") : I18n.tr("Cybex OS")
                Toggle {
                    objectName: source.modelData === "upstream" ? "updateSelectUpstream" : "updateSelectCybexOS"
                    checked: root.service.selectedSources.includes(source.modelData)
                    enabled: !root.service.runActive
                    accessibleName: I18n.format("Include %1", [source.title])
                    onToggled: value => root.service.selectSource(source.modelData, value)
                }
            }
        }
        AutomaticRow {
            service: root.service
            policy: "prepare"
            switchName: "updateAutomatic"
            glyph: "refresh"
            tint: root.status.tints.ok
            title: I18n.tr("Do this by itself from now on")
            detail: I18n.tr("Plugged in, and not on mobile data")
        }
    }

    // ---- up to date ----
    NotePoint {
        visible: root.page === "current" && root.service.restartSuggested
        glyph: "power_settings_new"
        tint: root.status.tints.warn
        title: I18n.tr("A restart is a good idea")
        text: I18n.tr("Apps that are still open use the new version after it. There is no hurry.")
        PaneButton {
            objectName: "updateRestartSuggested"
            label: I18n.tr("Restart now")
            onTriggered: Session.reboot()
        }
    }
    PaneGroup {
        visible: root.status.kept !== null
        PaneRow {
            objectName: "updateWhatsNew"
            glyph: "sparkles"
            tint: "#874fc5"
            title: I18n.tr("What's new")
            detail: root.status.kept ? I18n.format("In Cybex OS %1, which you have now", [root.status.kept.version]) : ""
            endGlyph: "chevron-right"
            pressable: true
            onPressed: root.service.showWhatsNew()
        }
    }
    PaneGroup {
        visible: root.page === "current"
        AutomaticRow {
            service: root.service
            policy: "prepare"
            switchName: "updateAutomatic"
            glyph: "download"
            tint: root.status.tints.accent
            title: I18n.tr("Get updates ready by itself")
            detail: I18n.tr("Plugged in, and not on mobile data")
        }
        AutomaticRow {
            visible: !OsBase.arch
            service: root.service
            policy: "apps"
            switchName: "updateAutomaticApps"
            glyph: "apps"
            tint: "#7851bd"
            title: I18n.tr("Update apps by itself")
            detail: root.service.automatic.prepare ? I18n.tr("Chrome and 1Password, when no restart is needed")
                : I18n.tr("Turn on the one above first")
        }
        AutomaticRow {
            visible: root.service.automatic.tools !== undefined
            service: root.service
            policy: "tools"
            switchName: "updateAutomaticTools"
            glyph: "terminal-2"
            tint: "#874fc5"
            title: I18n.tr("Keep Claude Code and Codex new")
            detail: I18n.tr("Within hours, without a password")
        }
    }
    PaneGroup {
        visible: root.page === "current"
        PaneRow {
            objectName: "updateEarlierRow"
            glyph: "history"
            title: I18n.tr("Earlier updates")
            endGlyph: root.earlierOut ? "chevron-up" : "chevron-down"
            pressable: true
            onPressed: {
                root.earlierOut = !root.earlierOut;
                if (root.earlierOut)
                    root.service.loadHistory();
            }
        }
        EarlierUpdates {
            visible: root.earlierOut
            service: root.service
        }
        // What this computer runs, from the running system's own manifest.
        PaneRow {
            readonly property var parts: ["cybexos", "nixos", "arch", "kernel"].filter(id => !!root.service.installedComponents[id])
            visible: parts.length > 0
            glyph: "cpu"
            title: I18n.tr("On this computer")
            detail: parts.map(id => root.identity(id, root.service.installedComponents[id])).join(", ")
        }
    }

    // The updater's own explanation, for those who want it.
    Rectangle {
        visible: root.details
        width: parent.width
        height: reason.implicitHeight + Theme.scaled(20)
        radius: Theme.controlTileRadius
        color: Theme.controlWell
        Column {
            id: reason
            x: Theme.scaled(12)
            y: Theme.scaled(10)
            width: parent.width - x * 2
            spacing: Theme.scaled(8)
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
                spacing: Theme.scaled(5)
                Popovers.PanelButton {
                    visible: !!root.deployment.transaction
                    label: I18n.tr("Build log")
                    onTriggered: root.service.openLog()
                }
                Popovers.PanelButton {
                    label: I18n.tr("Update history")
                    onTriggered: root.service.openRecoveryPoints()
                }
            }
        }
    }
}
