pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Software" as SoftwareUi

// A modal review inside the Software window. Close on a replacement
// deployment so a click can only act on the versions the person just saw.
Rectangle {
    id: root
    color: "#99000000"
    readonly property string page: Updates.sheet
    readonly property bool review: ["install", "apps", "components"].includes(page)
    readonly property bool power: page === "restart" || page === "shutdown"
    readonly property bool decision: page === "install" || power || page === "rollback" || page === "discard"
    readonly property bool change: (Updates.deployment.changeKind || "update") !== "update"
    readonly property string action: page === "install" ? (change ? I18n.tr("Apply change") : I18n.tr("Install update"))
        : page === "restart" ? I18n.tr("Restart now")
        : page === "shutdown" ? I18n.tr("Shut down now")
        : page === "rollback" ? I18n.tr("Go back to the previous version")
        : page === "discard" ? I18n.tr("Discard") : I18n.tr("Done")
    readonly property string heading: page === "history" ? I18n.tr("Update history")
        : page === "log" ? I18n.tr("Build log")
        : page === "settings" ? I18n.tr("Update settings")
        : page === "technical" ? I18n.tr("Technical details")
        : page === "apps" ? I18n.tr("Included apps")
        : page === "components" ? I18n.tr("System components")
        : page === "install" ? (change ? I18n.tr("Review change") : I18n.tr("Review update"))
        : page === "discard" ? I18n.tr("Discard prepared update") : action

    function accept() {
        const requested = page;
        if (!acceptButton.enabled) return;
        Updates.closeSheet();
        if (requested === "install") Updates.apply();
        else if (requested === "rollback") Updates.rollback();
        else if (requested === "discard") {
            if (Software.owned && Software.phase === "ready") Software.cancelChange();
            else Updates.discard();
        } else if (requested === "restart") Session.reboot();
        else if (requested === "shutdown") Session.shutdown();
    }

    Keys.onEscapePressed: Updates.closeSheet()
    MouseArea {
        anchors.fill: parent
        onClicked: Updates.closeSheet()
        onWheel: event => event.accepted = true
    }
    Rectangle {
        id: card
        anchors.centerIn: parent
        color: Theme.appSurface
        radius: Theme.surfaceRadius
        border.color: Theme.stroke
        width: Math.min(root.width - Theme.scaled(44), Theme.scaled(root.page === "log" ? 800 : 600))
        height: Math.min(root.height - Theme.scaled(44), head.height + list.contentHeight + foot.height)
        MouseArea { anchors.fill: parent }

        Item {
            id: head
            width: parent.width
            height: Math.max(Theme.scaled(54), title.implicitHeight + Theme.scaled(20))
            Text {
                id: title
                anchors.left: parent.left
                anchors.leftMargin: Theme.scaled(20)
                anchors.right: closeAction.left
                anchors.verticalCenter: parent.verticalCenter
                text: root.heading
                wrapMode: Text.Wrap
                color: Theme.textHi
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.heading
                font.weight: Theme.weightBold
                Accessible.role: Accessible.Heading
            }
            SoftwareUi.SoftwareButton {
                id: closeAction
                objectName: "updateSheetClose"
                anchors.right: parent.right
                anchors.rightMargin: Theme.scaled(12)
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.scaled(32)
                glyph: "close"
                quiet: true
                accessibleName: I18n.tr("Close")
                onTriggered: Updates.closeSheet()
                Component.onCompleted: forceActiveFocus()
            }
        }

        SoftwareUi.PageScroll {
            id: list
            anchors.top: head.bottom
            anchors.bottom: foot.top
            width: parent.width
            margin: Theme.scaled(20)
            onContentHeightChanged: if (contentY > contentHeight - height) contentY = Math.max(0, contentHeight - height)
            Connections {
                target: Updates
                function onSheetChanged() { list.contentY = 0; }
            }
            Loader {
                width: list.innerWidth
                sourceComponent: root.review ? reviewPage
                    : root.page === "technical" ? technicalPage
                    : root.page === "settings" ? settingsPage
                    : root.page === "history" ? historyPage
                    : root.page === "log" ? logPage : questionPage
            }
        }
        Component { id: reviewPage; ReviewContents {} }
        Component { id: technicalPage; TechnicalDetails {} }
        Component { id: settingsPage; UpdateSettings {} }
        Component { id: historyPage; UpdateRecords {} }
        Component { id: logPage; UpdateRecords { transaction: Updates.logTransaction } }
        Component {
            id: questionPage
            Text {
                text: root.power ? I18n.tr("Save your work first. This will close your apps.")
                    : root.page === "rollback" ? I18n.tr("Restore the previous system and configuration? Your personal files and Flathub apps stay as they are.")
                    : I18n.tr("Your current system and the build log will be kept. You’ll need to prepare again before installing.")
                wrapMode: Text.Wrap
                color: Theme.textMid
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
            }
        }
        Item {
            id: foot
            anchors.bottom: parent.bottom
            width: parent.width
            height: buttons.implicitHeight + Theme.scaled(24)
            Flow {
                id: buttons
                anchors.centerIn: parent
                width: list.innerWidth
                layoutDirection: Qt.RightToLeft
                spacing: Theme.scaled(10)
                UpdateButton {
                    id: acceptButton
                    objectName: "updateSheetAccept"
                    text: root.action
                    primary: true
                    tone: root.power || root.page === "rollback" ? "warn" : "accent"
                    enabled: root.page === "install" ? Updates.actions.apply && !Updates.requestPending
                        : root.page === "rollback" ? Updates.actions.rollback
                        : root.page === "discard" ? Updates.actions.discard
                        : root.power ? !Updates.runActive : true
                    onTriggered: root.accept()
                }
                UpdateButton {
                    visible: root.decision
                    text: root.page === "install" || root.power ? I18n.tr("Later") : I18n.tr("Cancel")
                    onTriggered: Updates.closeSheet()
                }
                UpdateButton {
                    visible: root.review
                    text: I18n.tr("Technical details")
                    onTriggered: Updates.sheet = "technical"
                }
                UpdateButton {
                    visible: root.page === "log"
                    text: I18n.tr("Update history")
                    onTriggered: Updates.openRecoveryPoints()
                }
            }
        }
    }
}
