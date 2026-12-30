pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

Column {
    id: root
    readonly property var review: Updates.review
    readonly property var appsShown: Software.updates.length ? Software.updates : review.apps
    readonly property bool onlyTools: !appsShown.length && !review.components.length
    readonly property bool installing: Updates.sheet === "install"
    readonly property bool components: installing || Updates.sheet === "components"
    readonly property bool showApps: installing || Updates.sheet === "apps"
    spacing: Theme.scaled(8)

    FirmwareReview {
        width: parent.width
        visible: root.installing
        firmware: Updates.deployment.firmware || ({})
    }
    SectionTitle {
        visible: root.components && root.review.components.length > 0
        text: I18n.tr("Important changes")
    }
    ComponentChanges {
        width: parent.width
        components: root.components ? root.review.components : []
    }
    SectionTitle {
        visible: root.showApps && root.appsShown.length > 0
        text: I18n.format("Apps · %1", [root.appsShown.length])
    }
    Grid {
        id: apps
        visible: root.showApps && root.appsShown.length > 0
        width: parent.width
        columns: width >= Theme.scaled(460) ? 2 : 1
        columnSpacing: Theme.scaled(8)
        rowSpacing: Theme.scaled(8)
        Repeater {
            model: root.showApps ? root.appsShown : []
            delegate: AppTile {
                required property var modelData
                objectName: "updateApp"
                width: (apps.width - apps.columnSpacing * (apps.columns - 1)) / apps.columns
                app: modelData
            }
        }
    }
    // A change without recognisable components or apps (a personal
    // command-line package) is listed here rather than hidden.
    SectionTitle {
        visible: root.onlyTools && root.review.tools.length > 0
        text: I18n.format("Programs · %1", [root.review.tools.length])
    }
    Rectangle {
        visible: root.onlyTools && root.review.tools.length > 0
        width: parent.width
        height: tools.implicitHeight
        radius: Theme.chipRadius + 3
        color: Theme.cardFill
        border.width: 1
        border.color: Theme.hairlineSoft
        Column {
            id: tools
            width: parent.width
            Repeater {
                model: root.onlyTools ? root.review.tools.slice(0, 20) : []
                delegate: ChangeRow {
                    required property var modelData
                    required property int index
                    objectName: "updatePackageChange"
                    width: tools.width
                    divider: index > 0
                    glyph: "terminal-2"
                    title: modelData.name
                    before: modelData.before
                    after: modelData.after
                    kind: modelData.kind
                }
            }
        }
    }
    Text {
        width: parent.width
        visible: root.components && root.review.background > 0
        text: I18n.format("%1 background components are also updated", [root.review.background])
        color: Theme.textDim
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        wrapMode: Text.Wrap
    }
    Text {
        width: parent.width
        visible: root.installing && Updates.deployment.scope !== "firmware"
        text: Updates.deployment.restartRequired === false
            ? I18n.tr("Your current version is kept. If the update doesn't start properly, your computer returns to it.")
            : I18n.tr("The update starts the next time you restart. Your current version is kept; if the update doesn't start properly, your computer returns to it.")
        color: Theme.textMid
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.primary
        wrapMode: Text.Wrap
    }
}
