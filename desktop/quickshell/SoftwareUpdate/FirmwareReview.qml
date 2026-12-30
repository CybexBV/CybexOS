pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

Column {
    id: root
    required property var firmware
    readonly property var devices: firmware.devices || []
    spacing: Theme.scaled(8)
    SectionTitle {
        visible: root.devices.length > 0
        text: I18n.tr("Device firmware")
    }
    Column {
        width: parent.width
        visible: root.devices.length > 0
        spacing: Theme.scaled(8)
        Repeater {
            model: root.devices
            delegate: ChangeRow {
                required property var modelData
                required property int index
                objectName: "updateFirmwareDevice"
                width: parent.width
                divider: index > 0
                glyph: "devices"
                title: modelData.name
                detail: modelData.vendor || ""
                before: modelData.from || ""
                after: modelData.to || ""
            }
        }
        Text {
            width: parent.width
            text: I18n.tr("Firmware is included when you install this update. Keep external power connected. Firmware changes cannot be undone by restoring the previous OS version.")
            color: Theme.textMid
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
        }
        Text {
            visible: root.devices.some(device => device.affectsFde)
            width: parent.width
            text: I18n.tr("This firmware can change disk-encryption measurements. Keep your disk passphrase or recovery key available for the next boot.")
            color: Theme.amber
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
        }
    }
    Text {
        visible: root.firmware.state === "unavailable"
        width: parent.width
        text: I18n.tr(root.firmware.error || "")
        color: Theme.amber
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
    }
}
