import QtQuick
import "../Common"

// What just changed about a job, with Undo: an app took over (at once, or
// once it finished installing), or the jobs went back to Cybex OS's picks.
FloatCard {
    id: root

    readonly property var notice: Software.defaultsNotice
    readonly property string roleId: notice && notice.roles.length > 0 ? notice.roles[0] : ""
    readonly property var card: Software.roleCard(roleId)
    // The widest it may get; its words wrap there.
    property real room: Theme.scaled(460)

    objectName: "softwareDefaultsToast"
    visible: notice !== null
    width: row.width + Theme.scaled(20)
    height: row.height + Theme.scaled(18)
    Accessible.role: Accessible.AlertMessage
    Accessible.name: title.text

    Timer {
        interval: 9000
        running: root.notice !== null
        onTriggered: Software.defaultsNotice = null
    }

    Row {
        id: row
        x: Theme.scaled(11)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.scaled(10)
        RoleIcon {
            id: icon
            anchors.verticalCenter: parent.verticalCenter
            visible: root.notice !== null && !root.notice.reset
            option: root.card.option
            desktop: root.card.desktop
            size: Theme.scaled(29)
        }
        Column {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(Math.max(title.implicitWidth, after.implicitWidth),
                root.room - undo.width - (icon.visible ? icon.width + row.spacing : 0) - row.spacing - Theme.scaled(20))
            Text {
                id: title
                objectName: "softwareDefaultsToastTitle"
                width: parent.width
                text: !root.notice ? "" : root.notice.reset ? I18n.tr("Back to Cybex OS's picks")
                    : I18n.format("%1 is now your %2", [root.notice.name, Software.roleWord(root.roleId, "noun")])
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightSemibold
                color: Theme.textHi
            }
            Text {
                id: after
                width: parent.width
                text: !root.notice ? "" : root.notice.reset ? I18n.tr("Apps you installed stay installed.")
                    : Software.roleWord(root.roleId, "after")
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textMid
            }
        }
        SoftwareButton {
            id: undo
            objectName: "softwareDefaultsUndo"
            anchors.verticalCenter: parent.verticalCenter
            text: I18n.tr("Undo")
            onTriggered: Software.undoDefaults()
        }
    }
}
