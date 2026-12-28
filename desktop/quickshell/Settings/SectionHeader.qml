import QtQuick
import "../Common"

// Keep the administrator and restart notices with the heading when text wraps.
Item {
    id: root

    property string label
    // See SettingsGroup.changeTag.
    property string tag: ""
    readonly property string tagText: tag === "restart" ? I18n.tr("Administrator · restart")
        : tag === "admin" ? I18n.tr("Administrator") : ""

    width: parent ? parent.width : 0
    // The air over it is its own: between two tiles without one there is none.
    readonly property real air: Theme.scaled(8)
    height: air + Theme.scaled(5) + Math.max(labelText.implicitHeight, tagRow.visible ? tagRow.implicitHeight : 0)

    Text {
        id: labelText
        anchors.left: parent.left
        anchors.leftMargin: Theme.scaled(5)
        y: root.air
        width: Math.max(0, (tagRow.visible ? tagRow.x - Theme.controlSpacing : root.width) - x)
        wrapMode: Text.Wrap
        text: root.label
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        font.weight: Theme.weightSemibold
        color: Theme.textDim
    }

    Row {
        id: tagRow
        visible: root.tagText !== ""
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(5)
        anchors.verticalCenter: labelText.verticalCenter
        spacing: Theme.scaled(4)
        Accessible.role: Accessible.StaticText
        Accessible.name: root.tag === "restart"
            ? I18n.tr("Changing these settings needs an administrator and a restart")
            : I18n.tr("Changing these settings needs an administrator")

        Sym {
            anchors.verticalCenter: parent.verticalCenter
            name: "admin_panel_settings"
            size: Theme.typography.secondary
            color: Theme.textDim
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: root.tagText
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textDim
            Accessible.ignored: true
        }
    }
}
