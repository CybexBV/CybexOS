pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "../../Common/UpdatesHelpers.js" as UpdatesHelpers
import ".."

// The one thing that needs the person, above everything else and only while
// it does: a battery about to run out, or an update. One action each.
Rectangle {
    id: root

    property var updateService: Updates
    signal sessionRequested()

    // ---- an almost empty battery --------------------------------------------
    readonly property bool batteryLow: Battery.isLaptop && !Battery.pluggedIn
        && Battery.percent <= Settings.modOpts.batt.warnAt
        && PowerProfileState.ready && !PowerProfileState.powerSaver

    // ---- an update -----------------------------------------------------------
    // The updater's own "restart to finish" page (UpdatesHelpers.page):
    // installed, and waiting only for the restart Software Update would
    // otherwise offer as "Restart Now".
    readonly property bool restartPending: updateService.page === "restart"
    readonly property bool shutdownRequired: restartPending
        && !!(updateService.deployment.firmware || {}).needsShutdown
    // It would show only because something failed: no update, nothing
    // installing or waiting (UpdatesHelpers.overviewVisible without the
    // error). The Updates service passes a bare request while NixOS packages
    // are pending, and so does this.
    readonly property bool updateErrorOnly: updateService.error !== ""
        && !UpdatesHelpers.overviewVisible(updateService.hasUpdates,
            updateService.nixosPending ? { request: updateService.deployment.request }
                : updateService.deployment, "")
    // A failure is worth a notice only once it is real (2026-11-24 review):
    // the updater has answered this session and a check ran and failed, and
    // none is running now. Software Update still shows every error in full.
    readonly property bool updateFailureReal: updateService.statusLoaded && !updateService.busy
    readonly property bool updateShown: Settings.drawerOverview.updates === true
        && updateService.overviewVisible && (!updateErrorOnly || updateFailureReal)
    // The Cybex OS release this update brings, when it brings one.
    readonly property string updateRelease: {
        const deployment = updateService.deployment || {};
        if (deployment.scope !== "cybexos" && deployment.scope !== "both")
            return "";
        return deployment.availableVersion
            || ((updateService.sources || {}).cybexos || {}).available || "";
    }
    readonly property bool waiting: updateService.hasUpdates || updateService.ready

    readonly property bool shown: batteryLow || updateShown
    readonly property color tint: batteryLow || updateService.error !== "" ? Theme.amber : Theme.accent

    width: parent ? parent.width : 0
    height: implicitHeight
    implicitHeight: Math.max(Theme.scaled(50), copy.implicitHeight + Theme.scaled(18))
    radius: Theme.controlTileRadius
    color: Qt.rgba(tint.r, tint.g, tint.b, Theme.dark ? 0.2 : 0.16)
    border.width: 1
    border.color: Qt.rgba(tint.r, tint.g, tint.b, 0.34)
    objectName: "controlNotice"
    Accessible.role: Accessible.StaticText
    Accessible.name: [title.text, detail.text].filter(Boolean).join(". ")

    Sym {
        id: mark
        anchors.left: parent.left
        anchors.leftMargin: Theme.scaled(11)
        anchors.verticalCenter: parent.verticalCenter
        name: root.batteryLow ? "battery_alert" : root.restartPending ? "restart_alt"
            : root.waiting ? "circle-arrow-up" : "info"
        size: Theme.iconLarge
        color: root.batteryLow || root.updateService.error !== "" ? Theme.amber : Theme.accentText
    }

    Column {
        id: copy
        anchors.left: mark.right
        anchors.leftMargin: Theme.scaled(10)
        anchors.right: action.left
        anchors.rightMargin: Theme.controlSpacing
        anchors.verticalCenter: parent.verticalCenter

        Text {
            id: title
            width: parent.width
            text: root.batteryLow ? I18n.tr("Plug in soon")
                : root.restartPending && root.updateRelease !== ""
                ? I18n.format("Cybex OS %1 is ready", [root.updateRelease]) : root.updateService.summary
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightSemibold
            color: Theme.textHi
            Accessible.ignored: true
        }

        Text {
            id: detail
            width: parent.width
            visible: text !== ""
            text: root.batteryLow ? I18n.tr("Saver makes the battery last longer")
                : root.restartPending
                ? (root.shutdownRequired ? I18n.tr("Shut down to finish") : I18n.tr("Restart to finish"))
                    + (root.updateRelease !== "" ? "" : " · " + root.updateService.scopeLabel)
                : root.waiting || root.updateService.runActive ? root.updateService.scopeLabel
                // When sources were last read; nothing before the first
                // successful check, where it would only repeat the title.
                : root.updateService.checkedAt
                ? I18n.format("Last checked %1", [Qt.formatTime(root.updateService.checkedAt, Settings.timeFormat)]) : ""
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textMid
            Accessible.ignored: true
        }
    }

    ActionButton {
        id: action
        objectName: "controlNoticeAction"
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(9)
        anchors.verticalCenter: parent.verticalCenter
        label: root.batteryLow ? I18n.tr("Use Saver")
            : root.restartPending ? (root.shutdownRequired ? I18n.tr("Shut down…") : I18n.tr("Restart…"))
            : root.waiting ? I18n.tr("Review") : I18n.tr("Details")
        primary: root.batteryLow || root.restartPending || root.waiting
        focusColor: primary ? Theme.textOnAccent : Theme.focusRing
        enabled: root.batteryLow || !root.restartPending
            || (!root.updateService.runActive && !root.updateService.requestPending)
        onTriggered: {
            if (root.batteryLow) {
                PowerProfileState.setProfile(PowerProfileState.powerSaverValue);
            } else if (root.restartPending) {
                root.sessionRequested();
            } else {
                Popouts.close();
                root.updateService.show();
            }
        }
    }
}
