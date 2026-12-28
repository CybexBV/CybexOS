import QtQuick
import "../Common"

// From one version to the next, at the end of an app's line.
Row {
    id: root

    property string before: ""
    property string after: ""
    // "added" or "removed" says that instead.
    property string kind: "updated"

    rightPadding: Theme.scaled(3)
    spacing: Theme.scaled(3)

    component Version: Text {
        anchors.verticalCenter: parent ? parent.verticalCenter : undefined
        textFormat: Text.PlainText
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        font.features: Theme.tabularNumberFeatures
        color: Theme.textMid
    }

    Version {
        visible: root.kind === "updated" && text !== ""
        text: root.before
    }
    Sym {
        visible: root.kind === "updated" && root.before !== "" && root.after !== ""
        anchors.verticalCenter: parent.verticalCenter
        name: "arrow-right"
        size: Theme.iconSmall
        color: Theme.textDim
    }
    Version {
        text: root.kind === "added" ? I18n.tr("New") : root.kind === "removed" ? I18n.tr("Removed")
            : root.after || I18n.tr("New version")
        font.weight: Theme.weightSemibold
        color: root.kind === "removed" ? Theme.redText : Theme.textHi
    }
}
