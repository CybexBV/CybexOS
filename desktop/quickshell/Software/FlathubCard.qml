import QtQuick
import "../Common"

// An app Flathub found, with whether Flathub verified its maker and its own
// Install or Open.
StoreCard {
    id: root

    property var entry: ({})

    url: entry.icon || ""
    name: entry.name || ""
    line: entry.summary || ""
    verified: entry.verified === true
    onOpened: Software.openFlathub(root.entry.id, root.entry)

    FlathubAction {
        objectName: "softwareFlathubAction"
        entry: root.entry
    }
}
