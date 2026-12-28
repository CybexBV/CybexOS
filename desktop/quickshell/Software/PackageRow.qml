import QtQuick
import "../Common"
import "../Common/SoftwareHelpers.js" as Helpers
import "../Panes"

// A package from the full search. It is checked before Add is offered: only
// one that arrives ready to use (prebuilt, or a download from its maker) can
// go in with the rest.
PaneRow {
    id: root

    property var result: ({})
    readonly property string attribute: result.attribute || ""
    readonly property var verdict: Software.checks[attribute] || null
    readonly property string queuedAction: Software.queued(attribute)
    readonly property bool installed: result.installed === true || (Software.catalogue.desired || []).includes(attribute)
        || (Software.catalogue.selected || []).includes(attribute)
    readonly property string phase: installed ? "installed"
        : queuedAction === "install" ? "added"
        : !verdict ? "unchecked"
        : verdict.state

    readonly property string name: result.name || attribute

    glyph: "puzzle"
    title: name + (result.version ? " " + result.version : "")
    detail: {
        const what = result.description || "";
        const state = phase === "compiles" ? I18n.tr("NixOS hasn't finished building this yet. Try again after the next update.")
            : phase === "unavailable" ? (verdict.reason === "unfree" ? I18n.tr("Proprietary apps are turned off on this computer.")
                : I18n.tr("NixOS marks this package as unavailable for this computer."))
            : phase === "error" ? I18n.tr("Couldn't check this package. Try again.")
            : phase === "prebuilt" ? (verdict.vendor ? I18n.tr("Ready to use, from its maker.")
                : verdict.downloadBytes > 0 ? I18n.format("%1, ready to use.", [Helpers.size(verdict.downloadBytes)])
                : I18n.tr("Nothing to download, ready to use."))
            : name !== attribute ? attribute : "";
        return [what, state].filter(part => part !== "").join("\n");
    }
    detailColor: phase === "compiles" || phase === "unavailable" || phase === "error" ? Theme.amber : Theme.textMid

    Text {
        visible: root.phase === "installed"
        anchors.verticalCenter: parent.verticalCenter
        rightPadding: Theme.scaled(6)
        text: I18n.tr("Here already")
        textFormat: Text.PlainText
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        color: Theme.textMid
    }
    SoftwareButton {
        objectName: "softwarePackageAction"
        anchors.verticalCenter: parent.verticalCenter
        visible: root.phase !== "installed"
        busy: root.phase === "checking"
        added: root.phase === "added"
        glyph: added ? "check" : ""
        enabled: ["unchecked", "error"].includes(root.phase)
            || (["prebuilt", "added"].includes(root.phase) && !Software.queueFrozen)
        text: root.phase === "added" ? I18n.tr("Added")
            : root.phase === "prebuilt" ? I18n.tr("Add")
            : root.phase === "checking" ? I18n.tr("Checking…")
            : root.phase === "compiles" ? I18n.tr("Not ready yet")
            : root.phase === "unavailable" ? I18n.tr("Unavailable")
            : I18n.tr("Check")
        accessibleName: root.phase === "prebuilt" ? I18n.format("Add %1", [root.name])
            : root.phase === "added" ? I18n.format("Take %1 back", [root.name])
            : I18n.format("Check whether %1 can be installed", [root.name])
        onTriggered: {
            if (root.phase === "prebuilt" || root.phase === "added")
                Software.toggleInstall(root.attribute);
            else
                Software.requestCheck(root.attribute);
        }
    }
}
