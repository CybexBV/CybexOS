pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/UpdatesHelpers.js" as Helpers
import "../Software" as SoftwareUi

// A summary always describes the reviewed deployment, even when discovery
// already offers a newer version. Install opens the exact changes for approval.
Column {
    id: root
    property var service: Updates
    readonly property var deployment: service.deployment
    readonly property var review: service.review
    readonly property bool update: (deployment.changeKind || "update") === "update"
    readonly property var apps: update && Software.updates.length ? Software.updates : review.apps
    readonly property var firmware: deployment.firmware || ({})
    readonly property var devices: firmware.devices || []
    readonly property bool firmwareOnly: deployment.scope === "firmware"
    readonly property bool shutdown: devices.some(device => device.needsShutdown)
    readonly property bool restart: shutdown || (!firmwareOnly && deployment.restartRequired !== false)
        || devices.some(device => device.needsReboot)
    readonly property string size: Helpers.sizeChange(review.sizeChange)
    readonly property var cybexos: review.components.find(row => row.id === "cybexos") || null
    readonly property int count: review.components.length + review.background
    readonly property bool systemShown: count > 0 || review.tools.length > 0 || (!apps.length && !firmwareOnly)
    readonly property string version: !update || firmwareOnly ? ""
        : cybexos ? cybexos.after
        : ["cybexos", "both"].includes(deployment.scope) && (deployment.availableVersion || "") !== ""
            && deployment.availableVersion !== deployment.installedVersion ? deployment.availableVersion : ""
    readonly property bool newerShown: service.newerRelease !== ""
        || (service.replacement !== null && service.replacement.state !== "waiting")

    spacing: Theme.scaled(10)

    // A Cybex OS release published after this update was prepared.
    // Background preparation usually prepares again by itself, so
    // the updates install together. Installing the prepared update
    // stays possible; it is replaced only once the new one is ready,
    // and an attempt that did not finish says why here.
    Rectangle {
        objectName: "updateNewerRelease"
        // Newer packages NixOS hasn't built yet need nothing from
        // the person: preparing again would only wait again.
        visible: root.newerShown
        width: parent.width
        height: Math.max(newer.implicitHeight, prepareAgain.height) + Theme.scaled(24)
        radius: Theme.chipRadius + 3
        color: Theme.cardFill
        border.width: 1
        border.color: Theme.hairlineSoft
        Column {
            id: newer
            x: Theme.scaled(14)
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - prepareAgain.width - Theme.scaled(40)
            spacing: Theme.scaled(2)
            Text {
                width: parent.width
                text: root.service.newerRelease !== "" ? I18n.format("Cybex OS %1 is available", [root.service.newerRelease])
                    : I18n.tr("Newer system updates are available")
                color: Theme.textHi
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightSemibold
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
            }
            Text {
                objectName: "updateNewerReleaseDetail"
                width: parent.width
                text: {
                    const attempt = root.service.replacement;
                    if (attempt && attempt.state === "waiting")
                        return I18n.tr("It waits for NixOS to finish building packages it needs. You can install the update below now.");
                    if (attempt)
                        return I18n.format("It could not be prepared: %1 You can install the update below now.", [attempt.error]);
                    return I18n.tr("It was released after this update was prepared. Prepare again to include it.");
                }
                color: Theme.textDim
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                wrapMode: Text.Wrap
                maximumLineCount: 4
                elide: Text.ElideRight
                textFormat: Text.PlainText
            }
        }
        // Preparing again is optional. The existing update can still install.
        UpdateButton {
            id: prepareAgain
            objectName: "updatePrepareAgain"
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(12)
            anchors.verticalCenter: parent.verticalCenter
            glyph: "download"
            text: I18n.tr("Prepare again")
            enabled: !root.service.runActive && !root.service.requestPending
            onTriggered: root.service.prepareAgain()
        }
    }

    Rectangle {
        width: parent.width
        height: hero.height + (summary.visible ? summary.height : 0)
        color: Theme.cardFill
        radius: Island.styled ? Theme.scaled(18) : Theme.chipRadius + 6
        border.color: Theme.hairlineSoft

        UpdateHero {
            id: hero
            width: parent.width
            review: true
            tone: "ok"
            label: I18n.tr("Ready to install")
            glyph: "circle-check"
            title: !root.update ? I18n.tr("Changes to your system configuration")
                : root.firmwareOnly ? I18n.tr("Device firmware updates")
                : root.version ? I18n.format("Cybex OS %1", [root.version])
                : root.deployment.scope === "apps" ? I18n.tr("App updates")
                : root.deployment.scope === "upstream" ? I18n.tr(root.service.scopeLabel) : I18n.tr("System update")

            Flow {
                width: parent.width
                spacing: Theme.scaled(12)
                component Fact: Row {
                    property string glyph: ""
                    property string text: ""
                    spacing: Theme.scaled(6)
                    Sym { name: parent.glyph; anchors.verticalCenter: parent.verticalCenter; size: Theme.iconMedium; color: "#e1e3ec" }
                    Text {
                        text: parent.text
                        color: "#e1e3ec"
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.primary
                        textFormat: Text.PlainText
                    }
                }
                Fact {
                    objectName: "updateRestartChip"
                    visible: root.restart
                    glyph: root.shutdown ? "power" : "refresh"
                    text: root.shutdown ? I18n.tr("Shutdown required") : I18n.tr("Restart required")
                }
                Fact {
                    visible: !root.restart && !root.firmwareOnly
                    glyph: "circle-check"
                    text: I18n.tr("No restart needed")
                }
                Fact {
                    visible: root.size !== ""
                    glyph: "database"
                    text: I18n.format("%1 on disk", [root.size])
                }
            }

            Flow {
                width: parent.width
                topPadding: Theme.scaled(9)
                spacing: Theme.scaled(10)
                UpdateButton {
                    objectName: "updatePrimary"
                    glyph: Island.styled ? "download" : ""
                    primary: true
                    onPicture: true
                    enabled: root.service.actions.apply && !root.service.requestPending && Updates.sheet === ""
                    text: root.service.requestPending ? I18n.tr("Waiting for authorisation…")
                        : root.update ? I18n.tr("Install update") : I18n.tr("Apply change")
                    onTriggered: Updates.sheet = "install"
                }
                UpdateButton {
                    objectName: "updateNotes"
                    trailing: Island.styled ? "chevron-right" : ""
                    onPicture: true
                    visible: !!root.deployment.notes
                    text: I18n.tr("What's new")
                    onTriggered: Updates.whatsNew = {version: root.version, notes: root.deployment.notes, components: root.review.components}
                }
            }
        }

        SoftwareUi.SoftwareButton {
            objectName: "updateDetailsToggle"
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Theme.scaled(14)
            width: Theme.scaled(34)
            height: width
            radius: width / 2
            solidFill: "#b00b0d1d"
            solidInk: "#f3f2ec"
            glyph: "dots"
            accessibleName: I18n.tr("Technical details")
            onTriggered: Updates.sheet = "technical"
        }

        Rectangle {
            visible: Island.styled && root.apps.length > 0 && root.systemShown
            width: summary.stacked ? parent.width - Theme.scaled(32) : 1
            height: summary.stacked ? 1 : summary.height / 2
            anchors.centerIn: summary
            color: Theme.hairline
        }
        Grid {
            id: summary
            anchors.top: hero.bottom
            width: parent.width
            visible: root.apps.length > 0 || root.systemShown
            readonly property bool stacked: width < Theme.scaled(560, Theme.typeScale)
            columns: !stacked && root.apps.length && root.systemShown ? 2 : 1
            readonly property real itemWidth: width / columns
            ReviewLink {
                objectName: "updateApps"
                visible: root.apps.length > 0
                width: summary.itemWidth
                apps: root.apps
                title: apps.length === 1 ? I18n.tr("1 included app") : I18n.format("%1 included apps", [apps.length])
                detail: apps.slice(0, 3).map(app => app.title || app.name).join(", ")
                onTriggered: Updates.sheet = "apps"
            }
            ReviewLink {
                objectName: "updateComponents"
                visible: root.systemShown
                width: summary.itemWidth
                title: !root.count ? I18n.tr("Technical details")
                    : root.count === 1 ? I18n.tr("1 system component") : I18n.format("%1 system components", [root.count])
                detail: root.review.components.length
                    ? root.review.components.slice(0, 3).map(row => I18n.tr(Helpers.component(row.id).label)).join(", ")
                    : root.review.tools.length ? root.review.tools.slice(0, 3).map(row => row.name).join(", ") : I18n.tr("Full change list")
                onTriggered: Updates.sheet = root.review.components.length ? "components" : "technical"
            }
        }
    }

    FirmwareReview {
        width: parent.width
        firmware: root.firmware
        visible: root.devices.length > 0 || root.firmware.state === "unavailable"
    }
    Text {
        objectName: "updateRequestError"
        width: parent.width
        visible: text !== ""
        text: root.service.requestFailure
        color: Theme.redText
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.primary
    }
}
