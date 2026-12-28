pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/UpdatesHelpers.js" as Helpers
import "../Panes"

// The review of a prepared update: what the person will notice, then what
// else is new, and the rest counted, with every detail one press away.
// Installing stays explicit (the foot, UpdateView).
Column {
    id: root

    property var service: Updates
    property bool details: false
    readonly property var review: service.review
    readonly property var deployment: service.deployment
    readonly property bool update: deployment.changeKind === "update"
    readonly property var firmware: deployment.firmware || ({})
    readonly property var devices: firmware.devices || []
    readonly property bool firmwareOnly: deployment.scope === "firmware"
    readonly property var cybexos: review.components.find(row => row.id === "cybexos") || null
    // The Cybex OS version this update installs, when it brings one: from
    // the review, else from the prepared record (a release prepared with
    // packages). The first line names it, so a newer release offered below
    // it can't be mistaken for the one that installs (2026-11-24 review).
    readonly property string version: !update || firmwareOnly ? ""
        : cybexos ? cybexos.after
        : ["cybexos", "both"].includes(deployment.scope) && (deployment.availableVersion || "") !== ""
            && deployment.availableVersion !== deployment.installedVersion ? deployment.availableVersion : ""
    // Only from the release's own notes: packages alone have none.
    readonly property var notices: Helpers.notices(version !== "" ? deployment.notes || "" : "", 3)
    // The first line already names a new Cybex OS version.
    readonly property var components: review.components.filter(row => row.id !== "cybexos" || version === "")
    // A change without recognisable components or apps (a personal
    // command-line package) lists its programs rather than hiding them.
    readonly property bool onlyTools: review.components.length === 0 && review.apps.length === 0
    readonly property bool newerShown: service.newerRelease !== ""
        || (service.replacement !== null && service.replacement.state !== "waiting")

    readonly property string title: !update ? I18n.tr("A change to your system is ready")
        : version !== "" ? I18n.format("Cybex OS %1 is ready", [version]) : I18n.tr("An update is ready")
    readonly property string detail: {
        const restart = !firmwareOnly && deployment.restartRequired !== false || devices.some(device => device.needsReboot);
        const shutdown = devices.some(device => device.needsShutdown);
        if (firmwareOnly)
            return shutdown ? I18n.tr("For your devices. It needs a shutdown.")
                : restart ? I18n.tr("For your devices. It needs a restart.") : I18n.tr("For your devices");
        return shutdown ? I18n.tr("Downloaded and checked. It needs a shutdown.")
            : restart ? I18n.tr("Downloaded and checked. It needs a restart.") : I18n.tr("Downloaded and checked");
    }

    spacing: Theme.scaled(6)

    // A Cybex OS release published after this update was prepared. Background
    // preparation usually prepares again by itself, so the updates install
    // together. Installing the prepared update stays possible; it is replaced
    // only once the new one is ready, and an attempt that did not finish says
    // why here. Newer packages NixOS hasn't built yet need nothing from the
    // person: preparing again would only wait again.
    NotePoint {
        objectName: "updateNewerRelease"
        visible: root.newerShown
        glyph: "download"
        tint: "#286dd7"
        title: root.service.newerRelease !== "" ? I18n.format("Cybex OS %1 is out as well", [root.service.newerRelease])
            : I18n.tr("There are newer packages as well")
        readonly property string words: {
            const attempt = root.service.replacement;
            if (attempt && attempt.state === "waiting")
                return I18n.tr("It waits for NixOS to build its packages. You can install this one now.");
            if (attempt)
                return I18n.format("It couldn't be made ready: %1 You can install this one now.", [attempt.error]);
            return I18n.tr("It came out after this one was made ready.");
        }
        text: words
        PaneButton {
            objectName: "updatePrepareAgain"
            label: I18n.tr("Get that one ready")
            enabled: !root.service.runActive && !root.service.requestPending
            onTriggered: root.service.prepareAgain()
        }
    }

    PaneCaption {
        visible: root.notices.items.length > 0
        first: true
        text: I18n.tr("What you'll notice")
        link: I18n.tr("All of it")
        linkName: "updateAllNotes"
        onFollowed: root.service.showNotes(root.version, root.deployment.notes || "", root.review.components)
    }
    Repeater {
        model: root.notices.items
        delegate: NotePoint {
            required property var modelData
            objectName: "updateNotice"
            glyph: modelData.glyph
            tint: modelData.tint
            title: modelData.title
            text: modelData.text
        }
    }

    PaneCaption {
        first: root.notices.items.length === 0
        text: root.notices.items.length > 0 ? I18n.tr("Also new") : I18n.tr("What's new")
    }
    PaneGroup {
        Repeater {
            model: root.review.apps
            delegate: PaneRow {
                id: app
                required property var modelData
                objectName: "updateApp"
                title: modelData.title || modelData.name || ""
                lead: AppIconMark { change: app.modelData }
                VersionPair {
                    before: app.modelData.before
                    after: app.modelData.after
                    kind: app.modelData.kind || "updated"
                }
            }
        }
        Repeater {
            model: root.components
            delegate: ComponentRow {
                required property var modelData
                change: modelData
            }
        }
        Repeater {
            model: root.devices
            delegate: PaneRow {
                id: device
                required property var modelData
                objectName: "updateFirmwareDevice"
                glyph: "devices"
                title: modelData.name
                detail: modelData.vendor || ""
                VersionPair {
                    before: device.modelData.from || ""
                    after: device.modelData.to || ""
                }
            }
        }
        Repeater {
            model: root.onlyTools ? root.review.tools.slice(0, 20) : []
            delegate: PaneRow {
                id: tool
                required property var modelData
                objectName: "updatePackageChange"
                glyph: "terminal-2"
                title: modelData.name
                VersionPair {
                    before: tool.modelData.before
                    after: tool.modelData.after
                    kind: tool.modelData.kind
                }
            }
        }
        PaneRow {
            id: disclosure
            objectName: "updateDetailsToggle"
            signal triggered()
            onTriggered: root.details = !root.details
            glyph: "stack-2"
            title: root.review.background > 0
                ? I18n.format("%1 parts in the background", [root.review.background]) : I18n.tr("Technical details")
            endGlyph: root.details ? "chevron-up" : "chevron-down"
            pressable: true
            onPressed: disclosure.triggered()
        }
        TechnicalDetails {
            visible: root.details
            service: root.service
            listed: root.onlyTools
        }
    }

    NotePoint {
        visible: root.devices.length > 0
        glyph: "plug"
        title: I18n.tr("Keep your computer plugged in")
        text: I18n.tr("Your devices are updated along with it. That can't be undone by going back to the version before.")
    }
    NotePoint {
        visible: root.devices.some(device => device.affectsFde)
        glyph: "key"
        tint: "#d98a1f"
        title: I18n.tr("Have your disk passphrase at hand")
        text: I18n.tr("After this firmware, your computer may ask for it, or for your recovery key, at the next start.")
    }
    NotePoint {
        visible: root.firmware.state === "unavailable" && text !== ""
        glyph: "alert-triangle"
        tint: "#d98a1f"
        title: I18n.tr("Device firmware is left out")
        text: I18n.tr(root.firmware.error || "")
    }
}
