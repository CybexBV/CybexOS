pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

Column {
    id: root
    readonly property var review: Updates.review
    readonly property bool firmwareOnly: Updates.deployment.scope === "firmware"
    spacing: Theme.scaled(8)

    FirmwareReview {
        width: parent.width
        firmware: Updates.deployment.firmware || ({})
        visible: devices.length > 0 || firmware.state === "unavailable"
    }
    ChangeList {
        width: parent.width
        visible: !root.firmwareOnly
        review: root.review
        apps: Software.updates.length ? Software.updates : root.review.apps
    }
    Text {
        width: parent.width
        visible: !root.firmwareOnly
        text: Updates.deployment.restartRequired === false
            ? I18n.tr("Your current version is kept. If the update doesn't start properly, your computer returns to it.")
            : I18n.tr("The update starts the next time you restart. Your current version is kept; if the update doesn't start properly, your computer returns to it.")
        color: Theme.textMid
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.primary
        wrapMode: Text.Wrap
    }
}
