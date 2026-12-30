import QtQuick
import "../Common"
import "../Common/UpdatesHelpers.js" as Helpers

// A component people recognise, old → new, as an update's review highlights
// list it (UpdatesHelpers.summary).
ChangeRow {
    id: root

    required property var modelData
    readonly property var info: Helpers.component(modelData.id)
    readonly property string release: modelData.id === "nixos" ? Helpers.versionParts("nixos", modelData.after).text : ""
    // Within one NixOS release only the build date moves; the title names
    // the release and the versions read as dates.
    readonly property bool sameRelease: release !== "" && Helpers.versionParts("nixos", modelData.before).text === release

    objectName: "updateComponent"
    glyph: info.glyph
    title: sameRelease ? I18n.format("NixOS %1", [release]) : I18n.tr(info.label)
    detail: I18n.tr(info.detail)
    component: sameRelease ? "date" : modelData.id
    before: sameRelease ? Helpers.versionParts("nixos", modelData.before).date.replace(/-/g, "") : modelData.before
    after: sameRelease ? Helpers.versionParts("nixos", modelData.after).date.replace(/-/g, "") : modelData.after
}
