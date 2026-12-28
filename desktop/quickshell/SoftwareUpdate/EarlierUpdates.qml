pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Popovers" as Popovers

// The updates this computer took before, under the row that unfolds them.
// The full record, with what it takes to go back to one, is in a terminal.
Column {
    id: root

    property var service: Updates

    function name(entry) {
        if (entry.kind === "release")
            return I18n.format("Cybex OS %1", [entry.version]);
        if (entry.kind === "change")
            return I18n.tr("A change to your system");
        if (entry.kind === "firmware")
            return I18n.tr("Device firmware");
        if (entry.kind === "apps") {
            const apps = entry.apps.join(", ");
            return entry.more > 0 ? I18n.format("%1 and %2 more", [apps, entry.more]) : apps;
        }
        return entry.more > 0 ? I18n.format("%1 parts of the system", [entry.more]) : I18n.tr("System packages");
    }

    width: parent ? parent.width : implicitWidth
    leftPadding: Theme.scaled(45)
    rightPadding: Theme.scaled(12)
    bottomPadding: Theme.scaled(9)
    spacing: Theme.scaled(7)

    component Line: Text {
        width: root.width - root.leftPadding - root.rightPadding
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.primary
        color: Theme.textMid
    }

    Line {
        visible: root.service.history === null
        text: root.service.historyError !== "" ? I18n.tr("They can't be read right now.") : I18n.tr("Looking them up…")
    }
    Line {
        visible: root.service.history !== null && root.service.history.length === 0
        text: I18n.tr("None so far.")
    }
    Repeater {
        model: root.service.history || []
        delegate: Item {
            id: line
            required property var modelData
            objectName: "updateEarlier"
            width: root.width - root.leftPadding - root.rightPadding
            height: Math.max(what.implicitHeight, when.implicitHeight)
            Accessible.role: Accessible.ListItem
            Accessible.name: what.text + ", " + when.text
            Line {
                id: what
                width: parent.width - when.width - Theme.controlSpacing
                color: Theme.textHi
                text: root.name(line.modelData)
                Accessible.ignored: true
            }
            Line {
                id: when
                anchors.right: parent.right
                width: implicitWidth
                font.features: Theme.tabularNumberFeatures
                text: {
                    const day = new Date(line.modelData.at * 1000);
                    const date = I18n.formatDate(day, day.getFullYear() === new Date().getFullYear() ? "d MMMM" : "d MMMM yyyy");
                    return line.modelData.back ? I18n.format("%1, went back", [date]) : date;
                }
                Accessible.ignored: true
            }
        }
    }
    Popovers.LinkText {
        objectName: "updateHistory"
        font.pixelSize: Theme.typography.secondary
        text: I18n.tr("Everything, in a terminal")
        onClicked: root.service.openRecoveryPoints()
    }
}
