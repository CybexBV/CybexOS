pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// Per-account updates run through Software's user service. An update here
// must never select, apply or dismiss a system transaction.
Column {
    id: root
    readonly property var rows: Software.flathubUpdates
    readonly property bool updating: Software.flathubBusy && (Software.flathubTask || {}).action === "update"
    readonly property bool idle: !Software.flathubChecking && !Software.flathubBusy
    readonly property string problem: Software.flathubUpdateError || Software.flathubUpdatesError
    topPadding: Theme.scaled(8)
    spacing: Theme.scaled(12)

    Item {
        width: parent.width
        height: Math.max(copy.implicitHeight, action.height)
        Column {
            id: copy
            anchors.left: parent.left
            anchors.right: action.left
            anchors.rightMargin: Theme.scaled(12)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.scaled(3)
            Row {
                spacing: Theme.scaled(8)
                Text {
                    objectName: "softwareFlathubUpdates"
                    text: I18n.tr("Flathub apps")
                    color: Theme.textHi
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.heading
                    font.weight: Theme.weightBold
                    Accessible.role: Accessible.Heading
                }
                Tag {
                    visible: root.rows.length > 0
                    anchors.verticalCenter: parent.verticalCenter
                    text: String(root.rows.length)
                }
            }
            Text {
                objectName: "softwareFlathubUpdateState"
                width: parent.width
                text: root.updating ? I18n.tr("Updating your Flathub apps…")
                    : Software.flathubChecking ? I18n.tr("Checking Flathub for updates…")
                    : root.problem || (root.rows.length ? I18n.tr("Updates apply immediately to your account. No restart needed.")
                    : Software.flathubCheckedAt ? I18n.tr("Your Flathub apps are up to date.")
                    : I18n.tr("Check Flathub for newer versions of your apps."))
                color: root.problem && root.idle ? Theme.redText : Theme.textMid
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
            }
        }
        SoftwareButton {
            id: action
            readonly property bool retry: Software.flathubUpdatesError !== "" || !Software.flathubCheckedAt
            objectName: retry ? "softwareFlathubCheck" : "softwareFlathubUpdateAll"
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            visible: retry || root.rows.length > 1 || root.updating
            enabled: root.idle
            quiet: true
            islandAction: Island.styled
            busy: root.updating
            text: root.updating ? I18n.tr("Updating…") : retry ? I18n.tr("Check")
                : I18n.format("Update all %1", [root.rows.length])
            accessibleName: retry ? I18n.tr("Check Flathub for updates") : I18n.tr("Update all Flathub apps")
            onTriggered: retry ? Software.checkFlathubUpdates(true) : Software.updateFlathub(root.rows.map(row => row.id))
        }
    }
    Rectangle {
        width: parent.width
        height: items.implicitHeight
        radius: Theme.chipRadius + 6
        color: Island.styled ? "transparent" : Theme.cardFill
        border.width: Island.styled ? 0 : 1
        border.color: Theme.hairlineSoft
        Column {
            id: items
            width: parent.width
            Repeater {
                model: Software.flathubUpdatesError ? [] : root.rows
                delegate: Item {
                    id: change
                    required property var modelData
                    required property int index
                    readonly property string name: modelData.name || modelData.id
                    objectName: "softwareFlathubUpdateRow"
                    width: items.width
                    readonly property bool stacked: width < Theme.scaled(480, Theme.typeScale)
                    height: Math.max(Theme.scaled(62), title.implicitHeight + versions.height + Theme.scaled(16))
                    Rectangle {
                        visible: change.index > 0
                        x: Island.styled ? title.x : Theme.scaled(18)
                        width: parent.width - x - icon.x
                        height: 1
                        color: Theme.hairlineSoft
                    }
                    AppIcon {
                        id: icon
                        x: Island.styled ? 0 : Theme.scaled(18)
                        anchors.verticalCenter: parent.verticalCenter
                        app: Software.apps.find(item => item.appstream === change.modelData.id) || null
                        icon: change.modelData.icon || ""
                        name: change.name
                        size: Theme.scaled(36)
                    }
                    Text {
                        id: title
                        anchors.left: icon.right
                        anchors.leftMargin: Theme.scaled(14)
                        anchors.right: change.stacked ? update.left : versions.left
                        anchors.rightMargin: Theme.scaled(8)
                        y: (parent.height - height - (change.stacked ? versions.height : 0)) / 2
                        text: change.name
                        color: Theme.textHi
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.primary
                        font.weight: Theme.weightMedium
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                    }
                    Row {
                        id: versions
                        x: change.stacked ? title.x : update.x - width - Theme.scaled(24)
                        y: change.stacked ? title.y + title.height : (parent.height - height) / 2
                        spacing: Theme.scaled(9)
                        component Version: Text {
                            width: Math.min(implicitWidth, change.width * 0.16)
                            anchors.verticalCenter: parent.verticalCenter
                            font.family: Theme.fontNumeric
                            font.pixelSize: Theme.typography.secondary
                            elide: Text.ElideMiddle
                            textFormat: Text.PlainText
                        }
                        Version { text: change.modelData.before || ""; color: Theme.textDim }
                        Sym {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: !!change.modelData.before && !!change.modelData.after
                            name: "arrow-right"
                            size: Theme.iconSmall
                            color: Theme.textDim
                        }
                        Version { text: change.modelData.after || I18n.tr("New version"); color: Theme.textHi }
                    }
                    SoftwareButton {
                        id: update
                        objectName: "softwareFlathubUpdate"
                        anchors.right: parent.right
                        anchors.rightMargin: Island.styled ? 0 : Theme.scaled(18)
                        anchors.verticalCenter: parent.verticalCenter
                        enabled: root.idle
                        text: I18n.tr("Update")
                        accessibleName: I18n.format("Update %1", [change.name])
                        quiet: true
                        islandAction: Island.styled
                        onTriggered: Software.updateFlathub([change.modelData.id])
                    }
                }
            }
        }
    }
}
