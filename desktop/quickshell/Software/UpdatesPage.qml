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
        anchors.bottomMargin: footer.height
        visible: Updates.whatsNew === null
        margin: Math.min(width * 0.045, Theme.scaled(34))
        spacing: Theme.scaled(18)
        Connections {
            target: Updates
            function onPageChanged() { list.contentY = 0; }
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

    // Keep Check again in reach while reviewing a long list of changes.
    Item {
        id: footer
        objectName: "updateFooter"
        anchors.bottom: parent.bottom
        width: parent.width
        height: Math.max(Theme.scaled(50), check.height + Theme.scaled(12))
        visible: list.visible

        Rectangle {
            width: parent.width
            height: 1
            color: Theme.hairlineSoft
        }
        Text {
            anchors.left: parent.left
            anchors.leftMargin: list.margin
            anchors.right: check.left
            anchors.rightMargin: Theme.controlSpacing
            anchors.verticalCenter: parent.verticalCenter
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
            anchors.rightMargin: Math.max(0, list.margin - Theme.scaled(10))
            anchors.verticalCenter: parent.verticalCenter
            quiet: true
            flat: Island.styled
            islandAction: Island.styled
            busy: root.checking
            enabled: !root.checking && !Updates.runActive && !Software.flathubBusy
            glyph: "refresh"
            text: root.checking ? I18n.tr("Checking…") : I18n.tr("Check again")
            onTriggered: Software.checkUpdates()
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
