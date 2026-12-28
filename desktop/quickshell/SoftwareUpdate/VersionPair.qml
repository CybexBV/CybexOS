import QtQuick
import "../Common"
import "../Common/UpdatesHelpers.js" as Helpers

// Old → new. What is added or goes says so instead of showing an empty side,
// and a version that is a date (firmware, a NixOS build) reads as one.
Row {
    id: root

    property string component: ""
    property var before: null
    property var after: null
    property string kind: "updated"

    function display(value) {
        const parts = Helpers.versionParts(root.component, value);
        if (parts.date === "")
            return parts.text;
        const [year, month, day] = parts.date.split("-").map(Number);
        const date = I18n.formatDate(new Date(year, month - 1, day), "d MMM yyyy");
        return parts.text !== "" ? parts.text + ", " + date : date;
    }

    readonly property bool added: kind === "added" || (before === null || before === undefined) && !!after
    readonly property bool removed: kind === "removed" || (after === null || after === undefined) && !!before
    readonly property bool moved: !added && !removed

    rightPadding: Theme.scaled(3)
    spacing: Theme.scaled(3)

    Text {
        anchors.verticalCenter: parent.verticalCenter
        visible: root.moved
        width: Math.min(implicitWidth, Theme.scaled(110))
        text: root.moved ? root.display(root.before) : ""
        elide: Text.ElideRight
        color: Theme.textMid
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        font.features: Theme.tabularNumberFeatures
        textFormat: Text.PlainText
    }
    Sym {
        anchors.verticalCenter: parent.verticalCenter
        visible: root.moved
        name: "arrow-right"
        size: Theme.iconSmall
        color: Theme.textDim
    }
    Text {
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(implicitWidth, Theme.scaled(110))
        text: root.added ? I18n.tr("New") : root.removed ? I18n.tr("Removed") : root.display(root.after)
        elide: Text.ElideRight
        color: root.added ? Theme.ok : root.removed ? Theme.redText : Theme.textHi
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        font.weight: Theme.weightSemibold
        font.features: Theme.tabularNumberFeatures
        textFormat: Text.PlainText
    }
}
