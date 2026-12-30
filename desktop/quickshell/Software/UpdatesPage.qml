pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../SoftwareUpdate" as UpdateUi

// One scroll position for the whole tab. Discovery and the catalogue can
// fail independently without hiding a prepared or running deployment.
Item {
    id: root
    objectName: "softwareUpdatesPage"
    readonly property bool checking: Updates.busy || Software.flathubChecking

    PageScroll {
        id: list
        anchors.fill: parent
        visible: Updates.whatsNew === null
        margin: Math.min(width * 0.045, Theme.scaled(40))
        spacing: Theme.scaled(18)
        Connections {
            target: Updates
            function onPageChanged() { list.contentY = 0; }
        }
        Item {
            width: parent.width
            height: Math.max(heading.implicitHeight, check.height)
            Text {
                id: heading
                anchors.verticalCenter: parent.verticalCenter
                text: I18n.tr("Updates")
                color: Theme.textHi
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.display
                font.weight: Theme.weightBold
                Accessible.role: Accessible.Heading
            }
            Text {
                anchors.left: heading.right
                anchors.leftMargin: Theme.scaled(12)
                anchors.right: check.left
                anchors.rightMargin: Theme.scaled(14)
                anchors.verticalCenter: parent.verticalCenter
                horizontalAlignment: Text.AlignRight
                elide: Text.ElideRight
                text: system.checked()
                color: Theme.textDim
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
            }
            SoftwareButton {
                id: check
                objectName: "updateCheck"
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                quiet: true
                busy: root.checking
                enabled: !root.checking && !Updates.runActive && !Software.flathubBusy
                glyph: "refresh"
                text: root.checking ? I18n.tr("Checking…") : I18n.tr("Check again")
                onTriggered: Software.checkUpdates()
            }
        }

        UpdateUi.UpdateView {
            id: system
            objectName: "updateView"
            width: list.innerWidth
        }

        FlathubUpdates {
            width: list.innerWidth
            visible: Software.flathubShown
        }
    }

    Loader {
        anchors.fill: parent
        active: Updates.whatsNew !== null
        sourceComponent: UpdateUi.WhatsNewPage {
            release: Updates.whatsNew || ({ version: "", notes: "", components: [] })
        }
    }
}
