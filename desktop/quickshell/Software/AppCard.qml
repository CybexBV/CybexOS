import QtQuick
import "../Common"

// A catalogue app on a tile, with its one right action (AppAction).
StoreCard {
    id: root

    name: app ? app.name || "" : ""
    line: app ? app.summary || "" : ""
    onOpened: Software.openApp(root.app.id)

    AppAction {
        app: root.app
    }
}
