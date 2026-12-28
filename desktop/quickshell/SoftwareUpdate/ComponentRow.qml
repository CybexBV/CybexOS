import QtQuick
import "../Common"
import "../Common/UpdatesHelpers.js" as Helpers
import "../Panes"

// A part of the system people know by name, from old version to new
// (UpdatesHelpers.COMPONENTS).
PaneRow {
    id: root

    property var change: ({})
    readonly property var info: Helpers.component(change.id)
    readonly property string release: change.id === "nixos" ? Helpers.versionParts("nixos", change.after).text : ""
    // Within one NixOS release only the day it was built moves: the name says
    // the release, and the versions read as dates.
    readonly property bool sameRelease: release !== "" && Helpers.versionParts("nixos", change.before).text === release

    objectName: "updateComponent"
    glyph: info.glyph
    title: sameRelease ? I18n.format("NixOS %1", [release]) : I18n.tr(info.label)
    detail: I18n.tr(info.detail)

    VersionPair {
        component: root.sameRelease ? "date" : root.change.id || ""
        before: root.sameRelease ? Helpers.versionParts("nixos", root.change.before).date.replace(/-/g, "") : root.change.before
        after: root.sameRelease ? Helpers.versionParts("nixos", root.change.after).date.replace(/-/g, "") : root.change.after
    }
}
