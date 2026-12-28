import QtQuick
import "../Common"
import "../Common/SoftwareHelpers.js" as Helpers
import "../Popovers"

// One everyday job and the app doing it, or the app on its way while it
// installs. The whole tile opens the job's picker.
Rectangle {
    id: root

    property var role: ({})
    readonly property var card: Software.roleCard(role.id || "")
    readonly property var pending: card.pending
    readonly property bool inFlight: pending !== null && !!pending.attribute && Software.flowActive
        && Helpers.roleAttributes(pending).some(name => Helpers.list(Software.flowChange.installs).includes(name))
    readonly property bool fromFlathub: pending !== null && !!pending.flathub
        && Helpers.flathubRunning(Helpers.flathubTask(Software.flathubTask, pending.flathub))
    readonly property real fraction: inFlight && Software.phase === "preparing" ? Software.preparation.fraction : -1
    readonly property string job: Software.roleWord(role.id, "label")
    // Who chose it, or how far the next one is. A tile shows only what is not
    // as Cybex OS set it up.
    readonly property string status: {
        switch (card.who) {
        case "system":
            return I18n.tr("Cybex pick");
        case "you":
            return I18n.tr("Your choice");
        case "none":
            return I18n.tr("Nothing set yet");
        }
        if (fromFlathub)
            return I18n.tr("Installing for you…");
        if (inFlight) {
            switch (Software.phase) {
            case "checking":
                return I18n.tr("Checking…");
            case "authorizing":
                return I18n.tr("Waiting for your password");
            case "preparing":
                return fraction >= 0 ? I18n.format("Downloading, %1%", [Math.round(fraction * 100)]) : I18n.tr("Downloading…");
            case "ready":
                return I18n.tr("Ready, finish below");
            case "installing":
                return I18n.tr("Installing…");
            }
        }
        if (pending && Helpers.roleAttributes(pending).some(name => Software.queued(name) === "install"))
            return I18n.tr("Added");
        return I18n.tr("Waiting to install");
    }

    objectName: "softwareDefaultCard"
    implicitHeight: copy.implicitHeight + Theme.scaled(19) + (fraction >= 0 ? Theme.scaled(11) : 0)
    radius: Theme.controlTileRadius
    color: mouse.containsMouse ? Theme.controlTileHover : Theme.controlTile
    readonly property int ringWidth: Theme.focusWidth(activeFocus)
    border.width: ringWidth > 0 ? ringWidth : Theme.dark ? 0 : Theme.cardEdgeWidth
    border.color: ringWidth > 0 ? Theme.focusRing : Theme.cardEdge
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: job + ": " + (card.name || I18n.tr("Choose an app"))
    Accessible.description: status
    Accessible.onPressAction: Software.openPicker(role.id)

    Behavior on color {
        ColorAnimation { duration: Theme.chipFadeDuration }
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            Software.openPicker(root.role.id);
            event.accepted = true;
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: Software.openPicker(root.role.id)
    }

    Column {
        id: copy
        x: Theme.scaled(9.5)
        y: Theme.scaled(9.5)
        width: parent.width - x * 2
        spacing: Theme.scaled(6)

        Text {
            width: parent.width
            text: root.card.who === "you" || root.card.who === "switching" ? root.job + " · " + root.status : root.job
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
            color: root.card.who === "switching" ? Theme.accentText : Theme.textDim
            Accessible.ignored: true
        }
        Row {
            width: parent.width
            spacing: Theme.scaled(7)
            RoleIcon {
                id: icon
                visible: root.card.who !== "none"
                option: root.card.option
                desktop: root.card.desktop
                size: Theme.scaled(22)
            }
            Sym {
                visible: root.card.who === "none"
                width: icon.size
                height: width
                name: Helpers.ROLE_GLYPHS[root.role.id] || "apps"
                size: Theme.iconLarge
                color: Theme.textMid
            }
            Text {
                objectName: "softwareDefaultName"
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - icon.size - parent.spacing
                text: root.card.name || I18n.tr("Choose an app")
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightSemibold
                color: root.card.who === "none" ? Theme.accentText : Theme.textHi
                Accessible.ignored: true
            }
        }
    }

    ProgressLine {
        visible: root.fraction >= 0
        x: copy.x
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.scaled(8)
        width: copy.width
        value: root.fraction
        accessibleName: root.status
    }
}
