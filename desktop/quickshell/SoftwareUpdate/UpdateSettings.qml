pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Settings" as SettingsUi

Column {
    id: root
    spacing: Theme.scaled(10)
    component AutomaticRow: Rectangle {
        id: row
        required property string policy
        required property string label
        required property string description
        required property string toggleName
        anchors.horizontalCenter: parent.horizontalCenter
        width: parent.width
        height: automaticCopy.implicitHeight + Theme.scaled(24)
        radius: Theme.chipRadius + 3
        color: Theme.cardFill
        border.width: 1
        border.color: Theme.hairlineSoft
        Column {
            id: automaticCopy
            x: Theme.scaled(14)
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - automaticToggle.width - Theme.scaled(40)
            spacing: Theme.scaled(2)
            Text {
                width: parent.width
                text: row.label
                color: Theme.textHi
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightSemibold
                wrapMode: Text.Wrap
            }
            Text {
                width: parent.width
                text: row.description
                color: Theme.textDim
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                wrapMode: Text.Wrap
            }
        }
        Toggle {
            id: automaticToggle
            objectName: row.toggleName
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(14)
            anchors.verticalCenter: parent.verticalCenter
            checked: Updates.automatic[row.policy] === true
            enabled: !Updates.choosingAutomatic && Updates.statusLoaded
                && (row.policy !== "apps" || Updates.automatic.prepare === true)
            accessibleName: row.label
            onToggled: value => Updates.setAutomatic(row.policy, value)
        }
    }

    AutomaticRow {
        policy: "prepare"
        toggleName: "updateAutomatic"
        label: I18n.tr("Prepare updates automatically")
        description: I18n.tr("Downloads and checks updates while plugged in and on an unmetered network.")
    }

    AutomaticRow {
        visible: !OsBase.arch
        policy: "apps"
        toggleName: "updateAutomaticApps"
        label: I18n.tr("Install app updates automatically")
        description: Updates.automatic.prepare
            ? I18n.tr("Installs verified updates of apps such as Google Chrome and 1Password when nothing else changes and no restart is needed.")
            : I18n.tr("Turn on automatic downloads first.")
    }

    // This account's own choice (cybex update tools).
    AutomaticRow {
        visible: Updates.automatic.tools !== undefined
        policy: "tools"
        toggleName: "updateAutomaticTools"
        label: I18n.tr("Update Claude Code and Codex automatically")
        description: I18n.tr("Keeps both current for your account within hours, without a password or a restart.")
    }

    AutomaticRow {
        policy: "confirm"
        toggleName: "updateAutomaticConfirm"
        label: I18n.tr("Finish updates automatically after restarting")
        description: I18n.tr("Keeps the new version once everything passes its checks after you sign in. When off, Software asks you first.")
    }
    SettingsUi.SelectRow {
        objectName: "updatePackageSchedule"
        width: parent.width
        visible: Updates.packages !== ""
        label: I18n.tr("Update system packages")
        hint: I18n.tr("The Linux kernel, drivers and most apps, once they pass Cybex OS's tests.")
        current: Updates.packages
        model: [
            { value: "daily", label: I18n.tr("Every day") },
            { value: "weekly", label: I18n.tr("Every week") },
            { value: "release", label: I18n.tr("With Cybex OS releases") }
        ]
        disabledReason: !Updates.statusLoaded ? I18n.tr("The update status is unavailable")
            : Updates.choosingChannel ? I18n.tr("Waiting for authorisation…") : ""
        dirty: false
        resetKeys: []
        onPicked: value => Updates.setPackages(value)
    }
    Text {
        visible: text !== ""
        width: parent.width
        text: Updates.requestFailure
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: Theme.redText
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.primary
    }
}
