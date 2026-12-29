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
    height: Math.max(Theme.sectionHeaderHeight, labelText.implicitHeight, tagPill.visible ? tagPill.height : 0)

    Text {
        id: labelText
        anchors.left: parent.left
        anchors.leftMargin: Theme.scaled(3)
        anchors.verticalCenter: parent.verticalCenter
        width: Math.max(0, (tagPill.visible ? tagPill.x - Theme.controlSpacing : root.width) - x)
        wrapMode: Text.Wrap
        text: root.label
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.primary
        font.weight: Theme.weightSemibold
        color: Theme.textHi
    }

    // An outline, not a fill: it describes the rows, it is not one of them.
    Rectangle {
        id: tagPill
        visible: root.tagText !== ""
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: tagRow.implicitWidth + Theme.scaled(14)
        height: Theme.scaled(20)
        radius: height / 2
        color: "transparent"
        border.width: 1
        border.color: Theme.hairline
        Accessible.role: Accessible.StaticText
        Accessible.name: root.tag === "restart"
            ? I18n.tr("Changing these settings needs an administrator and a restart")
            : I18n.tr("Changing these settings needs an administrator")

        Row {
            id: tagRow
            anchors.centerIn: parent
            spacing: Theme.scaled(5)
            Sym {
                anchors.verticalCenter: parent.verticalCenter
                name: "admin_panel_settings"
                size: Theme.typography.metadata
                color: Theme.textDim
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.tagText
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
                color: Theme.textDim
            }
        }
    }
}
