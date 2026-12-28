pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Panes"

// Apps update together with the system, all prebuilt, in Software Update.
// This page only reads that: which of your apps a prepared update changes,
// or that one waits or is on its way, or that everything is current. Flathub
// apps update here instead, right away, apart from it. "Check again" looks
// for all of it (Software.checkAgain).
PageScroll {
    id: root

    readonly property bool flathubShown: Software.flathubOn && Software.flathubMine
    readonly property bool flathubUpdating: Software.flathubBusy && (Software.flathubTask || {}).action === "update"

    readonly property var deployment: Updates.deployment
    readonly property bool update: (deployment.changeKind || "") === "update"
    readonly property bool prepared: update && deployment.state === "ready"
    readonly property bool preparing: update && (Updates.runActive || ["discovering", "building", "validating"].includes(deployment.state))
    readonly property bool restart: update && Updates.rebootRecommended
    readonly property bool waiting: prepared || preparing || restart || Updates.hasUpdates
    readonly property var rows: Software.updates
    readonly property int components: ((deployment.highlights || {}).components || []).length
        + Number((deployment.highlights || {}).background || 0)

    objectName: "softwareUpdatesPage"

    Column {
        width: parent.width
        spacing: Theme.controlGap

        Notice {
            objectName: "softwareUpdatesNotice"
            visible: root.waiting
            glyph: root.restart ? "power" : "download"
            tint: root.prepared ? "#16864b" : root.restart ? "#d98a1f" : "#286dd7"
            title: root.prepared ? I18n.tr("Your apps come along with the next update")
                : root.restart ? I18n.tr("Restart when it suits you")
                : root.preparing ? I18n.tr("An update is being made ready")
                : I18n.tr("An update is waiting")
            text: root.prepared ? I18n.tr("It's downloaded and checked. You choose when.")
                : root.restart ? I18n.tr("The update is in. It starts working after a restart.")
                : root.preparing ? I18n.tr("Your apps keep working meanwhile.")
                : I18n.tr("Once it is downloaded, you see here which of your apps change.")
            action: I18n.tr("See it")
            actionPrimary: true
            actionSpoken: I18n.tr("See it in Software Update")
            actionName: "softwareOpenUpdates"
            onTriggered: Software.openSoftwareUpdate()
        }
        Notice {
            objectName: "softwareUpToDate"
            visible: !root.waiting
            glyph: "check"
            tint: "#16864b"
            title: I18n.tr("Your apps are up to date")
            text: Updates.checkedAt ? I18n.format("They come along with the system's updates. Last checked at %1.",
                    [Qt.formatTime(Updates.checkedAt, Settings.timeFormat)])
                : I18n.tr("They come along with the system's updates.")
            action: Software.checkingAgain ? I18n.tr("Checking…") : I18n.tr("Check again")
            busy: Software.checkingAgain
            actionName: "softwareCheckUpdates"
            onTriggered: Software.checkAgain()
        }

        PaneGroup {
            visible: root.rows.length > 0
            Repeater {
                model: root.rows
                delegate: PaneRow {
                    id: change
                    required property var modelData
                    readonly property var app: modelData.app
                    objectName: "softwareUpdateRow"
                    title: modelData.title
                    pressable: !!app
                    lead: Component {
                        AppIcon {
                            app: change.app
                            icon: change.modelData.icon || ""
                            name: change.app ? change.app.name || "" : change.modelData.title || ""
                            size: Theme.scaled(26)
                        }
                    }
                    onPressed: Software.openApp(app.id)

                    VersionChange {
                        anchors.verticalCenter: parent.verticalCenter
                        kind: change.modelData.kind
                        before: change.modelData.before || ""
                        after: change.modelData.after || ""
                    }
                }
            }
        }
    }
    PaneCaption {
        objectName: "softwareRefresh"
        visible: root.waiting
        text: !root.prepared && !root.restart ? ""
            : root.components === 0 ? "" : root.rows.length > 0
                ? I18n.format("And %1 parts of the system you never see", [root.components])
                : I18n.format("%1 parts of the system you never see", [root.components])
        link: Software.checkingAgain ? I18n.tr("Checking…") : I18n.tr("Check again")
        onFollowed: Software.checkAgain()
    }

    // ---- Flathub apps -------------------------------------------------------
    PaneCaption {
        objectName: "softwareFlathubUpdates"
        visible: root.flathubShown
        text: I18n.tr("From Flathub")
    }
    PaneGroup {
        visible: root.flathubShown

        PaneRow {
            readonly property string trouble: Software.flathubUpdateError || Software.flathubUpdatesError
            readonly property bool failed: trouble !== "" && !Software.flathubChecking && !root.flathubUpdating
            objectName: "softwareFlathubUpdateState"
            glyph: failed ? "alert-triangle" : Software.flathubUpdates.length > 0 ? "download" : "check"
            tint: failed ? "#b86b12" : Software.flathubUpdates.length > 0 ? "#286dd7" : "#16864b"
            title: root.flathubUpdating ? I18n.tr("Updating your Flathub apps…")
                : Software.flathubChecking ? I18n.tr("Checking Flathub…")
                : failed ? I18n.tr("That didn't work")
                : Software.flathubUpdates.length === 1 ? I18n.tr("1 Flathub app can be updated")
                : Software.flathubUpdates.length > 1 ? I18n.format("%1 Flathub apps can be updated", [Software.flathubUpdates.length])
                : Software.flathubCheckedAt ? I18n.tr("Your Flathub apps are up to date")
                : I18n.tr("Not checked yet")
            detail: failed ? trouble : I18n.tr("They update right away, apart from the system.")

            SoftwareButton {
                objectName: "softwareFlathubUpdateAll"
                anchors.verticalCenter: parent.verticalCenter
                visible: Software.flathubUpdates.length > 0 || root.flathubUpdating
                primary: !root.flathubUpdating
                busy: root.flathubUpdating
                enabled: !Software.flathubBusy && !Software.flathubChecking
                text: root.flathubUpdating ? I18n.tr("Updating…") : I18n.tr("Update all")
                accessibleName: I18n.tr("Update all Flathub apps")
                onTriggered: Software.updateFlathub(Software.flathubUpdates.map(row => row.id))
            }
        }
        Repeater {
            model: root.flathubShown ? Software.flathubUpdates : []
            delegate: PaneRow {
                id: flathubChange
                required property var modelData
                objectName: "softwareFlathubUpdateRow"
                title: modelData.name || modelData.id
                lead: Component {
                    AppIcon {
                        icon: flathubChange.modelData.icon || ""
                        name: flathubChange.modelData.name || flathubChange.modelData.id || ""
                        size: Theme.scaled(26)
                    }
                }

                VersionChange {
                    anchors.verticalCenter: parent.verticalCenter
                    before: flathubChange.modelData.before || ""
                    after: flathubChange.modelData.after || ""
                }
            }
        }
    }
}
