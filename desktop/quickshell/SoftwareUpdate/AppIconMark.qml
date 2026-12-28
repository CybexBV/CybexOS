import QtQuick
import "../Common"
import "../Software" as SoftwareUi

// An app's icon in a row's mark: Software's own, so an app without one is
// its first letter instead of a missing picture.
SoftwareUi.AppIcon {
    id: root

    property var change: ({})

    size: Theme.scaled(26)
    app: Software.appsByAttribute[change.name || ""] || null
    icon: (change.icon || "").replace(/^file:\/\//, "")
    name: change.title || change.name || ""
}
